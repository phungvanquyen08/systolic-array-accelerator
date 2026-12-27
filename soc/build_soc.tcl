# =============================================================================
# build_soc.tcl - Dung SoC MicroBlaze + systolic_accel + UART cho Arty A7-35T,
#                 tong hop, implementation, tao bitstream va tep XSA cho Vitis.
#   Chay:  mo cmd, chay settings64.bat, roi
#            cd <thu muc du an>\soc
#            vivado -mode batch -source build_soc.tcl -tclargs 4        (N = 4)
#            vivado -mode batch -source build_soc.tcl -tclargs 4 tm     (ban nap kit: ghi ra
#                 proj_N4_tm\, reports_N4_tm\, soc_N4_tm.xsa)
#            vivado -mode batch -source build_soc.tcl -tclargs 4 ila    (ban debug: them System ILA
#                 theo doi cong AXI4-Lite cua IP; ghi ra proj_N4_ila\. Ban do tai nguyen/timing
#                 va ban demo van la proj_N4_tm)
#   He thong: MicroBlaze + LMB 128 KB + MDM + UART Lite + AXI Timer + AXI GPIO (4 LED) + IP.
#   Ket qua: proj_N4\ (du an Vivado), reports_N4\ (bao cao), soc_N4.xsa (cho Vitis),
#            bitstream trong proj_N4\soc.runs\impl_1\soc_wrapper.bit
#   Khong can ket noi kit de chay script nay. Mo du an de xem block design:
#            vivado proj_N4_tm\soc.xpr
#   Phien ban cong cu: Vivado 2022.2.
# =============================================================================
set N 4
if {$argc >= 1} { set N [lindex $argv 0] }
set tag N$N
if {$argc >= 2} { append tag _[lindex $argv 1] }
set part     xc7a35ticsg324-1L
set proj_dir ./proj_$tag

# ---- tro giup ----
proc pin_free {p} { return [expr {[llength [get_bd_nets -quiet -of_objects $p]] == 0}] }
proc connect_if_free {src dst} {
  if {[pin_free $dst]} { connect_bd_net $src $dst }
}

# ---- du an ----
create_project -force soc $proj_dir -part $part
add_files -norecurse [glob ../rtl/*.sv]
add_files -norecurse ./systolic_accel_wrap.v
add_files -fileset constrs_1 -norecurse ./arty_a7.xdc
update_compile_order -fileset sources_1

# ---- block design ----
create_bd_design soc

# xung nhip 100 MHz tu chan E3 qua Clocking Wizard, reset nut C2 (tich cuc muc thap)
create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz clk_wiz_0
set_property -dict [list CONFIG.PRIM_IN_FREQ {100.000} CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {100.000} \
                         CONFIG.USE_RESET {true} CONFIG.RESET_TYPE {ACTIVE_LOW}] [get_bd_cells clk_wiz_0]
make_bd_pins_external -name sys_clock [get_bd_pins clk_wiz_0/clk_in1]
make_bd_pins_external -name reset     [get_bd_pins clk_wiz_0/resetn]
set_property CONFIG.FREQ_HZ 100000000 [get_bd_ports sys_clock]

# MicroBlaze + bo nho cuc bo 128 KB + MDM + AXI interconnect (block automation)
create_bd_cell -type ip -vlnv xilinx.com:ip:microblaze microblaze_0
apply_bd_automation -rule xilinx.com:bd_rule:microblaze \
  -config {axi_intc {0} axi_periph {Enabled} cache {None} clk {/clk_wiz_0/clk_out1 (100 MHz)} \
           cores {1} debug_module {Debug Only} ecc {None} local_mem {128KB} preset {None}} \
  [get_bd_cells microblaze_0]
# cau hinh dung cho thi nghiem (barrel shifter va nhan phan cung bat)
set_property -dict [list CONFIG.C_USE_BARREL {1} CONFIG.C_USE_HW_MUL {1}] [get_bd_cells microblaze_0]

# reset he thong
set rst [get_bd_cells -quiet -filter {VLNV =~ xilinx.com:ip:proc_sys_reset:*}]
if {$rst eq ""} {
  create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset rst_0
  set rst [get_bd_cells rst_0]
}
set rst [lindex $rst 0]
connect_if_free [get_bd_pins clk_wiz_0/clk_out1]  [get_bd_pins $rst/slowest_sync_clk]
connect_if_free [get_bd_ports reset]              [get_bd_pins $rst/ext_reset_in]
connect_if_free [get_bd_pins clk_wiz_0/locked]    [get_bd_pins $rst/dcm_locked]
connect_if_free [get_bd_pins $rst/mb_reset]       [get_bd_pins microblaze_0/Reset]
set mdm [get_bd_cells -quiet -filter {VLNV =~ xilinx.com:ip:mdm:*}]
if {$mdm ne ""} {
  connect_if_free [get_bd_pins [lindex $mdm 0]/Debug_SYS_Rst] [get_bd_pins $rst/mb_debug_sys_rst]
}

# UART lite 115200 baud
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_uartlite axi_uartlite_0
set_property -dict [list CONFIG.C_BAUDRATE {115200}] [get_bd_cells axi_uartlite_0]
make_bd_intf_pins_external -name uart_rtl [get_bd_intf_pins axi_uartlite_0/UART]

# AXI Timer 32 bit (do thoi gian bang so chu ky xung nhip 100 MHz) va AXI GPIO 4 bit ra (LED)
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_timer axi_timer_0
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio axi_gpio_0
set_property -dict [list CONFIG.C_GPIO_WIDTH {4} CONFIG.C_ALL_OUTPUTS {1}] [get_bd_cells axi_gpio_0]
make_bd_intf_pins_external -name led_4bits [get_bd_intf_pins axi_gpio_0/GPIO]

# IP systolic_accel (tham chieu module qua vo bao Verilog)
create_bd_cell -type module -reference systolic_accel_wrap acc_0
set_property CONFIG.N $N [get_bd_cells acc_0]

# noi hai ngoai vi vao interconnect cua MicroBlaze
set ic [get_bd_cells -quiet -filter {VLNV =~ xilinx.com:ip:axi_interconnect:*}]
if {$ic eq ""} {
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect axi_ic_0
  set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {4}] [get_bd_cells axi_ic_0]
  connect_bd_intf_net [get_bd_intf_pins microblaze_0/M_AXI_DP] [get_bd_intf_pins axi_ic_0/S00_AXI]
  set ic [get_bd_cells axi_ic_0]
}
set ic [lindex $ic 0]
set_property CONFIG.NUM_MI {4} $ic
connect_bd_intf_net [get_bd_intf_pins $ic/M00_AXI] [get_bd_intf_pins axi_uartlite_0/S_AXI]
connect_bd_intf_net -intf_net acc_axi [get_bd_intf_pins $ic/M01_AXI] [get_bd_intf_pins acc_0/S_AXI]
connect_bd_intf_net [get_bd_intf_pins $ic/M02_AXI] [get_bd_intf_pins axi_timer_0/S_AXI]
connect_bd_intf_net [get_bd_intf_pins $ic/M03_AXI] [get_bd_intf_pins axi_gpio_0/S_AXI]

# ban debug: System ILA gan song song tren cong AXI4-Lite cua IP (chi quan sat, khong doi luong du lieu)
if {[string match *ila* $tag]} {
  create_bd_cell -type ip -vlnv xilinx.com:ip:system_ila system_ila_0
  set_property -dict [list CONFIG.C_NUM_MONITOR_SLOTS {1} CONFIG.C_DATA_DEPTH {1024} \
                           CONFIG.C_SLOT_0_INTF_TYPE {xilinx.com:interface:aximm_rtl:1.0}] [get_bd_cells system_ila_0]
  connect_bd_intf_net -intf_net [get_bd_intf_nets acc_axi] [get_bd_intf_pins acc_0/S_AXI] [get_bd_intf_pins system_ila_0/SLOT_0_AXI]
  puts "==== Da them System ILA tren cong AXI4-Lite cua acc_0 (1024 mau) ===="
}

# noi xung nhip va reset cho moi chan con trong (chi chan chua noi)
set clk [get_bd_pins clk_wiz_0/clk_out1]
foreach c [get_bd_cells] {
  set cn [get_property NAME $c]
  if {$cn eq "clk_wiz_0" || $cn eq [get_property NAME $rst]} { continue }
  foreach p [get_bd_pins -quiet -of_objects $c -filter {DIR == I && TYPE == clk}] {
    connect_if_free $clk $p
  }
  foreach p [get_bd_pins -quiet -of_objects $c -filter {DIR == I && TYPE == rst}] {
    if {![pin_free $p]} { continue }
    set pol [get_property CONFIG.POLARITY $p]
    if {$pol eq ""} {
      set pol [expr {[regexp -nocase {resetn|aresetn|rstn|rst_n} [get_property NAME $p]] ? "ACTIVE_LOW" : "ACTIVE_HIGH"}]
    }
    if {$pol eq "ACTIVE_LOW"} {
      connect_bd_net [get_bd_pins $rst/peripheral_aresetn] $p
    } else {
      connect_bd_net [get_bd_pins $rst/bus_struct_reset] $p
    }
  }
}

# dia chi: UART 0x40600000, IP systolic_accel 0x44A00000, AXI Timer 0x41C00000, AXI GPIO 0x40000000
assign_bd_address
foreach {pat off} {/microblaze_0/Data/SEG_axi_uartlite_0* 0x40600000 /microblaze_0/Data/SEG_acc_0* 0x44A00000
                   /microblaze_0/Data/SEG_axi_timer_0* 0x41C00000 /microblaze_0/Data/SEG_axi_gpio_0* 0x40000000} {
  set s [get_bd_addr_segs -quiet $pat]
  if {$s ne ""} {
    set_property offset $off [lindex $s 0]
    puts "==== DIA CHI [get_property NAME [lindex $s 0]] : offset [get_property OFFSET [lindex $s 0]], range [get_property RANGE [lindex $s 0]] ===="
  } else { puts "CANH BAO: khong tim thay doan dia chi $pat" }
}

validate_bd_design
save_bd_design

# ---- vo bao, tong hop, implementation, bitstream ----
make_wrapper -files [get_files soc.bd] -top -import
set_property top soc_wrapper [current_fileset]
update_compile_order -fileset sources_1

launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} { error "Tong hop (synth_1) that bai" }
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "Implementation (impl_1) that bai" }

open_run impl_1
set rep reports_$tag
file mkdir $rep
write_hw_platform -fixed -include_bit -force -file ./soc_$tag.xsa
report_utilization                 -file $rep/util.rpt
report_utilization -hierarchical   -file $rep/util_hier.rpt
report_timing_summary -max_paths 10 -file $rep/timing.rpt
report_power                       -file $rep/power.rpt

puts "==== SoC N=$N : WNS = [get_property STATS.WNS [get_runs impl_1]] ns, WHS = [get_property STATS.WHS [get_runs impl_1]] ns ===="
puts "==== DSP48E1 toan he thong: [llength [get_cells -hier -filter {REF_NAME == DSP48E1}]] ===="
puts "==== Xong. XSA: soc_$tag.xsa ; bitstream: $proj_dir/soc.runs/impl_1/soc_wrapper.bit ===="
if {[string match *ila* $tag]} {
  puts "==== Tep probe cho Hardware Manager: $proj_dir/soc.runs/impl_1/soc_wrapper.ltx ===="
}
