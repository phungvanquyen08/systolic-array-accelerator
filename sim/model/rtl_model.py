#!/usr/bin/env python3
"""
rtl_model.py - Mo hinh Python chep dung tung thanh ghi cua RTL systolic_accel_top.

Muc dich: kiem chung vi kien truc (lich du lieu, FSM, dia chi, dong goi, so hoc
hau xu ly, giao thuc AXI) truoc khi co trinh mo phong HDL. Moi lop duoi day ung
voi mot module .sv, dung cung ten thanh ghi; ham comb() tinh cac tin hieu to hop
tu thanh ghi hien tai, ham nxt() tinh gia tri thanh ghi sau canh clock.
Thanh ghi du lieu khong reset trong RTL (X khi mo phong) duoc khoi tao bang 0.
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cycle_model as cm  # noqa: E402  (L_PIPE, L_FIX dung chung)

M32 = 0xFFFFFFFF
M16 = 0xFFFF


def s32(x):
    x &= M32
    return x - (1 << 32) if x >> 31 else x


def sx(x, bits):
    x &= (1 << bits) - 1
    return x - (1 << bits) if x >> (bits - 1) else x


def clog2(x):
    return max(0, (x - 1).bit_length())


def wmerge(old, new, strb):
    r = 0
    for b in range(4):
        src = new if (strb >> b) & 1 else old
        r |= src & (0xFF << (8 * b))
    return r


# =============================================================================
# systolic_array + pe (vector hoa bang NumPy, dung cau truc dich cua RTL)
# =============================================================================
class Array:
    def __init__(self, n):
        self.n = n
        z = lambda: np.zeros((n, n), dtype=np.int64)  # noqa: E731
        self.a_out, self.b_out = z(), z()
        self.v_out, self.f_out, self.l_out = z(), z(), z()
        self.prod_r, self.v1, self.f1, self.l1 = z(), z(), z(), z()
        self.acc_q, self.acc_done = z(), z()

    def nxt(self, rst, a_west, v_west, f_west, l_west, b_north):
        n = self.n
        # dau vao cua tung PE: cot 0 lay tu bien trai, cac cot khac lay tu PE ben trai
        a_in = np.empty((n, n), dtype=np.int64)
        v_in, f_in, l_in = (np.empty((n, n), dtype=np.int64) for _ in range(3))
        a_in[:, 0], v_in[:, 0], f_in[:, 0], l_in[:, 0] = a_west, v_west, f_west, l_west
        a_in[:, 1:], v_in[:, 1:] = self.a_out[:, :-1], self.v_out[:, :-1]
        f_in[:, 1:], l_in[:, 1:] = self.f_out[:, :-1], self.l_out[:, :-1]
        b_in = np.empty((n, n), dtype=np.int64)
        b_in[0, :] = b_north
        b_in[1:, :] = self.b_out[:-1, :]
        new = {}
        new["a_out"], new["b_out"] = a_in, b_in
        if cm.L_PIPE == 1:                                              # PE mot tang (thi nghiem 3)
            acc = np.where(f_in == 1, a_in * b_in, self.acc_q + a_in * b_in)
            acc = ((acc + (1 << 31)) & M32) - (1 << 31)
            new["acc_q"] = np.where(v_in == 1, acc, self.acc_q)
            new["prod_r"] = self.prod_r
        else:
            new["prod_r"] = a_in * b_in
            acc = np.where(self.f1 == 1, self.prod_r, self.acc_q + self.prod_r)
            acc = ((acc + (1 << 31)) & M32) - (1 << 31)                 # AW = 32 bit
            new["acc_q"] = np.where(self.v1 == 1, acc, self.acc_q)
        if rst:
            zero = np.zeros((n, n), dtype=np.int64)
            for k in ("v_out", "f_out", "l_out", "v1", "f1", "l1", "acc_done"):
                new[k] = zero
        else:
            new["v_out"], new["f_out"], new["l_out"] = v_in, f_in, l_in
            new["v1"], new["f1"], new["l1"] = v_in, f_in, l_in
            new["acc_done"] = (v_in & l_in) if cm.L_PIPE == 1 else (self.v1 & self.l1)
        return new

    def commit(self, new):
        self.__dict__.update(new)


# =============================================================================
# tile_buf
# =============================================================================
class TileBuf:
    def __init__(self, depth):
        self.mem = [0] * depth
        self.rdata = 0

    def nxt(self, we, waddr, wdata, raddr):
        return (we, waddr, wdata, self.mem[raddr])

    def commit(self, s):
        we, waddr, wdata, rdata = s
        if we:
            self.mem[waddr] = wmerge(self.mem[waddr], wdata, we)
        self.rdata = rdata


# =============================================================================
# data_feeder
# =============================================================================
class Feeder:
    def __init__(self, n):
        self.n = n
        self.v_d1 = self.f_d1 = self.l_d1 = 0
        self.asel_d1 = self.bsel_d1 = 0
        self.a_sk = [[0] * n for _ in range(n)]
        self.b_sk = [[0] * n for _ in range(n)]
        self.v_sk = [[0] * n for _ in range(n)]
        self.f_sk = [[0] * n for _ in range(n)]
        self.l_sk = [[0] * n for _ in range(n)]

    def comb(self, a_addr, b_addr):
        n = self.n
        return dict(a_raddr=a_addr >> 2, b_raddr=b_addr >> 2,
                    a_west=[self.a_sk[i][i] for i in range(n)],
                    v_west=[self.v_sk[i][i] for i in range(n)],
                    f_west=[self.f_sk[i][i] for i in range(n)],
                    l_west=[self.l_sk[i][i] for i in range(n)],
                    b_north=[self.b_sk[j][j] for j in range(n)])

    def nxt(self, rst, rd_en, rd_first, rd_last, a_addr, b_addr, a_rdata, b_rdata):
        n = self.n
        s = {}
        if rst:
            s["v_d1"] = s["f_d1"] = s["l_d1"] = 0
        else:
            s["v_d1"], s["f_d1"], s["l_d1"] = rd_en, rd_en & rd_first, rd_en & rd_last
        s["asel_d1"], s["bsel_d1"] = a_addr & 3, b_addr & 3
        a_sk = [[0] * n for _ in range(n)]
        b_sk = [[0] * n for _ in range(n)]
        for i in range(n):
            a_sk[i][0] = sx(a_rdata[i] >> (8 * self.asel_d1), 8)
            b_sk[i][0] = sx(b_rdata[i] >> (8 * self.bsel_d1), 8)
            for m in range(1, n):
                a_sk[i][m] = self.a_sk[i][m - 1]
                b_sk[i][m] = self.b_sk[i][m - 1]
        s["a_sk"], s["b_sk"] = a_sk, b_sk
        for name, src in (("v_sk", self.v_d1), ("f_sk", self.f_d1), ("l_sk", self.l_d1)):
            cur = getattr(self, name)
            new = [[0] * n for _ in range(n)]
            if not rst:
                for i in range(n):
                    new[i][0] = src
                    for m in range(1, n):
                        new[i][m] = cur[i][m - 1]
            s[name] = new
        return s

    def commit(self, s):
        self.__dict__.update(s)


# =============================================================================
# post_proc + out_stage (mot hang)
# =============================================================================
class OutStage:
    def __init__(self, n, cdw=7):
        self.n, self.cdw = n, cdw
        self.ciw = max(2, clog2(n))
        self.cwpr = (n + 3) // 4
        # post_proc
        self.s1_v = self.s2_v = self.s3_v = self.out_v = 0
        self.s1_sum = self.s2_prod = self.s3_p = 0
        self.s1_raw = self.s2_raw = self.s3_raw = self.out_raw = 0
        self.s1_col = self.s2_col = self.s3_col = self.out_col = 0
        self.out_q8 = 0
        # out_stage
        self.base = 0
        self.exp_col = 0
        self.errors = []

    def sel(self, acc_row, done_row, bias):
        sel_acc, sel_col, sel_bias = 0, 0, 0
        for j in range(self.n):
            if done_row[j]:
                sel_acc |= int(acc_row[j]) & M32
                sel_bias |= bias[j] & 0xFFFFFF
                sel_col |= j
        return sel_acc, sel_col, sel_bias, int(any(done_row))

    def comb(self, post_en):
        cmask = (1 << self.cdw) - 1
        if post_en:
            c_waddr = (self.base + (self.out_col >> 2)) & cmask
            c_we = (1 << (self.out_col & 3)) if self.out_v else 0
            q = self.out_q8 & 0xFF
            c_wdata = q | (q << 8) | (q << 16) | (q << 24)
        else:
            c_waddr = (self.base + self.out_col) & cmask
            c_we = 0xF if self.out_v else 0
            c_wdata = self.out_raw & M32
        tile_wr = int(self.out_v and self.out_col == self.n - 1)
        return dict(c_we=c_we, c_waddr=c_waddr, c_wdata=c_wdata, tile_wr=tile_wr)

    def nxt(self, rst, batch_start, post_en, relu_en, m0, shift, bias, acc_row, done_row, tile_wr, cyc):
        s = {}
        sel_acc, sel_col, sel_bias, sel_v = self.sel(acc_row, done_row, bias)
        # ---- post_proc: duong du lieu ----
        acc25 = sx(sel_acc, 25)
        bias25 = sx(sel_bias, 24)
        s["s1_sum"] = sx(acc25 + bias25, 25)
        s["s1_raw"], s["s1_col"] = sel_acc, sel_col
        s["s2_prod"] = sx(self.s1_sum * m0, 43)
        s["s2_raw"], s["s2_col"] = self.s1_raw, self.s1_col
        rnd = 0 if shift == 0 else (1 << (shift - 1))
        s["s3_p"] = sx(self.s2_prod + rnd, 48)
        s["s3_raw"], s["s3_col"] = self.s2_raw, self.s2_col
        sh = self.s3_p >> shift                                         # dich so hoc
        lo = 0 if relu_en else -128
        q8 = 127 if sh > 127 else (lo if sh < lo else sx(sh, 8))
        s["out_q8"], s["out_raw"], s["out_col"] = q8, self.s3_raw, self.s3_col
        # ---- post_proc: co hop le ----
        if rst:
            s["s1_v"] = s["s2_v"] = s["s3_v"] = s["out_v"] = 0
        else:
            s["s1_v"], s["s2_v"], s["s3_v"], s["out_v"] = sel_v, self.s1_v, self.s2_v, self.s3_v
        # ---- out_stage: dia chi ----
        cmask = (1 << self.cdw) - 1
        if rst or batch_start:
            s["base"] = 0
        elif tile_wr:
            s["base"] = (self.base + (self.cwpr if post_en else self.n)) & cmask
        # ---- assertion ----
        if not rst:
            if sum(1 for d in done_row if d) > 1:
                self.errors.append(f"cyc {cyc}: hai PE cung hang hoan tat {list(done_row)}")
            if rst or batch_start:
                s["exp_col"] = 0
            elif sel_v:
                if sel_col != self.exp_col:
                    self.errors.append(f"cyc {cyc}: thu tu cot sai {sel_col} != {self.exp_col}")
                s["exp_col"] = 0 if self.exp_col == self.n - 1 else self.exp_col + 1
        else:
            s["exp_col"] = 0
        return s

    def commit(self, s):
        self.__dict__.update(s)


# =============================================================================
# ctrl_fsm
# =============================================================================
S_IDLE, S_FEED, S_WAIT, S_FLUSH, S_DONE = range(5)


class Ctrl:
    def __init__(self, n, kmax=512, cdepth=128, ovl_en=1):
        self.n, self.kmax, self.cdepth, self.ovl_en = n, kmax, cdepth, ovl_en
        self.ab = clog2(kmax)
        self.cwpr = (n + 3) // 4
        self.state = S_IDLE
        self.k_cnt = self.t_cnt = self.wr_cnt = self.gap_cnt = self.a_base = 0
        self.ovl = 0
        self.cycles = 0
        self.done_flag = self.err_flag = 0
        self.errors = []

    def params_ok(self, cfg_k, cfg_t, b_base, post_en):
        tk = (cfg_k * cfg_t) & M32
        bk = (b_base + cfg_k) & M32
        tc = (cfg_t * (self.cwpr if post_en else self.n)) & M32
        return int(cfg_k != 0 and cfg_k <= self.kmax and cfg_t != 0 and tk <= self.kmax
                   and bk <= self.kmax and tc <= self.cdepth)

    def comb(self, start, cfg_k, cfg_t, b_base, post_en):
        busy = int(self.state in (S_FEED, S_WAIT, S_FLUSH))
        start_ok = int(bool(start) and self.state in (S_IDLE, S_DONE))
        pok = self.params_ok(cfg_k, cfg_t, b_base, post_en)
        k_last = int(self.k_cnt == ((cfg_k - 1) & M16))
        amask = (1 << self.ab) - 1
        amask1 = (1 << (self.ab + 1)) - 1
        return dict(busy=busy, start_ok=start_ok, params_ok=pok, k_last=k_last,
                    batch_start=int(start_ok and pok),
                    rd_en=int(self.state == S_FEED), rd_first=int(self.k_cnt == 0), rd_last=k_last,
                    a_addr=(self.a_base + (self.k_cnt & amask1)) & amask,
                    b_addr=((b_base & amask1) + (self.k_cnt & amask1)) & amask)

    def nxt(self, rst, c, start, cfg_k, cfg_t, b_base, ovl_req, last_wr, cyc):
        s = {}
        if rst:
            return dict(state=S_IDLE, k_cnt=0, t_cnt=0, wr_cnt=0, gap_cnt=0, a_base=0, ovl=0, cycles=0,
                        done_flag=0, err_flag=0)
        st = self.state
        t_last = self.t_cnt == ((cfg_t - 1) & M16)
        amask1 = (1 << (self.ab + 1)) - 1
        if st in (S_IDLE, S_DONE):
            if c["start_ok"]:
                s["done_flag"] = 0
                if c["params_ok"]:
                    s.update(state=S_FEED, err_flag=0, k_cnt=0, t_cnt=0, wr_cnt=0, a_base=0, cycles=0,
                             ovl=int(self.ovl_en != 0 and bool(ovl_req)))
                else:
                    s.update(state=S_IDLE, err_flag=1)
            else:
                s["state"] = S_IDLE
        elif st == S_FEED:
            s["cycles"] = (self.cycles + 1) & M32
            if c["k_last"]:
                s["k_cnt"] = 0
                s["a_base"] = (self.a_base + (cfg_k & amask1)) & amask1
                if t_last:
                    s["state"] = S_FLUSH
                else:
                    s["t_cnt"] = (self.t_cnt + 1) & M16
                    if self.ovl:
                        if cfg_k < self.n:
                            s["state"] = S_WAIT
                            s["gap_cnt"] = (self.n - cfg_k - 1) & M16
                    else:
                        s["state"] = S_WAIT
            else:
                s["k_cnt"] = (self.k_cnt + 1) & M16
        elif st == S_WAIT:
            s["cycles"] = (self.cycles + 1) & M32
            if self.ovl:
                if self.gap_cnt == 0:
                    s["state"] = S_FEED
                else:
                    s["gap_cnt"] = (self.gap_cnt - 1) & M16
            elif last_wr:
                s["state"] = S_FEED
        elif st == S_FLUSH:
            s["cycles"] = (self.cycles + 1) & M32
            if last_wr and self.wr_cnt == ((cfg_t - 1) & M16):
                s["state"] = S_DONE
                s["done_flag"] = 1
                # assertion: so chu ky dung cong thuc
                p = max(cfg_k, self.n)
                lf = cm.L_FIX
                exp = ((cfg_t - 1) * p + cfg_k + 2 * self.n - 2 + lf) if self.ovl else cfg_t * (cfg_k + 2 * self.n - 2 + lf)
                if self.cycles + 1 != exp:
                    self.errors.append(f"cyc {cyc}: CYCLES {self.cycles + 1} != cong thuc {exp}")
        else:
            s["state"] = S_IDLE
        if last_wr and c["busy"]:
            s["wr_cnt"] = (self.wr_cnt + 1) & M16
        # assertion: dia chi doc trong bank, last_wr chi khi ban
        if c["rd_en"] and (self.a_base + self.k_cnt >= self.kmax or b_base + self.k_cnt >= self.kmax):
            self.errors.append(f"cyc {cyc}: dia chi doc vuot bank")
        if last_wr and not c["busy"]:
            self.errors.append(f"cyc {cyc}: last_wr khi IP ranh")
        return s

    def commit(self, s):
        self.__dict__.update(s)


# =============================================================================
# axi_lite_if
# =============================================================================
OKAY, SLVERR = 0, 2
R_CTRL, R_STATUS, R_K, R_T, R_BBASE, R_M0, R_SHIFT, R_CYCLES, R_PARAMS = range(9)


class Axi:
    def __init__(self, n, kmax=512, adepth=128, cdepth=128, ovl_en=1, version=1):
        self.n, self.kmax, self.adepth, self.cdepth, self.ovl_en, self.version = n, kmax, adepth, cdepth, ovl_en, version
        self.reset_regs()
        self.aw_addr = self.w_data = self.w_strb = 0
        self.ar_addr = 0

    def reset_regs(self):
        self.aw_full = self.w_full = self.bvalid = 0
        self.bresp = OKAY
        self.start_p = self.soft_rst_p = 0
        self.r_k, self.r_t, self.r_bbase, self.r_m0, self.r_shift = 1, 1, 0, 1, 0
        self.r_post = self.r_relu = self.r_ovl = 0
        self.r_bias = [0] * self.n
        self.ar_busy = self.rd_ph = self.rvalid = 0
        self.rresp = OKAY
        self.rdata = 0

    # ---- cau hinh dua sang loi ----
    def cfg(self):
        return dict(cfg_k=self.r_k & M16, cfg_t=self.r_t & M16, b_base=self.r_bbase & M16,
                    m0=self.r_m0 & 0x1FFFF, shift=self.r_shift & 0x1F, post_en=self.r_post,
                    relu_en=self.r_relu, ovl_req=self.r_ovl, bias=[b & 0xFFFFFF for b in self.r_bias])

    def wr_decode(self, busy):
        a = self.aw_addr
        region, page, idx, bank, word = a >> 12 & 3, a >> 8 & 0xF, a >> 2 & 0x3F, a >> 9 & 7, a >> 2 & 0x7F
        win_ok = bank < self.n and word < self.adepth
        err = 1
        if region == 0:
            if page == 0:
                if idx == R_CTRL:
                    err = 0
                elif idx in (R_K, R_T, R_BBASE, R_M0, R_SHIFT):
                    err = int(busy)
                else:
                    err = 1
            elif page == 1 and idx < self.n:
                err = int(busy)
        elif region in (1, 2):
            err = int((not win_ok) or bool(busy))
        return region, page, idx, bank, word, win_ok, err

    def comb(self, busy, done_flag, err_flag, cycles, c_rdata):
        do_write = int(self.aw_full and self.w_full and not self.bvalid)
        region, page, idx, bank, word, win_ok, wr_err = self.wr_decode(busy)
        a_we = [0] * self.n
        b_we = [0] * self.n
        for i in range(self.n):
            if do_write and not busy and win_ok and bank == i:
                if region == 1:
                    a_we[i] = self.w_strb
                if region == 2:
                    b_we[i] = self.w_strb
        # ---- giai ma doc ----
        a = self.ar_addr
        r_region, r_page, r_idx, r_bank, r_word = a >> 12 & 3, a >> 8 & 0xF, a >> 2 & 0x3F, a >> 9 & 7, a >> 2 & 0x7F
        rd_val, rd_err = 0, 1
        if r_region == 0:
            if r_page == 0:
                rd_err = 0
                if r_idx == R_CTRL:
                    rd_val = (self.r_ovl << 4) | (self.r_relu << 3) | (self.r_post << 2)
                elif r_idx == R_STATUS:
                    rd_val = (err_flag << 2) | (done_flag << 1) | busy
                elif r_idx == R_K:
                    rd_val = self.r_k & M16
                elif r_idx == R_T:
                    rd_val = self.r_t & M16
                elif r_idx == R_BBASE:
                    rd_val = self.r_bbase & M16
                elif r_idx == R_M0:
                    rd_val = self.r_m0 & 0x1FFFF
                elif r_idx == R_SHIFT:
                    rd_val = self.r_shift & 0x1F
                elif r_idx == R_CYCLES:
                    rd_val = cycles
                elif r_idx == R_PARAMS:
                    rd_val = (self.version << 24) | (int(self.ovl_en != 0) << 20) | ((self.kmax & 0xFFF) << 8) | (self.n & 0xFF)
                else:
                    rd_err = 1
            elif r_page == 1 and r_idx < self.n:
                rd_err = 0
                rd_val = sx(self.r_bias[r_idx], 24) & M32
        elif r_region == 3:
            if r_bank < self.n and r_word < self.cdepth:
                rd_err = 0
                rd_val = c_rdata[r_bank]
        return dict(awready=int(not self.aw_full), wready=int(not self.w_full),
                    arready=int(not self.ar_busy and not self.rvalid),
                    bvalid=self.bvalid, bresp=self.bresp, rvalid=self.rvalid, rresp=self.rresp, rdata=self.rdata,
                    do_write=do_write, wr_err=wr_err, a_we=a_we, b_we=b_we,
                    buf_waddr=self.aw_addr >> 2 & 0x7F, buf_wdata=self.w_data,
                    c_raddr=self.ar_addr >> 2 & 0x7F, rd_val=rd_val, rd_err=rd_err,
                    w_region=region, w_page=page, w_idx=idx)

    def nxt(self, rst, c, inp, busy):
        if rst:
            return "reset"
        s = dict(start_p=0, soft_rst_p=0)
        if inp["awvalid"] and c["awready"]:
            s["aw_full"], s["aw_addr"] = 1, inp["awaddr"] & 0x3FFF
        if inp["wvalid"] and c["wready"]:
            s["w_full"], s["w_data"], s["w_strb"] = 1, inp["wdata"] & M32, inp["wstrb"] & 0xF
        if self.bvalid and inp["bready"]:
            s["bvalid"] = 0
        if c["do_write"]:
            s.update(aw_full=0, w_full=0, bvalid=1, bresp=SLVERR if c["wr_err"] else OKAY)
            wd, ws = self.w_data, self.w_strb
            if c["w_region"] == 0 and c["w_page"] == 0:
                idx = c["w_idx"]
                if idx == R_CTRL:
                    s["soft_rst_p"] = (ws & 1) & (wd >> 1 & 1)
                    if not busy and (ws & 1):
                        s["start_p"] = wd & 1
                        s["r_post"], s["r_relu"], s["r_ovl"] = wd >> 2 & 1, wd >> 3 & 1, wd >> 4 & 1
                elif not busy:
                    name = {R_K: "r_k", R_T: "r_t", R_BBASE: "r_bbase", R_M0: "r_m0", R_SHIFT: "r_shift"}.get(idx)
                    if name:
                        s[name] = wmerge(getattr(self, name), wd, ws)
            if c["w_region"] == 0 and c["w_page"] == 1 and not busy:
                bias = list(self.r_bias)
                for j in range(self.n):
                    if c["w_idx"] == j:
                        bias[j] = wmerge(bias[j], wd, ws)
                s["r_bias"] = bias
        # ---- kenh doc ----
        if inp["arvalid"] and c["arready"]:
            s.update(ar_busy=1, ar_addr=inp["araddr"] & 0x3FFF, rd_ph=0)
        elif self.ar_busy:
            if not self.rd_ph:
                s["rd_ph"] = 1
            else:
                s.update(rdata=c["rd_val"], rresp=SLVERR if c["rd_err"] else OKAY, rvalid=1, ar_busy=0)
        if self.rvalid and inp["rready"]:
            s["rvalid"] = 0
        return s

    def commit(self, s):
        if s == "reset":
            self.reset_regs()
        else:
            self.__dict__.update(s)


# =============================================================================
# systolic_accel_top
# =============================================================================
IDLE_INPUTS = dict(aresetn=1, awaddr=0, awvalid=0, wdata=0, wstrb=0, wvalid=0, bready=0,
                   araddr=0, arvalid=0, rready=0)


class Top:
    def __init__(self, n, kmax=512, cdepth=128, ovl_en=1):
        self.n = n
        adepth = kmax // 4
        self.axi = Axi(n, kmax, adepth, cdepth, ovl_en)
        self.ctrl = Ctrl(n, kmax, cdepth, ovl_en)
        self.buf_a = [TileBuf(adepth) for _ in range(n)]
        self.buf_b = [TileBuf(adepth) for _ in range(n)]
        self.buf_c = [TileBuf(cdepth) for _ in range(n)]
        self.feeder = Feeder(n)
        self.array = Array(n)
        self.outs = [OutStage(n, clog2(cdepth)) for _ in range(n)]
        self.cyc = 0
        self.trace = None            # danh sach de ghi lai su kien (tuy chon)

    def errors(self):
        e = list(self.ctrl.errors)
        for o in self.outs:
            e += o.errors
        return e

    def step(self, inp):
        """Mot chu ky: tra ve tin hieu ra trong chu ky (truoc canh clock), roi cap nhat thanh ghi."""
        n = self.n
        rst = not inp["aresetn"]
        cfg = self.axi.cfg()
        core_rst = rst or bool(self.axi.soft_rst_p)
        busy = int(self.ctrl.state in (S_FEED, S_WAIT, S_FLUSH))
        c_rdata = [b.rdata for b in self.buf_c]
        ca = self.axi.comb(busy, self.ctrl.done_flag, self.ctrl.err_flag, self.ctrl.cycles, c_rdata)
        cc = self.ctrl.comb(self.axi.start_p, cfg["cfg_k"], cfg["cfg_t"], cfg["b_base"], cfg["post_en"])
        cf = self.feeder.comb(cc["a_addr"], cc["b_addr"])
        co = [o.comb(cfg["post_en"]) for o in self.outs]
        last_wr = co[n - 1]["tile_wr"]

        # ---- trang thai ke tiep ----
        s_axi = self.axi.nxt(rst, ca, inp, busy)
        s_ctrl = self.ctrl.nxt(core_rst, cc, self.axi.start_p, cfg["cfg_k"], cfg["cfg_t"], cfg["b_base"],
                               cfg["ovl_req"], last_wr, self.cyc)
        s_bufa = [self.buf_a[i].nxt(ca["a_we"][i], ca["buf_waddr"], ca["buf_wdata"], cf["a_raddr"]) for i in range(n)]
        s_bufb = [self.buf_b[i].nxt(ca["b_we"][i], ca["buf_waddr"], ca["buf_wdata"], cf["b_raddr"]) for i in range(n)]
        s_bufc = [self.buf_c[i].nxt(co[i]["c_we"], co[i]["c_waddr"], co[i]["c_wdata"], ca["c_raddr"]) for i in range(n)]
        s_feed = self.feeder.nxt(core_rst, cc["rd_en"], cc["rd_first"], cc["rd_last"], cc["a_addr"], cc["b_addr"],
                                 [b.rdata for b in self.buf_a], [b.rdata for b in self.buf_b])
        s_arr = self.array.nxt(core_rst, np.array(cf["a_west"]), np.array(cf["v_west"]), np.array(cf["f_west"]),
                               np.array(cf["l_west"]), np.array(cf["b_north"]))
        s_out = [self.outs[i].nxt(core_rst, cc["batch_start"], cfg["post_en"], cfg["relu_en"], cfg["m0"],
                                  cfg["shift"], cfg["bias"], self.array.acc_q[i], self.array.acc_done[i],
                                  co[i]["tile_wr"], self.cyc) for i in range(n)]
        if self.trace is not None:
            self.trace.append(dict(cyc=self.cyc, state=self.ctrl.state, busy=busy, rd_en=cc["rd_en"],
                                   done=self.array.acc_done.copy(), c_we=[x["c_we"] for x in co], last_wr=last_wr))

        out = dict(awready=ca["awready"], wready=ca["wready"], bvalid=ca["bvalid"], bresp=ca["bresp"],
                   arready=ca["arready"], rvalid=ca["rvalid"], rresp=ca["rresp"], rdata=ca["rdata"],
                   busy=busy)
        # ---- canh clock ----
        self.axi.commit(s_axi)
        self.ctrl.commit(s_ctrl)
        for i in range(n):
            self.buf_a[i].commit(s_bufa[i])
            self.buf_b[i].commit(s_bufb[i])
            self.buf_c[i].commit(s_bufc[i])
            self.outs[i].commit(s_out[i])
        self.feeder.commit(s_feed)
        self.array.commit(s_arr)
        self.cyc += 1
        return out
