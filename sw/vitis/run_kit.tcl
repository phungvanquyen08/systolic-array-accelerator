# =============================================================================
# run_kit.tcl - Nap bitstream va chay firmware tren Arty A7 qua JTAG (can kit cam USB).
#   Chay: xsct run_kit.tcl <bitstream .bit> <firmware .elf>
#   Mac dinh: ..\..\soc\systolic.bit va ..\..\soc\systolic_fw.elf
#   Sau do chay demo.py tren PC.
# =============================================================================
set bit [expr {$argc >= 1 ? [lindex $argv 0] : "../../soc/systolic.bit"}]
set elf [expr {$argc >= 2 ? [lindex $argv 1] : "../../soc/systolic_fw.elf"}]
connect
targets -set -filter {name =~ "xc7a35t*"}
fpga -file [file normalize $bit]
after 500
targets -set -filter {name =~ "MicroBlaze #0*"}
rst -processor
dow [file normalize $elf]
con
puts "==== Da nap bitstream va chay firmware. Chay tiep: python ..\\pc\\demo.py ===="
