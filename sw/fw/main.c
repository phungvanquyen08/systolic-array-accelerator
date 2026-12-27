/* main.c - Vong lap chinh: nhan lenh tu PC qua UART, chay lop tich chap tren IP va bang phan mem. */
#include <stdint.h>
#include <string.h>
#include "platform.h"
#include "sa_driver.h"
#include "app.h"
#include "app_opt.h"
#include "proto.h"

static uint8_t img[IMG_BYTES] __attribute__((aligned(4)));
static uint8_t out_ip[OUT_BYTES] __attribute__((aligned(4)));
static uint8_t out_sw[OUT_BYTES] __attribute__((aligned(4)));
static uint8_t pay[PR_MAXPAY];
static uint8_t rsp[PR_MAXPAY];

/* ------------------------------------------------------------------ CRC, khung */
static uint16_t crc16(uint16_t crc, const uint8_t *p, uint32_t n)
{
    uint32_t i, b;
    for (i = 0; i < n; i++) {
        crc ^= (uint16_t)p[i] << 8;
        for (b = 0; b < 8; b++) crc = (crc & 0x8000u) ? (uint16_t)((crc << 1) ^ 0x1021u) : (uint16_t)(crc << 1);
    }
    return crc;
}

static void send_frame(uint8_t cmd, const uint8_t *p, uint32_t n)
{
    uint8_t h[3];
    uint16_t c;
    uint32_t i;
    h[0] = cmd; h[1] = (uint8_t)n; h[2] = (uint8_t)(n >> 8);
    c = crc16(0xFFFFu, h, 3);
    c = crc16(c, p, n);
    uart_putc(PR_SYNC);
    for (i = 0; i < 3; i++) uart_putc(h[i]);
    for (i = 0; i < n; i++) uart_putc(p[i]);
    uart_putc((uint8_t)c); uart_putc((uint8_t)(c >> 8));
}

static void send_err(uint8_t code, uint8_t cmd)
{
    uint8_t e[2];
    e[0] = code; e[1] = cmd;
    send_frame(CMD_ERR, e, 2);
}

/* tra 0: co khung hop le; 1: loi CRC/do dai (da bao loi); -1: het du lieu */
static int recv_frame(uint8_t *cmd, uint32_t *len)
{
    uint8_t h[3];
    int c, i;
    uint32_t n;
    uint16_t crc, got;
    do { c = uart_getc(); if (c < 0) return -1; } while (c != PR_SYNC);
    for (i = 0; i < 3; i++) { c = uart_getc(); if (c < 0) return -1; h[i] = (uint8_t)c; }
    n = (uint32_t)h[1] | ((uint32_t)h[2] << 8);
    if (n > PR_MAXPAY) { send_err(ERR_LEN, h[0]); return 1; }
    for (i = 0; i < (int)n; i++) { c = uart_getc(); if (c < 0) return -1; pay[i] = (uint8_t)c; }
    c = uart_getc(); if (c < 0) return -1; got = (uint16_t)c;
    c = uart_getc(); if (c < 0) return -1; got |= (uint16_t)((uint16_t)c << 8);
    crc = crc16(crc16(0xFFFFu, h, 3), pay, n);
    if (crc != got) { send_err(ERR_CRC, h[0]); return 1; }
    *cmd = h[0]; *len = n;
    return 0;
}

static uint32_t rd16(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8); }
static uint8_t *wr32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24);
    return p + 4;
}

/* ------------------------------------------------------------------ chuong trinh chinh */
int main(void)
{
    sa_info_t info;
    int init_rc;
    uint8_t cmd;
    uint32_t len;

    tmr_init();
    led_set(0);
    init_rc = sa_init(&info);

    for (;;) {
        int r = recv_frame(&cmd, &len);
        if (r < 0) break;
        if (r > 0) continue;

        switch (cmd) {
        case CMD_PING: {
            uint8_t *p = rsp;
            p = wr32(p, hw_rd(SA_PARAMS));
            p = wr32(p, TMR_HZ);
            p = wr32(p, FW_VERSION);
            *p++ = (uint8_t)(int8_t)init_rc;
            send_frame(CMD_PING | 0x80u, rsp, (uint32_t)(p - rsp));
            break;
        }
        case CMD_IMG: {
            uint32_t off, n;
            if (len < 2) { send_err(ERR_LEN, cmd); break; }
            off = rd16(pay); n = len - 2;
            if (n > 256u || off + n > IMG_BYTES) { send_err(ERR_ARG, cmd); break; }
            memcpy(&img[off], &pay[2], n);
            send_frame(CMD_IMG | 0x80u, pay, 2);
            break;
        }
        case CMD_RUN: {
            conv_stats_t st;
            uint32_t mism = 0, i, t_sw, t0;
            uint8_t status, *p = rsp;
            int rc;
            if (len != 1 || pay[0] > MODE_OPT_OVL) { send_err(ERR_ARG, cmd); break; }
            led_set(1u);                                   /* dang tinh */
            memset(&st, 0, sizeof(st));
            rc = (init_rc == SA_OK) ? (pay[0] >= MODE_OPT_SEQ ? conv2d_ip_opt(img, out_ip, pay[0] == MODE_OPT_OVL, &st)
                                                            : conv2d_ip(img, out_ip, pay[0], &st)) : init_rc;
            t0 = tmr_now();
            conv2d_sw(img, out_sw);
            t_sw = tmr_now() - t0;
            for (i = 0; i < OUT_BYTES; i++) mism += (out_ip[i] != out_sw[i]);
            status = (rc != SA_OK) ? 2u : (mism ? 1u : 0u);
            led_set(status == 0 ? 2u : 4u);                /* PASS hoac FAIL */
            *p++ = status;
            p = wr32(p, mism);
            p = wr32(p, st.starts);
            p = wr32(p, st.cycles_sum);
            p = wr32(p, st.t_cfg);
            p = wr32(p, st.t_im2col);
            p = wr32(p, st.t_write);
            p = wr32(p, st.t_wait);
            p = wr32(p, st.t_read);
            p = wr32(p, st.t_total);
            p = wr32(p, t_sw);
            send_frame(CMD_RUN | 0x80u, rsp, (uint32_t)(p - rsp));
            break;
        }
        case CMD_GET: {
            uint32_t off, n;
            const uint8_t *src;
            if (len != 5) { send_err(ERR_LEN, cmd); break; }
            off = rd16(pay); n = rd16(pay + 2);
            src = pay[4] ? out_sw : out_ip;
            if (n > 256u || off + n > OUT_BYTES) { send_err(ERR_ARG, cmd); break; }
            send_frame(CMD_GET | 0x80u, &src[off], n);
            break;
        }
        case CMD_BENCH: {
            bench_res_t br;
            uint8_t *p = rsp;
            int rc;
            if (len != 1 || pay[0] >= BENCH_COUNT) { send_err(ERR_ARG, cmd); break; }
            memset(&br, 0, sizeof(br));
            led_set(1u);
            rc = (init_rc == SA_OK) ? bench_run(pay[0], &br) : init_rc;
            led_set((rc == SA_OK && br.bad_seq == 0 && br.bad_ovl == 0) ? 2u : 4u);
            *p++ = pay[0];
            *p++ = (uint8_t)(int8_t)rc;
            p = wr32(p, br.k);
            p = wr32(p, br.t);
            p = wr32(p, br.cyc_seq);
            p = wr32(p, br.cyc_ovl);
            p = wr32(p, br.bad_seq);
            p = wr32(p, br.bad_ovl);
            send_frame(CMD_BENCH | 0x80u, rsp, (uint32_t)(p - rsp));
            break;
        }
        case CMD_SWOPT: {                                  /* hai ban C tren cung anh: dem gia tri lech, do thoi gian */
            uint32_t t0, t_sw, t_opt, i, mism = 0;
            uint8_t *p = rsp;
            t0 = tmr_now(); conv2d_sw(img, out_ip);     t_sw  = tmr_now() - t0;
            t0 = tmr_now(); conv2d_sw_opt(img, out_sw); t_opt = tmr_now() - t0;
            for (i = 0; i < OUT_BYTES; i++) mism += (out_ip[i] != out_sw[i]);
            p = wr32(p, mism); p = wr32(p, t_sw); p = wr32(p, t_opt);
            send_frame(CMD_SWOPT | 0x80u, rsp, (uint32_t)(p - rsp));
            break;
        }
        case CMD_SELF: {
            self_res_t sr[SELF_COUNT];
            uint32_t i, bad = 0;
            uint8_t *p = rsp;
            if (init_rc != SA_OK) { send_err(ERR_ARG, cmd); break; }
            led_set(1u);
            selftest_run(sr);
            for (i = 0; i < SELF_COUNT; i++) { p = wr32(p, sr[i].checked); p = wr32(p, sr[i].bad); bad += sr[i].bad; }
            led_set(bad ? 4u : 2u);
            send_frame(CMD_SELF | 0x80u, rsp, (uint32_t)(p - rsp));
            break;
        }
        default:
            send_err(ERR_CMD, cmd);
        }
    }
    return 0;
}
