#!/usr/bin/env python3
"""
pc_demo.py - Phia PC cua ung dung minh chung (lop tich chap loc anh 4 kenh tren IP systolic_accel).

  * Doc anh (hoac tao anh thu), dua ve 64x64 RGB, gui xuong kit qua UART theo tung khoi 256 byte
    co xac nhan.
  * Yeu cau firmware chay conv2d() tren IP (mot trong ba che do) va conv2d_sw(); nhan ket qua
    cua IP (4 ban do 62x62 INT8) va cac so do thoi gian.
  * Tu tinh ket qua mong doi bang NumPy (doc lap voi firmware) va so tung gia tri.
  * Ve anh goc canh bon ban do, in bang thoi gian, va (tuy chon) chay bo phep GEMM do loi.

Cach chay:
  python pc_demo.py --port COM5 --image anh.jpg              # tren kit (can: pip install pyserial)
  python pc_demo.py --port COM5 --mode all --bench           # ba che do + bo phep GEMM
"""
import argparse
import os
import struct
import sys
import time

import numpy as np

SYNC = 0x4B
CMD_PING, CMD_IMG, CMD_RUN, CMD_GET, CMD_BENCH, CMD_ERR = 0x01, 0x02, 0x03, 0x04, 0x05, 0xFF
MODES = {0: "tung tile, SEQ", 1: "theo lo, SEQ", 2: "theo lo, OVL"}
H_IMG, W_IMG, C_IMG, H_OUT, W_OUT, NF, N = 64, 64, 3, 62, 62, 4, 4
K_DIM, M0, SHIFT = 27, 1, 7
FILTER_NAMES = ["Sobel-x", "Sobel-y", "Gaussian", "Laplacian"]
L_FIX = 8


# ------------------------------------------------------------------ duong truyen
class SerialLink:
    def __init__(self, port, baud, timeout):
        try:
            import serial
        except ImportError:
            sys.exit("Can cai pyserial: pip install pyserial")
        self.s = serial.Serial(port, baud, timeout=timeout)
        time.sleep(0.1)
        self.s.reset_input_buffer()

    def write(self, b):
        self.s.write(b)

    def read(self, n):
        b = self.s.read(n)
        if len(b) != n:
            raise TimeoutError(f"het thoi gian cho {n} byte (nhan {len(b)})")
        return b


def crc16(data, crc=0xFFFF):
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


def transact(link, cmd, payload=b""):
    head = bytes([cmd, len(payload) & 0xFF, len(payload) >> 8])
    link.write(bytes([SYNC]) + head + payload + struct.pack("<H", crc16(head + payload)))
    while link.read(1)[0] != SYNC:
        pass
    h = link.read(3)
    n = h[1] | (h[2] << 8)
    body = link.read(n)
    (got,) = struct.unpack("<H", link.read(2))
    if got != crc16(h + body):
        raise IOError("CRC sai o khung tra loi")
    if h[0] == CMD_ERR:
        raise IOError(f"firmware bao loi ma {body[0]} cho lenh 0x{body[1]:02X}")
    if h[0] != (cmd | 0x80):
        raise IOError(f"tra loi 0x{h[0]:02X} khong khop lenh 0x{cmd:02X}")
    return body


# ------------------------------------------------------------------ anh va ket qua mong doi
def load_image(path):
    if path is None:                       # anh thu: cac hinh co canh ro, du dai gia tri
        y, x = np.mgrid[0:H_IMG, 0:W_IMG]
        img = np.zeros((H_IMG, W_IMG, 3), dtype=np.uint8)
        img[..., 0] = (x * 4).clip(0, 255)
        img[..., 1] = (y * 4).clip(0, 255)
        img[..., 2] = 128
        img[16:48, 16:48] = 255
        img[(x - 44) ** 2 + (y - 20) ** 2 < 100] = [255, 40, 40]
        img[40:56, 6:22] = 0
        return img
    from PIL import Image
    return np.asarray(Image.open(path).convert("RGB").resize((W_IMG, H_IMG), Image.BILINEAR), dtype=np.uint8)


def golden(img):
    """Ket qua mong doi tinh doc lap: cong thuc tich chap (eq_conv) va hau xu ly (eq_pp)."""
    h = np.array([[[-1, 0, 1], [-2, 0, 2], [-1, 0, 1]],
                  [[-1, -2, -1], [0, 0, 0], [1, 2, 1]],
                  [[1, 2, 1], [2, 4, 2], [1, 2, 1]],
                  [[0, 1, 0], [1, -4, 1], [0, 1, 0]]], dtype=np.int64)
    g = np.array([4, 4, 1, 4], dtype=np.int64)
    wc = np.array([2, 5, 1], dtype=np.int64)
    W = np.einsum("n,c,nuv->uvcn", g, wc, h)                 # W[u,v,c,n]
    assert np.abs(W).max() <= 127
    a = (img.astype(np.int64) >> 1)
    acc = np.zeros((H_OUT, W_OUT, NF), dtype=np.int64)
    for u in range(3):
        for v in range(3):
            acc += np.einsum("yxc,cn->yxn", a[u:u + H_OUT, v:v + W_OUT, :], W[u, v])
    q = (acc * M0 + (1 << (SHIFT - 1))) >> SHIFT if SHIFT > 0 else acc * M0
    return np.clip(q, -128, 127).astype(np.int8)            # [y, x, n]


def predicted_cycles(mode, k=K_DIM, n_tiles=961, batch=18):
    tmax = 1 if mode == 0 else batch
    total, left = 0, n_tiles
    while left:
        t = min(tmax, left)
        total += ((t - 1) * max(k, N) + k + 2 * N - 2 + L_FIX) if mode == 2 else t * (k + 2 * N - 2 + L_FIX)
        left -= t
    return total


# ------------------------------------------------------------------ cac buoc
def send_image(link, img):
    flat = img.reshape(-1).tobytes()
    for off in range(0, len(flat), 256):
        r = transact(link, CMD_IMG, struct.pack("<H", off) + flat[off:off + 256])
        assert struct.unpack("<H", r)[0] == off


def run_mode(link, mode):
    r = transact(link, CMD_RUN, bytes([mode]))
    vals = struct.unpack("<B10I", r)
    keys = ["status", "mismatch", "starts", "cycles", "t_cfg", "t_im2col", "t_write", "t_wait", "t_read",
            "t_total", "t_sw"]
    return dict(zip(keys, vals))


def get_output(link, which=0):
    out = bytearray()
    total = H_OUT * W_OUT * NF
    for off in range(0, total, 256):
        n = min(256, total - off)
        out += transact(link, CMD_GET, struct.pack("<HHB", off, n, which))
    return np.frombuffer(bytes(out), dtype=np.int8).reshape(H_OUT, W_OUT, NF)


def print_timing(res, hz):
    us = lambda t: t * 1e6 / hz
    print(f"\n{'Thanh phan':<28}" + "".join(f"{MODES[m]:>18}" for m in res))
    rows = [("Cau hinh + nap trong so", "t_cfg"), ("Dung im2col", "t_im2col"), ("Ghi buf_a", "t_write"),
            ("Cho IP (START->DONE)", "t_wait"), ("Doc buf_c", "t_read")]
    for name, key in rows:
        print(f"{name:<28}" + "".join(f"{us(r[key]):>15.1f} us" for r in res.values()))
    print(f"{'Con lai':<28}" + "".join(
        f"{us(r['t_total'] - sum(r[k] for _, k in rows)):>15.1f} us" for r in res.values()))
    print(f"{'Tong conv2d() bang IP':<28}" + "".join(f"{us(r['t_total']):>15.1f} us" for r in res.values()))
    print(f"{'conv2d_sw() (phan mem)':<28}" + "".join(f"{us(r['t_sw']):>15.1f} us" for r in res.values()))
    print(f"{'Tang toc (sw / IP)':<28}" + "".join(f"{r['t_sw'] / r['t_total']:>17.2f}x" for r in res.values()))
    print(f"{'So lan START':<28}" + "".join(f"{r['starts']:>18d}" for r in res.values()))
    print(f"{'Tong CYCLES (IP dem)':<28}" + "".join(f"{r['cycles']:>18d}" for r in res.values()))
    print(f"{'CYCLES du doan (mo hinh)':<28}" + "".join(f"{predicted_cycles(m):>18d}" for m in res))


def show(img, out, gold, path):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, ax = plt.subplots(2, 5, figsize=(16, 7.2))
    ax[0, 0].imshow(img); ax[0, 0].set_title("Anh goc 64x64 (gui xuong kit)")
    nbad = int(np.count_nonzero(out != gold))
    ax[1, 0].text(0.5, 0.5, f"Hang tren: ket qua do FPGA tinh\n(systolic array 4x4, doc ve qua UART)\n\n"
                  f"Hang duoi: NumPy tinh tren PC\n\nSo gia tri khac nhau: {nbad}/{out.size}",
                  ha="center", va="center", fontsize=11, transform=ax[1, 0].transAxes)
    for row, data, who in ((0, out, "FPGA"), (1, gold, "NumPy")):
        for n in range(NF):
            m = data[..., n].astype(np.int16)
            m = m if n == 2 else np.abs(m)
            ax[row, n + 1].imshow(m, cmap="gray", vmin=0, vmax=max(1, int(m.max())))   # gian theo max cua tung ban do
            ax[row, n + 1].set_title(f"{who}: " + FILTER_NAMES[n] + ("" if n == 2 else " (|.|)") + f", max {int(m.max())}")
    for a in ax.flat:
        a.axis("off")
    fig.tight_layout()
    fig.savefig(path, dpi=120)
    print(f"Da luu hinh: {path}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", required=True, help="cong COM cua kit (vd COM5 hoac /dev/ttyUSB1)")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--image", help="duong dan anh; bo trong: anh thu tao san")
    ap.add_argument("--mode", default="2", help="0, 1, 2 hoac all")
    ap.add_argument("--bench", action="store_true", help="chay them bo phep GEMM do loi")
    ap.add_argument("--out", default="ket_qua.png")
    ap.add_argument("--show", action="store_true", help="mo hinh ket qua sau khi chay xong")
    a = ap.parse_args()

    link = SerialLink(a.port, a.baud, timeout=20)
    params, hz, ver, rc = struct.unpack("<IIIb", transact(link, CMD_PING))
    print(f"Kit tra loi: N = {params & 0xFF}, KMAX = {(params >> 8) & 0xFFF}, OVL_EN = {(params >> 20) & 1}, "
          f"phien ban IP {params >> 24}, firmware 0x{ver:08X}, sa_init = {rc}, timer {hz / 1e6:.0f} MHz")
    if rc != 0:
        sys.exit("sa_init that bai: bitstream va firmware khong cung tham so")

    img = load_image(a.image)
    t0 = time.time()
    send_image(link, img)
    print(f"Da gui anh {img.shape} ({img.size} byte) trong {time.time() - t0:.1f} s")
    gold = golden(img)

    modes = [0, 1, 2] if a.mode == "all" else [int(a.mode)]
    res, all_ok, out = {}, True, None
    for m in modes:
        r = run_mode(link, m)
        out = get_output(link, 0)
        bad = int(np.count_nonzero(out != gold))
        ok = (r["status"] == 0 and bad == 0 and r["cycles"] == predicted_cycles(m))
        all_ok &= ok
        print(f"[{MODES[m]}] IP so voi phan mem tren kit: {r['mismatch']} gia tri lech; "
              f"IP so voi NumPy tren PC: {out.size - bad}/{out.size} trung; "
              f"CYCLES {r['cycles']} (du doan {predicted_cycles(m)}) -> {'PASS' if ok else 'FAIL'}")
        res[m] = r
    print_timing(res, hz)

    if a.bench:
        print(f"\n{'Phep':<8}{'T':>4}{'CYC SEQ':>10}{'du doan':>9}{'CYC OVL':>10}{'du doan':>9}{'sai SEQ/OVL':>14}")
        for i in range(5):                       # 4 phep K >= N va 1 phep K < N (K = 3, T = 3)
            idx, rc, k, t, cs, co, bs, bo = struct.unpack("<BbIIIIII", transact(link, CMD_BENCH, bytes([i])))
            ps, po = t * (k + 2 * N - 2 + L_FIX), (t - 1) * max(k, N) + k + 2 * N - 2 + L_FIX
            ok = rc == 0 and bs == 0 and bo == 0 and cs == ps and co == po
            all_ok &= ok
            print(f"K={k:<6}{t:>4}{cs:>10}{ps:>9}{co:>10}{po:>9}{f'{bs}/{bo}':>14}  {'PASS' if ok else 'FAIL'}")

    show(img, out, gold, a.out)
    print("\n==== KET LUAN: " + ("PASS" if all_ok else "FAIL") + " ====")
    if a.show:
        if hasattr(os, "startfile"):
            os.startfile(os.path.abspath(a.out))      # Windows: mo bang trinh xem anh mac dinh
        else:
            print(f"Mo file {a.out} de xem ket qua")
    sys.exit(0 if all_ok else 1)


if __name__ == "__main__":
    main()
