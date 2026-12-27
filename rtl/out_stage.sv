// =============================================================================
// out_stage.sv - Duong ra cua mot hang mang: lay ket qua, hau xu ly, ghi buf_c
//
//   Chu ky d   : trong hang co toi da mot PE bao done (one-hot); bo chon AND-OR
//                lay acc cua PE do, bo ma hoa cho chi so cot; ket qua di vao
//                post_proc cung bias cua cot.
//   Chu ky d+4 : post_proc tra ket qua; ghi vao bank buf_c cua hang:
//                  POST_EN = 1: INT8 dong goi, cot j -> tu base + j/4, byte j%4
//                  POST_EN = 0: INT32 tho,     cot j -> tu base + j
//                base tang sau moi tile (khi ghi cot N-1): ceil(N/4) hoac N tu.
//   tile_wr = 1 trong chu ky ghi cot N-1 (ket qua cuoi cua hang trong tile).
// =============================================================================
`timescale 1ns / 1ps

module out_stage #(
  parameter int N   = 4,
  parameter int AW  = 32,
  parameter int CDW = 7,                          // do rong dia chi tu buf_c
  parameter int CIW = ($clog2(N) < 2) ? 2 : $clog2(N)
) (
  input  logic                   clk,
  input  logic                   rst,
  input  logic                   batch_start,     // dat lai dia chi ghi dau lo
  // cau hinh (khong doi trong khi IP ban)
  input  logic                   post_en,
  input  logic                   relu_en,
  input  logic [16:0]            m0,
  input  logic [4:0]             shift,
  input  logic [N-1:0][23:0]     bias,
  // tu mang (mot hang)
  input  logic [N-1:0][AW-1:0]   acc_row,
  input  logic [N-1:0]           done_row,
  // toi bank buf_c cua hang
  output logic [3:0]             c_we,
  output logic [CDW-1:0]         c_waddr,
  output logic [31:0]            c_wdata,
  output logic                   tile_wr
);

  localparam int CWPR = (N + 3) / 4;               // so tu INT8 cua mot hang / tile

  // ---------------- chon PE vua hoan tat (one-hot) ----------------
  logic [AW-1:0]  sel_acc;
  logic [CIW-1:0] sel_col;
  logic [23:0]    sel_bias;
  logic           sel_v;

  always_comb begin
    sel_acc  = '0;
    sel_col  = '0;
    sel_bias = '0;
    for (int j = 0; j < N; j++) begin
      sel_acc  = sel_acc  | ({AW{done_row[j]}} & acc_row[j]);
      sel_bias = sel_bias | ({24{done_row[j]}} & bias[j]);
      if (done_row[j])
        sel_col = sel_col | CIW'(j);
    end
    sel_v = |done_row;
  end

  // ---------------- hau xu ly ----------------
  logic                 pp_v;
  logic [CIW-1:0]       pp_col;
  logic signed [7:0]    pp_q8;
  logic [AW-1:0]        pp_raw;

  post_proc #(.AW(AW), .CIW(CIW)) u_pp (
    .clk     (clk),
    .rst     (rst),
    .in_v    (sel_v),
    .in_col  (sel_col),
    .in_acc  (sel_acc),
    .in_bias (sel_bias),
    .m0      (m0),
    .shift   (shift),
    .relu_en (relu_en),
    .out_v   (pp_v),
    .out_col (pp_col),
    .out_q8  (pp_q8),
    .out_raw (pp_raw)
  );

  // ---------------- ghi buf_c ----------------
  logic [CDW-1:0] base;

  always_comb begin
    if (post_en) begin
      c_waddr = base + CDW'(pp_col >> 2);
      c_we    = pp_v ? (4'b0001 << pp_col[1:0]) : 4'b0000;
      c_wdata = {4{pp_q8}};
    end else begin
      c_waddr = base + CDW'(pp_col);
      c_we    = {4{pp_v}};
      c_wdata = pp_raw;
    end
    tile_wr = pp_v && (pp_col == CIW'(N - 1));
  end

  always_ff @(posedge clk) begin
    if (rst || batch_start)
      base <= '0;
    else if (tile_wr)
      base <= base + (post_en ? CDW'(CWPR) : CDW'(N));
  end

`ifndef SYNTHESIS
  // ---------------- assertion ----------------
  // moi hang co toi da mot PE hoan tat trong mot chu ky
  a_onehot: assert property (@(posedge clk) disable iff (rst) $onehot0(done_row))
    else $error("[out_stage] hai PE cung hang hoan tat trong mot chu ky: %b", done_row);

  // cac cot cua mot hang hoan tat dung thu tu 0, 1, ..., N-1
  logic [CIW-1:0] exp_col;
  always_ff @(posedge clk) begin
    if (rst || batch_start)
      exp_col <= '0;
    else if (sel_v) begin
      if (sel_col != exp_col)
        $error("[out_stage] thu tu cot sai: nhan %0d, mong doi %0d", sel_col, exp_col);
      exp_col <= (exp_col == CIW'(N - 1)) ? '0 : exp_col + 1'b1;
    end
  end

`endif

endmodule
