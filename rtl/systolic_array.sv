// =============================================================================
// systolic_array.sv - Luoi N x N PE, dataflow output-stationary
//
//   a va ba co (v, first, last) di theo hang tu trai sang phai:
//       a_out cua PE(i,j) -> a_in cua PE(i,j+1)
//   b di theo cot tu tren xuong:
//       b_out cua PE(i,j) -> b_in cua PE(i+1,j)
//   Dau vao bien (a_west, b_north, co) da duoc data_feeder tao do tre (skew):
//   hang i tre i chu ky, cot j tre j chu ky.
//   Dau ra: N*N cap (acc, done); done[i][j] = acc_done cua PE(i,j).
// =============================================================================
`timescale 1ns / 1ps

module systolic_array #(
  parameter int N  = 4,
  parameter int DW = 8,
  parameter int AW = 32
) (
  input  logic                         clk,
  input  logic                         rst,
  input  logic [N-1:0][DW-1:0]         a_west,      // a_west[i]  -> hang i
  input  logic [N-1:0]                 v_west,
  input  logic [N-1:0]                 first_west,
  input  logic [N-1:0]                 last_west,
  input  logic [N-1:0][DW-1:0]         b_north,     // b_north[j] -> cot j
  output wire  [N-1:0][N-1:0][AW-1:0]  acc,         // acc[i][j] (moi phan tu do mot PE lai)
  output wire  [N-1:0][N-1:0]          done         // done[i][j]
);

  // a_h[i][j]: tin hieu di vao PE(i,j) tu ben trai (j = N la dau ra cuoi hang, bo trong)
  wire [DW-1:0] a_h [N][N+1];
  wire          v_h [N][N+1];
  wire          f_h [N][N+1];
  wire          l_h [N][N+1];
  // b_v[i][j]: tin hieu di vao PE(i,j) tu phia tren (i = N la dau ra cuoi cot, bo trong)
  wire [DW-1:0] b_v [N+1][N];

  genvar i, j;
  generate
    for (i = 0; i < N; i++) begin : g_west
      assign a_h[i][0] = a_west[i];
      assign v_h[i][0] = v_west[i];
      assign f_h[i][0] = first_west[i];
      assign l_h[i][0] = last_west[i];
    end
    for (j = 0; j < N; j++) begin : g_north
      assign b_v[0][j] = b_north[j];
    end

    for (i = 0; i < N; i++) begin : g_row
      for (j = 0; j < N; j++) begin : g_col
        pe #(.DW(DW), .AW(AW)) u_pe (
          .clk       (clk),
          .rst       (rst),
          .a_in      (a_h[i][j]),
          .b_in      (b_v[i][j]),
          .v_in      (v_h[i][j]),
          .first_in  (f_h[i][j]),
          .last_in   (l_h[i][j]),
          .a_out     (a_h[i][j+1]),
          .b_out     (b_v[i+1][j]),
          .v_out     (v_h[i][j+1]),
          .first_out (f_h[i][j+1]),
          .last_out  (l_h[i][j+1]),
          .acc_q     (acc[i][j]),
          .acc_done  (done[i][j])
        );
      end
    end
  endgenerate

endmodule
