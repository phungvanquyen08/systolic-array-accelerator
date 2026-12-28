# Systolic array nhân ma trận INT8

`systolic_accel` là khối IP nhân ma trận số nguyên 8 bit viết bằng SystemVerilog, gồm mảng 4×4 phần tử xử lý kiểu output-stationary và giao tiếp AXI4-Lite. IP chạy cùng MicroBlaze trên kit Arty A7-35T và được thử với một lớp tích chập 3×3 (3 kênh vào, 4 kênh ra) lọc ảnh màu 64×64.

IP có hai chế độ: tuần tự (SEQ), khối dữ liệu sau chờ khối trước ghi xong kết quả; và chồng lấp (OVL), khối sau vào mảng ngay sau khối trước.

Chi tiết thiết kế và đánh giá: [BaoCao.pdf](BaoCao.pdf).

![Luồng dữ liệu của IP](docs/kien_truc.png)

Nét liền là dữ liệu, nét đứt là điều khiển và cấu hình.

## Kết quả

| Hạng mục | Kết quả |
|---|---|
| Mô phỏng | 12/12 testbench đạt, 333/333 ca trùng từng bit ([sim/ket_qua.md](sim/ket_qua.md)) |
| Tài nguyên khối IP | 1.782 LUT, 831 FF, 21 DSP48E1, 6 Block RAM |
| Timing toàn hệ thống | WNS +0,431 ns ở 100 MHz ([soc/timing.rpt](soc/timing.rpt)) |
| Kiểm tra trên kit | 30 ảnh, 461.280 giá trị trùng với NumPy ([soc/nhat_ky_do_kit.txt](soc/nhat_ky_do_kit.txt)) |
| Số chu kỳ lớp lọc ảnh | SEQ 39.401, OVL 26.703 |
| Thời gian lớp lọc ảnh | 7,9 ms, so với 21,4 ms của bản C tối ưu trên MicroBlaze |

![Kết quả lọc ảnh: hàng trên do FPGA tính, hàng dưới do NumPy tính](docs/ket_qua_loc_anh.png)

<img src="docs/kit.jpg" width="480" alt="Chạy trên kit Arty A7-35T">

## Video demo

Lọc ảnh bất kỳ do người dùng đưa vào:

https://github.com/user-attachments/assets/63374ec6-2adb-4d62-b7d2-9d182d34d102

Lọc ảnh mẫu của chương trình:

https://github.com/user-attachments/assets/a18f4b02-98a7-41d7-b081-f7853005b2f9

## Cấu trúc

```
rtl/    mã nguồn IP, module trên cùng: systolic_accel_top.sv
tb/     testbench
sim/    script mô phỏng và tổng hợp riêng IP; model/: mô hình tham chiếu Python
soc/    script dựng hệ thống MicroBlaze, bitstream, firmware, báo cáo Vivado
sw/     fw/: phần mềm nhúng C; pc/: chương trình Python; vitis/: build và nạp kit
```

## Cách chạy

Cần Vivado và Vitis 2022.2, Python 3 với `numpy pillow matplotlib pyserial`. Các lệnh dưới đây chạy trong cửa sổ lệnh đã gọi `settings64.bat` của Vivado. Các tệp `.bat` trong `sw\vitis` gọi Vitis ở `C:\Xilinx`, cần sửa lại nếu cài ở nơi khác.

Mô phỏng 12 testbench, hoặc mở dạng sóng của hai chế độ:

```
cd sim
run_xsim.bat
wave.bat
```

Dựng lại hệ thống và firmware:

```
cd soc
vivado -mode batch -source build_soc.tcl -tclargs 4 tm
cd ..\sw\vitis
build_fw.bat
```

Nạp kit bằng bitstream và firmware có sẵn trong `soc/`, rồi chạy thử:

```
sw\vitis\run_kit.bat
python sw\pc\demo.py sw\pc\anh_thu.webp
```

## Hạn chế

- Chuẩn bị và truyền dữ liệu qua AXI4-Lite chiếm 94,3% thời gian, nên OVL giảm 32% số chu kỳ của lõi nhưng chỉ giảm 1,6% thời gian toàn hệ thống.
- Mới chạy một lớp tích chập với bộ lọc cố định, chưa phải một mạng CNN nhiều lớp.
