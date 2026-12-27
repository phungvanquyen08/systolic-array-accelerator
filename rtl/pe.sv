// =============================================================================
// pe.sv - Phan tu xu ly (PE) cua mang systolic output-stationary
//
//   Tang 1 (MREG): chot tich a*b cung ba co v/first/last.
//   Tang 2 (PREG): neu v1 = 1 thi acc <= (first ? 0 : acc) + tich.
//   Bieu thuc viet theo mau "multiply-accumulate co nap lai" cua Vivado: bo chon
//   0 / acc tuong ung bo chon Z (OPMODE dong) cua DSP48E1, v1 la CEP. Ket qua
//   tong hop: moi PE dung mot DSP48E1.
//   acc_done = 1 dung mot chu ky, cung luc acc_q chua ket qua cuoi cua tile,
//   tuc L_PIPE = 2 chu ky sau khi phan tu mang co last co mat o dau vao.
//   a, b va ba co duoc chuyen tiep qua mot thanh ghi sang PE ben phai / ben duoi.
//
//   Chi cac co dieu khien duoc reset (reset dong bo); duong du lieu khong reset
//   vi gia tri cua no chi co nghia khi co v tuong ung bang 1.
// =============================================================================
`timescale 1ns / 1ps

// Thi nghiem thiet ke : dinh nghia macro PE_LUT khi tong hop thi
// bo nhan va bo cong don cua PE duoc ep sang LUT, de so sanh voi ban dung DSP48E1.
`ifdef PE_LUT
(* use_dsp = "no" *)
`else
(* use_dsp = "yes" *)
`endif
module pe #(
  parameter int DW = 8,     // do rong du lieu vao (INT8)
  parameter int AW = 32     // do rong bo cong don (INT32)
) (
  input  logic                 clk,
  input  logic                 rst,        // reset dong bo, muc cao
  input  logic signed [DW-1:0] a_in,
  input  logic signed [DW-1:0] b_in,
  input  logic                 v_in,
  input  logic                 first_in,
  input  logic                 last_in,
  output logic signed [DW-1:0] a_out,
  output logic signed [DW-1:0] b_out,
  output logic                 v_out,
  output logic                 first_out,
  output logic                 last_out,
  output logic signed [AW-1:0] acc_q,
  output logic                 acc_done
);

`ifdef PE_1STAGE
  // ---------------------------------------------------------------------------
  // Thi nghiem 3 (macro PE_1STAGE): PE mot tang. Tich a*b duoc cong thang vao bo cong
  // don, khong co thanh ghi MREG; L_PIPE = 1. Ban mac dinh (hai tang) o nhanh #else.
  // ---------------------------------------------------------------------------
  localparam int L_PIPE = 1;

  logic signed [2*DW-1:0] prod_c;                           // to hop, khong thanh ghi
  logic signed [AW-1:0]   prod_ext;
  logic signed [AW-1:0]   acc_fb;
  assign prod_c   = a_in * b_in;
  assign prod_ext = $signed({{(AW-2*DW){prod_c[2*DW-1]}}, prod_c});
  assign acc_fb   = first_in ? '0 : acc_q;

  always_ff @(posedge clk) begin
    a_out <= a_in;
    b_out <= b_in;
    if (v_in)                                    // CEP = v_in
      acc_q <= acc_fb + prod_ext;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      v_out     <= 1'b0;
      first_out <= 1'b0;
      last_out  <= 1'b0;
      acc_done  <= 1'b0;
    end else begin
      v_out     <= v_in;
      first_out <= first_in;
      last_out  <= last_in;
      acc_done  <= v_in & last_in;
    end
  end
`else
  localparam int L_PIPE = 2;

  logic signed [2*DW-1:0] prod_r;                           // MREG
  logic v1, f1, l1;                                         // co di cung tich

  // mo rong dau tich len AW bit
  logic signed [AW-1:0] prod_ext;
  assign prod_ext = $signed({{(AW-2*DW){prod_r[2*DW-1]}}, prod_r});

  // gia tri hoi tiep cua bo cong don: 0 khi bat dau tile moi (first), nguoc lai acc
  logic signed [AW-1:0] acc_fb;
  assign acc_fb = f1 ? '0 : acc_q;

  // ---------------- duong du lieu (khong reset) ----------------
  always_ff @(posedge clk) begin
    a_out  <= a_in;                              // chuyen tiep sang phai
    b_out  <= b_in;                              // chuyen tiep xuong duoi
    prod_r <= a_in * b_in;                       // tang 1: nhan co dau 8x8 -> 16
    if (v1)                                      // tang 2: cong don (CEP = v1)
      acc_q <= acc_fb + prod_ext;
  end

  // ---------------- co dieu khien (reset dong bo) ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      v_out     <= 1'b0;
      first_out <= 1'b0;
      last_out  <= 1'b0;
      v1        <= 1'b0;
      f1        <= 1'b0;
      l1        <= 1'b0;
      acc_done  <= 1'b0;
    end else begin
      v_out     <= v_in;
      first_out <= first_in;
      last_out  <= last_in;
      v1        <= v_in;
      f1        <= first_in;
      l1        <= last_in;
      acc_done  <= v1 & l1;
    end
  end
`endif

`ifndef SYNTHESIS
  // ---------------- assertion (chi dung khi mo phong) ----------------
  initial begin
    if (AW <= 2*DW) $fatal(1, "pe: AW phai lon hon 2*DW");
  end

  // acc_done xuat hien dung L_PIPE chu ky sau phan tu mang co last
  a_done_lat: assert property (@(posedge clk) disable iff (rst)
                (v_in && last_in) |-> ##(L_PIPE) acc_done)
    else $error("[pe] acc_done khong xuat hien sau L_PIPE chu ky");

  // acc_done chi xuat hien khi L_PIPE chu ky truoc co phan tu mang co last.
  // Dung thanh ghi dich rieng (khong dung $past) de tranh khac biet giua cac trinh mo phong.
  logic [1:0] src_sh;
  always_ff @(posedge clk) begin
    if (rst) src_sh <= 2'b00;
    else     src_sh <= {src_sh[0], v_in & last_in};
  end
  a_done_src: assert property (@(posedge clk) disable iff (rst)
                acc_done |-> src_sh[L_PIPE-1])
    else $error("[pe] acc_done xuat hien khong co nguyen nhan");
`endif

endmodule
