// =============================================================================
// ctrl_fsm.sv - Khoi dieu khien: may trang thai hai che do SEQ / OVL
//
//   IDLE  : cho lenh. START + tham so hop le -> FEED; tham so sai -> bat ERR.
//   FEED  : phat K dia chi doc cua tile hien tai (moi chu ky mot phan tu).
//           Het K phan tu: tile cuoi -> FLUSH; con tile:
//             SEQ            -> WAIT
//             OVL, K >= N    -> FEED (tile ke tiep ngay chu ky sau)
//             OVL, K <  N    -> WAIT trong N - K chu ky (chu ky lap P = N)
//   WAIT  : SEQ: cho tile hien tai ghi xong ket qua cuoi (last_wr) -> FEED.
//           OVL: dem nguoc khoang trong -> FEED.
//   FLUSH : cho ket qua cuoi cung cua lo duoc ghi vao buf_c -> DONE.
//   DONE  : mot chu ky, roi ve IDLE (cung nhan START nhu IDLE).
//
//   BUSY = FEED | WAIT | FLUSH. CYCLES dem so chu ky BUSY = 1 cua lo gan nhat,
//   tu khi nhan START toi khi ket qua cuoi duoc ghi vao buf_c:
//     C_SEQ = T * (K + 2N - 2 + L_FIX)
//     C_OVL = (T - 1) * P + K + 2N - 2 + L_FIX,   P = max(K, N),   L_FIX = 8.
//   L_FIX la phan bu co dinh cua toan tuyen voi pipeline co so: doc bo dem va
//   nap (2 chu ky, data_feeder), MAC trong PE (L_PIPE = 2), hau xu ly (4 tang,
//   post_proc), tinh ca chu ky ghi ket qua. Doi so tang pipeline thi phai sua
//   L_FIX, mo hinh chu ky (model/cycle_model.py) va chay lai regression.
//   Dia chi byte: buf_a = t*K + k (lien tuc qua cac tile), buf_b = B_BASE + k.
// =============================================================================
`timescale 1ns / 1ps

module ctrl_fsm #(
  parameter int N      = 4,
  parameter int KMAX   = 512,
  parameter int CDEPTH = 128,
  parameter int OVL_EN = 1,
  parameter int AB     = $clog2(KMAX)
) (
  input  logic          clk,
  input  logic          rst,
  // lenh va cau hinh
  input  logic          start,          // xung START (tu AXI)
  input  logic [15:0]   cfg_k,
  input  logic [15:0]   cfg_t,
  input  logic [15:0]   b_base,
  input  logic          ovl_req,        // bit CTRL.OVL
  input  logic          post_en,        // anh huong dung luong buf_c
  // tu out_stage hang N-1
  input  logic          last_wr,        // ket qua cuoi cua mot tile vua duoc ghi
  // trang thai
  output logic          busy,
  output logic          done_flag,
  output logic          err_flag,
  output logic [31:0]   cycles,
  output logic          batch_start,    // xung: lo moi bat dau (dat lai out_stage)
  // toi data_feeder
  output logic          rd_en,
  output logic          rd_first,
  output logic          rd_last,
  output logic [AB-1:0] a_addr,
  output logic [AB-1:0] b_addr
);

  localparam int CWPR  = (N + 3) / 4;
`ifdef PE_1STAGE
  localparam int L_PIPE = 1;                // PE mot tang (thi nghiem 3)
`else
  localparam int L_PIPE = 2;                // PE hai tang MREG + PREG (mac dinh)
`endif
  localparam int L_FIX = 6 + L_PIPE;        // = 8 (mac dinh): 2 (nap) + L_PIPE + 4 (hau xu ly)

  typedef enum logic [2:0] {
    S_IDLE  = 3'd0,
    S_FEED  = 3'd1,
    S_WAIT  = 3'd2,
    S_FLUSH = 3'd3,
    S_DONE  = 3'd4
  } state_t;

  state_t        state;
  logic [15:0]   k_cnt;      // phan tu dang nap trong tile
  logic [15:0]   t_cnt;      // tile dang nap
  logic [15:0]   wr_cnt;     // so tile da ghi xong
  logic [15:0]   gap_cnt;    // dem khoang trong o che do OVL
  logic [AB:0]   a_base;     // dia chi byte dau tile hien tai trong buf_a
  logic          ovl;        // che do da chot khi nhan START

  // ---------------- kiem tra tham so ----------------
  logic [31:0] tk, bk, tc;
  logic        params_ok;
  always_comb begin
    tk = 32'(cfg_k) * 32'(cfg_t);                       // so byte moi bank buf_a
    bk = 32'(b_base) + 32'(cfg_k);                      // byte cuoi + 1 trong buf_b
    tc = 32'(cfg_t) * (post_en ? 32'(CWPR) : 32'(N));   // so tu moi bank buf_c
    params_ok = (cfg_k != 16'd0) && (32'(cfg_k) <= 32'(KMAX)) &&
                (cfg_t != 16'd0) && (tk <= 32'(KMAX)) &&
                (bk <= 32'(KMAX)) && (tc <= 32'(CDEPTH));
  end

  logic start_ok;
  assign start_ok = start && ((state == S_IDLE) || (state == S_DONE));

  logic k_last, t_last;
  assign k_last = (k_cnt == cfg_k - 16'd1);
  assign t_last = (t_cnt == cfg_t - 16'd1);

  // ---------------- may trang thai ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      state     <= S_IDLE;
      k_cnt     <= '0;
      t_cnt     <= '0;
      wr_cnt    <= '0;
      gap_cnt   <= '0;
      a_base    <= '0;
      ovl       <= 1'b0;
      cycles    <= '0;
      done_flag <= 1'b0;
      err_flag  <= 1'b0;
    end else begin
      case (state)
        S_IDLE, S_DONE: begin
          if (start_ok) begin
            done_flag <= 1'b0;
            if (params_ok) begin
              state    <= S_FEED;
              err_flag <= 1'b0;
              k_cnt    <= '0;
              t_cnt    <= '0;
              wr_cnt   <= '0;
              a_base   <= '0;
              cycles   <= '0;
              ovl      <= (OVL_EN != 0) && ovl_req;
            end else begin
              state    <= S_IDLE;
              err_flag <= 1'b1;
            end
          end else begin
            state <= S_IDLE;
          end
        end

        S_FEED: begin
          cycles <= cycles + 32'd1;
          if (k_last) begin
            k_cnt  <= '0;
            a_base <= a_base + cfg_k[AB:0];
            if (t_last) begin
              state <= S_FLUSH;
            end else begin
              t_cnt <= t_cnt + 16'd1;
              if (ovl) begin
                if (cfg_k < 16'(N)) begin
                  state   <= S_WAIT;
                  gap_cnt <= 16'(N) - cfg_k - 16'd1;
                end
                // K >= N: o lai FEED, tile ke tiep bat dau ngay chu ky sau
              end else begin
                state <= S_WAIT;
              end
            end
          end else begin
            k_cnt <= k_cnt + 16'd1;
          end
        end

        S_WAIT: begin
          cycles <= cycles + 32'd1;
          if (ovl) begin
            if (gap_cnt == 16'd0) state <= S_FEED;
            else                  gap_cnt <= gap_cnt - 16'd1;
          end else if (last_wr) begin
            state <= S_FEED;
          end
        end

        S_FLUSH: begin
          cycles <= cycles + 32'd1;
          if (last_wr && (wr_cnt == cfg_t - 16'd1)) begin
            state     <= S_DONE;
            done_flag <= 1'b1;
          end
        end

        default: state <= S_IDLE;
      endcase

      // dem so tile da ghi xong (last_wr chi xuat hien khi BUSY = 1)
      if (last_wr && busy)
        wr_cnt <= wr_cnt + 16'd1;
    end
  end

  // ---------------- dau ra ----------------
  assign busy        = (state == S_FEED) || (state == S_WAIT) || (state == S_FLUSH);
  assign batch_start = start_ok && params_ok;
  assign rd_en       = (state == S_FEED);
  assign rd_first    = (k_cnt == 16'd0);
  assign rd_last     = k_last;
  assign a_addr      = AB'(a_base + k_cnt[AB:0]);
  assign b_addr      = AB'(b_base[AB:0] + k_cnt[AB:0]);

`ifndef SYNTHESIS
  // ---------------- assertion ----------------
  initial begin
    if (N < 1 || N > 8)                  $fatal(1, "ctrl_fsm: N phai trong 1..8");
    if (KMAX % 4 != 0 || KMAX > 512)     $fatal(1, "ctrl_fsm: KMAX phai chia het cho 4 va <= 512");
  end

  // so chu ky cua lo dung voi cong thuc (kiem tra o chu ky ghi ket qua cuoi)
  function automatic int expected_cycles(input logic ovl_m, input int n, input int k, input int t);
    int p;
    p = (k > n) ? k : n;
    return ovl_m ? (t - 1) * p + k + 2 * n - 2 + L_FIX
                 : t * (k + 2 * n - 2 + L_FIX);
  endfunction

  always @(posedge clk) begin
    if (!rst && state == S_FLUSH && last_wr && (wr_cnt == cfg_t - 16'd1)) begin
      if (int'(cycles) + 1 != expected_cycles(ovl, N, int'(cfg_k), int'(cfg_t)))
        $error("[ctrl_fsm] CYCLES = %0d, cong thuc = %0d (ovl=%0d K=%0d T=%0d)",
               cycles + 1, expected_cycles(ovl, N, int'(cfg_k), int'(cfg_t)), ovl, cfg_k, cfg_t);
    end
  end

  // dia chi doc luon nam trong bank
  a_rd_rng: assert property (@(posedge clk) disable iff (rst)
              rd_en |-> ((int'(a_base) + int'(k_cnt) < KMAX) && (int'(b_base) + int'(k_cnt) < KMAX)))
    else $error("[ctrl_fsm] dia chi doc vuot pham vi bank");

  // last_wr chi xuat hien khi IP dang ban
  a_wr_busy: assert property (@(posedge clk) disable iff (rst) last_wr |-> busy)
    else $error("[ctrl_fsm] last_wr khi IP ranh");
`endif

endmodule
