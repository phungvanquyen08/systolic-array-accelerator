#!/usr/bin/env python3
"""
cycle_model.py - Mo hinh chu ky cua IP systolic_accel (mang output-stationary N x N).

Muc dich:
  * Mo phong tung thanh ghi cua mang (PE 2 tang pipeline, skew, co valid/first/last),
    doi chieu ket qua voi NumPy (dung tung bit).
  * Dem so chu ky tu START toi DONE cho hai che do:
        SEQ - tuan tu: tile sau chi duoc nap khi tile truoc da ghi xong ket qua
        OVL - chong lap: cac tile di noi tiep nhau, chu ky lap P = max(K, N)
  * Sinh bang lich hoat dong va bang du doan so chu ky.

Quy uoc dem chu ky: CYCLES = so chu ky BUSY = 1 cua lo,
tu khi nhan START toi khi ket qua cuoi duoc ghi vao buf_c.
    C_SEQ = T (K + 2N - 2 + L_FIX)
    C_OVL = (T - 1) P + K + 2N - 2 + L_FIX,   P = max(K, N),   L_FIX = 8
L_FIX la phan bu co dinh cua toan tuyen voi pipeline co so cua RTL. Mo hinh tach
no thanh ba doan de dat dung thoi diem trong mo phong (phai khop voi RTL):
  L_IN   = 2 : chu ky BUSY dau tien (phat dia chi) -> phan tu dau co mat o PE(0,0)
               (doc bo dem dong bo + thanh ghi nap trong data_feeder)
  L_PIPE = 2 : phan tu vao PE -> acc_done (MREG + PREG)
  L_OUT  = 4 : acc_done -> chu ky ghi buf_c (4 tang thanh ghi post_proc; chu ky ghi
               duoc tinh trong CYCLES)
Doi so tang pipeline trong RTL thi phai sua cac hang so nay va L_FIX trong ctrl_fsm.sv.
"""
import argparse
import os
import numpy as np

# PE_LPIPE = 1: PE mot tang (thi nghiem 3, macro PE_1STAGE); mac dinh 2 (MREG + PREG)
L_IN, L_PIPE, L_OUT = 2, int(os.environ.get("PE_LPIPE", "2")), 4
L_FIX = L_IN + L_PIPE + L_OUT        # = 8


# --------------------------------------------------------------------------
# Hau xu ly (dung tung bit voi phan cung): cong bias, nhan M0, lam tron, dich, kep
# --------------------------------------------------------------------------
def post_proc(acc, bias, m0, shift, relu=True):
    v = (int(acc) + int(bias)) * int(m0)
    if shift > 0:
        v = (v + (1 << (shift - 1))) >> shift          # lam tron nua len, dich so hoc
    lo = 0 if relu else -128
    return max(lo, min(127, v))


def golden(A, B, bias=None, m0=1, shift=0, relu=True, post=False):
    C = A.astype(np.int64) @ B.astype(np.int64)
    if not post:
        return C
    out = np.zeros_like(C)
    for i in range(C.shape[0]):
        for j in range(C.shape[1]):
            out[i, j] = post_proc(C[i, j], bias[j], m0, shift, relu)
    return out


# --------------------------------------------------------------------------
# Mo hinh muc thanh ghi
# --------------------------------------------------------------------------
class PE:
    """MAC 2 tang: tang 1 chot tich (MREG), tang 2 cap nhat bo cong don (PREG)."""

    def __init__(self):
        self.a = self.b = 0                 # thanh ghi chuyen tiep
        self.v = self.f = self.l = 0        # co di cung a
        self.prod = 0
        self.v1 = self.f1 = self.l1 = 0
        self.acc = 0
        self.done = 0

    def next_state(self, a_in, b_in, v_in, f_in, l_in):
        n = {}
        n["a"], n["b"], n["v"], n["f"], n["l"] = a_in, b_in, v_in, f_in, l_in
        if L_PIPE == 1:                      # PE mot tang (thi nghiem 3)
            prod = a_in * b_in
            if v_in:
                n["acc"] = prod if f_in else self.acc + prod
            else:
                n["acc"] = self.acc
            n["done"] = v_in & l_in
            return n
        n["prod"] = a_in * b_in
        n["v1"], n["f1"], n["l1"] = v_in, f_in, l_in
        if self.v1:
            n["acc"] = self.prod if self.f1 else self.acc + self.prod
        else:
            n["acc"] = self.acc
        n["done"] = self.v1 & self.l1
        return n

    def commit(self, n):
        self.__dict__.update(n)


def simulate(A_tiles, B, mode="SEQ", check=True, trace=False):
    """
    A_tiles: mang (T, N, K)  - T tile, moi tile N hang cua A
    B      : mang (K, N)     - N cot trong so, dung chung cho moi tile
    Tra ve (C, cycles, log): C co dang (T, N, N); cycles = so chu ky BUSY.
    """
    T, N, K = A_tiles.shape
    assert B.shape == (K, N)
    P = max(K, N)                                    # chu ky lap toi thieu o che do OVL
    t_tile_seq = K + 2 * N - 2 + L_FIX               # mot tile o che do SEQ

    # Thoi diem (tinh tu START = chu ky 0) phan tu k cua tile t co mat o cong PE(0,0)
    def entry(t, k):
        if mode == "OVL":
            return L_IN + t * P + k
        return t * t_tile_seq + L_IN + k

    stream = {}                                      # chu ky -> (tile, k)
    for t in range(T):
        for k in range(K):
            stream[entry(t, k)] = (t, k)

    pes = [[PE() for _ in range(N)] for _ in range(N)]
    # chuoi thanh ghi tao do tre: hang i tre i chu ky, cot j tre j chu ky
    skew_a = [[(0, 0, 0, 0)] * i for i in range(N)]  # (a, v, first, last)
    skew_b = [[0] * j for j in range(N)]

    C = np.zeros((T, N, N), dtype=np.int64)
    got = np.zeros((T, N, N), dtype=bool)
    tile_of_row = [0] * N                            # bo dem tile cho tung hang o dau ra
    col_of_row = [0] * N
    last_write = -1
    log = []
    horizon = max(stream) + 2 * N + L_FIX + 4

    for cyc in range(horizon):
        # ---- dau ra: moi hang co toi da mot PE bao done trong mot chu ky ----
        for i in range(N):
            dones = [j for j in range(N) if pes[i][j].done]
            assert len(dones) <= 1, f"xung dot dau ra hang {i} o chu ky {cyc}"
            if dones:
                j = dones[0]
                assert j == col_of_row[i], "thu tu cot sai"
                C[tile_of_row[i], i, j] = pes[i][j].acc
                got[tile_of_row[i], i, j] = True
                last_write = cyc + L_OUT             # ghi vao buf_c sau L_OUT chu ky
                col_of_row[i] += 1
                if col_of_row[i] == N:
                    col_of_row[i] = 0
                    tile_of_row[i] += 1

        # ---- dau vao tu bo nap ----
        if cyc in stream:
            t, k = stream[cyc]
            west0 = [(int(A_tiles[t, i, k]), 1, int(k == 0), int(k == K - 1)) for i in range(N)]
            north0 = [int(B[k, j]) for j in range(N)]
            if trace:
                log.append((cyc, t, k))
        else:
            west0 = [(0, 0, 0, 0)] * N
            north0 = [0] * N

        west = [west0[i] if i == 0 else skew_a[i][-1] for i in range(N)]
        north = [north0[j] if j == 0 else skew_b[j][-1] for j in range(N)]

        # ---- tinh trang thai ke tiep cua moi PE ----
        nxt = [[None] * N for _ in range(N)]
        for i in range(N):
            for j in range(N):
                if j == 0:
                    a_in, v_in, f_in, l_in = west[i]
                else:
                    p = pes[i][j - 1]
                    a_in, v_in, f_in, l_in = p.a, p.v, p.f, p.l
                b_in = north[j] if i == 0 else pes[i - 1][j].b
                nxt[i][j] = pes[i][j].next_state(a_in, b_in, v_in, f_in, l_in)

        # ---- canh len cua clock ----
        for i in range(N):
            for j in range(N):
                pes[i][j].commit(nxt[i][j])
            if i > 0:
                skew_a[i] = [west0[i]] + skew_a[i][:-1]
        for j in range(1, N):
            skew_b[j] = [north0[j]] + skew_b[j][:-1]

    assert got.all(), "thieu ket qua"
    cycles = last_write + 1                          # DONE bat sau lan ghi cuoi
    if check:
        for t in range(T):
            ref = golden(A_tiles[t], B)
            assert np.array_equal(C[t], ref), f"sai ket qua o tile {t}"
    return C, cycles, log


# --------------------------------------------------------------------------
# Cong thuc phan tich (chuong II cua bao cao)
# --------------------------------------------------------------------------
def cycles_seq(N, K, T=1):
    return T * (K + 2 * N - 2 + L_FIX)


def cycles_ovl(N, K, T=1):
    return (T - 1) * max(K, N) + K + 2 * N - 2 + L_FIX


def u_pe(N, K, T, cycles):
    return T * K / cycles


def schedule_table(N, K):
    """Bang lich: o chu ky t (tinh tu khi phan tu dau vao PE(0,0)), PE(i,j) nhan cap k = t - i - j."""
    rows = []
    for t in range(K + 2 * N - 2):
        row = []
        for i in range(N):
            for j in range(N):
                k = t - i - j
                row.append(f"k{k}" if 0 <= k < K else "-")
        rows.append((t, row))
    return rows


# --------------------------------------------------------------------------
def self_test(seeds=20):
    rng = np.random.default_rng(1)
    n_run = 0
    for N in (1, 2, 3, 4, 8):
        for K in (1, 2, 3, 4, 9, 27, 37, 72):
            for T in (1, 2, 5):
                for mode in ("SEQ", "OVL"):
                    for _ in range(seeds if N <= 4 and K <= 9 else 2):
                        A = rng.integers(-128, 128, size=(T, N, K))
                        B = rng.integers(-128, 128, size=(K, N))
                        _, cyc, _ = simulate(A, B, mode)
                        f = cycles_seq(N, K, T) if mode == "SEQ" else cycles_ovl(N, K, T)
                        assert cyc == f, (N, K, T, mode, cyc, f)
                        n_run += 1
    # gia tri cuc tri
    for N in (2, 4):
        K = 64
        A = np.full((3, N, K), -128)
        B = np.full((K, N), -128)
        simulate(A, B, "OVL")
        n_run += 1
    print(f"self-test PASS: {n_run} lan chay, ket qua trung NumPy, so chu ky trung cong thuc")


def report_tables():
    print("\nBang lich N=3, K=3 (cot: PE00 PE01 PE02 PE10 ... PE22)")
    for t, row in schedule_table(3, 3):
        print(f"  t={t}: " + " ".join(f"{c:>3}" for c in row))

    print("\nDu doan so chu ky va muc su dung PE, N=4, K_max=512 (T = so tile toi da mot lo)")
    print("   K    T | SEQ: chu ky   U_PE | OVL: chu ky   U_PE | ti le SEQ/OVL")
    for K in (9, 27, 72, 400):
        T = 512 // K
        cs, co = cycles_seq(4, K, T), cycles_ovl(4, K, T)
        print(f" {K:>3} {T:>4} | {cs:>11} {100*u_pe(4,K,T,cs):>5.1f}% | {co:>11} {100*u_pe(4,K,T,co):>5.1f}% | {cs/co:>5.2f}")

    print("\nQuet N voi K=27 (mot lo day)")
    print("   N    T | SEQ: chu ky   U_PE | OVL: chu ky   U_PE")
    for N in (1, 2, 4, 8):
        K = 27
        T = 512 // K
        cs, co = cycles_seq(N, K, T), cycles_ovl(N, K, T)
        print(f" {N:>3} {T:>4} | {cs:>11} {100*u_pe(N,K,T,cs):>5.1f}% | {co:>11} {100*u_pe(N,K,T,co):>5.1f}%")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-test", action="store_true")
    args = ap.parse_args()
    if not args.no_test:
        self_test()
    report_tables()
