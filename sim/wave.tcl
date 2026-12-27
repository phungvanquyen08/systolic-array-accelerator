# wave.tcl - nap tin hieu (gon) vao cua so dang song cho tb_wave (xsim -gui -tclbatch wave.tcl)
# Moi lenh add_wave boc trong catch: neu mot tuy chon radix khong duoc chap nhan thi
# van them tin hieu (hien thi mac dinh) thay vi dung ca script.

proc w {grp sig {radix ""}} {
  set cmd [list add_wave -into $grp]
  if {$radix ne ""} { lappend cmd -radix $radix }
  lappend cmd $sig
  if {[catch {eval $cmd}]} { catch {add_wave -into $grp $sig} }
}

set t /tb_wave

# ---- 1. Dieu khien ----
set g [add_wave_group {1 Dieu khien}]
w $g $t/clk
w $g $t/start
w $g $t/ovl
w $g $t/busy
w $g $t/done_flag
w $g $t/cycles unsigned
w $g $t/rd_en

# ---- 2. Bien trai cua mang: hang 0 va hang 3 (hang 3 tre 3 chu ky) ----
set g [add_wave_group {2 Bien trai: hang 0 va hang 3}]
foreach i {0 3} {
  w $g $t/a_w$i signed
  w $g $t/v_w$i
  w $g $t/f_w$i
  w $g $t/l_w$i
}

# ---- 3. Bien tren: cot 0 ----
set g [add_wave_group {3 Bien tren: cot 0}]
w $g $t/b_n0 signed

# ---- 4. Bo cong don cua PE(0,0) va PE(3,3) ----
set g [add_wave_group {4 Bo cong don}]
w $g $t/acc00 signed
w $g $t/acc33 signed

# ---- 5. acc_done: moi duong cheo I + J = 0..6 lay mot PE dai dien ----
set g [add_wave_group {5 acc_done theo duong cheo}]
foreach s {00 01 02 03 13 23 33} { w $g $t/d$s }

# ---- 6. Ghi buf_c: co ghi cua tung hang ----
set g [add_wave_group {6 Ghi buf_c}]
foreach i {0 1 2 3} { w $g $t/cwe$i }

# ---- 7. Giao dich AXI4-Lite ----
set g [add_wave_group {7 AXI4-Lite}]
foreach s {awvalid awready wvalid wready bvalid bready arvalid arready rvalid rready awaddr wdata rdata} {
  w $g $t/$s hex
}

run all
