@echo off
rem ============================================================================
rem run_xsim.bat - Chay toan bo kiem thu bang Vivado xsim (Windows)
rem   Mo "Vivado 20xx.x Tcl Shell" hoac cmd da chay settings64.bat cua Vivado,
rem   roi:  cd <thu muc du an>\sim   va   run_xsim.bat        (tat ca)
rem                                        run_xsim.bat tb_pe  (mot testbench)
rem   Ket qua tung testbench: logs\<ten>.log ; tom tat in ra cuoi.
rem ============================================================================
setlocal enabledelayedexpansion
cd /d "%~dp0"
if not exist logs mkdir logs

rem Vector kiem thu cua tb_accel sinh tu mo hinh Python o lan chay dau (can NumPy).
if not exist vec\N8\count.hex (
  echo == Sinh vector kiem thu ==
  python model\gen_vectors.py
  if errorlevel 1 (
    echo LOI: can Python 3 va NumPy ^(pip install numpy^)
    exit /b 1
  )
)

set RTL=..\rtl\pe.sv ..\rtl\systolic_array.sv ..\rtl\tile_buf.sv ..\rtl\data_feeder.sv ..\rtl\post_proc.sv ..\rtl\out_stage.sv ..\rtl\ctrl_fsm.sv ..\rtl\axi_lite_if.sv ..\rtl\systolic_accel_top.sv
set TB=..\tb\tb_pe.sv ..\tb\tb_array.sv ..\tb\tb_post_proc.sv ..\tb\tb_accel.sv
set ONLY=%1
set NPASS=0
set NFAIL=0
set FAILED=

echo == Bien dich ==
call xvlog -sv %RTL% %TB% --log logs\xvlog.log >nul
if errorlevel 1 (
  echo LOI BIEN DICH - xem logs\xvlog.log
  exit /b 1
)

echo == Chay ==
call :run tb_pe        tb_pe        0
call :run tb_post_proc tb_post_proc 0
for %%n in (1 2 3 4 8) do call :run tb_array_n%%n tb_array %%n
for %%n in (1 2 3 4 8) do call :run tb_accel_n%%n tb_accel %%n

echo == Tong ket: %NPASS% PASS, %NFAIL% FAIL %FAILED% ==
if %NFAIL% neq 0 exit /b 1
exit /b 0

:run
rem %1 ten snapshot, %2 top, %3 gia tri N (0: khong dat, dung mac dinh cua testbench)
rem Tren Windows, xelab.bat tach tham so tai dau "=", nen "N=4" phai nam trong ngoac kep.
rem tb_accel nhan duong dan tuyet doi toi vector qua -testplusarg VEC (xsim chay o thu muc khac).
if not "%ONLY%"=="" if not "%ONLY%"=="%2" if not "%ONLY%"=="%1" exit /b 0
set GEN=
if not "%3"=="0" set GEN=-generic_top "N=%3"
call xelab -debug typical %2 %GEN% -s %1 --log logs\%1.elab.log >nul
if errorlevel 1 (
  echo [FAIL] %1 ^(elaboration - xem logs\%1.elab.log^)
  set /a NFAIL+=1
  set FAILED=!FAILED! %1
  exit /b 0
)
set XA=
if "%2"=="tb_accel" (
  set "VD=%~dp0vec\N%3"
  set "VD=!VD:\=/!"
  set XA=-testplusarg "VEC=!VD!"
)
call xsim %1 -R !XA! --log logs\%1.log >nul
findstr /C:"TEST PASSED" logs\%1.log >nul
if errorlevel 1 goto :bad
findstr /R /C:"FAIL" /C:"^Error" /C:"^ERROR" /C:"^Fatal" /C:"^FATAL" logs\%1.log >nul
if not errorlevel 1 goto :bad
for /f "delims=" %%L in ('findstr /C:"====" logs\%1.log') do (
  echo [PASS] %1   %%L
  goto :passed
)
:passed
set /a NPASS+=1
exit /b 0
:bad
echo [FAIL] %1 ^(xem logs\%1.log^)
set /a NFAIL+=1
set FAILED=!FAILED! %1
exit /b 0
