/* app_opt.c - Ban C toi uu va trinh dieu khien IP toi uu cho lop loc anh 3x3x3 -> 4 kenh.
 *
 * Ca hai ham deu dung chung hai thu: anh da dich phai mot bit (preshift) va bang trong so dang
 * tong quat (trong so doc tu bo nho, khong loi dung viec Sobel co he so 0 hay tach duoc kenh mau).
 * Thoi gian dich anh va dung bang trong so nam trong thoi gian do cua tung ham.
 */
#include "app_opt.h"
#include "sa_driver.h"
#include "platform.h"

#ifdef __MICROBLAZE__
#define IP_PTR(off) ((volatile uint32_t *)(0x44A00000u + (off)))
#endif

static const int8_t H[N_FILT][3][3] = {
    {{-1, 0, 1}, {-2, 0, 2}, {-1, 0, 1}},
    {{-1, -2, -1}, {0, 0, 0}, {1, 2, 1}},
    {{1, 2, 1}, {2, 4, 2}, {1, 2, 1}},
    {{0, 1, 0}, {1, -4, 1}, {0, 1, 0}}
};
static const int8_t G[N_FILT] = {4, 4, 1, 4};
static const int8_t WC[IMG_C] = {2, 5, 1};

static int32_t  w32[K_DIM][N_FILT];
static int8_t   w8[K_DIM * N_FILT];
static uint32_t pre[IMG_BYTES / 4u];           /* a = p >> 1 cua ca anh */

static void build_weights(void)
{
    uint32_t u, v, c, n;
    for (u = 0; u < 3; u++) for (v = 0; v < 3; v++) for (c = 0; c < 3; c++) for (n = 0; n < N_FILT; n++) {
        int32_t w = G[n] * WC[c] * H[n][u][v];
        w32[(u * 3 + v) * 3 + c][n] = w;
        w8[((u * 3 + v) * 3 + c) * N_FILT + n] = (int8_t)w;
    }
}

/* Dich phai mot bit bon diem anh trong mot lan (anh dau vao can theo bien 4 byte). */
static void preshift(const uint8_t *img)
{
    const uint32_t *s = (const uint32_t *)(const void *)img;
    uint32_t i;
    for (i = 0; i < IMG_BYTES / 4u; i++) pre[i] = (s[i] >> 1) & 0x7F7F7F7Fu;
}

/* ------------------------------------------------------------ C toi uu */
#define MAC4(p, b, k) do { int32_t a_ = (p)[b]; \
    s0 += a_ * w[k][0]; s1 += a_ * w[k][1]; s2 += a_ * w[k][2]; s3 += a_ * w[k][3]; } while (0)
#define ROW9(p, k) do { MAC4(p,0,(k)+0); MAC4(p,1,(k)+1); MAC4(p,2,(k)+2); MAC4(p,3,(k)+3); MAC4(p,4,(k)+4); \
    MAC4(p,5,(k)+5); MAC4(p,6,(k)+6); MAC4(p,7,(k)+7); MAC4(p,8,(k)+8); } while (0)

/* |acc| <= 27 * 127 * 127 < 2^19 va M0 = 1 nen 32 bit du cho ca phan hau xu ly. */
static inline uint8_t post32(int32_t acc)
{
    int32_t v = (acc * (int32_t)QUANT_M0 + (1 << (QUANT_SHIFT - 1u))) >> QUANT_SHIFT;
    if (v > 127) v = 127;
    if (v < -128) v = -128;
    return (uint8_t)v;
}

void conv2d_sw_opt(const uint8_t *img, uint8_t *out)
{
    const int32_t (*w)[N_FILT] = (const int32_t (*)[N_FILT])w32;
    const uint8_t *p0;
    uint32_t y, x;
    build_weights();
    preshift(img);
    p0 = (const uint8_t *)pre;
    for (y = 0; y < OUT_H; y++, p0 += 2u * IMG_C)            /* bo qua 2 cot cuoi cua hang */
        for (x = 0; x < OUT_W; x++, p0 += IMG_C, out += N_FILT) {
            const uint8_t *p1 = p0 + IMG_W * IMG_C, *p2 = p1 + IMG_W * IMG_C;
            int32_t s0 = 0, s1 = 0, s2 = 0, s3 = 0;
            ROW9(p0, 0); ROW9(p1, 9); ROW9(p2, 18);
            out[0] = post32(s0); out[1] = post32(s1); out[2] = post32(s2); out[3] = post32(s3);
        }
}

/* ------------------------------------------------------------ dung IP, phan mem toi uu */
#define BATCH_T 18u

static inline void copy9(uint8_t *d, const uint8_t *s)
{
    d[0] = s[0]; d[1] = s[1]; d[2] = s[2]; d[3] = s[3]; d[4] = s[4];
    d[5] = s[5]; d[6] = s[6]; d[7] = s[7]; d[8] = s[8];
}

static void write_bank(uint32_t bank, const uint32_t *s, uint32_t words)
{
#ifdef __MICROBLAZE__
    volatile uint32_t *d = IP_PTR(SA_A_WIN(bank));
    while (words >= 4u) { d[0] = s[0]; d[1] = s[1]; d[2] = s[2]; d[3] = s[3]; d += 4; s += 4; words -= 4u; }
    while (words) { *d++ = *s++; words--; }
#else
    uint32_t i;
    for (i = 0; i < words; i++) hw_wr(SA_A_WIN(bank) + 4u * i, s[i]);
#endif
}

/* Voi N = 4, mot tu cua buf_c la dung bon kenh ra cua mot vi tri: chep thang, cach nhau N vi tri. */
static void read_bank(uint32_t bank, uint32_t *d, uint32_t words)
{
#ifdef __MICROBLAZE__
    const volatile uint32_t *s = IP_PTR(SA_C_WIN(bank));
    while (words) { *d = *s++; d += SA_N; words--; }
#else
    uint32_t i;
    for (i = 0; i < words; i++) d[i * SA_N] = hw_rd(SA_C_WIN(bank) + 4u * i);
#endif
}

int conv2d_ip_opt(const uint8_t *img, uint8_t *out, int ovl, conv_stats_t *st)
{
    static uint32_t bank[SA_N][SA_KMAX / 4u + 1u];
    const int32_t bias[SA_N] = {0, 0, 0, 0};
    uint32_t *o32 = (uint32_t *)(void *)out;
    const uint8_t *p;
    uint32_t t0, t1, tstart, tg, cyc, i, t, x = 0;
    int rc;

    st->starts = st->cycles_sum = 0;
    st->t_cfg = st->t_im2col = st->t_write = st->t_wait = st->t_read = 0;
    tstart = tmr_now();
    build_weights();
    sa_set_layer(K_DIM, QUANT_M0, QUANT_SHIFT, bias, SA_CTRL_POST);
    sa_load_b(0, w8, K_DIM);
    t0 = tmr_now(); st->t_cfg = t0 - tstart;
    preshift(img);                                  /* tinh vao thoi gian chuan bi du lieu */
    st->t_im2col = tmr_now() - t0;
    p = (const uint8_t *)pre;

    for (tg = 0; tg < N_TILES; tg += BATCH_T) {
        uint32_t T = (N_TILES - tg < BATCH_T) ? (N_TILES - tg) : BATCH_T;
        uint32_t words = (T * K_DIM + 3u) / 4u;
        uint8_t *d[SA_N];
        for (i = 0; i < SA_N; i++) d[i] = (uint8_t *)bank[i];

        t0 = tmr_now();
        for (t = 0; t < T; t++)
            for (i = 0; i < SA_N; i++) {            /* mot hang im2col = ba doan 9 byte lien tiep */
                uint8_t *q = d[i];
                copy9(q, p);
                copy9(q + 9, p + IMG_W * IMG_C);
                copy9(q + 18, p + 2u * IMG_W * IMG_C);
                d[i] = q + K_DIM;
                p += IMG_C;
                if (++x == OUT_W) { x = 0; p += 2u * IMG_C; }
            }
        t1 = tmr_now(); st->t_im2col += t1 - t0;

        for (i = 0; i < SA_N; i++) write_bank(i, bank[i], words);
        t0 = tmr_now(); st->t_write += t0 - t1;

        rc = sa_run(T, ovl, SA_CTRL_POST, &cyc);
        t1 = tmr_now(); st->t_wait += t1 - t0;
        if (rc != SA_OK) return rc;
        st->starts++; st->cycles_sum += cyc;

        for (i = 0; i < SA_N; i++) read_bank(i, o32 + tg * SA_N + i, T);
        t0 = tmr_now(); st->t_read += t0 - t1;
    }
    st->t_total = tmr_now() - tstart;
    return SA_OK;
}
