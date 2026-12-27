# Rang buoc cho Digilent Arty A7-35T (XC7A35TICSG324-1L)
# Chan theo tai lieu Digilent: CLK100MHZ = E3, nut RESET (ck_rst) = C2,
# USB-UART: FPGA nhan o A9, FPGA phat o D10.
set_property -dict {PACKAGE_PIN E3  IOSTANDARD LVCMOS33} [get_ports sys_clock]
# Xung nhip sys_clock (10 ns) da duoc Clocking Wizard khai bao san, khong khai bao lai o day.
set_property -dict {PACKAGE_PIN C2  IOSTANDARD LVCMOS33} [get_ports reset]
set_property -dict {PACKAGE_PIN A9  IOSTANDARD LVCMOS33} [get_ports uart_rtl_rxd]
set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33} [get_ports uart_rtl_txd]

# 4 LED xanh LD4..LD7 (bao PASS/FAIL tu firmware)
set_property -dict {PACKAGE_PIN H5  IOSTANDARD LVCMOS33} [get_ports {led_4bits_tri_o[0]}]
set_property -dict {PACKAGE_PIN J5  IOSTANDARD LVCMOS33} [get_ports {led_4bits_tri_o[1]}]
set_property -dict {PACKAGE_PIN T9  IOSTANDARD LVCMOS33} [get_ports {led_4bits_tri_o[2]}]
set_property -dict {PACKAGE_PIN T10 IOSTANDARD LVCMOS33} [get_ports {led_4bits_tri_o[3]}]

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
