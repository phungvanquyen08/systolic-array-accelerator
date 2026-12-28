# Systolic array nhân ma trận INT8 trên FPGA

## Tổng quan

`systolic_accel` là khối IP nhân ma trận số nguyên 8 bit, dùng làm lõi tính toán cho mạng CNN. IP được mô tả bằng SystemVerilog, hoạt động ở 100 MHz trên kit Arty A7-35T và được bộ xử lý mềm MicroBlaze điều khiển qua giao tiếp AXI4-Lite.

Phép tích chập được đưa về phép nhân ma trận C = A × B theo phương pháp im2col: mỗi hàng của A là một cửa sổ ảnh, mỗi cột của B là một bộ lọc.

Báo cáo đầy đủ: [BaoCao.pdf](BaoCao.pdf).

## Kiến trúc

![Luồng dữ liệu của IP](docs/kien_truc.png)

*Luồng dữ liệu của IP. Nét liền: dữ liệu; nét đứt: điều khiển và cấu hình.*

| Khối | Chức năng |
|---|---|
| `axi_lite_if` | Giao tiếp AXI4-Lite, tập thanh ghi và vùng địa chỉ của các bộ đệm A, B, C |
| `tile_buf` | Bộ đệm dữ liệu A, B và kết quả C, chia thành N bank |
| `data_feeder` | Đọc bộ đệm và tạo độ trễ lệch pha cho dữ liệu vào mảng |
| `systolic_array` | Mảng 4×4 phần tử xử lý kiểu output-stationary, 16 phép nhân – cộng dồn mỗi chu kỳ |
| `out_stage`, `post_proc` | Thu kết quả, cộng bias, lượng tử hóa lại về INT8, ReLU |
| `ctrl_fsm` | Điều khiển trình tự xử lý và đếm số chu kỳ |

IP xử lý dữ liệu theo từng tile, mỗi tile cho một khối kết quả 4×4, với hai chế độ:

- **SEQ (tuần tự):** tile kế tiếp được nạp sau khi tile hiện tại ghi xong kết quả.
- **OVL (chồng lấp):** tile kế tiếp được nạp ngay sau phần tử cuối của tile hiện tại, giảm thời gian chờ của các phần tử xử lý.

## Thử nghiệm trên kit

### Bài toán

Một lớp tích chập 3×3 với 3 kênh vào và 4 kênh ra, trọng số là các bộ lọc Sobel-x, Sobel-y, Gaussian và Laplacian, áp dụng cho ảnh màu 64×64. Phép nhân ma trận tương ứng có kích thước (3844×27) × (27×4).

### Phương pháp đo

Cùng một ảnh được xử lý lần lượt bằng chương trình C tối ưu trên MicroBlaze và bằng IP ở hai chế độ. Thời gian được đo bằng AXI Timer, bao gồm chuẩn bị dữ liệu, truyền qua AXI4-Lite và tính toán, không bao gồm truyền ảnh qua UART. Kết quả của IP được đối chiếu từng giá trị với NumPy.

### Kết quả

| Cấu hình | Thời gian (ms) | Số chu kỳ của IP | Tăng tốc | Trùng với NumPy |
|---|---|---|---|---|
| C tối ưu trên MicroBlaze | 21,43 | – | 1,00× | – |
| IP, chế độ SEQ | 8,00 | 39.401 | 2,68× | 15.376/15.376 |
| **IP, chế độ OVL** | **7,87** | **26.703** | **2,72×** | **15.376/15.376** |

![Kết quả lọc ảnh](docs/ket_qua_loc_anh.png)

*Kết quả của bốn bộ lọc. Hàng trên: FPGA; hàng dưới: NumPy.*

### Video

Ảnh đầu vào do người dùng cung cấp:

https://github.com/user-attachments/assets/63374ec6-2adb-4d62-b7d2-9d182d34d102

Ảnh kiểm tra mặc định của chương trình:

https://github.com/user-attachments/assets/a18f4b02-98a7-41d7-b081-f7853005b2f9

## Kiểm chứng và tài nguyên

| Hạng mục | Kết quả |
|---|---|
| Mô phỏng XSim | 12/12 testbench đạt, 333/333 bộ vector trùng từng bit ([sim/ket_qua.md](sim/ket_qua.md)) |
| Kiểm tra trên kit | 30 ảnh, 461.280/461.280 giá trị trùng với NumPy ([soc/nhat_ky_do_kit.txt](soc/nhat_ky_do_kit.txt)) |
| Tài nguyên khối IP | 1.782 LUT, 831 FF, 21 DSP48E1, 6 Block RAM |
| Timing toàn hệ thống | WNS +0,431 ns ở 100 MHz ([soc/timing.rpt](soc/timing.rpt)) |

## Hạn chế

- Chuẩn bị và truyền dữ liệu qua AXI4-Lite chiếm 94,3% thời gian xử lý. Do đó chế độ OVL giảm 32% số chu kỳ của IP nhưng chỉ giảm 1,6% thời gian toàn hệ thống so với SEQ.
- Thử nghiệm giới hạn ở một lớp tích chập với trọng số cố định, chưa triển khai mạng CNN nhiều lớp.

## Cấu trúc mã nguồn

```
rtl/    mã nguồn IP, module trên cùng: systolic_accel_top.sv
tb/     testbench
sim/    script mô phỏng và tổng hợp riêng IP; model/: mô hình tham chiếu Python
soc/    script dựng hệ thống MicroBlaze, bitstream, firmware, báo cáo Vivado
sw/     fw/: phần mềm nhúng C; pc/: chương trình Python; vitis/: build và nạp kit
```

## Hướng dẫn sử dụng

**Yêu cầu:** Vivado và Vitis 2022.2; Python 3 với `numpy`, `pillow`, `matplotlib`, `pyserial`. Các lệnh được thực hiện trong cửa sổ lệnh đã nạp `settings64.bat` của Vivado. Các tệp `.bat` trong `sw\vitis` sử dụng Vitis tại `C:\Xilinx`; cần chỉnh lại đường dẫn nếu cài đặt ở vị trí khác.

**Nạp kit và chạy thử nghiệm** với bitstream và firmware có sẵn trong `soc/`:

```
sw\vitis\run_kit.bat
python sw\pc\demo.py sw\pc\anh_thu.webp
```

**Mô phỏng** 12 testbench và hiển thị dạng sóng của hai chế độ:

```
cd sim
run_xsim.bat
wave.bat
```

**Dựng lại hệ thống và firmware:**

```
cd soc
vivado -mode batch -source build_soc.tcl -tclargs 4 tm
cd ..\sw\vitis
build_fw.bat
```
