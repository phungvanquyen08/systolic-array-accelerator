// =============================================================================
// data_feeder.sv - Bien noi dung bo dem thanh dong du lieu co lich cho mang
//
//   Chu ky c   : ctrl_fsm dua rd_en/rd_first/rd_last va dia chi byte a_addr,
//                b_addr; dia chi tu (byte >> 2) di thang vao cong doc cua cac bank.
//   Chu ky c+1 : bank tra du lieu; chon byte theo 2 bit thap cua dia chi da tre;
//                chot vao thanh ghi nap (tang 0 cua chuoi tre).
//   Chu ky c+2 : thanh ghi nap dua vao bien cua mang (hang 0, cot 0).
//                Hai chu ky doc bo dem va nap nay la mot phan cua phan bu co
//                dinh L_FIX = 8 (xem ctrl_fsm.sv).
//   Hang i di qua them i thanh ghi, cot j di qua them j thanh ghi (skew).
//   Ba co v/first/last di cung a qua dung nhung thanh ghi ma a di qua.
// =============================================================================
`timescale 1ns / 1ps

module data_feeder #(
  parameter int N   = 4,
  parameter int DW  = 8,
  parameter int AB  = 9,      // do rong dia chi byte trong mot bank (log2 KMAX)
  parameter int ADW = 7       // do rong dia chi tu cua bank
) (
  input  logic                   clk,
  input  logic                   rst,
  // tu ctrl_fsm
  input  logic                   rd_en,
  input  logic                   rd_first,
  input  logic                   rd_last,
  input  logic [AB-1:0]          a_addr,     // dia chi byte trong bank buf_a
  input  logic [AB-1:0]          b_addr,     // dia chi byte trong bank buf_b
  // toi / tu cac bank
  output logic [ADW-1:0]         a_raddr,
  output logic [ADW-1:0]         b_raddr,
  input  logic [N-1:0][31:0]     a_rdata,
  input  logic [N-1:0][31:0]     b_rdata,
  // toi mang
  output logic [N-1:0][DW-1:0]   a_west,
  output logic [N-1:0]           v_west,
  output logic [N-1:0]           first_west,
  output logic [N-1:0]           last_west,
  output logic [N-1:0][DW-1:0]   b_north
);

  assign a_raddr = a_addr[AB-1:2];
  assign b_raddr = b_addr[AB-1:2];

  // ---------------- tang 1: cung luc bank doc ----------------
  logic       v_d1, f_d1, l_d1;
  logic [1:0] asel_d1, bsel_d1;

  always_ff @(posedge clk) begin
    if (rst) begin
      v_d1 <= 1'b0;
      f_d1 <= 1'b0;
      l_d1 <= 1'b0;
    end else begin
      v_d1 <= rd_en;
      f_d1 <= rd_en & rd_first;
      l_d1 <= rd_en & rd_last;
    end
    asel_d1 <= a_addr[1:0];
    bsel_d1 <= b_addr[1:0];
  end

  // ---------------- tang 2 + chuoi tre ----------------
  // a_sk[i][0] la thanh ghi nap cua hang i; a_sk[i][m] tre them m chu ky.
  // Hang i lay dau ra a_sk[i][i]; cac phan tu m > i khong dung (bi toi uu bo).
  logic [DW-1:0] a_sk [N][N];
  logic          v_sk [N][N];
  logic          f_sk [N][N];
  logic          l_sk [N][N];
  logic [DW-1:0] b_sk [N][N];

  always_ff @(posedge clk) begin
    for (int i = 0; i < N; i++) begin
      a_sk[i][0] <= a_rdata[i][8*asel_d1 +: 8];
      b_sk[i][0] <= b_rdata[i][8*bsel_d1 +: 8];
      for (int m = 1; m < N; m++) begin
        a_sk[i][m] <= a_sk[i][m-1];
        b_sk[i][m] <= b_sk[i][m-1];
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      for (int i = 0; i < N; i++) begin
        for (int m = 0; m < N; m++) begin
          v_sk[i][m] <= 1'b0;
          f_sk[i][m] <= 1'b0;
          l_sk[i][m] <= 1'b0;
        end
      end
    end else begin
      for (int i = 0; i < N; i++) begin
        v_sk[i][0] <= v_d1;
        f_sk[i][0] <= f_d1;
        l_sk[i][0] <= l_d1;
        for (int m = 1; m < N; m++) begin
          v_sk[i][m] <= v_sk[i][m-1];
          f_sk[i][m] <= f_sk[i][m-1];
          l_sk[i][m] <= l_sk[i][m-1];
        end
      end
    end
  end

  always_comb begin
    for (int i = 0; i < N; i++) begin
      a_west[i]     = a_sk[i][i];
      v_west[i]     = v_sk[i][i];
      first_west[i] = f_sk[i][i];
      last_west[i]  = l_sk[i][i];
      b_north[i]    = b_sk[i][i];
    end
  end

`ifndef SYNTHESIS
  initial begin
    if (DW != 8)       $fatal(1, "data_feeder: chi ho tro DW = 8");
    if (AB != ADW + 2) $fatal(1, "data_feeder: AB phai bang ADW + 2");
  end
`endif

endmodule
