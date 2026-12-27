#!/usr/bin/env python3
"""
py_tb.py - Testbench Python chay mo hinh rtl_model.Top theo dung kich ban cua tb_accel.sv.

  * BFM AXI4-Lite voi thu tu AW/W va do tre VALID/READY ngau nhien, kiem tra quy tac
    giao thuc phia slave (BVALID/RVALID va du lieu giu on dinh toi khi bat tay).
  * Chay toan bo vector trong vec/N<n>/, so C tung bit va CYCLES voi golden.
  * Ca kiem thu truc tiep: CSR (AXI-01), loi tham so va dia chi (AXI-03),
    ghi khi dang ban, START khi dang ban, SOFT_RST giua chung (AXI-05).
  * Sau SOFT_RST (o ca 10 va ca PRED dau tien) chay lai ca vua chay, chi ghi lai K, T,
    B_BASE; khong nap lai M0, SHIFT, BIAS, buf_a, buf_b: ket qua phai dung golden
    (SOFT_RST giu cau hinh va noi dung bo dem).
"""
import argparse
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rtl_model import IDLE_INPUTS, OKAY, SLVERR, Top  # noqa: E402

HDR = 32
A_CTRL, A_STATUS, A_K, A_T, A_BBASE, A_M0, A_SHIFT, A_CYCLES, A_PARAMS = (4 * i for i in range(9))
A_BIAS, A_AWIN, A_BWIN, A_CWIN = 0x100, 0x1000, 0x2000, 0x3000


class TbError(Exception):
    pass


class Bench:
    def __init__(self, n, seed, delays=True):
        self.n = n
        self.dut = Top(n)
        self.inp = dict(IDLE_INPUTS)
        self.rng = np.random.default_rng(seed)
        self.delays = delays
        self.errors = []
        self.cycle = 0
        self.stats = dict(wr=0, rd=0, slverr=0)

    # ---------------- tien ich ----------------
    def tick(self):
        out = self.dut.step(self.inp)
        self.cycle += 1
        return out

    def rdelay(self, hi=3):
        if not self.delays:
            return 0
        return int(self.rng.integers(0, hi + 1)) if self.rng.random() < 0.6 else 0

    def fail(self, msg):
        self.errors.append(f"[cyc {self.cycle}] {msg}")

    def reset(self, cycles=5):
        self.inp = dict(IDLE_INPUTS)
        self.inp["aresetn"] = 0
        for _ in range(cycles):
            self.tick()
        self.inp["aresetn"] = 1
        self.tick()

    # ---------------- BFM AXI4-Lite ----------------
    def write(self, addr, data, strb=0xF, expect=OKAY):
        aw_d, w_d = self.rdelay(), self.rdelay()
        aw_done = w_done = False
        c = 0
        b_seen = None
        b_wait = None
        while True:
            self.inp["awvalid"] = int(not aw_done and c >= aw_d)
            self.inp["awaddr"] = addr if self.inp["awvalid"] else 0x3FFF & int(self.rng.integers(0, 1 << 14))
            self.inp["wvalid"] = int(not w_done and c >= w_d)
            self.inp["wdata"] = data if self.inp["wvalid"] else int(self.rng.integers(0, 1 << 32))
            self.inp["wstrb"] = strb if self.inp["wvalid"] else 0
            if aw_done and w_done and b_wait is None:
                b_wait = c + self.rdelay()
            self.inp["bready"] = int(b_wait is not None and c >= b_wait)
            out = self.tick()
            if out["bvalid"]:
                if b_seen is not None and b_seen != out["bresp"]:
                    self.fail("BRESP doi khi BVALID dang bat")
                b_seen = out["bresp"]
            elif b_seen is not None:
                self.fail("BVALID ha truoc khi bat tay")
            if self.inp["awvalid"] and out["awready"]:
                aw_done = True
            if self.inp["wvalid"] and out["wready"]:
                w_done = True
            if out["bvalid"] and self.inp["bready"]:
                if not (aw_done and w_done):
                    self.fail("BVALID truoc khi nhan du AW va W")
                break
            c += 1
            if c > 200:
                raise TbError(f"treo kenh ghi tai 0x{addr:04x}")
        self.inp.update(awvalid=0, wvalid=0, bready=0)
        self.stats["wr"] += 1
        if out["bresp"] == SLVERR:
            self.stats["slverr"] += 1
        if expect is not None and out["bresp"] != expect:
            self.fail(f"ghi 0x{addr:04x}: BRESP {out['bresp']} != {expect}")
        return out["bresp"]

    def read(self, addr, expect=OKAY):
        ar_d = self.rdelay()
        ar_done = False
        c = 0
        r_seen = None
        r_wait = None
        while True:
            self.inp["arvalid"] = int(not ar_done and c >= ar_d)
            self.inp["araddr"] = addr if self.inp["arvalid"] else 0x3FFF & int(self.rng.integers(0, 1 << 14))
            self.inp["rready"] = int(r_wait is not None and c >= r_wait)
            out = self.tick()
            if out["rvalid"]:
                cur = (out["rdata"], out["rresp"])
                if r_seen is not None and r_seen != cur:
                    self.fail("RDATA/RRESP doi khi RVALID dang bat")
                r_seen = cur
                if r_wait is None:
                    r_wait = c + 1 + self.rdelay()
            elif r_seen is not None:
                self.fail("RVALID ha truoc khi bat tay")
            if self.inp["arvalid"] and out["arready"]:
                ar_done = True
            if out["rvalid"] and self.inp["rready"]:
                break
            c += 1
            if c > 200:
                raise TbError(f"treo kenh doc tai 0x{addr:04x}")
        self.inp.update(arvalid=0, rready=0)
        self.stats["rd"] += 1
        if expect is not None and out["rresp"] != expect:
            self.fail(f"doc 0x{addr:04x}: RRESP {out['rresp']} != {expect}")
        return out["rdata"], out["rresp"]

    def idle(self, k):
        for _ in range(k):
            self.tick()

    # ---------------- chay mot ca vector ----------------
    def run_case(self, v, stress=False, reload=True):
        n = self.n
        h = v[:HDR]
        k, t, ovl, post, relu, m0, shift, b_base, exp_cyc = (int(x) for x in h[1:10])
        write_b, a_words, b_w0, b_w1, c_words, idx = (int(x) for x in h[11:17])
        a_img = v[HDR:HDR + n * 128].reshape(n, 128)
        b_img = v[HDR + n * 128:HDR + 2 * n * 128].reshape(n, 128)
        c_exp = v[HDR + 2 * n * 128:HDR + 3 * n * 128].reshape(n, 128)

        self.write(A_K, k)
        self.write(A_T, t)
        self.write(A_BBASE, b_base)
        if reload:
            self.write(A_M0, m0)
            self.write(A_SHIFT, shift)
            for j in range(n):
                self.write(A_BIAS + 4 * j, int(h[24 + j]))
            for i in range(n):
                for w in range(a_words):
                    self.write(A_AWIN + 0x200 * i + 4 * w, int(a_img[i, w]))
            if write_b:
                for j in range(n):
                    for w in range(b_w0, b_w1):
                        self.write(A_BWIN + 0x200 * j + 4 * w, int(b_img[j, w]))
        ctrl = 1 | (post << 2) | (relu << 3) | (ovl << 4)
        self.write(A_CTRL, ctrl)
        # cho DONE; trong luc ban thu cac thao tac phai bi tu choi / bo qua
        polls = 0
        tried = False
        while True:
            st, _ = self.read(A_STATUS)
            if st & 2:
                break
            if st & 4:
                self.fail(f"ca {idx}: ERR bat ngoai mong doi")
                return
            if stress and exp_cyc >= 200 and (st & 1) and not tried:   # lo du dai de con ban
                tried = True
                self.write(A_K, 7, expect=SLVERR)                       # ghi cau hinh khi ban
                self.write(A_AWIN, 0xDEADBEEF, expect=SLVERR)           # ghi bo dem khi ban
                self.write(A_CTRL, ctrl)                                # START khi ban: bo qua
                kk, _ = self.read(A_K)
                if kk != k:
                    self.fail(f"ca {idx}: CFG_K bi ghi de khi ban ({kk})")
            polls += 1
            if polls > 20000:
                raise TbError(f"ca {idx}: khong thay DONE")
        if st & 1 or st & 4:
            self.fail(f"ca {idx}: STATUS = {st:#x} khi DONE")
        cyc, _ = self.read(A_CYCLES)
        if cyc != exp_cyc:
            self.fail(f"ca {idx}: CYCLES {cyc} != {exp_cyc}")
        cw = (n + 3) // 4
        bad = 0
        for i in range(n):
            for w in range(c_words):
                got, _ = self.read(A_CWIN + 0x200 * i + 4 * w)
                if post:
                    mask = 0
                    for lane in range(4):
                        if (w % cw) * 4 + lane < n:
                            mask |= 0xFF << (8 * lane)
                else:
                    mask = 0xFFFFFFFF
                if (got & mask) != (int(c_exp[i, w]) & mask):
                    if bad < 5:
                        self.fail(f"ca {idx}: C bank {i} tu {w}: {got:08x} != {int(c_exp[i, w]):08x} (mask {mask:08x})")
                    bad += 1
        return bad == 0

    # ---------------- ca truc tiep ----------------
    def test_csr(self):
        n = self.n
        p, _ = self.read(A_PARAMS)
        if p != ((1 << 24) | (1 << 20) | (512 << 8) | n):
            self.fail(f"PARAMS {p:#x}")
        for addr, mask in ((A_K, 0xFFFF), (A_T, 0xFFFF), (A_BBASE, 0xFFFF), (A_M0, 0x1FFFF), (A_SHIFT, 0x1F)):
            for _ in range(3):
                val = int(self.rng.integers(0, 1 << 32))
                self.write(addr, val)
                got, _ = self.read(addr)
                if got != val & mask:
                    self.fail(f"CSR {addr:#x}: {got:#x} != {val & mask:#x}")
            # ghi tung byte
            self.write(addr, 0)
            self.write(addr, 0xA5A5A5A5, strb=0b0010)
            got, _ = self.read(addr)
            if got != 0x0000A500 & mask:
                self.fail(f"CSR {addr:#x} WSTRB: {got:#x}")
        for j in range(n):
            val = int(self.rng.integers(0, 1 << 32))
            self.write(A_BIAS + 4 * j, val)
            got, _ = self.read(A_BIAS + 4 * j)
            exp = val & 0xFFFFFF
            exp = (exp | 0xFF000000) if exp >> 23 else exp
            if got != exp:
                self.fail(f"BIAS[{j}] {got:#x} != {exp:#x}")
        # CTRL doc ve: START, SOFT_RST doc ve 0
        self.write(A_CTRL, 0b11100 | 0)              # chi bit cau hinh, khong START
        got, _ = self.read(A_CTRL)
        if got != 0b11100:
            self.fail(f"CTRL {got:#x}")
        self.write(A_CTRL, 0)
        # thanh ghi chi doc / dia chi khong ton tai
        for addr in (A_STATUS, A_CYCLES, A_PARAMS, 0x024, 0x0FC, 0x0800, A_CWIN):
            self.write(addr, 0x12345678, expect=SLVERR)
        for addr in (0x024, 0x0FC, 0x0800, A_AWIN, A_BWIN + 4):
            self.read(addr, expect=SLVERR)
        if n < 64:
            self.write(A_BIAS + 4 * n, 1, expect=SLVERR)
            self.read(A_BIAS + 4 * n, expect=SLVERR)
        if n < 8:
            self.write(A_AWIN + 0x200 * n, 1, expect=SLVERR)
            self.write(A_BWIN + 0x200 * n, 1, expect=SLVERR)
            self.read(A_CWIN + 0x200 * n, expect=SLVERR)
        p2, _ = self.read(A_PARAMS)
        if p2 != p:
            self.fail("PARAMS bi thay doi sau khi ghi")

    def test_param_err(self):
        n = self.n
        cw = (n + 3) // 4
        bad = [  # (K, T, B_BASE, POST)
            (0, 1, 0, 0), (513, 1, 0, 0), (1, 0, 0, 0), (100, 6, 0, 0), (10, 1, 503, 0),
            (1, 128 // n + 1, 0, 0), (1, 128 // cw + 1, 0, 1),
        ]
        for k, t, bb, post in bad:
            self.write(A_K, k)
            self.write(A_T, t)
            self.write(A_BBASE, bb)
            self.write(A_CTRL, 1 | (post << 2))
            self.idle(2)
            st, _ = self.read(A_STATUS)
            if st != 0b100:
                self.fail(f"tham so sai K={k} T={t} B_BASE={bb} post={post}: STATUS {st:#x} (mong doi ERR)")
        # tham so hop le xoa ERR
        self.write(A_K, 4)
        self.write(A_T, 1)
        self.write(A_BBASE, 0)
        self.write(A_CTRL, 1)
        for _ in range(100):
            st, _ = self.read(A_STATUS)
            if st & 2:
                break
        if st != 0b010:
            self.fail(f"sau START hop le: STATUS {st:#x}")

    def test_soft_reset(self):
        self.write(A_K, 512)
        self.write(A_T, 1)
        self.write(A_BBASE, 0)
        self.write(A_CTRL, 1)
        self.idle(60)
        st, _ = self.read(A_STATUS)
        if st != 1:
            self.fail(f"truoc SOFT_RST: STATUS {st:#x}")
        self.write(A_CTRL, 0b10)
        self.idle(2)
        st, _ = self.read(A_STATUS)
        if st != 0:
            self.fail(f"sau SOFT_RST: STATUS {st:#x}")
        k, _ = self.read(A_K)
        if k != 512:
            self.fail("SOFT_RST xoa cau hinh")


def load(path):
    with open(path) as f:
        return np.array([int(x, 16) for x in f.read().split()], dtype=np.int64)


def run(n, vecdir, seed, limit=None, fast_ratio=0.7):
    b = Bench(n, seed)
    b.reset()
    t0 = time.time()
    b.test_csr()
    b.test_param_err()
    count = int(open(os.path.join(vecdir, "count.hex")).read().split()[0], 16)
    if limit:
        count = min(count, limit)
    passed = 0
    sr_pred = False
    for idx in range(count):
        v = load(os.path.join(vecdir, f"case_{idx:03d}.hex"))
        assert v[0] == 0x5A5A0001
        b.delays = b.rng.random() > fast_ratio          # mot phan ca dung do tre ngau nhien
        ok = b.run_case(v, stress=(idx % 5 == 2))
        passed += bool(ok)
        if idx == 10 or (not sr_pred and int(v[17]) == 6):
            sr_pred |= int(v[17]) == 6
            b.test_soft_reset()                          # giua cac ca: lo sau SOFT_RST phai dung
            if not b.run_case(v, reload=False):          # cau hinh, BIAS, bo dem phai con nguyen
                b.fail(f"ca {idx}: chay lai sau SOFT_RST (khong nap lai bo dem) sai")
    b.delays = True
    errs = b.errors + b.dut.errors()
    dt = time.time() - t0
    print(f"N={n}: {passed}/{count} ca dung, {b.cycle} chu ky, {b.stats['wr']} ghi / {b.stats['rd']} doc AXI, "
          f"{b.stats['slverr']} SLVERR, {len(errs)} loi, {dt:.1f}s")
    for e in errs[:20]:
        print("   ", e)
    return not errs and passed == count


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--n", type=int, nargs="*", default=[1, 2, 3, 4, 8])
    ap.add_argument("--vec", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "vec"))
    ap.add_argument("--limit", type=int, default=None)
    ap.add_argument("--seed", type=int, default=7)
    a = ap.parse_args()
    ok = True
    for n in a.n:
        ok &= run(n, os.path.join(a.vec, f"N{n}"), a.seed + n, a.limit)
    print("KET QUA:", "PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)
