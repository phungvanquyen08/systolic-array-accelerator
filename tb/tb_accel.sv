// =============================================================================
// tb_accel.sv - Kiem thu muc IP: systolic_accel_top qua AXI4-Lite
//
//   * BFM AXI4-Lite: thu tu AW/W va do tre VALID/READY ngau nhien (AXI-04),
//     kiem tra tra loi tung giao dich.
//   * Monitor giao thuc (SVA + bo dem): BVALID/RVALID va du lieu giu on dinh toi
//     khi bat tay; khong co B truoc khi nhan du AW, W; khong co R thua.
//   * Chay toan bo vector golden vec/N<n>/case_XXX.hex (ARR, OVL, PP, EDGE, RAND):
//     nap cau hinh, bias, buf_a, buf_b qua AXI; START; doi DONE bang cach doc
//     STATUS (nhu firmware); so CYCLES voi cong thuc; so buf_c tung bit.
//   * Ca truc tiep: CSR doc/ghi va WSTRB (AXI-01), tham so sai va dia chi sai
//     (AXI-03), ghi va START khi dang ban, SOFT_RST giua chung, hai START lien
//     tiep khong reset (ARR-04) (AXI-05).
//   * Sau SOFT_RST (o ca 10 va ca PRED dau tien, dung INT8 co BIAS): chay lai ca
//     vua chay, chi ghi lai K, T, B_BASE (do test_soft_reset da doi), KHONG nap lai
//     QUANT_M0, QUANT_SHIFT, BIAS, buf_a, buf_b; ket qua dung golden chung to
//     SOFT_RST giu cau hinh va noi dung bo dem.
//
//   Tham so / plusarg:
//     N (tham so)         kich thuoc mang, phai khop thu muc vector
//     +VEC=<thu muc>      mac dinh vec/N<N>
//     hat giong ngau nhien: tuy chon xsim -sv_seed <so>
//     +FAST               tat do tre ngau nhien (chay nhanh hon)
// =============================================================================
`timescale 1ns / 1ps

module tb_accel;
  parameter int N    = 4;

  localparam int KMAX   = 512;
  localparam int ADEPTH = 128;
  localparam int CDEPTH = 128;
  localparam int HDR    = 32;
  localparam int VLEN   = HDR + N * ADEPTH * 2 + N * CDEPTH;
  localparam int CWPR   = (N + 3) / 4;

  localparam logic [1:0] OKAY = 2'b00, SLVERR = 2'b10;
  localparam logic [13:0] A_CTRL = 14'h000, A_STATUS = 14'h004, A_K = 14'h008, A_T = 14'h00C,
                          A_BBASE = 14'h010, A_M0 = 14'h014, A_SHIFT = 14'h018, A_CYCLES = 14'h01C,
                          A_PARAMS = 14'h020, A_BIAS = 14'h100, A_AWIN = 14'h1000, A_BWIN = 14'h2000,
                          A_CWIN = 14'h3000;

  // ---------------- clock, reset, AXI ----------------
  logic clk = 1'b0;
  always #5 clk = ~clk;                       // 100 MHz

  logic        aresetn;
  logic [13:0] awaddr;  logic awvalid; logic awready;
  logic [31:0] wdata;   logic [3:0] wstrb; logic wvalid; logic wready;
  logic [1:0]  bresp;   logic bvalid;  logic bready;
  logic [13:0] araddr;  logic arvalid; logic arready;
  logic [31:0] rdata;   logic [1:0] rresp; logic rvalid; logic rready;

  systolic_accel_top #(.N(N), .KMAX(KMAX), .CDEPTH(CDEPTH), .OVL_EN(1)) dut (
    .s_axi_aclk(clk), .s_axi_aresetn(aresetn),
    .s_axi_awaddr(awaddr), .s_axi_awprot(3'b000), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
    .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
    .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
    .s_axi_araddr(araddr), .s_axi_arprot(3'b000), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
    .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
  );

  // ---------------- dem loi ----------------
  int n_err = 0;
  function automatic void fail(string msg);
    n_err++;
    if (n_err <= 40) $display("[%0t] FAIL: %s", $time, msg);
  endfunction

  // =========================================================================
  // Monitor giao thuc (lay mau o canh len, gia tri truoc canh)
  // =========================================================================
  int unsigned aw_hs = 0, w_hs = 0, b_hs = 0, ar_hs = 0, r_hs = 0;
  always @(posedge clk) begin
    if (aresetn) begin
      // kiem tra truoc (so bat tay AW/W da hoan tat o cac canh truoc), roi moi dem
      if (bvalid && (b_hs >= aw_hs || b_hs >= w_hs)) fail("BVALID khi chua nhan du AW va W");
      if (rvalid && (r_hs >= ar_hs))                 fail("RVALID khong co AR tuong ung");
      if (awvalid && awready) aw_hs++;
      if (wvalid  && wready)  w_hs++;
      if (bvalid  && bready)  b_hs++;
      if (arvalid && arready) ar_hs++;
      if (rvalid  && rready)  r_hs++;
    end
  end

  a_b_hold: assert property (@(posedge clk) disable iff (!aresetn)
              (bvalid && !bready) |=> (bvalid && $stable(bresp)))
    else fail("BVALID/BRESP doi truoc khi bat tay");
  a_r_hold: assert property (@(posedge clk) disable iff (!aresetn)
              (rvalid && !rready) |=> (rvalid && $stable(rdata) && $stable(rresp)))
    else fail("RVALID/RDATA/RRESP doi truoc khi bat tay");
  a_no_x:   assert property (@(posedge clk) disable iff (!aresetn)
              !$isunknown({awready, wready, bvalid, arready, rvalid}))
    else fail("tin hieu bat tay AXI co X");

  // =========================================================================
  // BFM AXI4-Lite (dat tin hieu o canh xuong; bat tay xay ra o canh len ke tiep)
  // =========================================================================
  bit use_delay = 1'b1;
  int unsigned n_wr = 0, n_rd = 0, n_slverr = 0;

  function automatic int rdelay();
    if (!use_delay) return 0;
    return ($urandom_range(0, 9) < 6) ? $urandom_range(0, 3) : 0;
  endfunction

  task automatic axi_write(input logic [13:0] addr, input logic [31:0] data,
                           input logic [3:0] strb = 4'hF, input int expect_resp = OKAY);
    int  c = 0, aw_d, w_d, b_at = -1;
    bit  aw_done = 0, w_done = 0;
    logic [1:0] resp;
    aw_d = rdelay(); w_d = rdelay();
    forever begin
      @(negedge clk);
      awvalid = !aw_done && (c >= aw_d);
      awaddr  = awvalid ? addr : 14'($urandom);
      wvalid  = !w_done && (c >= w_d);
      wdata   = wvalid ? data : $urandom;
      wstrb   = wvalid ? strb : 4'($urandom);
      if (aw_done && w_done && b_at < 0) b_at = c + rdelay();
      bready  = (b_at >= 0) && (c >= b_at);
      // bat tay o canh len sap toi
      if (awvalid && awready) aw_done = 1;
      if (wvalid  && wready)  w_done  = 1;
      if (bvalid && bready) begin
        resp = bresp;
        break;
      end
      c++;
      if (c > 500) begin fail($sformatf("treo kenh ghi tai 0x%04h", addr)); break; end
    end
    @(negedge clk);
    awvalid = 0; wvalid = 0; bready = 0;
    n_wr++;
    if (resp == SLVERR) n_slverr++;
    if (expect_resp >= 0 && resp !== 2'(expect_resp))
      fail($sformatf("ghi 0x%04h = 0x%08h: BRESP = %0d, mong doi %0d", addr, data, resp, expect_resp));
  endtask

  task automatic axi_read(input logic [13:0] addr, output logic [31:0] data,
                          input int expect_resp = OKAY);
    int  c = 0, ar_d, r_at = -1;
    bit  ar_done = 0;
    logic [1:0] resp;
    ar_d = rdelay();
    forever begin
      @(negedge clk);
      arvalid = !ar_done && (c >= ar_d);
      araddr  = arvalid ? addr : 14'($urandom);
      if (rvalid && r_at < 0) r_at = c + rdelay();
      rready  = (r_at >= 0) && (c >= r_at);
      if (arvalid && arready) ar_done = 1;
      if (rvalid && rready) begin
        data = rdata;
        resp = rresp;
        break;
      end
      c++;
      if (c > 500) begin fail($sformatf("treo kenh doc tai 0x%04h", addr)); data = 'x; break; end
    end
    @(negedge clk);
    arvalid = 0; rready = 0;
    n_rd++;
    if (resp == SLVERR) n_slverr++;
    if (expect_resp >= 0 && resp !== 2'(expect_resp))
      fail($sformatf("doc 0x%04h: RRESP = %0d, mong doi %0d", addr, resp, expect_resp));
  endtask

  task automatic idle(int n);
    repeat (n) @(negedge clk);
  endtask

  // =========================================================================
  // Mot ca vector
  // =========================================================================
  logic [31:0] vec [VLEN];
  int n_case = 0, n_pass = 0;
  int cov_seq = 0, cov_ovl = 0, cov_post = 0, cov_relu = 0, cov_kltn = 0, cov_reuse_b = 0,
      cov_unaligned = 0, cov_multi = 0;

  // reload = 0: chi ghi K, T, B_BASE; khong ghi M0, SHIFT, BIAS, buf_a, buf_b
  task automatic run_case(int idx, bit stress, bit reload = 1'b1);
    int k, t, ovl, post, relu, m0, sh, bbase, exp_cyc, write_b, a_words, b_w0, b_w1, c_words;
    logic [31:0] st, val, mask, expv, kk;
    int bad = 0, polls = 0;
    bit tried = 0;
    k = vec[1]; t = vec[2]; ovl = vec[3]; post = vec[4]; relu = vec[5]; m0 = vec[6]; sh = vec[7];
    bbase = vec[8]; exp_cyc = vec[9]; write_b = vec[11]; a_words = vec[12]; b_w0 = vec[13];
    b_w1 = vec[14]; c_words = vec[15];
    if (vec[0] !== 32'h5A5A0001 || int'(vec[16]) != idx) begin
      fail($sformatf("tep vector ca %0d hong", idx));
      return;
    end
    if (reload) begin
      cov_seq += !ovl; cov_ovl += ovl; cov_post += post; cov_relu += post && relu;
      cov_kltn += (k < N); cov_reuse_b += !write_b; cov_unaligned += (bbase % 4 != 0); cov_multi += (t > 1);
    end

    axi_write(A_K, k);
    axi_write(A_T, t);
    axi_write(A_BBASE, bbase);
    if (reload) begin
      axi_write(A_M0, m0);
      axi_write(A_SHIFT, sh);
      for (int j = 0; j < N; j++) axi_write(A_BIAS + 14'(4 * j), vec[24 + j]);
      for (int i = 0; i < N; i++)
        for (int w = 0; w < a_words; w++)
          axi_write(A_AWIN + 14'(16'h200 * i + 4 * w), vec[HDR + i * ADEPTH + w]);
      if (write_b)
        for (int j = 0; j < N; j++)
          for (int w = b_w0; w < b_w1; w++)
            axi_write(A_BWIN + 14'(16'h200 * j + 4 * w), vec[HDR + N * ADEPTH + j * ADEPTH + w]);
    end

    axi_write(A_CTRL, 32'(1 | (post << 2) | (relu << 3) | (ovl << 4)));

    // doi DONE (doc STATUS nhu firmware); khi dang ban thu cac thao tac phai bi tu choi
    forever begin
      axi_read(A_STATUS, st);
      if (st[1]) break;
      if (st[2]) begin fail($sformatf("ca %0d: ERR bat ngoai mong doi", idx)); return; end
      if (stress && exp_cyc >= 200 && st[0] && !tried) begin
        tried = 1;
        axi_write(A_K, 7, 4'hF, SLVERR);                                // ghi cau hinh khi ban
        axi_write(A_AWIN, 32'hDEADBEEF, 4'hF, SLVERR);                  // ghi bo dem khi ban
        axi_write(A_CTRL, 32'(1 | (post << 2) | (relu << 3) | (ovl << 4)));   // START khi ban: bo qua
        axi_read(A_K, kk);
        if (kk != k) fail($sformatf("ca %0d: CFG_K bi ghi de khi ban (%0d)", idx, kk));
      end
      polls++;
      if (polls > 20000) begin fail($sformatf("ca %0d: khong thay DONE", idx)); return; end
    end
    if (st[0] || st[2]) fail($sformatf("ca %0d: STATUS = 0x%0h khi DONE", idx, st));

    axi_read(A_CYCLES, val);
    if (val != exp_cyc) fail($sformatf("ca %0d: CYCLES = %0d, mong doi %0d", idx, val, exp_cyc));

    for (int i = 0; i < N; i++) begin
      for (int w = 0; w < c_words; w++) begin
        axi_read(A_CWIN + 14'(16'h200 * i + 4 * w), val);
        mask = '0;
        if (post) begin
          for (int lane = 0; lane < 4; lane++)
            if ((w % CWPR) * 4 + lane < N) mask[8*lane +: 8] = 8'hFF;
        end else begin
          mask = 32'hFFFF_FFFF;
        end
        expv = vec[HDR + 2 * N * ADEPTH + i * CDEPTH + w];
        if ((val & mask) !== (expv & mask)) begin
          if (bad < 5)
            fail($sformatf("ca %0d: C bank %0d tu %0d = 0x%08h, mong doi 0x%08h (mask 0x%08h)",
                           idx, i, w, val, expv, mask));
          bad++;
        end
      end
    end
    if (reload) begin                       // lan chay lai chi bao loi qua fail()
      n_case++;
      if (bad == 0) n_pass++;
    end
  endtask

  // =========================================================================
  // Ca truc tiep
  // =========================================================================
  task automatic test_csr();
    logic [31:0] p, p2, v, got, expv;
    logic [13:0] addrs [5] = '{A_K, A_T, A_BBASE, A_M0, A_SHIFT};
    logic [31:0] masks [5] = '{32'hFFFF, 32'hFFFF, 32'hFFFF, 32'h1FFFF, 32'h1F};
    axi_read(A_PARAMS, p);
    if (p !== {8'd1, 3'd0, 1'b1, 12'(KMAX), 8'(N)}) fail($sformatf("PARAMS = 0x%08h", p));
    foreach (addrs[x]) begin
      repeat (3) begin
        v = $urandom;
        axi_write(addrs[x], v);
        axi_read(addrs[x], got);
        if (got !== (v & masks[x])) fail($sformatf("CSR 0x%03h: doc 0x%0h, mong doi 0x%0h", addrs[x], got, v & masks[x]));
      end
      axi_write(addrs[x], 0);
      axi_write(addrs[x], 32'hA5A5A5A5, 4'b0010);                  // chi ghi byte 1
      axi_read(addrs[x], got);
      if (got !== (32'h0000A500 & masks[x])) fail($sformatf("CSR 0x%03h WSTRB: 0x%0h", addrs[x], got));
    end
    for (int j = 0; j < N; j++) begin
      v = $urandom;
      axi_write(A_BIAS + 14'(4 * j), v);
      axi_read(A_BIAS + 14'(4 * j), got);
      expv = {{8{v[23]}}, v[23:0]};
      if (got !== expv) fail($sformatf("BIAS[%0d] = 0x%08h, mong doi 0x%08h", j, got, expv));
    end
    axi_write(A_CTRL, 32'b11100);                                     // chi bit cau hinh
    axi_read(A_CTRL, got);
    if (got !== 32'b11100) fail($sformatf("CTRL doc ve 0x%0h", got));
    axi_write(A_CTRL, 0);
    // chi doc / khong ton tai -> SLVERR
    axi_write(A_STATUS, 32'h12345678, 4'hF, SLVERR);
    axi_write(A_CYCLES, 32'h12345678, 4'hF, SLVERR);
    axi_write(A_PARAMS, 32'h12345678, 4'hF, SLVERR);
    axi_write(14'h024,  32'h12345678, 4'hF, SLVERR);
    axi_write(14'h0FC,  32'h12345678, 4'hF, SLVERR);
    axi_write(14'h0800, 32'h12345678, 4'hF, SLVERR);
    axi_write(A_CWIN,   32'h12345678, 4'hF, SLVERR);
    axi_read(14'h024, got, SLVERR);
    axi_read(14'h0FC, got, SLVERR);
    axi_read(14'h0800, got, SLVERR);
    axi_read(A_AWIN, got, SLVERR);
    axi_read(A_BWIN + 4, got, SLVERR);
    axi_write(A_BIAS + 14'(4 * N), 1, 4'hF, SLVERR);
    axi_read(A_BIAS + 14'(4 * N), got, SLVERR);
    if (N < 8) begin
      axi_write(A_AWIN + 14'(16'h200 * N), 1, 4'hF, SLVERR);
      axi_write(A_BWIN + 14'(16'h200 * N), 1, 4'hF, SLVERR);
      axi_read(A_CWIN + 14'(16'h200 * N), got, SLVERR);
    end
    axi_read(A_PARAMS, p2);
    if (p2 !== p) fail("PARAMS bi thay doi sau khi ghi");
  endtask

  task automatic expect_err(int k, int t, int bb, int post);
    logic [31:0] st;
    axi_write(A_K, k);
    axi_write(A_T, t);
    axi_write(A_BBASE, bb);
    axi_write(A_CTRL, 32'(1 | (post << 2)));
    idle(2);
    axi_read(A_STATUS, st);
    if (st !== 32'b100)
      fail($sformatf("tham so sai K=%0d T=%0d B_BASE=%0d post=%0d: STATUS = 0x%0h (mong doi ERR)", k, t, bb, post, st));
  endtask

  task automatic test_param_err();
    logic [31:0] st;
    expect_err(0, 1, 0, 0);                    // K = 0
    expect_err(513, 1, 0, 0);                  // K > KMAX
    expect_err(1, 0, 0, 0);                    // T = 0
    expect_err(100, 6, 0, 0);                  // T*K > KMAX
    expect_err(10, 1, 503, 0);                 // B_BASE + K > KMAX
    expect_err(1, 128 / N + 1, 0, 0);          // buf_c INT32 day
    expect_err(1, 128 / CWPR + 1, 0, 1);       // buf_c INT8 day
    // START hop le xoa ERR
    axi_write(A_K, 4);
    axi_write(A_T, 1);
    axi_write(A_BBASE, 0);
    axi_write(A_CTRL, 1);
    repeat (100) begin
      axi_read(A_STATUS, st);
      if (st[1]) break;
    end
    if (st !== 32'b010) fail($sformatf("sau START hop le: STATUS = 0x%0h", st));
  endtask

  task automatic test_soft_reset();
    logic [31:0] st, k;
    axi_write(A_K, 512);
    axi_write(A_T, 1);
    axi_write(A_BBASE, 0);
    axi_write(A_CTRL, 1);
    idle(60);
    axi_read(A_STATUS, st);
    if (st !== 32'b001) fail($sformatf("truoc SOFT_RST: STATUS = 0x%0h", st));
    axi_write(A_CTRL, 32'b10);
    idle(2);
    axi_read(A_STATUS, st);
    if (st !== 32'b000) fail($sformatf("sau SOFT_RST: STATUS = 0x%0h", st));
    axi_read(A_K, k);
    if (k !== 32'd512) fail("SOFT_RST xoa cau hinh");
  endtask

  // =========================================================================
  // Trinh tu chinh
  // =========================================================================
  initial begin : main
    string dir;
    int count;
    bit sr_pred;                             // da kiem tra SOFT_RST o ca PRED dau tien
    logic [31:0] cnt_mem [1];
    string cnt_name;

    sr_pred = 1'b0;
    // Hat giong ngau nhien: dat bang tuy chon xsim -sv_seed <so>
    // (XSim 2022.2 khong ho tro $urandom(seed) de dat hat giong).
    if (!$value$plusargs("VEC=%s", dir)) dir = $sformatf("vec/N%0d", N);

    aresetn = 1'b0;
    awvalid = 0; wvalid = 0; bready = 0; arvalid = 0; rready = 0;
    awaddr = 0; wdata = 0; wstrb = 0; araddr = 0;
    idle(5);
    aresetn = 1'b1;
    idle(2);

    test_csr();
    test_param_err();

    // XSim 2022.2 khong nhan toan tu ghep chuoi {..} lam ten tep cua $readmemh
    // (bao "File referenced ... cannot be opened" voi ten rong) -> dung bien chuoi.
    cnt_name = $sformatf("%s/count.hex", dir);
    $readmemh(cnt_name, cnt_mem);
    count = cnt_mem[0];
    if (count <= 0 || count > 999) begin
      $display("FAIL: khong doc duoc %s/count.hex", dir);
      $finish;
    end
    for (int idx = 0; idx < count; idx++) begin
      $readmemh($sformatf("%s/case_%03d.hex", dir, idx), vec);
      use_delay = $test$plusargs("FAST") ? 1'b0 : ($urandom_range(0, 9) >= 7);
      run_case(idx, (idx % 5) == 2);
      if (idx == 10 || (!sr_pred && vec[17] == 32'd6)) begin
        if (vec[17] == 32'd6) sr_pred = 1'b1;
        test_soft_reset();
        run_case(idx, 1'b0, 1'b0);           // cau hinh, BIAS, bo dem phai con nguyen
      end
    end
    use_delay = 1'b1;

    $display("==== tb_accel N=%0d: %0d/%0d ca dung; %0d ghi, %0d doc AXI, %0d SLVERR; %0d loi ====",
             N, n_pass, n_case, n_wr, n_rd, n_slverr, n_err);
    $display("     do phu: SEQ %0d, OVL %0d, POST %0d, ReLU %0d, K<N %0d, nhieu tile %0d, dung lai B %0d, B_BASE le %0d",
             cov_seq, cov_ovl, cov_post, cov_relu, cov_kltn, cov_multi, cov_reuse_b, cov_unaligned);
    if (n_err == 0 && n_pass == count) $display("TEST PASSED");
    else                               $display("TEST FAILED");
    $finish;
  end

  // chot an toan
  initial begin
    #200ms;
    $display("FAIL: het thoi gian mo phong");
    $display("TEST FAILED");
    $finish;
  end

endmodule
