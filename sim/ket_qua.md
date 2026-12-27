# Kết quả mô phỏng và tổng hợp

Số liệu trích từ log và báo cáo của Vivado 2022.2.

## Mô phỏng XSim (`run_xsim.bat`)

| Testbench | N | Nội dung đã kiểm | Lỗi | Kết quả |
|---|---|---|---|---|
| `tb_pe` | – | 405 kết quả trong 10.818 chu kỳ | 0 | Đạt |
| `tb_post_proc` | – | 8.487 kết quả | 0 | Đạt |
| `tb_array` | 1 | 75 kịch bản, 523 kết quả | 0 | Đạt |
| `tb_array` | 2 | 76 kịch bản, 2.304 kết quả | 0 | Đạt |
| `tb_array` | 3 | 77 kịch bản, 4.887 kết quả | 0 | Đạt |
| `tb_array` | 4 | 78 kịch bản, 9.136 kết quả | 0 | Đạt |
| `tb_array` | 8 | 82 kịch bản, 36.032 kết quả | 0 | Đạt |
| `tb_accel` | 1 | 60/60 ca vector; 5.855 lần ghi, 5.922 lần đọc AXI | 0 | Đạt |
| `tb_accel` | 2 | 61/61 ca vector; 11.005 lần ghi, 6.713 lần đọc AXI | 0 | Đạt |
| `tb_accel` | 3 | 62/62 ca vector; 15.204 lần ghi, 9.838 lần đọc AXI | 0 | Đạt |
| `tb_accel` | 4 | 87/87 ca vector; 30.994 lần ghi, 15.338 lần đọc AXI | 0 | Đạt |
| `tb_accel` | 8 | 63/63 ca vector; 36.183 lần ghi, 25.358 lần đọc AXI | 0 | Đạt |

Tổng số ca vector ở mức IP: 333.

## Quét kích thước mảng

Tổng hợp và implementation riêng khối IP trên XC7A35T, ràng buộc 10 ns (`synth_ooc.tcl`).

| N | LUT | FF | DSP48E1 | Block RAM | WNS (ns) | WHS (ns) |
|---|---|---|---|---|---|---|
| 1 | 607 | 407 | 3 | 1,5 | +0,520 | +0,088 |
| 2 | 957 | 476 | 7 | 3 | +0,863 | +0,084 |
| 3 | 1.317 | 645 | 13 | 4,5 | +0,724 | +0,097 |
| 4 | 1.782 | 831 | 21 | 6 | +0,390 | +0,118 |
| 8 | 3.795 | 1.898 | 73 | 12 | +0,603 | +0,139 |

## Các biến thể với N = 4

| Biến thể | LUT | FF | DSP48E1 | Block RAM | WNS (ns) | WHS (ns) |
|---|---|---|---|---|---|---|
| Bản nạp kit: có OVL, bộ nhân bằng DSP48E1 | 1.782 | 831 | 21 | 6 | +0,390 | +0,118 |
| Bỏ phần cứng của chế độ OVL (tham số `OVL_EN = 0`) | 1.730 | 814 | 21 | 6 | +0,512 | +0,083 |
| Bộ nhân của PE bằng LUT (macro `PE_LUT`) | 3.313 | 1.679 | 5 | 6 | +0,485 | +0,085 |

## Số tầng pipeline của PE

| PE | Ràng buộc | Độ trễ đường tới hạn trong mảng PE |
|---|---|---|
| Hai tầng (bản nạp kit) | 10 ns | 6,294 ns |
| Một tầng (macro `PE_1STAGE`) | 10 ns | 7,212 ns |
| Hai tầng (bản nạp kit) | 5 ns | 5,971 ns |
| Một tầng (macro `PE_1STAGE`) | 5 ns | 6,719 ns |

Ràng buộc 5 ns chỉ dùng để so độ trễ; ở mức này cả hai biến thể đều không đạt timing.
