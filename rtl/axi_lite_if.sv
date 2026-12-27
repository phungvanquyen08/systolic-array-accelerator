// =============================================================================
// axi_lite_if.sv - AXI4-Lite slave: thanh ghi CSR va cua so truy cap bo dem
//
//   Ban do dia chi (14 bit, theo byte; 2 bit thap bi bo qua):
//     0x000 CTRL        W/R  bit0 START (tu xoa, doc ve 0); bit1 SOFT_RST (tu xoa);
//                            bit2 POST_EN; bit3 RELU_EN; bit4 OVL
//     0x004 STATUS      R    bit0 BUSY; bit1 DONE; bit2 ERR
//     0x008 CFG_K       R/W  [15:0]
//     0x00C CFG_NTILES  R/W  [15:0]
//     0x010 B_BASE      R/W  [15:0]
//     0x014 QUANT_M0    R/W  [16:0]
//     0x018 QUANT_SHIFT R/W  [4:0]
//     0x01C CYCLES      R
//     0x020 PARAMS      R    [7:0] N, [19:8] KMAX, [20] OVL_EN, [31:24] VERSION
//     0x100 + 4j        R/W  BIAS[j], 24 bit co dau (doc ve da mo rong dau), j < N
//     0x1000 + 0x200*i  W    A_WIN: bank i cua buf_a
//     0x2000 + 0x200*j  W    B_WIN: bank j cua buf_b
//     0x3000 + 0x200*i  R    C_WIN: bank i cua buf_c
//
//   Quy tac tra loi:
//     - Dia chi khong ton tai, ghi vao thanh ghi/cua so chi doc, doc cua so chi ghi
//       -> SLVERR (khong lam treo bus).
//     - Khi BUSY = 1: ghi CSR cau hinh, BIAS, A_WIN, B_WIN bi bo qua va tra SLVERR;
//       ghi CTRL luon duoc nhan nhung chi bit SOFT_RST co tac dung.
//     - WSTRB duoc ton trong cho moi thanh ghi va bo dem (ghi tung byte).
//   Kenh ghi: AW va W duoc nhan doc lap theo thu tu bat ky, mot giao dich ghi
//   duoc xu ly khi da co ca hai va kenh B ranh. Kenh doc: do tre co dinh 3 chu ky
//   tu bat tay AR toi RVALID (chung cho CSR va buf_c).
// =============================================================================
`timescale 1ns / 1ps

module axi_lite_if #(
  parameter int N       = 4,
  parameter int KMAX    = 512,
  parameter int ADEPTH  = 128,       // so tu moi bank buf_a / buf_b
  parameter int CDEPTH  = 128,       // so tu moi bank buf_c
  parameter int OVL_EN  = 1,
  parameter int VERSION = 1,
  parameter int ADW     = 7,
  parameter int CDW     = 7
) (
  input  logic                  clk,
  input  logic                  rst,
  // ---------------- AXI4-Lite ----------------
  input  logic [13:0]           awaddr,
  input  logic                  awvalid,
  output logic                  awready,
  input  logic [31:0]           wdata,
  input  logic [3:0]            wstrb,
  input  logic                  wvalid,
  output logic                  wready,
  output logic [1:0]            bresp,
  output logic                  bvalid,
  input  logic                  bready,
  input  logic [13:0]           araddr,
  input  logic                  arvalid,
  output logic                  arready,
  output logic [31:0]           rdata,
  output logic [1:0]            rresp,
  output logic                  rvalid,
  input  logic                  rready,
  // ---------------- toi loi ----------------
  output logic                  start_p,
  output logic                  soft_rst_p,
  output logic                  post_en,
  output logic                  relu_en,
  output logic                  ovl_req,
  output logic [15:0]           cfg_k,
  output logic [15:0]           cfg_t,
  output logic [15:0]           b_base,
  output logic [16:0]           m0,
  output logic [4:0]            shift,
  output logic [N-1:0][23:0]    bias,
  input  logic                  busy,
  input  logic                  done_flag,
  input  logic                  err_flag,
  input  logic [31:0]           cycles,
  // ---------------- bo dem ----------------
  output logic [N-1:0][3:0]     a_we,
  output logic [N-1:0][3:0]     b_we,
  output logic [ADW-1:0]        buf_waddr,
  output logic [31:0]           buf_wdata,
  output logic [CDW-1:0]        c_raddr,
  input  logic [N-1:0][31:0]    c_rdata
);

  localparam logic [1:0] RESP_OKAY   = 2'b00;
  localparam logic [1:0] RESP_SLVERR = 2'b10;

  // chi so thanh ghi (aw_addr[7:2]) trong vung CSR
  localparam logic [5:0] R_CTRL   = 6'h00;
  localparam logic [5:0] R_STATUS = 6'h01;
  localparam logic [5:0] R_K      = 6'h02;
  localparam logic [5:0] R_T      = 6'h03;
  localparam logic [5:0] R_BBASE  = 6'h04;
  localparam logic [5:0] R_M0     = 6'h05;
  localparam logic [5:0] R_SHIFT  = 6'h06;
  localparam logic [5:0] R_CYCLES = 6'h07;
  localparam logic [5:0] R_PARAMS = 6'h08;

  // ghep byte theo WSTRB
  function automatic logic [31:0] wmerge(input logic [31:0] old_v,
                                         input logic [31:0] new_v,
                                         input logic [3:0]  strb);
    logic [31:0] r;
    for (int b = 0; b < 4; b++)
      r[8*b +: 8] = strb[b] ? new_v[8*b +: 8] : old_v[8*b +: 8];
    return r;
  endfunction

  // ---------------- thanh ghi cau hinh ----------------
  logic [31:0] r_k, r_t, r_bbase, r_m0, r_shift;
  logic [31:0] r_bias [N];
  logic        r_post, r_relu, r_ovl;

  assign cfg_k   = r_k[15:0];
  assign cfg_t   = r_t[15:0];
  assign b_base  = r_bbase[15:0];
  assign m0      = r_m0[16:0];
  assign shift   = r_shift[4:0];
  assign post_en = r_post;
  assign relu_en = r_relu;
  assign ovl_req = r_ovl;
  always_comb begin
    for (int j = 0; j < N; j++) bias[j] = r_bias[j][23:0];
  end

  // =========================================================================
  // Kenh ghi
  // =========================================================================
  logic        aw_full, w_full;
  logic [13:0] aw_addr;
  logic [31:0] w_data;
  logic [3:0]  w_strb;

  assign awready = !aw_full;
  assign wready  = !w_full;

  logic do_write;
  assign do_write = aw_full && w_full && !bvalid;

  logic [1:0] w_region;
  logic [3:0] w_page;        // aw_addr[11:8] trong vung CSR
  logic [5:0] w_idx;         // aw_addr[7:2]
  logic [2:0] w_bank;        // aw_addr[11:9] trong cua so bo dem
  logic [6:0] w_word;        // aw_addr[8:2]
  assign w_region = aw_addr[13:12];
  assign w_page   = aw_addr[11:8];
  assign w_idx    = aw_addr[7:2];
  assign w_bank   = aw_addr[11:9];
  assign w_word   = aw_addr[8:2];

  logic w_win_ok;            // bank va tu ton tai
  assign w_win_ok = (32'(w_bank) < 32'(N)) && (32'(w_word) < 32'(ADEPTH));

  // ma loi cua giao dich ghi dang xu ly
  logic wr_err;
  always_comb begin
    wr_err = 1'b1;
    case (w_region)
      2'd0: begin
        if (w_page == 4'h0) begin
          case (w_idx)
            R_CTRL:                                 wr_err = 1'b0;
            R_K, R_T, R_BBASE, R_M0, R_SHIFT:       wr_err = busy;
            default:                                wr_err = 1'b1;  // chi doc / khong ton tai
          endcase
        end else if (w_page == 4'h1 && 32'(w_idx) < 32'(N)) begin
          wr_err = busy;
        end
      end
      2'd1, 2'd2: wr_err = !w_win_ok || busy;
      default:    wr_err = 1'b1;                                     // C_WIN chi doc
    endcase
  end

  // cong ghi bo dem (to hop tu thanh ghi -> dung truoc canh clock ghi)
  always_comb begin
    for (int i = 0; i < N; i++) begin
      a_we[i] = (do_write && !busy && w_region == 2'd1 && w_win_ok && 32'(w_bank) == 32'(i)) ? w_strb : 4'b0000;
      b_we[i] = (do_write && !busy && w_region == 2'd2 && w_win_ok && 32'(w_bank) == 32'(i)) ? w_strb : 4'b0000;
    end
  end
  assign buf_waddr = w_word[ADW-1:0];
  assign buf_wdata = w_data;

  always_ff @(posedge clk) begin
    if (rst) begin
      aw_full    <= 1'b0;
      w_full     <= 1'b0;
      bvalid     <= 1'b0;
      bresp      <= RESP_OKAY;
      start_p    <= 1'b0;
      soft_rst_p <= 1'b0;
      r_k        <= 32'd1;
      r_t        <= 32'd1;
      r_bbase    <= 32'd0;
      r_m0       <= 32'd1;
      r_shift    <= 32'd0;
      r_post     <= 1'b0;
      r_relu     <= 1'b0;
      r_ovl      <= 1'b0;
      for (int j = 0; j < N; j++) r_bias[j] <= 32'd0;
    end else begin
      start_p    <= 1'b0;
      soft_rst_p <= 1'b0;

      if (awvalid && awready) begin
        aw_full <= 1'b1;
        aw_addr <= awaddr;
      end
      if (wvalid && wready) begin
        w_full <= 1'b1;
        w_data <= wdata;
        w_strb <= wstrb;
      end
      if (bvalid && bready)
        bvalid <= 1'b0;

      if (do_write) begin
        aw_full <= 1'b0;
        w_full  <= 1'b0;
        bvalid  <= 1'b1;
        bresp   <= wr_err ? RESP_SLVERR : RESP_OKAY;

        if (w_region == 2'd0 && w_page == 4'h0) begin
          case (w_idx)
            R_CTRL: begin
              soft_rst_p <= w_strb[0] & w_data[1];
              if (!busy && w_strb[0]) begin
                start_p <= w_data[0];
                r_post  <= w_data[2];
                r_relu  <= w_data[3];
                r_ovl   <= w_data[4];
              end
            end
            R_K:     if (!busy) r_k     <= wmerge(r_k,     w_data, w_strb);
            R_T:     if (!busy) r_t     <= wmerge(r_t,     w_data, w_strb);
            R_BBASE: if (!busy) r_bbase <= wmerge(r_bbase, w_data, w_strb);
            R_M0:    if (!busy) r_m0    <= wmerge(r_m0,    w_data, w_strb);
            R_SHIFT: if (!busy) r_shift <= wmerge(r_shift, w_data, w_strb);
            default: ;
          endcase
        end
        if (w_region == 2'd0 && w_page == 4'h1 && !busy) begin
          for (int j = 0; j < N; j++)
            if (32'(w_idx) == 32'(j))
              r_bias[j] <= wmerge(r_bias[j], w_data, w_strb);
        end
      end
    end
  end

  // =========================================================================
  // Kenh doc
  // =========================================================================
  logic        ar_busy, rd_ph;
  logic [13:0] ar_addr;

  assign arready = !ar_busy && !rvalid;
  assign c_raddr = ar_addr[CDW+1:2];

  logic [1:0] r_region;
  logic [3:0] r_page;
  logic [5:0] r_idx;
  logic [2:0] r_bank;
  logic [6:0] r_word;
  assign r_region = ar_addr[13:12];
  assign r_page   = ar_addr[11:8];
  assign r_idx    = ar_addr[7:2];
  assign r_bank   = ar_addr[11:9];
  assign r_word   = ar_addr[8:2];

  logic [31:0] rd_val;
  logic        rd_err;
  always_comb begin
    rd_val = 32'd0;
    rd_err = 1'b1;
    case (r_region)
      2'd0: begin
        if (r_page == 4'h0) begin
          rd_err = 1'b0;
          case (r_idx)
            R_CTRL:   rd_val = {27'd0, r_ovl, r_relu, r_post, 2'b00};
            R_STATUS: rd_val = {29'd0, err_flag, done_flag, busy};
            R_K:      rd_val = {16'd0, r_k[15:0]};
            R_T:      rd_val = {16'd0, r_t[15:0]};
            R_BBASE:  rd_val = {16'd0, r_bbase[15:0]};
            R_M0:     rd_val = {15'd0, r_m0[16:0]};
            R_SHIFT:  rd_val = {27'd0, r_shift[4:0]};
            R_CYCLES: rd_val = cycles;
            R_PARAMS: rd_val = {8'(VERSION), 3'd0, (OVL_EN != 0), 12'(KMAX), 8'(N)};
            default:  rd_err = 1'b1;
          endcase
        end else if (r_page == 4'h1 && 32'(r_idx) < 32'(N)) begin
          rd_err = 1'b0;
          for (int j = 0; j < N; j++)
            if (32'(r_idx) == 32'(j))
              rd_val = {{8{r_bias[j][23]}}, r_bias[j][23:0]};
        end
      end
      2'd3: begin
        if ((32'(r_bank) < 32'(N)) && (32'(r_word) < 32'(CDEPTH))) begin
          rd_err = 1'b0;
          for (int i = 0; i < N; i++)
            if (32'(r_bank) == 32'(i))
              rd_val = c_rdata[i];
        end
      end
      default: ;                                                     // A_WIN, B_WIN chi ghi
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      ar_busy <= 1'b0;
      rd_ph   <= 1'b0;
      rvalid  <= 1'b0;
      rresp   <= RESP_OKAY;
      rdata   <= 32'd0;
    end else begin
      if (arvalid && arready) begin
        ar_busy <= 1'b1;
        ar_addr <= araddr;
        rd_ph   <= 1'b0;
      end else if (ar_busy) begin
        if (!rd_ph) begin
          rd_ph <= 1'b1;                       // bank buf_c dang doc (tre 1 chu ky)
        end else begin
          rdata   <= rd_val;
          rresp   <= rd_err ? RESP_SLVERR : RESP_OKAY;
          rvalid  <= 1'b1;
          ar_busy <= 1'b0;
        end
      end
      if (rvalid && rready)
        rvalid <= 1'b0;
    end
  end

`ifndef SYNTHESIS
  initial begin
    if (ADEPTH > 128 || CDEPTH > 128) $fatal(1, "axi_lite_if: moi bank toi da 128 tu (cua so 0x200 byte)");
    if (N > 8)                        $fatal(1, "axi_lite_if: toi da 8 bank");
  end
`endif

endmodule
