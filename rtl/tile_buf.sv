// =============================================================================
// tile_buf.sv - Mot bank bo dem: RAM hai cong don gian (1 cong ghi, 1 cong doc)
//
//   Tu 32 bit, ghi theo byte (we[b] cho byte b), doc dong bo (tre 1 chu ky).
//   Mau ma theo huong dan suy luan Block RAM co byte-write-enable cua Vivado.
//   Hai cong khong bao gio dung chung mot dia chi trong cung chu ky o che do
//   hoat dong binh thuong (AXI chi ghi buf_a/buf_b khi IP ranh; IP ghi buf_c
//   con AXI doc buf_c qua cong rieng), nen khong can quy uoc doc-trong-khi-ghi.
// =============================================================================
`timescale 1ns / 1ps

module tile_buf #(
  parameter int DEPTH = 128,                 // so tu 32 bit
  parameter int ADW   = $clog2(DEPTH)        // do rong dia chi tu
) (
  input  logic           clk,
  // cong ghi
  input  logic [3:0]     we,                 // byte write enable
  input  logic [ADW-1:0] waddr,
  input  logic [31:0]    wdata,
  // cong doc
  input  logic [ADW-1:0] raddr,
  output logic [31:0]    rdata
);

  (* ram_style = "block" *) logic [31:0] mem [DEPTH];

  always_ff @(posedge clk) begin
    for (int b = 0; b < 4; b++) begin
      if (we[b])
        mem[waddr][8*b +: 8] <= wdata[8*b +: 8];
    end
    rdata <= mem[raddr];
  end

endmodule
