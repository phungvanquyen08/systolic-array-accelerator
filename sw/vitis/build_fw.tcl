# =============================================================================
# build_fw.tcl - Tao platform tu tep XSA va build firmware (ELF) bang Vitis 2022.2 (xsct).
#   Chay: mo cmd, chay C:\Xilinx\Vitis\2022.2\settings64.bat, roi
#           cd <thu muc du an>\sw\vitis
#           xsct build_fw.tcl ..\..\soc\soc_N4_tm.xsa
#   Ket qua: ws\systolic_fw\Debug\systolic_fw.elf
#   Khong can kit. Workspace ws\ mo duoc bang Vitis IDE (File > Switch Workspace) de xem/sua.
# =============================================================================
set xsa [expr {$argc >= 1 ? [lindex $argv 0] : "../../soc/soc_N4_tm.xsa"}]
set xsa [file normalize $xsa]
if {![file exists $xsa]} { error "Khong thay tep XSA: $xsa" }
set ws [file normalize ./ws]
file delete -force $ws
setws $ws

# platform + domain standalone cho microblaze_0 (dat ten domain ro rang)
platform create -name soc_plat -hw $xsa -out $ws
domain create -name mb_standalone -os standalone -proc microblaze_0
platform generate

# ung dung trong, them ma nguon firmware (thu muc sw\fw)
app create -name systolic_fw -platform soc_plat -domain mb_standalone -template {Empty Application(C)}
importsources -name systolic_fw -path [file normalize ../fw]
catch {app config -name systolic_fw -set compiler-optimization {Optimize more (-O2)}}
app build -name systolic_fw

set elf [glob -nocomplain $ws/systolic_fw/Debug/*.elf $ws/systolic_fw/Release/*.elf]
puts "==== Xong. ELF: $elf ===="
