@echo off
rem Build firmware bang Vitis (khong can kit). Doi duong dan Vitis neu cai o noi khac.
call C:\Xilinx\Vitis\2022.2\settings64.bat
cd /d "%~dp0"
call xsct build_fw.tcl ..\..\soc\soc_N4_tm.xsa
