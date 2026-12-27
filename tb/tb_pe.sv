// =============================================================================
// tb_pe.sv - Kiem thu muc 1: phan tu xu ly PE (ca PE-01 .. PE-04 va bo sung)
//
//   Mo hinh tham chieu doc lap: testbench ghi lai lich su dau vao o moi canh
//   clock, roi tinh gia tri mong doi cua acc_done / acc_q / dau ra chuyen tiep
//   tu lich su do (khong dung lai bat ky logic nao cua RTL).
//   Quy uoc: TB dat dau vao o canh xuong, kiem tra dau ra o canh xuong.
// =============================================================================
`timescale 1ns / 1ps

module tb_pe;
  localparam int DW = 8;
  localparam int AW = 32;
`ifdef PE_1STAGE
  localparam int LP = 1;                  // do tre PE (thi nghiem 3)
`else
  localparam int LP = 2;
`endif

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic                 rst;
  logic signed [DW-1:0] a_in, b_in;
  logic                 v_in, first_in, last_in;
  logic signed [DW-1:0] a_out, b_out;
  logic                 v_out, first_out, last_out;
  logic signed [AW-1:0] acc_q;
  logic                 acc_done;

  pe #(.DW(DW), .AW(AW)) dut (
    .clk(clk), .rst(rst),
    .a_in(a_in), .b_in(b_in), .v_in(v_in), .first_in(first_in), .last_in(last_in),
    .a_out(a_out), .b_out(b_out), .v_out(v_out), .first_out(first_out), .last_out(last_out),
    .acc_q(acc_q), .acc_done(acc_done)
  );

  // ---------------- lich su dau vao (lay mau o canh len) ----------------
  int             n_hist = 0;
  bit             h_v[$], h_f[$], h_l[$], h_rst[$];
  longint         h_a[$], h_b[$];

  always @(posedge clk) begin
    h_v.push_back(v_in);  h_f.push_back(first_in);  h_l.push_back(last_in);
    h_a.push_back(a_in);  h_b.push_back(b_in);      h_rst.push_back(rst);
    n_hist++;
  end

  // ---------------- kiem tra o canh xuong ----------------
  int n_err = 0, n_done = 0, n_chk = 0;
  bit checking = 1'b0;

  function automatic void fail(string msg);
    n_err++;
    if (n_err <= 30) $display("[%0t] FAIL: %s", $time, msg);
  endfunction

  // tong a*b cua tile ket thuc o chi so p (tim nguoc toi phan tu first gan nhat)
  function automatic longint tile_sum(int p);
    longint s = 0;
    for (int q = p; q >= 0; q--) begin
      if (h_rst[q]) return 64'h7FFF_FFFF_FFFF_FFFF;     // tile bi reset cat ngang
      if (h_v[q]) begin
        s += h_a[q] * h_b[q];
        if (h_f[q]) return s;
      end
    end
    return 64'h7FFF_FFFF_FFFF_FFFF;
  endfunction

  int     p;                              // chi so mau o canh len vua qua
  bit     exp_done;
  longint e;

  always @(negedge clk) begin
    if (checking && n_hist >= 3) begin
      p = n_hist - 1;
      n_chk++;
      // chuyen tiep: tre dung 1 chu ky
      if (a_out !== DW'(h_a[p]) || b_out !== DW'(h_b[p]))
        fail($sformatf("chuyen tiep a/b sai: %0d/%0d, mong doi %0d/%0d", a_out, b_out, h_a[p], h_b[p]));
      if (!h_rst[p] && (v_out !== h_v[p] || first_out !== h_f[p] || last_out !== h_l[p]))
        fail("chuyen tiep co sai");
      // acc_done: phan tu mang co last lay mau o canh p-(LP-1)
      exp_done = !h_rst[p] && !h_rst[p-LP+1] && h_v[p-LP+1] && h_l[p-LP+1];
      if (acc_done !== exp_done)
        fail($sformatf("acc_done = %b, mong doi %b", acc_done, exp_done));
      if (exp_done) begin
        e = tile_sum(p - LP + 1);
        n_done++;
        if (e != 64'h7FFF_FFFF_FFFF_FFFF && acc_q !== AW'(e))
          fail($sformatf("acc = %0d, mong doi %0d", acc_q, e));
      end
    end
  end

  // ---------------- tac vu kich thich ----------------
  task automatic idle(int n);
    repeat (n) begin
      @(negedge clk);
      v_in = 1'b0; first_in = 1'b0; last_in = 1'b0;
      a_in = $urandom; b_in = $urandom;              // rac khi v = 0
    end
  endtask

  // mot tile K phan tu; p_bubble: xac suat (%) chen chu ky v = 0 truoc moi phan tu
  task automatic tile(int k, int p_bubble = 0, int mode = 0);
    for (int i = 0; i < k; i++) begin
      while (p_bubble > 0 && $urandom_range(0, 99) < p_bubble) begin
        @(negedge clk);
        v_in = 1'b0; first_in = $urandom; last_in = $urandom;   // co rac khi v = 0
        a_in = $urandom; b_in = $urandom;
      end
      @(negedge clk);
      v_in = 1'b1; first_in = (i == 0); last_in = (i == k - 1);
      case (mode)
        1:       begin a_in = -8'sd128; b_in = -8'sd128; end
        2:       begin a_in = -8'sd128; b_in =  8'sd127; end
        default: begin a_in = $urandom; b_in = $urandom; end
      endcase
    end
  endtask

  initial begin
    rst = 1'b1; v_in = 0; first_in = 0; last_in = 0; a_in = 0; b_in = 0;
    repeat (4) @(negedge clk);
    rst = 1'b0;
    checking = 1'b1;

    // PE-01: mot phep MAC
    tile(1); idle(4);
    // PE-02: chuoi K phep MAC ngau nhien, cach nhau
    repeat (200) begin tile($urandom_range(1, 64)); idle($urandom_range(0, 3)); end
    // PE-02b: cac tile noi tiep khong khoang trong (nhu che do OVL)
    repeat (100) tile($urandom_range(1, 9));
    idle(4);
    // PE-03: cuc tri, K = 512
    tile(512, 0, 1); idle(3);
    tile(512, 0, 2); idle(3);
    // PE-04: chen chu ky v = 0 giua chuoi (acc phai giu nguyen)
    repeat (100) tile($urandom_range(1, 40), 30);
    idle(4);
    // reset giua chung mot tile, sau do tile moi phai dung
    tile(20);
    @(negedge clk); rst = 1'b1; v_in = 1'b0;
    @(negedge clk); rst = 1'b0;
    tile(1, 0, 0);
    tile(30, 0, 2);
    idle(6);

    $display("==== tb_pe: %0d chu ky kiem tra, %0d ket qua, %0d loi ====", n_chk, n_done, n_err);
    if (n_err == 0) $display("TEST PASSED");
    else            $display("TEST FAILED");
    $finish;
  end

endmodule
