#!/usr/bin/env python3
"""
do_kiem.py - Do kiem tren kit Arty A7-35T (firmware 0x00020000).
  A. Tu kiem tra IP      B. Bang thoi gian (hai ban C, nam cach dung IP), lap hai lan
  C. Bo phep GEMM        D. Loat anh: so tung gia tri voi NumPy
Dung: python do_kiem.py --port COM11 [--anh thu_muc_anh]
Ket qua: ket_qua_do/nhat_ky.txt, so_lieu.json, loat_anh.png
"""
import argparse, json, os, struct, sys, time
import numpy as np
from pc_demo import (SerialLink, transact, golden, load_image, send_image, run_mode, get_output,
                     predicted_cycles, CMD_PING, CMD_BENCH, N, L_FIX, H_IMG, W_IMG)

CMD_SWOPT, CMD_SELF = 0x06, 0x07
TEN = {0: "IP tung tile, SEQ (cu)", 1: "IP theo lo, SEQ (cu)", 2: "IP theo lo, OVL (cu)",
       3: "IP theo lo, SEQ (toi uu)", 4: "IP theo lo, OVL (toi uu)"}
MUC = ["Dau ra INT32 tho, SEQ va OVL", "Cuc tri -128 x -128, K = 512", "Doi nhom cot bang B_BASE",
       "Hau xu ly 16 bo tham so", "Tham so sai -> ERR", "Ghi va START khi BUSY", "SOFT_RST giua lo"]
LOG = None


def p(*a):
    s = " ".join(str(x) for x in a)
    print(s, flush=True)
    LOG.write(s + "\n"); LOG.flush()


def bo_anh(thu_muc):
    y, x = np.mgrid[0:H_IMG, 0:W_IMG]
    g = lambda m: np.repeat(m.astype(np.uint8)[..., None], 3, 2)
    ds = [("mau", load_image(None)), ("den", g(x * 0)), ("trang", g(x * 0 + 255)),
          ("soc doc 1px", g((x & 1) * 255)), ("soc ngang 1px", g((y & 1) * 255)), ("ban co", g(((x + y) & 1) * 255)),
          ("chuyen sac", g(x * 4)), ("vong tron", g(((x - 32) ** 2 + (y - 32) ** 2 < 400) * 255))]
    one = np.zeros((H_IMG, W_IMG, 3), np.uint8); one[32, 32] = 255
    ds.append(("mot diem", one))
    for c, t in enumerate(("do", "luc", "lam")):
        m = np.zeros((H_IMG, W_IMG, 3), np.uint8); m[16:48, 16:48, c] = 255; ds.append((f"o vuong {t}", m))
    rng = np.random.default_rng(2512)
    for i in range(12):
        ds.append((f"nhieu {i + 1}", rng.integers(0, 256, (H_IMG, W_IMG, 3), dtype=np.uint8)))
    for i in range(6):
        ds.append((f"nhieu 0/255 {i + 1}", (rng.integers(0, 2, (H_IMG, W_IMG, 3)) * 255).astype(np.uint8)))
    if thu_muc and os.path.isdir(thu_muc):
        for f in sorted(os.listdir(thu_muc)):
            if f.lower().endswith((".jpg", ".jpeg", ".png", ".bmp", ".webp")):
                ds.append((os.path.splitext(f)[0][:14], load_image(os.path.join(thu_muc, f))))
    return ds


def main():
    global LOG
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser()
    ap.add_argument("--port")
    ap.add_argument("--anh", help="thu muc anh them vao loat anh")
    ap.add_argument("--out", default=os.path.join(here, "ket_qua_do"))
    a = ap.parse_args()
    if not a.port:
        ap.error("can --port COMx")
    os.makedirs(a.out, exist_ok=True)
    LOG = open(os.path.join(a.out, "nhat_ky.txt"), "w", encoding="utf-8")
    link = SerialLink(a.port, 115200, timeout=20)
    params, hz, ver, rc = struct.unpack("<IIIb", transact(link, CMD_PING))
    p(f"{time.strftime('%d/%m/%Y %H:%M:%S')}  N = {params & 0xFF}, KMAX = {(params >> 8) & 0xFFF}, "
      f"firmware 0x{ver:08X}, sa_init = {rc}, timer {hz / 1e6:.0f} MHz")
    if rc != 0 or ver != 0x00020000:
        p("SAI FIRMWARE: hay nap lai bang sw/vitis/run_kit.bat"); sys.exit(2)
    ok_all, js = True, {"kit": bool(a.port)}

    p("\nA. TU KIEM TRA IP")
    v = struct.unpack("<14I", transact(link, CMD_SELF)); js["self"] = v
    for i, t in enumerate(MUC):
        c, b = v[2 * i], v[2 * i + 1]
        ok_all &= b == 0 and c > 0
        p(f"  {t:<34}{c:>6} phep kiem, {b} loi  {'PASS' if b == 0 else 'FAIL'}")

    p("\nB. THOI GIAN LOP LOC ANH (us)")
    img = load_image(None); gold = golden(img); send_image(link, img)
    lan = []
    for _ in range(2):
        mm, sw, opt = struct.unpack("<3I", transact(link, CMD_SWOPT)); ok_all &= mm == 0
        res = {}
        for m in range(5):
            r = run_mode(link, m)
            bad = int(np.count_nonzero(get_output(link) != gold))
            r["bad"] = bad
            ok = r["status"] == 0 and bad == 0 and r["cycles"] == predicted_cycles({3: 1, 4: 2}.get(m, m))
            ok_all &= ok; r["ok"] = ok; res[m] = r
        lan.append({"mism_c": mm, "sw": sw, "opt": opt, "ip": res})
    js["time"] = lan
    us = lambda t: t * 1e6 / hz
    for i, l in enumerate(lan):
        p(f" Lan {i + 1}: hai ban C lech nhau {l['mism_c']} gia tri")
        p(f"  {'Cach chay':<28}{'im2col':>10}{'ghi A':>10}{'cho IP':>9}{'doc C':>9}{'tong':>11}{'so C cu':>9}{'so C t.uu':>10}")
        for ten, t in (("C ban dau", l["sw"]), ("C toi uu", l["opt"])):
            p(f"  {ten:<28}{'':>38}{us(t):>11.1f}{l['sw'] / t:>8.2f}x{l['opt'] / t:>9.2f}x")
        for m, r in l["ip"].items():
            p(f"  {TEN[m]:<28}{us(r['t_im2col']):>10.1f}{us(r['t_write']):>10.1f}{us(r['t_wait']):>9.1f}"
              f"{us(r['t_read']):>9.1f}{us(r['t_total']):>11.1f}{l['sw'] / r['t_total']:>8.2f}x"
              f"{l['opt'] / r['t_total']:>9.2f}x  CYCLES {r['cycles']} sai {r['bad']} {'PASS' if r['ok'] else 'FAIL'}")

    p("\nC. BO PHEP GEMM (CYCLES do / du doan)")
    js["gemm"] = []
    for i in range(5):
        _, rc, k, t, cs, co, bs, bo = struct.unpack("<BbIIIIII", transact(link, CMD_BENCH, bytes([i])))
        ps, po = t * (k + 2 * N - 2 + L_FIX), (t - 1) * max(k, N) + k + 2 * N - 2 + L_FIX
        ok = rc == 0 and bs == 0 and bo == 0 and cs == ps and co == po
        ok_all &= ok; js["gemm"].append([k, t, cs, co, bs, bo])
        p(f"  K = {k:<4} T = {t:<3} SEQ {cs}/{ps}  OVL {co}/{po}  sai {bs}/{bo}  {'PASS' if ok else 'FAIL'}")

    ds = bo_anh(a.anh)
    p(f"\nD. LOAT {len(ds)} ANH, IP theo lo OVL, so voi NumPy tren PC")
    tong = sai = 0; ve = []; js["anh"] = []
    for i, (ten, im) in enumerate(ds):
        gd = golden(im); send_image(link, im)
        r = run_mode(link, 4); o = get_output(link)
        b = int(np.count_nonzero(o != gd)); tong += o.size; sai += b
        ok = b == 0 and r["status"] == 0 and r["cycles"] == predicted_cycles(2)
        ok_all &= ok; ve.append((ten, im, o, b)); js["anh"].append([ten, b, r["cycles"]])
        p(f"  {i + 1:>2}/{len(ds)} {ten:<16} {o.size - b}/{o.size} trung, CYCLES {r['cycles']}  {'PASS' if ok else 'FAIL'}")
    p(f"  Tong: {tong - sai}/{tong} gia tri trung")
    js["tong"], js["sai"], js["pass"] = tong, sai, ok_all
    json.dump(js, open(os.path.join(a.out, "so_lieu.json"), "w"), indent=1)
    p("\n==== KET LUAN: " + ("PASS" if ok_all else "FAIL") + " ====")
    try:
        ve_hinh(ve, os.path.join(a.out, "loat_anh.png"))
        p("Hinh: " + os.path.relpath(os.path.join(a.out, "loat_anh.png")))
    except Exception as e:
        p("Khong ve duoc hinh (so lieu van du):", e)
    sys.exit(0 if ok_all else 1)


def ve_hinh(ve, path):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    cot = 6; hang = -(-len(ve) // cot)
    fig, ax = plt.subplots(hang, cot * 2, figsize=(15, 1.55 * hang), squeeze=False)
    for q in ax.flat:
        q.axis("off")
    for i, (ten, im, o, b) in enumerate(ve):
        h, c = divmod(i, cot)
        ax[h, 2 * c].imshow(im); ax[h, 2 * c].set_title(ten, fontsize=8)
        e = np.abs(o[..., 0].astype(int)) + np.abs(o[..., 1].astype(int))
        ax[h, 2 * c + 1].imshow(e, cmap="gray", vmin=0, vmax=max(1, e.max()))
        ax[h, 2 * c + 1].set_title(f"FPGA, sai {b}", fontsize=8)
    fig.tight_layout(pad=0.4)
    fig.savefig(path, dpi=130)


if __name__ == "__main__":
    main()
