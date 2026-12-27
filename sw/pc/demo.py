#!/usr/bin/env python3
"""demo.py - Demo ngan tren kit: gui mot anh, chay C toi uu va IP (SEQ, OVL), so voi NumPy, mo anh ket qua."""
import argparse, os, struct, sys, time
import numpy as np
from pc_demo import (SerialLink, transact, golden, load_image, send_image, run_mode, get_output,
                     predicted_cycles, show, CMD_PING)


def tim_kit():
    from serial.tools import list_ports
    for q in list_ports.comports():
        if q.vid != 0x0403:                 # chip USB-UART cua kit Arty (FTDI)
            continue
        try:
            l = SerialLink(q.device, 115200, timeout=1)
            v = struct.unpack("<IIIb", transact(l, CMD_PING))
            l.s.timeout = 20
            return l, q.device, v
        except Exception:
            try: l.s.close()
            except Exception: pass
    return None, None, None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("anh", nargs="?"); ap.add_argument("--port")
    a = ap.parse_args()
    if a.port:
        l = SerialLink(a.port, 115200, timeout=20)
        ten, v = a.port, struct.unpack("<IIIb", transact(l, CMD_PING))
    else:
        l, ten, v = tim_kit()
    if l is None:
        sys.exit("KHONG THAY KIT: kiem tra day USB, dong chuong trinh dang giu cong COM, roi nap lai bang sw/vitis/run_kit.bat")
    par, hz, ver, rc = v
    if rc != 0 or ver != 0x00020000:
        sys.exit("Sai firmware: nap lai bang sw/vitis/run_kit.bat")
    print(f"[1] Ket noi kit Arty A7-35T tai {ten}: mang {par & 255}x{par & 255} PE, {hz / 1e6:.0f} MHz")
    img = load_image(a.anh); gold = golden(img)
    send_image(l, img)
    print(f"[2] Da gui anh 64x64 mau ({img.size} byte) xuong kit" + (f": {os.path.basename(a.anh)}" if a.anh else ""))
    mm, _, t_c = struct.unpack("<3I", transact(l, 0x06))
    us = lambda t: t * 1e6 / hz
    ok = mm == 0
    print("[3] Chay lop tich chap 3x3, 4 bo loc\n")
    print(f"    {'':<24}{'thoi gian':>14}{'chu ky IP':>12}{'trung NumPy':>16}")
    print(f"    {'C toi uu (MicroBlaze)':<24}{us(t_c):>11.1f} us{'-':>12}{'':>16}")
    for m, t in ((3, "IP, che do SEQ"), (4, "IP, che do OVL")):
        r = run_mode(l, m); out = get_output(l)
        bad = int(np.count_nonzero(out != gold))
        ok &= r["status"] == 0 and bad == 0 and r["cycles"] == predicted_cycles(m - 2)
        print(f"    {t:<24}{us(r['t_total']):>11.1f} us{r['cycles']:>12}{f'{out.size - bad}/{out.size}':>16}")
    print(f"\n[4] IP (OVL) nhanh hon C toi uu {t_c / r['t_total']:.2f} lan")
    print("\n==== " + ("PASS" if ok else "FAIL") + " ====   (LD5 sang = PASS)" )
    f = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ket_qua_demo.png")
    show(img, out, gold, f)
    if hasattr(os, "startfile"):
        os.startfile(os.path.abspath(f))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
