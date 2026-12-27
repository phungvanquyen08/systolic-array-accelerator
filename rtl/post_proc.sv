// =============================================================================
// post_proc.sv - Hau xu ly mot ket qua: requantize INT32 -> INT8
//
//   y = clamp( ((acc + bias) * M0 + 2^(s-1)) >>> s , lo, 127 )
//   lo = 0 khi ReLU bat, -128 khi tat; khi s = 0 khong cong hang so lam tron.
//
//   Bon tang thanh ghi; ket qua co mat o dau ra 4 chu ky sau dau vao (chu ky d+4)
//   va out_stage ghi vao buf_c o canh clock ket thuc chu ky d+4:
//     tang 1: acc + bias            (bo cong truoc cua DSP48E1, 25 bit)
//     tang 2: * M0                  (MREG, 25 x 18 -> 43 bit)
//     tang 3: + 2^(s-1)             (PREG, 48 bit)
//     tang 4: >>> s, kep            (logic thuong, thanh ghi dau ra)
//   Bon tang nay la mot phan cua phan bu co dinh L_FIX = 8 (xem ctrl_fsm.sv).
//   Duong tho (INT32) di song song qua bon thanh ghi de dong do tre
//   bat ke POST_EN, nen so chu ky cua IP khong phu thuoc POST_EN.
//
//   Gioi han do rong: |acc| <= 2^23 khi K <= 512 voi INT8, bias 24 bit co dau
//   => acc + bias luon nam trong 25 bit co dau; M0 <= 17 bit khong dau.
// =============================================================================
`timescale 1ns / 1ps

module post_proc #(
  parameter int AW  = 32,
  parameter int CIW = 2       // do rong chi so cot
) (
  input  logic                  clk,
  input  logic                  rst,
  // dau vao (chu ky d: PE vua hoan tat)
  input  logic                  in_v,
  input  logic [CIW-1:0]        in_col,
  input  logic signed [AW-1:0]  in_acc,
  input  logic signed [23:0]    in_bias,
  // tham so (khong doi trong khi IP ban)
  input  logic [16:0]           m0,
  input  logic [4:0]            shift,
  input  logic                  relu_en,
  // dau ra (chu ky d+4)
  output logic                  out_v,
  output logic [CIW-1:0]        out_col,
  output logic signed [7:0]     out_q8,
  output logic [AW-1:0]         out_raw
);

  // ---------------- tang 1: cong bias ----------------
  logic signed [24:0] acc25, bias25;
  assign acc25  = $signed(in_acc[24:0]);
  assign bias25 = $signed({in_bias[23], in_bias});

  logic                 s1_v, s2_v, s3_v;
  logic [CIW-1:0]       s1_col, s2_col, s3_col;
  logic [AW-1:0]        s1_raw, s2_raw, s3_raw;
  logic signed [24:0]   s1_sum;
  logic signed [42:0]   s2_prod;
  logic signed [47:0]   s3_p;

  // hang so lam tron 2^(s-1)
  logic signed [47:0] rnd;
  assign rnd = (shift == 5'd0) ? 48'sd0 : (48'sd1 <<< (shift - 5'd1));

  // tang 4: dich so hoc va kep
  logic signed [47:0] sh;
  logic signed [47:0] lo;
  logic signed [7:0]  q8;
  assign sh = s3_p >>> shift;
  assign lo = relu_en ? 48'sd0 : -48'sd128;

  always_comb begin
    if (sh > 48'sd127)
      q8 = 8'sd127;
    else if (sh < lo)
      q8 = lo[7:0];
    else
      q8 = sh[7:0];
  end

  // ---------------- duong du lieu ----------------
  always_ff @(posedge clk) begin
    // tang 1
    s1_sum  <= acc25 + bias25;
    s1_raw  <= in_acc;
    s1_col  <= in_col;
    // tang 2
    s2_prod <= s1_sum * $signed({1'b0, m0});
    s2_raw  <= s1_raw;
    s2_col  <= s1_col;
    // tang 3
    s3_p    <= $signed({{5{s2_prod[42]}}, s2_prod}) + rnd;
    s3_raw  <= s2_raw;
    s3_col  <= s2_col;
    // tang 4
    out_q8  <= q8;
    out_raw <= s3_raw;
    out_col <= s3_col;
  end

  // ---------------- co hop le ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      s1_v  <= 1'b0;
      s2_v  <= 1'b0;
      s3_v  <= 1'b0;
      out_v <= 1'b0;
    end else begin
      s1_v  <= in_v;
      s2_v  <= s1_v;
      s3_v  <= s2_v;
      out_v <= s3_v;
    end
  end

endmodule
