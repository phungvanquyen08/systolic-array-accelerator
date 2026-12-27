// =============================================================================
// tb_wave.sv - Testbench ngan de xem dang song (N = 4)
//
//   Khong thay the tb_accel (kiem thu day du); muc dich la mot lan chay ngan,
//   du lieu de doc tren dang song, gom ba phan:
//     (1) Che do SEQ: K = 9, T = 3 tile
//     (2) Che do OVL: cung du lieu, K = 9, T = 3 tile
//     (3) Mot giao dich ghi va mot giao dich doc AXI4-Lite co do tre
//
//   Du lieu (POST_EN = 0, ket qua INT32):
//     A[t][i][k] = k + 1 + 10 i + 40 t     (tile t, hang i, phan tu k; 1..119)
//     B[k][j]    = j + 1                   (cot j)
//     => C[t][i][j] = (j + 1) (45 + 90 i + 360 t)
//     PE(0,0) tile 0 cong don 1, 3, 6, 10, 15, 21, 28, 36, 45.
//
//   So chu ky mong doi (mo hinh chu ky, L_FIX = 8):
//     SEQ: T (K + 2N - 2 + 8)          = 3 * 23     = 69
//     OVL: (T - 1) max(K, N) + K + 2N - 2 + 8 = 18 + 23 = 41
//
//   Testbench tu kiem tra CYCLES va 48 gia tri ket qua cua moi che do, in
//   "TEST PASSED" neu dung, va in thoi diem (ns) cua START, DONE va giao dich AXI
//   de biet can phong to doan nao tren cua so dang song.
//   Cac tin hieu tham do (probe) o muc tb_wave dat ten de doc, lay tu ben trong
//   dut qua tham chieu phan cap; chung khong anh huong mach.
// =============================================================================
`timescale 1ns / 1ps

module tb_wave;
  localparam int N = 4, K = 9, T = 3;
  localparam int CYC_SEQ = T * (K + 2 * N - 2 + 8);                          // 69
  localparam int CYC_OVL = (T - 1) * ((K > N) ? K : N) + K + 2 * N - 2 + 8;  // 41

  localparam logic [13:0] A_CTRL = 14'h000, A_STATUS = 14'h004, A_K = 14'h008, A_T = 14'h00C,
                          A_BBASE = 14'h010, A_M0 = 14'h014, A_CYCLES = 14'h01C,
                          A_AWIN = 14'h1000, A_BWIN = 14'h2000, A_CWIN = 14'h3000;

  // ---------------- clock, reset, AXI ----------------
  logic clk = 1'b0;
  always #5 clk = ~clk;                       // 100 MHz

  logic        aresetn;
  logic [13:0] awaddr;  logic awvalid; logic awready;
  logic [31:0] wdata;   logic [3:0] wstrb; logic wvalid; logic wready;
  logic [1:0]  bresp;   logic bvalid;  logic bready;
  logic [13:0] araddr;  logic arvalid; logic arready;
  logic [31:0] rdata;   logic [1:0] rresp; logic rvalid; logic rready;

  systolic_accel_top #(.N(N), .KMAX(512), .CDEPTH(128), .OVL_EN(1)) dut (
    .s_axi_aclk(clk), .s_axi_aresetn(aresetn),
    .s_axi_awaddr(awaddr), .s_axi_awprot(3'b000), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
    .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
    .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
    .s_axi_araddr(araddr), .s_axi_arprot(3'b000), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
    .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
  );

  // =========================================================================
  // Tin hieu tham do (chi de hien thi)
  // =========================================================================
  // dieu khien
  wire        start      = dut.start_p;
  wire        ovl        = dut.ovl_req;
  wire        busy       = dut.busy;
  wire        done_flag  = dut.done_flag;
  wire [31:0] cycles     = dut.cycles;
  wire        batch_start= dut.batch_start;
  wire        rd_en      = dut.rd_en;
  wire        rd_first   = dut.rd_first;
  wire        rd_last    = dut.rd_last;
  // bien trai cua mang: du lieu A va ba co cua tung hang (da co do tre skew)
  wire signed [7:0] a_w0 = dut.a_west[0], a_w1 = dut.a_west[1], a_w2 = dut.a_west[2], a_w3 = dut.a_west[3];
  wire v_w0 = dut.v_west[0],     v_w1 = dut.v_west[1],     v_w2 = dut.v_west[2],     v_w3 = dut.v_west[3];
  wire f_w0 = dut.first_west[0], f_w1 = dut.first_west[1], f_w2 = dut.first_west[2], f_w3 = dut.first_west[3];
  wire l_w0 = dut.last_west[0],  l_w1 = dut.last_west[1],  l_w2 = dut.last_west[2],  l_w3 = dut.last_west[3];
  // bien tren cua mang: du lieu B cua tung cot
  wire signed [7:0] b_n0 = dut.b_north[0], b_n1 = dut.b_north[1], b_n2 = dut.b_north[2], b_n3 = dut.b_north[3];
  // bo cong don cua PE(0,0) va PE(3,3)
  wire signed [31:0] acc00 = dut.acc[0][0];
  wire signed [31:0] acc33 = dut.acc[3][3];
  // acc_done cua 16 PE (dat ten dIJ = PE(I,J)); wave.tcl xep theo I + J -> bac thang cheo
  wire d00 = dut.done[0][0], d01 = dut.done[0][1], d02 = dut.done[0][2], d03 = dut.done[0][3];
  wire d10 = dut.done[1][0], d11 = dut.done[1][1], d12 = dut.done[1][2], d13 = dut.done[1][3];
  wire d20 = dut.done[2][0], d21 = dut.done[2][1], d22 = dut.done[2][2], d23 = dut.done[2][3];
  wire d30 = dut.done[3][0], d31 = dut.done[3][1], d32 = dut.done[3][2], d33 = dut.done[3][3];
  // ghi buf_c: co ghi cua tung hang, dia chi va du lieu cua hang 0
  wire        cwe0 = |dut.c_we[0], cwe1 = |dut.c_we[1], cwe2 = |dut.c_we[2], cwe3 = |dut.c_we[3];
  wire [6:0]  c_waddr0 = dut.c_waddr[0];
  wire signed [31:0] c_wdata0 = dut.c_wdata[0];

  // =========================================================================
  // BFM AXI4-Lite xac dinh (khong ngau nhien): dat tin hieu o canh xuong,
  // bat tay o canh len ke tiep. aw_d, w_d, b_d, r_d: so chu ky tre.
  // =========================================================================
  int n_err = 0;
  function automatic void fail(string msg);
    n_err++;
    $display("[%0t] FAIL: %s", $time, msg);
  endfunction

  task automatic axi_write(input logic [13:0] addr, input logic [31:0] data,
                           input int aw_d = 0, input int w_d = 0, input int b_d = 0);
    int c = 0, b_at = -1;
    bit aw_done = 0, w_done = 0;
    forever begin
      @(negedge clk);
      awvalid = !aw_done && (c >= aw_d);
      awaddr  = awvalid ? addr : 14'h0;
      wvalid  = !w_done && (c >= w_d);
      wdata   = wvalid ? data : 32'h0;
      wstrb   = wvalid ? 4'hF : 4'h0;
      if (aw_done && w_done && b_at < 0) b_at = c + b_d;
      bready  = (b_at >= 0) && (c >= b_at);
      if (awvalid && awready) aw_done = 1;
      if (wvalid  && wready)  w_done  = 1;
      if (bvalid && bready) begin
        if (bresp != 2'b00) fail($sformatf("ghi 0x%04h: BRESP = %0d", addr, bresp));
        break;
      end
      c++;
      if (c > 200) begin fail($sformatf("treo kenh ghi tai 0x%04h", addr)); break; end
    end
    @(negedge clk);
    awvalid = 0; awaddr = 0; wvalid = 0; wdata = 0; wstrb = 0; bready = 0;
  endtask

  task automatic axi_read(input logic [13:0] addr, output logic [31:0] data,
                          input int ar_d = 0, input int r_d = 0);
    int c = 0, r_at = -1;
    bit ar_done = 0;
    forever begin
      @(negedge clk);
      arvalid = !ar_done && (c >= ar_d);
      araddr  = arvalid ? addr : 14'h0;
      if (rvalid && r_at < 0) r_at = c + r_d;
      rready  = (r_at >= 0) && (c >= r_at);
      if (arvalid && arready) ar_done = 1;
      if (rvalid && rready) begin
        data = rdata;
        if (rresp != 2'b00) fail($sformatf("doc 0x%04h: RRESP = %0d", addr, rresp));
        break;
      end
      c++;
      if (c > 200) begin fail($sformatf("treo kenh doc tai 0x%04h", addr)); data = 'x; break; end
    end
    @(negedge clk);
    arvalid = 0; araddr = 0; rready = 0;
  endtask

  // =========================================================================
  // Du lieu va ket qua mong doi
  // =========================================================================
  function automatic int a_val(int t, int i, int k); return k + 1 + 10 * i + 40 * t; endfunction
  function automatic int b_val(int k, int j);        return j + 1;                   endfunction
  function automatic int c_ref(int t, int i, int j);
    int s = 0;
    for (int k = 0; k < K; k++) s += a_val(t, i, k) * b_val(k, j);
    return s;
  endfunction

  // byte thu p cua dong byte bank i trong buf_a: tile t = p / K, phan tu k = p % K
  function automatic logic [7:0] a_byte(int i, int p);
    if (p >= T * K) return 8'h00;
    return 8'(a_val(p / K, i, p % K));
  endfunction
  function automatic logic [7:0] b_byte(int j, int p);
    if (p >= K) return 8'h00;
    return 8'(b_val(p, j));
  endfunction

  // =========================================================================
  // Mot lan chay: START, doi DONE bang doc STATUS, kiem tra CYCLES va buf_c
  // =========================================================================
  task automatic run_batch(input string name, input bit ovl_m, input int exp_cyc);
    logic [31:0] st, val;
    int cyc;
    longint t_start, t_done;
    int polls = 0, bad = 0;
    t_start = $time;                                  // don vi ns (timescale 1ns)
    axi_write(A_CTRL, 32'(1 | (ovl_m << 4)));                // START, POST_EN = 0
    do begin
      axi_read(A_STATUS, st);
      polls++;
    end while (!st[1] && polls < 1000);
    t_done = $time;
    if (!st[1]) fail({name, ": khong thay DONE"});
    axi_read(A_CYCLES, val);
    cyc = val;
    if (val != exp_cyc) fail($sformatf("%s: CYCLES = %0d, mong doi %0d", name, val, exp_cyc));
    for (int t = 0; t < T; t++)
      for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) begin
          axi_read(A_CWIN + 14'(16'h200 * i + 4 * (t * N + j)), val);
          if ($signed(val) != c_ref(t, i, j)) begin
            bad++;
            if (bad <= 5) fail($sformatf("%s: C[t%0d][%0d][%0d] = %0d, mong doi %0d",
                                         name, t, i, j, $signed(val), c_ref(t, i, j)));
          end
        end
    $display("==== %s: START ghi luc %0d ns, thay DONE luc %0d ns, CYCLES = %0d (mong doi %0d), sai %0d/48 ====",
             name, t_start, t_done, cyc, exp_cyc, bad);
  endtask

  // =========================================================================
  // Kich ban
  // =========================================================================
  initial begin
    logic [31:0] v;
    longint t0;
    awvalid = 0; awaddr = 0; wvalid = 0; wdata = 0; wstrb = 0; bready = 0;
    arvalid = 0; araddr = 0; rready = 0;
    aresetn = 0;
    repeat (10) @(posedge clk);
    @(negedge clk) aresetn = 1;
    repeat (5) @(posedge clk);

    // cau hinh va nap du lieu (mot lan cho ca hai che do)
    axi_write(A_K, K);
    axi_write(A_T, T);
    axi_write(A_BBASE, 0);
    for (int i = 0; i < N; i++)
      for (int w = 0; w < (T * K + 3) / 4; w++)
        axi_write(A_AWIN + 14'(16'h200 * i + 4 * w),
                  {a_byte(i, 4 * w + 3), a_byte(i, 4 * w + 2), a_byte(i, 4 * w + 1), a_byte(i, 4 * w)});
    for (int j = 0; j < N; j++)
      for (int w = 0; w < (K + 3) / 4; w++)
        axi_write(A_BWIN + 14'(16'h200 * j + 4 * w),
                  {b_byte(j, 4 * w + 3), b_byte(j, 4 * w + 2), b_byte(j, 4 * w + 1), b_byte(j, 4 * w)});
    repeat (10) @(posedge clk);

    // (1) SEQ va (2) OVL, cung du lieu
    run_batch("SEQ", 1'b0, CYC_SEQ);
    repeat (20) @(posedge clk);
    run_batch("OVL", 1'b1, CYC_OVL);
    repeat (20) @(posedge clk);

    // (3) giao dich AXI minh hoa: W den sau AW 2 chu ky, BREADY tre 1 chu ky;
    //     doc lai voi RREADY tre 1 chu ky
    t0 = $time;
    axi_write(A_M0, 32'h0000_1234, 0, 2, 1);
    axi_read(A_M0, v, 0, 1);
    if (v != 32'h0000_1234) fail($sformatf("doc lai QUANT_M0 = 0x%08h", v));
    $display("==== AXI: ghi QUANT_M0 = 0x1234 roi doc lai, tu %0d ns toi %0d ns ====", t0, $time);
    repeat (10) @(posedge clk);

    if (n_err == 0) $display("==== TEST PASSED (tb_wave: SEQ %0d chu ky, OVL %0d chu ky) ====", CYC_SEQ, CYC_OVL);
    else            $display("==== TEST FAILED: %0d loi ====", n_err);
    $stop;
  end

endmodule
