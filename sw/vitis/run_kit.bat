@echo off
rem Nap bitstream va firmware trong soc\ xuong kit qua JTAG. Doi duong dan Vitis neu cai o noi khac.
call C:\Xilinx\Vitis\2022.2\settings64.bat
cd /d "%~dp0"
call xsct run_kit.tcl
