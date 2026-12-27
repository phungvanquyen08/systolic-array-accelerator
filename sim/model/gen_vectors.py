#!/usr/bin/env python3
"""
gen_vectors.py - Sinh vector kiem thu va ket qua mong doi (golden) cho IP systolic_accel.

Golden duoc tinh doc lap voi RTL:
  * C = A . B bang NumPy (so nguyen 64 bit);
  * hau xu ly theo dung cong thuc trong dac ta (post_proc trong cycle_model.py);
  * so chu ky theo cong thuc T_SEQ / T_OVL, doi chieu them voi mo hinh chu ky
    (cycle_model.simulate) cho cac ca nho.

Moi ca la mot tep vec/N<n>/case_XXX.hex (moi dong mot tu 32 bit, hex), gom:
  tu  0      : magic 0x5A5A0001
  tu  1..16  : K, T, OVL, POST_EN, RELU_EN, M0, SHIFT, B_BASE, CYCLES mong doi,
               (du phong), WRITE_B, A_WORDS, B_W0, B_W1, C_WORDS, ma ca
  tu 17      : ma nhom ca (xem GROUPS)
  tu 24..31  : BIAS[0..7] (24 bit co dau, mo rong dau len 32 bit)
  tiep theo  : anh buf_a  N bank x ADEPTH tu
               anh buf_b  N bank x ADEPTH tu
               buf_c mong doi N bank x CDEPTH tu
  vec/N<n>/count.hex : so ca.
Testbench ghi A_WORDS tu dau cua moi bank buf_a, cac tu [B_W0, B_W1) cua moi bank
buf_b (neu WRITE_B = 1), chay, roi so C_WORDS tu dau cua moi bank buf_c.
Cac byte khong dung trong anh A/B la rac ngau nhien (IP phai bo qua chung).
"""
import argparse
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cycle_model as cm  # noqa: E402

KMAX, ADEPTH, CDEPTH = 512, 128, 128
HDR = 32
MAGIC = 0x5A5A0001
GROUPS = {"ARR": 1, "OVL": 2, "PP": 3, "EDGE": 4, "RAND": 5, "PRED": 6}
K_PRED = (9, 27, 72, 400)          # cac K cua bang du doan so chu ky (lo day, INT8)


def cwpr(n):
    return (n + 3) // 4


def tmax(n, k, post):
    """So tile toi da cua mot lo theo dung luong buf_a va buf_c."""
    cap_c = CDEPTH // (cwpr(n) if post else n)
    return max(0, min(KMAX // k, cap_c))


def expected_cycles(n, k, t, ovl):
    return cm.cycles_ovl(n, k, t) if ovl else cm.cycles_seq(n, k, t)


def post_proc(acc, bias, m0, shift, relu):
    return cm.post_proc(acc, bias, m0, shift, relu)


class Case:
    def __init__(self, n, group, k, t, ovl, post=0, relu=0, m0=1, shift=0, b_base=0, bias=None,
                 a_tiles=None, b_mat=None, write_b=1, note=""):
        self.n, self.group, self.k, self.t, self.ovl = n, group, k, t, ovl
        self.post, self.relu, self.m0, self.shift, self.b_base = post, relu, m0, shift, b_base
        self.bias = list(bias) if bias is not None else [0] * n
        self.a_tiles, self.b_mat, self.write_b, self.note = a_tiles, b_mat, write_b, note


def check_case(c):
    n, k, t = c.n, c.k, c.t
    assert 1 <= k <= KMAX and 1 <= t and t * k <= KMAX, (k, t)
    assert c.b_base + k <= KMAX
    assert t * (cwpr(n) if c.post else n) <= CDEPTH
    assert 0 <= c.m0 < (1 << 17) and 0 <= c.shift < 32
    assert all(-(1 << 23) <= b < (1 << 23) for b in c.bias)
    assert c.a_tiles.shape == (t, n, k) and c.b_mat.shape == (k, n)


def build_images(c, rng, b_img_prev):
    """Tra ve (anh A, anh B, C mong doi, so tu A, B_W0, B_W1, so tu C)."""
    n, k, t = c.n, c.k, c.t
    a_bytes = rng.integers(0, 256, size=(n, 4 * ADEPTH), dtype=np.int64)    # rac
    for ti in range(t):
        for i in range(n):
            a_bytes[i, ti * k:(ti + 1) * k] = c.a_tiles[ti, i, :] & 0xFF
    if c.write_b:
        b_bytes = rng.integers(0, 256, size=(n, 4 * ADEPTH), dtype=np.int64)
    else:
        assert b_img_prev is not None
        b_bytes = b_img_prev.copy()
    b_full = getattr(c, "b_full", None)          # anh B lon hon nhom cot dang dung (OVL-04)
    if b_full is not None:
        for j in range(n):
            b_bytes[j, :b_full.shape[0]] = b_full[:, j] & 0xFF
    for j in range(n):
        seg = b_bytes[j, c.b_base:c.b_base + k]
        if c.write_b:
            b_bytes[j, c.b_base:c.b_base + k] = c.b_mat[:, j] & 0xFF
        else:   # B duoc dung lai: du lieu phai trung voi anh da nap
            assert np.array_equal(seg, c.b_mat[:, j] & 0xFF), "ca dung lai B khong khop anh B"

    def words(bts):
        w = bts.reshape(n, ADEPTH, 4)
        return (w[:, :, 0] | (w[:, :, 1] << 8) | (w[:, :, 2] << 16) | (w[:, :, 3] << 24)).astype(np.int64)

    a_img, b_img = words(a_bytes), words(b_bytes)

    c_img = np.zeros((n, CDEPTH), dtype=np.int64)
    for ti in range(t):
        acc = c.a_tiles[ti].astype(np.int64) @ c.b_mat.astype(np.int64)        # N x N
        for i in range(n):
            for j in range(n):
                if c.post:
                    q = post_proc(acc[i, j], c.bias[j], c.m0, c.shift, c.relu) & 0xFF
                    w = ti * cwpr(n) + j // 4
                    c_img[i, w] |= q << (8 * (j % 4))
                else:
                    c_img[i, ti * n + j] = int(acc[i, j]) & 0xFFFFFFFF
    a_words = -(-(t * k) // 4)
    b_w0, b_w1 = c.b_base // 4, -(-(c.b_base + k) // 4)
    if b_full is not None:
        b_w0, b_w1 = 0, -(-b_full.shape[0] // 4)
    c_words = t * (cwpr(n) if c.post else n)
    return a_img, b_img, b_bytes, c_img, a_words, b_w0, b_w1, c_words


def rand_mat(rng, shape, kind="full"):
    if kind == "full":
        return rng.integers(-128, 128, size=shape)
    if kind == "small":
        return rng.integers(-4, 5, size=shape)
    if kind == "neg":
        return np.full(shape, -128)
    if kind == "pos":
        return np.full(shape, 127)
    raise ValueError(kind)


def make_cases(n, rng, n_rand):
    cases = []

    def add(**kw):
        cases.append(Case(n, **kw))

    def rnd_case(group, k, t, ovl, post=0, relu=0, akind="full", bkind="full", **kw):
        a = rand_mat(rng, (t, n, k), akind)
        b = rand_mat(rng, (k, n), bkind)
        add(group=group, k=k, t=t, ovl=ovl, post=post, relu=relu, a_tiles=a, b_mat=b, **kw)

    # ---------- ARR-01: A la ma tran don vi -> C = B ----------
    a = np.eye(n, dtype=np.int64)[None, :, :]
    b = rand_mat(rng, (n, n))
    add(group="ARR", k=n, t=1, ovl=0, a_tiles=a, b_mat=b, note="ARR-01 A = I")
    # ---------- ARR-02 / ARR-05: mot tile, K khac nhau, SEQ ----------
    for k in (1, 4, 9, 27, 72, 512):
        rnd_case("ARR", k, 1, 0, note=f"ARR-02/05 K={k}")
    # ---------- OVL-01: lo nhieu tile, K >= N ----------
    k = max(n, 27)
    rnd_case("OVL", k, tmax(n, k, 0), 1, note="OVL-01 lo day, K>=N")
    # ---------- OVL-02: K < N (co chu ky trong) ----------
    if n >= 2:
        for k in sorted({1, max(1, n // 2), n - 1}):
            rnd_case("OVL", k, min(7, tmax(n, k, 0)), 1, note=f"OVL-02 K={k}<N")
    # ---------- OVL-03: cung lo chay SEQ roi OVL ----------
    k = 9
    t3 = min(6, tmax(n, k, 0))
    a = rand_mat(rng, (t3, n, k))
    b = rand_mat(rng, (k, n))
    add(group="OVL", k=k, t=t3, ovl=0, a_tiles=a, b_mat=b, note="OVL-03 SEQ")
    add(group="OVL", k=k, t=t3, ovl=1, a_tiles=a, b_mat=b, write_b=0, note="OVL-03 OVL (cung du lieu)")
    # ---------- OVL-04: doi B_BASE, B nap mot lan ----------
    k = 20
    b_full = rand_mat(rng, (2 * k + 3, n))            # nhom 0 o byte 0, nhom 1 o byte k+3 (khong can bien)
    t4 = min(3, tmax(n, k, 0))
    add(group="OVL", k=k, t=t4, ovl=1, a_tiles=rand_mat(rng, (t4, n, k)), b_mat=b_full[:k],
        b_base=0, note="OVL-04 nhom cot 0")
    cases[-1].b_full = b_full
    add(group="OVL", k=k, t=t4, ovl=1, a_tiles=rand_mat(rng, (t4, n, k)), b_mat=b_full[k + 3:2 * k + 3],
        b_base=k + 3, write_b=0, note="OVL-04 nhom cot 1, B_BASE khong can bien")
    # ---------- PP-01: requantize ngau nhien ----------
    for _ in range(4):
        k = int(rng.integers(1, 80))
        t = int(rng.integers(1, min(6, tmax(n, k, 1)) + 1))
        rnd_case("PP", k, t, int(rng.integers(0, 2)), post=1, relu=int(rng.integers(0, 2)),
                 m0=int(rng.integers(0, 1 << 17)), shift=int(rng.integers(0, 32)),
                 bias=[int(x) for x in rng.integers(-(1 << 23), 1 << 23, size=n)], note="PP-01")
    # ---------- PP-02: bao hoa, ReLU, bien ----------
    big = (1 << 23) - 1
    rnd_case("PP", 512, 1, 0, post=1, relu=0, akind="neg", bkind="neg", m0=1, shift=0,
             bias=[big] * n, note="PP-02 duong cuc dai -> 127")
    rnd_case("PP", 512, 1, 1, post=1, relu=0, akind="neg", bkind="pos", m0=(1 << 17) - 1, shift=0,
             bias=[-(1 << 23)] * n, note="PP-02 am cuc dai -> -128")
    rnd_case("PP", 512, 1, 0, post=1, relu=1, akind="neg", bkind="pos", m0=5, shift=3,
             bias=[0] * n, note="PP-02 am + ReLU -> 0")
    rnd_case("PP", 64, 2, 1, post=1, relu=0, akind="small", bkind="small", m0=1, shift=1,
             bias=[int(x) for x in rng.integers(-3, 4, size=n)], note="PP-02 lam tron nua (shift=1)")
    rnd_case("PP", 33, 2, 1, post=1, relu=0, m0=(1 << 17) - 1, shift=31,
             bias=[int(x) for x in rng.integers(-(1 << 23), 1 << 23, size=n)], note="PP-02 M0 max, s=31")
    rnd_case("PP", 16, 2, 0, post=1, relu=1, m0=0, shift=0, bias=[123] * n, note="PP-02 M0 = 0")
    # ---------- EDGE ----------
    rnd_case("EDGE", 1, tmax(n, 1, 1), 1, post=1, relu=0, m0=1, shift=0, note="EDGE K=1, T toi da, OVL")
    rnd_case("EDGE", 1, min(9, tmax(n, 1, 0)), 0, note="EDGE K=1 SEQ")
    rnd_case("EDGE", 512, 1, 1, note="EDGE K=KMAX OVL")
    k = 37
    rnd_case("EDGE", k, 1, 1, b_base=KMAX - k, note="EDGE B_BASE sat cuoi bank")
    k = 5
    rnd_case("EDGE", k, tmax(n, k, 0), 0, note="EDGE lo SEQ day buf_c (INT32)")
    rnd_case("EDGE", k, tmax(n, k, 1), 1, post=1, m0=3, shift=2, note="EDGE lo OVL day buf_c (INT8)")

    # ---------- RAND: hoi quy ngau nhien ----------
    for _ in range(n_rand):
        post = int(rng.integers(0, 2))
        k = int(rng.choice([int(rng.integers(1, 2 * n + 2)), int(rng.integers(1, 80)), int(rng.integers(1, KMAX + 1))]))
        tm = tmax(n, k, post)
        t = int(rng.integers(1, tm + 1))
        b_base = int(rng.integers(0, KMAX - k + 1)) if rng.random() < 0.5 else 0
        rnd_case("RAND", k, t, int(rng.integers(0, 2)), post=post, relu=int(rng.integers(0, 2)),
                 m0=int(rng.integers(0, 1 << 17)) if rng.random() < 0.5 else int(rng.integers(1, 64)),
                 shift=int(rng.integers(0, 32)) if rng.random() < 0.5 else int(rng.integers(0, 12)),
                 bias=[int(x) for x in rng.integers(-(1 << 23), 1 << 23, size=n)], b_base=b_base,
                 note="RAND")
    return cases


def make_pred_cases(n, rng):
    """PRED: cac lo cua bang du doan so chu ky.

    Moi K trong K_PRED: lo day theo dung luong (T = tmax, dau ra INT8), chay SEQ roi
    OVL tren cung du lieu. Voi N = 4: (K, T) = (9, 56), (27, 18), (72, 7), (400, 1);
    CYCLES mong doi chinh la cac cot C_SEQ, C_OVL cua bang. Day cung la gia tri mo
    phong RTL dung de so voi CYCLES do tren kit (SYS-03).
    Dung bo sinh ngau nhien rieng va dat cuoi danh sach de cac ca cu khong doi.
    """
    cases = []
    for k in K_PRED:
        t = tmax(n, k, 1)
        a = rng.integers(-128, 128, size=(t, n, k))
        b = rng.integers(-128, 128, size=(k, n))
        bias = [int(x) for x in rng.integers(-(1 << 15), 1 << 15, size=n)]
        # chon M0, s de do lech chuan dau ra khoang 40 (phan lon gia tri khong bao hoa)
        sigma = np.sqrt(k) * 74.0 * 74.0             # do lech chuan cua acc voi INT8 deu
        m0 = int(rng.integers(1 << 16, 1 << 17))
        shift = int(np.clip(round(np.log2(m0 * sigma / 40.0)), 0, 31))
        for ovl in (0, 1):
            cases.append(Case(n, "PRED", k, t, ovl, post=1, relu=0, m0=m0, shift=shift, bias=bias,
                              a_tiles=a, b_mat=b, write_b=1 - ovl,
                              note=f"PRED K={k} T={t} {'OVL' if ovl else 'SEQ'} (bang du doan)"))
    return cases


def write_case(path, c, idx, imgs):
    a_img, b_img, _, c_img, a_words, b_w0, b_w1, c_words = imgs
    exp = expected_cycles(c.n, c.k, c.t, c.ovl)
    hdr = [0] * HDR
    hdr[0] = MAGIC
    hdr[1:17] = [c.k, c.t, c.ovl, c.post, c.relu, c.m0, c.shift, c.b_base, exp, 0,
                 c.write_b, a_words, b_w0, b_w1, c_words, idx]
    hdr[17] = GROUPS[c.group]
    for j in range(c.n):
        hdr[24 + j] = c.bias[j] & 0xFFFFFFFF
    words = hdr + list(a_img.flatten()) + list(b_img.flatten()) + list(c_img.flatten())
    with open(path, "w") as f:
        f.write("\n".join(f"{int(w) & 0xFFFFFFFF:08x}" for w in words) + "\n")


def cross_check(c):
    """Doi chieu golden voi mo hinh chu ky (ket qua tho va so chu ky)."""
    if c.k * c.t * c.n * c.n > 200000:
        return False
    C, cyc, _ = cm.simulate(c.a_tiles, c.b_mat, "OVL" if c.ovl else "SEQ")
    assert cyc == expected_cycles(c.n, c.k, c.t, c.ovl)
    for ti in range(c.t):
        assert np.array_equal(C[ti], c.a_tiles[ti].astype(np.int64) @ c.b_mat.astype(np.int64))
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "vec"))
    ap.add_argument("--n", type=int, nargs="*", default=[1, 2, 3, 4, 8])
    ap.add_argument("--rand", type=int, default=24)
    ap.add_argument("--seed", type=int, default=2026)
    args = ap.parse_args()
    for n in args.n:
        rng = np.random.default_rng(args.seed + n)
        cases = make_cases(n, rng, args.rand if n != 4 else 2 * args.rand)
        n_base = len(cases)
        rng_pred = np.random.default_rng(args.seed + 1000 + n)
        cases += make_pred_cases(n, rng_pred)
        d = os.path.join(args.out, f"N{n}")
        os.makedirs(d, exist_ok=True)
        for f in os.listdir(d):
            os.remove(os.path.join(d, f))
        b_prev, n_cc = None, 0
        groups = {}
        for idx, c in enumerate(cases):
            check_case(c)
            imgs = build_images(c, rng if idx < n_base else rng_pred, b_prev)
            b_prev = imgs[2]
            write_case(os.path.join(d, f"case_{idx:03d}.hex"), c, idx, imgs)
            n_cc += cross_check(c)
            groups[c.group] = groups.get(c.group, 0) + 1
        with open(os.path.join(d, "count.hex"), "w") as f:
            f.write(f"{len(cases):08x}\n")
        with open(os.path.join(d, "list.txt"), "w") as f:
            for idx, c in enumerate(cases):
                f.write(f"{idx:03d} {c.group:4s} K={c.k:3d} T={c.t:3d} {'OVL' if c.ovl else 'SEQ'} "
                        f"post={c.post} relu={c.relu} M0={c.m0} s={c.shift} B_BASE={c.b_base} "
                        f"write_b={c.write_b} cycles={expected_cycles(n, c.k, c.t, c.ovl)}  {c.note}\n")
        print(f"N={n}: {len(cases)} ca {groups}, doi chieu mo hinh chu ky {n_cc} ca -> {d}")


if __name__ == "__main__":
    main()
