@echo off
rem ============================================================================
rem wave.bat - Mo cua so dang song XSim cho tb_wave
rem   Mo cmd da chay settings64.bat cua Vivado, roi:
rem        cd <thu muc du an>\sim
rem        wave.bat
rem   Xsim mo cua so dang song, nap tin hieu, chay toi khi testbench dung ($stop).
rem   Cac dong "====" trong Tcl Console cho biet thoi diem START/DONE (ns) de phong to.
rem ============================================================================
setlocal
cd /d "%~dp0"
if not exist logs mkdir logs

set RTL=..\rtl\pe.sv ..\rtl\systolic_array.sv ..\rtl\tile_buf.sv ..\rtl\data_feeder.sv ..\rtl\post_proc.sv ..\rtl\out_stage.sv ..\rtl\ctrl_fsm.sv ..\rtl\axi_lite_if.sv ..\rtl\systolic_accel_top.sv

echo == Bien dich ==
call xvlog -sv %RTL% ..\tb\tb_wave.sv --log logs\wave_xvlog.log >nul
if errorlevel 1 (
  echo LOI BIEN DICH - xem logs\wave_xvlog.log
  exit /b 1
)
echo == Dung mo hinh ==
call xelab -debug all tb_wave -s wave --log logs\wave_elab.log >nul
if errorlevel 1 (
  echo LOI ELABORATE - xem logs\wave_elab.log
  exit /b 1
)
echo == Mo xsim (cua so dang song) ==
call xsim wave -gui -tclbatch wave.tcl --log logs\wave.log
