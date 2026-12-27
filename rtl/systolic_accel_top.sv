// =============================================================================
// systolic_accel_top.sv - IP systolic_accel: mang N x N + bo dem + AXI4-Lite
//
//   Mot mien clock (s_axi_aclk). Reset dong bo, tich cuc muc thap (s_axi_aresetn),
//   duoc dao mot lan o day. SOFT_RST (CTRL bit1) dat lai phan loi (FSM, co cua
//   mang, duong ra) nhung giu nguyen cau hinh va noi dung bo dem.
//   Ten cong theo quy uoc s_axi_* de IP Packager tu nhan giao tiep AXI4-Lite.
// =============================================================================
`timescale 1ns / 1ps

module systolic_accel_top #(
  parameter int N      = 4,       // kich thuoc mang N x N (1..8)
  parameter int KMAX   = 512,     // so byte moi bank buf_a / buf_b (K * T <= KMAX)
  parameter int CDEPTH = 128,     // so tu 32 bit moi bank buf_c
  parameter int OVL_EN = 1        // 0: loai bo phan cung cua che do OVL
) (
  input  logic        s_axi_aclk,
  input  logic        s_axi_aresetn,
  input  logic [13:0] s_axi_awaddr,
  input  logic [2:0]  s_axi_awprot,      // khong dung
  input  logic        s_axi_awvalid,
  output logic        s_axi_awready,
  input  logic [31:0] s_axi_wdata,
  input  logic [3:0]  s_axi_wstrb,
  input  logic        s_axi_wvalid,
  output logic        s_axi_wready,
  output logic [1:0]  s_axi_bresp,
  output logic        s_axi_bvalid,
  input  logic        s_axi_bready,
  input  logic [13:0] s_axi_araddr,
  input  logic [2:0]  s_axi_arprot,      // khong dung
  input  logic        s_axi_arvalid,
  output logic        s_axi_arready,
  output logic [31:0] s_axi_rdata,
  output logic [1:0]  s_axi_rresp,
  output logic        s_axi_rvalid,
  input  logic        s_axi_rready
);

  localparam int DW      = 8;
  localparam int AW      = 32;
  localparam int ADEPTH  = KMAX / 4;
  localparam int ADW     = $clog2(ADEPTH);
  localparam int AB      = ADW + 2;
  localparam int CDW     = $clog2(CDEPTH);
  localparam int VERSION = 1;

  // ---------------- kiem tra tham so luc elaboration ----------------
  generate
    if (N < 1 || N > 8)                     begin : g_err_n    $error("N phai trong 1..8");                  end
    if (KMAX % 4 != 0 || KMAX > 512)        begin : g_err_kmax $error("KMAX phai chia het cho 4 va <= 512"); end
    if ((1 << ADW) != ADEPTH)               begin : g_err_pow  $error("KMAX/4 phai la luy thua cua 2");      end
    if (CDEPTH > 128 || (1 << CDW) != CDEPTH) begin : g_err_c  $error("CDEPTH phai la luy thua cua 2, <= 128"); end
  endgenerate

  logic clk, rst, core_rst;
  assign clk = s_axi_aclk;
  assign rst = !s_axi_aresetn;

  // ---------------- tin hieu noi bo ----------------
  logic                       start_p, soft_rst_p;
  logic                       post_en, relu_en, ovl_req;
  logic [15:0]                cfg_k, cfg_t, b_base;
  logic [16:0]                m0;
  logic [4:0]                 shift;
  logic [N-1:0][23:0]         bias;
  logic                       busy, done_flag, err_flag;
  logic [31:0]                cycles;
  logic                       batch_start;

  logic [N-1:0][3:0]          a_we, b_we;
  logic [ADW-1:0]             buf_waddr;
  logic [31:0]                buf_wdata;
  logic [CDW-1:0]             c_raddr;
  wire  [N-1:0][31:0]         c_rdata;

  logic                       rd_en, rd_first, rd_last;
  logic [AB-1:0]              a_addr, b_addr;
  logic [ADW-1:0]             a_raddr, b_raddr;
  wire  [N-1:0][31:0]         a_rdata, b_rdata;

  logic [N-1:0][DW-1:0]       a_west, b_north;
  logic [N-1:0]               v_west, first_west, last_west;
  wire  [N-1:0][N-1:0][AW-1:0] acc;
  wire  [N-1:0][N-1:0]        done;

  wire  [N-1:0][3:0]          c_we;
  wire  [N-1:0][CDW-1:0]      c_waddr;
  wire  [N-1:0][31:0]         c_wdata;
  wire  [N-1:0]               tile_wr;

  assign core_rst = rst || soft_rst_p;

  // ---------------- AXI4-Lite slave ----------------
  axi_lite_if #(
    .N(N), .KMAX(KMAX), .ADEPTH(ADEPTH), .CDEPTH(CDEPTH),
    .OVL_EN(OVL_EN), .VERSION(VERSION), .ADW(ADW), .CDW(CDW)
  ) u_axi (
    .clk        (clk),
    .rst        (rst),
    .awaddr     (s_axi_awaddr),
    .awvalid    (s_axi_awvalid),
    .awready    (s_axi_awready),
    .wdata      (s_axi_wdata),
    .wstrb      (s_axi_wstrb),
    .wvalid     (s_axi_wvalid),
    .wready     (s_axi_wready),
    .bresp      (s_axi_bresp),
    .bvalid     (s_axi_bvalid),
    .bready     (s_axi_bready),
    .araddr     (s_axi_araddr),
    .arvalid    (s_axi_arvalid),
    .arready    (s_axi_arready),
    .rdata      (s_axi_rdata),
    .rresp      (s_axi_rresp),
    .rvalid     (s_axi_rvalid),
    .rready     (s_axi_rready),
    .start_p    (start_p),
    .soft_rst_p (soft_rst_p),
    .post_en    (post_en),
    .relu_en    (relu_en),
    .ovl_req    (ovl_req),
    .cfg_k      (cfg_k),
    .cfg_t      (cfg_t),
    .b_base     (b_base),
    .m0         (m0),
    .shift      (shift),
    .bias       (bias),
    .busy       (busy),
    .done_flag  (done_flag),
    .err_flag   (err_flag),
    .cycles     (cycles),
    .a_we       (a_we),
    .b_we       (b_we),
    .buf_waddr  (buf_waddr),
    .buf_wdata  (buf_wdata),
    .c_raddr    (c_raddr),
    .c_rdata    (c_rdata)
  );

  // ---------------- dieu khien ----------------
  ctrl_fsm #(
    .N(N), .KMAX(KMAX), .CDEPTH(CDEPTH), .OVL_EN(OVL_EN), .AB(AB)
  ) u_ctrl (
    .clk         (clk),
    .rst         (core_rst),
    .start       (start_p),
    .cfg_k       (cfg_k),
    .cfg_t       (cfg_t),
    .b_base      (b_base),
    .ovl_req     (ovl_req),
    .post_en     (post_en),
    .last_wr     (tile_wr[N-1]),
    .busy        (busy),
    .done_flag   (done_flag),
    .err_flag    (err_flag),
    .cycles      (cycles),
    .batch_start (batch_start),
    .rd_en       (rd_en),
    .rd_first    (rd_first),
    .rd_last     (rd_last),
    .a_addr      (a_addr),
    .b_addr      (b_addr)
  );

  // ---------------- bo dem ----------------
  genvar i;
  generate
    for (i = 0; i < N; i++) begin : g_buf
      tile_buf #(.DEPTH(ADEPTH), .ADW(ADW)) u_buf_a (
        .clk   (clk),
        .we    (a_we[i]),
        .waddr (buf_waddr),
        .wdata (buf_wdata),
        .raddr (a_raddr),
        .rdata (a_rdata[i])
      );
      tile_buf #(.DEPTH(ADEPTH), .ADW(ADW)) u_buf_b (
        .clk   (clk),
        .we    (b_we[i]),
        .waddr (buf_waddr),
        .wdata (buf_wdata),
        .raddr (b_raddr),
        .rdata (b_rdata[i])
      );
      tile_buf #(.DEPTH(CDEPTH), .ADW(CDW)) u_buf_c (
        .clk   (clk),
        .we    (c_we[i]),
        .waddr (c_waddr[i]),
        .wdata (c_wdata[i]),
        .raddr (c_raddr),
        .rdata (c_rdata[i])
      );
    end
  endgenerate

  // ---------------- bo nap du lieu ----------------
  data_feeder #(.N(N), .DW(DW), .AB(AB), .ADW(ADW)) u_feeder (
    .clk        (clk),
    .rst        (core_rst),
    .rd_en      (rd_en),
    .rd_first   (rd_first),
    .rd_last    (rd_last),
    .a_addr     (a_addr),
    .b_addr     (b_addr),
    .a_raddr    (a_raddr),
    .b_raddr    (b_raddr),
    .a_rdata    (a_rdata),
    .b_rdata    (b_rdata),
    .a_west     (a_west),
    .v_west     (v_west),
    .first_west (first_west),
    .last_west  (last_west),
    .b_north    (b_north)
  );

  // ---------------- mang systolic ----------------
  systolic_array #(.N(N), .DW(DW), .AW(AW)) u_array (
    .clk        (clk),
    .rst        (core_rst),
    .a_west     (a_west),
    .v_west     (v_west),
    .first_west (first_west),
    .last_west  (last_west),
    .b_north    (b_north),
    .acc        (acc),
    .done       (done)
  );

  // ---------------- duong ra tung hang ----------------
  generate
    for (i = 0; i < N; i++) begin : g_out
      out_stage #(.N(N), .AW(AW), .CDW(CDW)) u_out (
        .clk         (clk),
        .rst         (core_rst),
        .batch_start (batch_start),
        .post_en     (post_en),
        .relu_en     (relu_en),
        .m0          (m0),
        .shift       (shift),
        .bias        (bias),
        .acc_row     (acc[i]),
        .done_row    (done[i]),
        .c_we        (c_we[i]),
        .c_waddr     (c_waddr[i]),
        .c_wdata     (c_wdata[i]),
        .tile_wr     (tile_wr[i])
      );
    end
  endgenerate

endmodule
