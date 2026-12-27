// =============================================================================
// tb_post_proc.sv - Kiem thu khoi hau xu ly (ca PP-01, PP-02 o muc module)
//
//   Tham chieu doc lap (longint):
//     v = (acc + bias) * M0;  neu s > 0: v = (v + 2^(s-1)) >>> s;  kep [lo, 127]
//   Kiem tra: do tre dung 4 chu ky (out_v), ket qua INT8 trung tung bit,
//   duong tho out_raw = acc, chi so cot di kem dung.
//   Du lieu: ngau nhien trong mien hop le (|acc| <= 2^23, bias 24 bit) va
//   cac gia tri bien (bao hoa duong/am, ReLU, M0 = 0 / max, s = 0 / 1 / 31,
//   diem lam tron nua).
// =============================================================================
`timescale 1ns / 1ps

module tb_post_proc;
  localparam int AW  = 32;
  localparam int CIW = 3;
  localparam longint ACC_MAX = 64'sd8388608;      // (-128)*(-128)*512
  localparam longint ACC_MIN = -64'sd8323072;     // (-128)*127*512

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic                 rst;
  logic                 in_v;
  logic [CIW-1:0]       in_col;
  logic signed [AW-1:0] in_acc;
  logic signed [23:0]   in_bias;
  logic [16:0]          m0;
  logic [4:0]           shift;
  logic                 relu_en;
  logic                 out_v;
  logic [CIW-1:0]       out_col;
  logic signed [7:0]    out_q8;
  logic [AW-1:0]        out_raw;

  post_proc #(.AW(AW), .CIW(CIW)) dut (
    .clk(clk), .rst(rst), .in_v(in_v), .in_col(in_col), .in_acc(in_acc), .in_bias(in_bias),
    .m0(m0), .shift(shift), .relu_en(relu_en),
    .out_v(out_v), .out_col(out_col), .out_q8(out_q8), .out_raw(out_raw)
  );

  function automatic longint ref_q8(longint acc, longint bias, longint mul, int s, bit relu);
    longint v, lo;
    v = (acc + bias) * mul;
    if (s > 0) v = (v + (64'sd1 <<< (s - 1))) >>> s;
    lo = relu ? 0 : -128;
    if (v > 127) v = 127;
    if (v < lo)  v = lo;
    return v;
  endfunction

  typedef struct { int u; bit v; int col; longint acc; longint q; } exp_t;
  exp_t   pipe[$];                      // gia tri mong doi, gan chu ky dau vao u
  int     cyc = 0;                      // so canh len tu dau mo phong
  always @(posedge clk) cyc <= cyc + 1;

  longint m_list[7] = '{0, 1, 2, 3, 77, 65535, 131071};
  int     s_list[7] = '{0, 1, 2, 7, 15, 24, 31};
  int     n_err = 0, n_chk = 0, n_sat_hi = 0, n_sat_lo = 0, n_relu0 = 0;

  function automatic void fail(string msg);
    n_err++;
    if (n_err <= 30) $display("[%0t] FAIL: %s", $time, msg);
  endfunction

  // kiem tra dau ra o canh xuong: dau ra chu ky c ung voi dau vao chu ky c-4.
  // Dung nhan chu ky nen khong phu thuoc thu tu chay cua cac tien trinh cung thoi diem.
  exp_t e;
  always @(negedge clk) begin
    while (!rst && pipe.size() > 0 && pipe[0].u <= cyc - 4) begin
      e = pipe.pop_front();
      if (e.u != cyc - 4) continue;
      if (out_v !== e.v) fail($sformatf("out_v = %b, mong doi %b (do tre phai la 4)", out_v, e.v));
      if (e.v) begin
        n_chk++;
        if (out_col !== CIW'(e.col)) fail($sformatf("out_col = %0d, mong doi %0d", out_col, e.col));
        if (out_raw !== AW'(e.acc))  fail($sformatf("out_raw = %0d, mong doi %0d", $signed(out_raw), e.acc));
        if (out_q8 !== 8'(e.q))
          fail($sformatf("q8 = %0d, mong doi %0d (acc=%0d bias=%0d M0=%0d s=%0d relu=%0b)",
                         out_q8, e.q, e.acc, $signed(in_bias), m0, shift, relu_en));
        if (e.q == 127) n_sat_hi++;
        if (e.q == -128) n_sat_lo++;
        if (relu_en && e.q == 0) n_relu0++;
      end
    end
  end

  // mot chu ky dau vao (dat o canh xuong)
  task automatic drive(bit v, longint acc, longint bias);
    exp_t x;
    @(negedge clk);
    in_v = v; in_col = $urandom; in_acc = AW'(acc); in_bias = 24'(bias);
    x.u = cyc; x.v = v; x.col = in_col; x.acc = acc;
    x.q = ref_q8(acc, bias, m0, shift, relu_en);
    pipe.push_back(x);
  endtask

  // doi pipeline rong roi moi doi cau hinh (cau hinh khong doi khi dang xu ly)
  task automatic set_cfg(longint m, int s, bit r);
    repeat (6) drive(0, 0, 0);
    @(negedge clk);                         // in_v van bang 0 trong chu ky nay
    m0 = 17'(m); shift = 5'(s); relu_en = r;
    pipe.push_back(exp_t'{cyc, 1'b0, 0, 0, 0});
  endtask

  function automatic longint rnd_acc();
    case ($urandom_range(0, 5))
      0:       return ACC_MAX - $urandom_range(0, 3);
      1:       return ACC_MIN + $urandom_range(0, 3);
      2:       return longint'($urandom_range(0, 2000)) - 1000;
      default: return longint'($urandom_range(0, 16711680)) - 64'sd8323072;
    endcase
  endfunction

  function automatic longint rnd_bias();
    case ($urandom_range(0, 4))
      0:       return  64'sd8388607;
      1:       return -64'sd8388608;
      2:       return longint'($urandom_range(0, 200)) - 100;
      default: return longint'($urandom_range(0, 16777215)) - 64'sd8388608;
    endcase
  endfunction

  initial begin
    // Hat giong ngau nhien: dat bang tuy chon xsim -sv_seed <so>
    // (XSim 2022.2 khong ho tro $urandom(seed) de dat hat giong).
    rst = 1'b1; in_v = 0; in_col = 0; in_acc = 0; in_bias = 0; m0 = 1; shift = 0; relu_en = 0;
    repeat (3) @(negedge clk);
    rst = 1'b0;

    // cau hinh bien
    foreach (m_list[a]) foreach (s_list[b]) for (int r = 0; r < 2; r++) begin
      set_cfg(m_list[a], s_list[b], r);
      repeat (40) drive($urandom_range(0, 3) != 0, rnd_acc(), rnd_bias());
    end
    // diem lam tron nua: (acc + bias) * M0 = k * 2^s + 2^(s-1) (lam tron len), va ngay duoi
    for (int s = 1; s < 8; s++) begin
      set_cfg(1, s, 0);
      for (int k = -6; k <= 6; k++) begin
        drive(1, k * (64'sd1 << s) + (64'sd1 << (s - 1)), 0);
        drive(1, k * (64'sd1 << s) + (64'sd1 << (s - 1)) - 1, 0);
      end
    end
    // ngau nhien hoan toan
    repeat (300) begin
      set_cfg($urandom_range(0, 131071), $urandom_range(0, 31), $urandom_range(0, 1));
      repeat (30) drive($urandom_range(0, 1), rnd_acc(), rnd_bias());
    end
    // reset giua chung: out_v phai ve 0
    drive(1, 5, 5); drive(1, 6, 6);
    @(negedge clk); rst = 1'b1; in_v = 1'b0; pipe.delete();   // ngung ca du lieu vao
    @(negedge clk); rst = 1'b0;
    repeat (4) begin
      @(negedge clk);
      if (out_v !== 1'b0) fail("out_v khac 0 sau reset");
    end
    repeat (6) drive(0, 0, 0);

    $display("==== tb_post_proc: %0d ket qua, bao hoa +127: %0d, -128: %0d, ReLU = 0: %0d, %0d loi ====",
             n_chk, n_sat_hi, n_sat_lo, n_relu0, n_err);
    if (n_err == 0) $display("TEST PASSED");
    else            $display("TEST FAILED");
    $finish;
  end

endmodule
