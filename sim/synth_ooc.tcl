# =============================================================================
# synth_ooc.tcl - Tong hop + place & route rieng IP (out-of-context) de xem
#                 tai nguyen (DSP, BRAM, LUT, FF) va timing som, chua can block design.
#   Chay:  cd sim
#          vivado -mode batch -source synth_ooc.tcl -tclargs 4      (N = 4)
#   Ket qua: logs/util_N4.rpt, logs/util_hier_N4.rpt, logs/timing_N4.rpt
#   Quet N: chay lai voi -tclargs 1, 2, 4, 8.
# =============================================================================
set N 4
if {$argc >= 1} { set N [lindex $argv 0] }
set part xc7a35ticsg324-1L
file mkdir logs

read_verilog -sv [glob ../rtl/*.sv]
read_xdc ooc.xdc
synth_design -top systolic_accel_top -part $part -mode out_of_context -generic N=$N
opt_design
place_design
route_design

report_utilization                 -file logs/util_N$N.rpt
report_utilization -hierarchical   -file logs/util_hier_N$N.rpt
report_timing_summary -max_paths 10 -file logs/timing_N$N.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "==== N=$N : WNS = $wns ns, WHS = $whs ns (muc tieu 100 MHz) ===="
# Du kien: phan mang dung N*N DSP48E1; mang + hau xu ly N*N + N
set dsp_all [llength [get_cells -hier -filter {REF_NAME == DSP48E1}]]
set dsp_arr [llength [get_cells -hier -filter {REF_NAME == DSP48E1 && NAME =~ *u_array/*}]]
set dsp_pp  [llength [get_cells -hier -filter {REF_NAME == DSP48E1 && NAME =~ *u_pp/*}]]
puts "==== DSP: tong $dsp_all; mang $dsp_arr (muc tieu [expr {$N*$N}]); hau xu ly $dsp_pp (muc tieu $N) ===="
puts "     (neu so theo khoi bang 0 do ten o bi doi, xem logs/util_hier_N$N.rpt)"
puts "==== BRAM: [llength [get_cells -hier -filter {REF_NAME =~ RAMB*}]] ===="
