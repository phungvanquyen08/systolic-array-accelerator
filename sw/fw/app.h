/* app.h - Ung dung: lop tich chap loc anh 3x3x3, 4 bo loc, anh 64x64x3 -> 4 ban do 62x62. */
#ifndef APP_H
#define APP_H
#include <stdint.h>

#define IMG_H      64u
#define IMG_W      64u
#define IMG_C      3u
#define IMG_BYTES  (IMG_H * IMG_W * IMG_C)      /* 12288 */
#define OUT_H      62u
#define OUT_W      62u
#define N_POS      (OUT_H * OUT_W)              /* 3844 vi tri dau ra = M */
#define K_DIM      27u                          /* 3 x 3 x 3 */
#define N_FILT     4u
#define OUT_BYTES  (N_POS * N_FILT)             /* 15376 */
#define N_TILES    (N_POS / 4u)                 /* 961 */

#define QUANT_M0    1u
#define QUANT_SHIFT 7u

enum { MODE_TILE = 0, MODE_BATCH_SEQ = 1, MODE_BATCH_OVL = 2 };

typedef struct {
    uint32_t starts;        /* so lan START */
    uint32_t cycles_sum;    /* tong CYCLES doc tu IP */
    uint32_t t_cfg;         /* cau hinh lop + nap trong so */
    uint32_t t_im2col;      /* dung du lieu im2col */
    uint32_t t_write;       /* ghi buf_a */
    uint32_t t_wait;        /* tu START toi DONE */
    uint32_t t_read;        /* doc buf_c */
    uint32_t t_total;       /* tong thoi gian conv2d_ip */
} conv_stats_t;

typedef struct {
    uint32_t k, t;
    uint32_t cyc_seq, cyc_ovl;
    uint32_t bad_seq, bad_ovl;
} bench_res_t;

#define BENCH_COUNT 5u

/* out: OUT_BYTES byte, out[m*4 + q] = kenh q cua vi tri m = y*62 + x (INT8) */
int  conv2d_ip(const uint8_t *img, uint8_t *out, int mode, conv_stats_t *st);
void conv2d_sw(const uint8_t *img, uint8_t *out);
/* GEMM do loi, idx = 0..3 ung K = 9, 27, 72, 400; so IP voi phan mem o ca SEQ va OVL */
int  bench_run(uint32_t idx, bench_res_t *r);

#endif
