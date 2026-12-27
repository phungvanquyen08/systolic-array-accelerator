/* proto.h - Giao thuc UART giua PC va firmware (115200 8N1).
 *
 *   Khung: 0x4B | CMD | LEN (u16 LE) | PAYLOAD (LEN byte) | CRC16 (u16 LE)
 *   CRC16-CCITT (da thuc 0x1021, gia tri dau 0xFFFF) tinh tren CMD, LEN, PAYLOAD.
 *   Moi lenh duoc tra loi bang khung CMD | 0x80, hoac khung 0xFF (loi) voi payload
 *   [ma loi u8, lenh goc u8]. Moi so nhieu byte la little-endian.
 *
 *   0x01 PING     -> 0x81: PARAMS u32, TMR_HZ u32, FW_VER u32, ket qua sa_init i8
 *   0x02 IMG      off u16, du lieu (<= 256 byte)          -> 0x82: off u16
 *   0x03 RUN      mode u8 (0 tung tile SEQ, 1 lo SEQ, 2 lo OVL,
 *                   3 lo SEQ va 4 lo OVL voi trinh dieu khien toi uu)
 *                 -> 0x83: status u8 (0 IP = phan mem, 1 lech, 2 loi IP), mismatch u32,
 *                    starts u32, cycles_sum u32, t_cfg, t_im2col, t_write, t_wait, t_read,
 *                    t_total_ip, t_sw (u32, don vi chu ky 100 MHz)
 *   0x04 GET      off u16, len u16 (<= 256), which u8 (0 ket qua IP, 1 ket qua phan mem)
 *                 -> 0x84: du lieu
 *   0x05 BENCH    idx u8 (0..3: K = 9, 27, 72, 400)
 *                 -> 0x85: idx u8, rc i8, K u32, T u32, cyc_seq u32, cyc_ovl u32, bad_seq u32, bad_ovl u32
 *   0x06 SWOPT    -> 0x86: so gia tri lech giua hai ban C u32, t_sw u32, t_sw_opt u32
 *   0x07 SELF     -> 0x87: 7 cap (so phep kiem u32, so loi u32)
 */
#ifndef PROTO_H
#define PROTO_H

#define PR_SYNC      0x4Bu
#define PR_MAXPAY    300u
#define FW_VERSION   0x00020000u

#define CMD_PING     0x01u
#define CMD_IMG      0x02u
#define CMD_RUN      0x03u
#define CMD_GET      0x04u
#define CMD_BENCH    0x05u
#define CMD_SWOPT    0x06u
#define CMD_SELF     0x07u
#define CMD_ERR      0xFFu

#define ERR_CRC      1u
#define ERR_LEN      2u
#define ERR_CMD      3u
#define ERR_ARG      4u

#endif
