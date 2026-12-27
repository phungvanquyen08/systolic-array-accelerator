// =============================================================================
// tb_array.sv - Kiem thu muc 2: mang systolic N x N (khong qua bo nap, AXI)
//
//   Testbench tu tao lich co do tre (skew) cho bien trai / bien tren:
//     phan tu k cua tile t co mat o PE(i,j) tai chu ky s_t + k + i + j,
//   voi s_t = thoi diem tile t vao PE(0,0). Kiem tra:
//     * acc_done cua PE(i,j) bang 1 DUNG o chu ky s_t + K - 1 + i + j + LP (LP = 2) va
//       bang 0 o moi chu ky khac;
//     * acc cua PE(i,j) khi do bang C_t[i][j] = sum_k A_t[i][k] * B_t[k][j]
//       (tinh trong TB bang longint);
//     * moi hang co toi da mot PE hoan tat trong mot chu ky.
//   Cac kich ban: tile cach xa (kieu SEQ), noi tiep P = max(K, N) (kieu OVL),
//   khoang cach ngau nhien >= max(K, N); N thay doi bang tham so.
// =============================================================================
`timescale 1ns / 1ps

module tb_array;
  parameter int N    = 4;
  localparam int DW = 8;
`ifdef PE_1STAGE
  localparam int LP = 1;                  // do tre PE (thi nghiem 3)
`else
  localparam int LP = 2;
`endif
  localparam int AW = 32;
  localparam int TMAX = 16;
  localparam int KMAX = 96;
  localparam int HMAX = 8000;      // so chu ky toi da cua mot kich ban

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic                        rst;
  logic [N-1:0][DW-1:0]        a_west, b_north;
  logic [N-1:0]                v_west, first_west, last_west;
  wire  [N-1:0][N-1:0][AW-1:0] acc;
  wire  [N-1:0][N-1:0]         done;

  systolic_array #(.N(N), .DW(DW), .AW(AW)) dut (
    .clk(clk), .rst(rst), .a_west(a_west), .v_west(v_west), .first_west(first_west),
    .last_west(last_west), .b_north(b_north), .acc(acc), .done(done)
  );

  // ---------------- du lieu cua kich ban ----------------
  int     K, T;
  int     s_t   [TMAX];                     // chu ky tile t vao PE(0,0)
  int     A     [TMAX][N][KMAX];
  int     B     [TMAX][KMAX][N];
  longint C     [TMAX][N][N];
  int     n_err = 0, n_res = 0, n_scen = 0;

  function automatic void fail(string msg);
    n_err++;
    if (n_err <= 30) $display("[%0t] FAIL: %s", $time, msg);
  endfunction

  // tile nao co phan tu o PE(i,j) tai chu ky u (tra ve -1 neu khong co), kem chi so k
  function automatic int which_tile(int u, int i, int j, output int k);
    for (int t = 0; t < T; t++) begin
      k = u - s_t[t] - i - j;
      if (k >= 0 && k < K) return t;
    end
    k = -1;
    return -1;
  endfunction

  task automatic run_scenario(int k_val, int t_val, int mode);
    int span, u, kk, tt, kd, td;
    K = k_val; T = t_val;
    // khoang cach giua cac tile
    s_t[0] = 0;
    for (int t = 1; t < T; t++) begin
      int p;
      case (mode)
        0:       p = K + 2 * N + 6;                                      // kieu SEQ
        1:       p = (K > N) ? K : N;                                    // kieu OVL, sat nhat
        default: p = ((K > N) ? K : N) + $urandom_range(0, 5);           // ngau nhien
      endcase
      s_t[t] = s_t[t-1] + p;
    end
    // du lieu va ket qua tham chieu
    for (int t = 0; t < T; t++) begin
      for (int i = 0; i < N; i++) for (int k = 0; k < K; k++) A[t][i][k] = $signed(8'($urandom));
      for (int k = 0; k < K; k++) for (int j = 0; j < N; j++) B[t][k][j] = $signed(8'($urandom));
      if ($urandom_range(0, 9) == 0)
        for (int i = 0; i < N; i++) for (int k = 0; k < K; k++) A[t][i][k] = -128;   // cuc tri
      for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) begin
          C[t][i][j] = 0;
          for (int k = 0; k < K; k++) C[t][i][j] += longint'(A[t][i][k]) * longint'(B[t][k][j]);
        end
    end
    span = s_t[T-1] + K + 2 * N + 4;

    // u: chu ky (dat dau vao o canh xuong cua chu ky u, kiem tra dau ra cung luc)
    for (u = 0; u < span; u++) begin
      @(negedge clk);
      // ---- kiem tra dau ra: done trong chu ky u ung voi phan tu last o chu ky u-LP ----
      for (int i = 0; i < N; i++) begin
        int cnt = 0;
        for (int j = 0; j < N; j++) begin
          bit exp_d;
          td = which_tile(u - LP, i, j, kd);
          exp_d = (td >= 0) && (kd == K - 1);
          if (done[i][j] !== exp_d)
            fail($sformatf("N=%0d K=%0d: done[%0d][%0d] = %b o chu ky %0d, mong doi %b", N, K, i, j, done[i][j], u, exp_d));
          if (exp_d) begin
            n_res++;
            if ($signed(acc[i][j]) !== AW'(C[td][i][j]))
              fail($sformatf("N=%0d K=%0d tile %0d: acc[%0d][%0d] = %0d, mong doi %0d",
                             N, K, td, i, j, $signed(acc[i][j]), C[td][i][j]));
          end
          cnt += done[i][j];
        end
        if (cnt > 1) fail($sformatf("hang %0d co %0d PE hoan tat cung chu ky %0d", i, cnt, u));
      end
      // ---- dat dau vao cho chu ky u ----
      for (int i = 0; i < N; i++) begin
        tt = which_tile(u, i, 0, kk);
        if (tt >= 0) begin
          a_west[i] = A[tt][i][kk]; v_west[i] = 1'b1;
          first_west[i] = (kk == 0); last_west[i] = (kk == K - 1);
        end else begin
          a_west[i] = $urandom; v_west[i] = 1'b0; first_west[i] = $urandom; last_west[i] = $urandom;
        end
      end
      for (int j = 0; j < N; j++) begin
        tt = which_tile(u, 0, j, kk);
        b_north[j] = (tt >= 0) ? B[tt][kk][j] : $urandom;
      end
    end
    n_scen++;
  endtask

  initial begin
    // Hat giong ngau nhien: dat bang tuy chon xsim -sv_seed <so>
    // (XSim 2022.2 khong ho tro $urandom(seed) de dat hat giong).
    rst = 1'b1;
    a_west = '0; b_north = '0; v_west = '0; first_west = '0; last_west = '0;
    repeat (3) @(negedge clk);
    rst = 1'b0;

    // ARR: mot tile, cac K dien hinh
    for (int m = 0; m < 3; m++) begin
      run_scenario(1, 1, m);
      run_scenario(N, 1, m);
      run_scenario(9, 3, m);
      run_scenario(27, 4, m);
      run_scenario(72, 2, m);
    end
    // K < N (chi co nghia khi N >= 2): kieu OVL co chu ky trong
    for (int k = 1; k < N; k++) run_scenario(k, 6, 1);
    // ngau nhien
    repeat (60) run_scenario($urandom_range(1, KMAX), $urandom_range(1, TMAX), $urandom_range(0, 2));

    $display("==== tb_array N=%0d: %0d kich ban, %0d ket qua, %0d loi ====", N, n_scen, n_res, n_err);
    if (n_err == 0) $display("TEST PASSED");
    else            $display("TEST FAILED");
    $finish;
  end

endmodule
