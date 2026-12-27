#include "app.h"
#include "sa_driver.h"
#include "platform.h"

/* ------------------------------------------------------------------ bo loc */
/* W(u,v,c,n) = g[n] * wc[c] * H[n][u][v]; wc = (2,5,1) cho R, G, B. */
static const int8_t H[N_FILT][3][3] = {
    {{-1, 0, 1}, {-2, 0, 2}, {-1, 0, 1}},    /* Sobel-x */
    {{-1, -2, -1}, {0, 0, 0}, {1, 2, 1}},    /* Sobel-y */
    {{1, 2, 1}, {2, 4, 2}, {1, 2, 1}},       /* Gaussian */
    {{0, 1, 0}, {1, -4, 1}, {0, 1, 0}}       /* Laplacian */
};
static const int8_t G[N_FILT]  = {4, 4, 1, 4};
static const int8_t WC[IMG_C]  = {2, 5, 1};

static int8_t wmat[K_DIM * N_FILT];          /* B: hang k = (u*3+v)*3+c, cot n */
static void build_weights(void)
{
    uint32_t u, v, c, n;
    for (u = 0; u < 3; u++) for (v = 0; v < 3; v++) for (c = 0; c < 3; c++) for (n = 0; n < N_FILT; n++)
        wmat[((u * 3 + v) * 3 + c) * N_FILT + n] = (int8_t)(G[n] * WC[c] * H[n][u][v]);
}

/* mot hang im2col cho vi tri (y, x): K_DIM byte, a = p >> 1 */
static void im2col_row(const uint8_t *img, uint32_t y, uint32_t x, uint8_t *row)
{
    uint32_t u, v, c, k = 0;
    for (u = 0; u < 3; u++)
        for (v = 0; v < 3; v++) {
            const uint8_t *p = img + ((y + u) * IMG_W + (x + v)) * IMG_C;
            for (c = 0; c < IMG_C; c++) row[k++] = (uint8_t)(p[c] >> 1);
        }
}

/* ------------------------------------------------------------ conv2d bang IP */
#define BATCH_T  18u   /* 18 tile x 27 byte = 486 <= KMAX */

int conv2d_ip(const uint8_t *img, uint8_t *out, int mode, conv_stats_t *st)
{
    static uint8_t bank[SA_N][SA_KMAX + 4u];
    static uint32_t words[BATCH_T];
    const int32_t bias[SA_N] = {0, 0, 0, 0};
    uint32_t t0, t1, tstart, tg = 0, cyc, i, t, j;
    uint32_t tmax = (mode == MODE_TILE) ? 1u : BATCH_T;
    uint32_t flags = SA_CTRL_POST;           /* ReLU tat de giu dau cua dao ham */
    int rc;

    st->starts = st->cycles_sum = 0;
    st->t_cfg = st->t_im2col = st->t_write = st->t_wait = st->t_read = 0;
    tstart = tmr_now();

    build_weights();
    sa_set_layer(K_DIM, QUANT_M0, QUANT_SHIFT, bias, flags);
    sa_load_b(0, wmat, K_DIM);
    st->t_cfg = tmr_now() - tstart;

    while (tg < N_TILES) {
        uint32_t T = (N_TILES - tg < tmax) ? (N_TILES - tg) : tmax;
        uint32_t nbytes = T * K_DIM;

        t0 = tmr_now();
        for (t = 0; t < T; t++)
            for (i = 0; i < SA_N; i++) {
                uint32_t m = (tg + t) * SA_N + i;
                im2col_row(img, m / OUT_W, m % OUT_W, &bank[i][t * K_DIM]);
            }
        t1 = tmr_now(); st->t_im2col += t1 - t0;

        for (i = 0; i < SA_N; i++) sa_load_a_bank(i, bank[i], nbytes);
        t0 = tmr_now(); st->t_write += t0 - t1;

        rc = sa_run(T, mode == MODE_BATCH_OVL, flags, &cyc);
        t1 = tmr_now(); st->t_wait += t1 - t0;
        if (rc != SA_OK) return rc;
        st->starts++; st->cycles_sum += cyc;

        for (i = 0; i < SA_N; i++) {
            sa_read_c(i, 0, T, words);
            for (t = 0; t < T; t++) {
                uint32_t m = (tg + t) * SA_N + i;
                for (j = 0; j < SA_N; j++) out[m * N_FILT + j] = (uint8_t)(words[t] >> (8u * j));
            }
        }
        t0 = tmr_now(); st->t_read += t0 - t1;
        tg += T;
    }
    st->t_total = tmr_now() - tstart;
    return SA_OK;
}

/* ---------------------------------------------------------- conv2d bang phan mem */
void conv2d_sw(const uint8_t *img, uint8_t *out)
{
    uint32_t y, x, u, v, c, n;
    build_weights();
    for (y = 0; y < OUT_H; y++)
        for (x = 0; x < OUT_W; x++)
            for (n = 0; n < N_FILT; n++) {
                int64_t acc = 0;
                for (u = 0; u < 3; u++) for (v = 0; v < 3; v++) for (c = 0; c < IMG_C; c++)
                    acc += (int32_t)(img[((y + u) * IMG_W + (x + v)) * IMG_C + c] >> 1)
                         * (int32_t)wmat[((u * 3 + v) * 3 + c) * N_FILT + n];
                out[(y * OUT_W + x) * N_FILT + n] =
                    (uint8_t)sa_post_ref(acc, 0, QUANT_M0, QUANT_SHIFT, 0);
            }
}

/* -------------------------------------------------------------- bo phep GEMM */
static const uint16_t BK[BENCH_COUNT] = {9, 27, 72, 400, 3};   /* ca cuoi: K < N, OVL phai chen chu ky trong */
static const uint16_t BT[BENCH_COUNT] = {56, 18, 7, 1, 3};

static uint32_t lcg_state;
static int8_t lcg_i8(void)
{
    lcg_state = lcg_state * 1664525u + 1013904223u;
    return (int8_t)(lcg_state >> 24);
}

int bench_run(uint32_t idx, bench_res_t *r)
{
    static int8_t  A[2048];            /* T*4 hang x K */
    static int8_t  B[400 * SA_N];
    static uint8_t bank[SA_N][SA_KMAX + 4u];
    static uint8_t expv[56 * SA_N * SA_N];
    const int32_t bias[SA_N] = {100, -200, 300, -400};
    const uint32_t m0 = 3, sh = 8, flags = SA_CTRL_POST | SA_CTRL_RELU;
    uint32_t K, T, i, j, t, k, pass, bad;
    int rc;

    if (idx >= BENCH_COUNT) return SA_E_PARAMS;
    K = BK[idx]; T = BT[idx];
    lcg_state = 0x5EED0000u + idx;
    for (i = 0; i < T * SA_N * K; i++) A[i] = lcg_i8();
    for (i = 0; i < K * SA_N; i++) B[i] = lcg_i8();

    /* ket qua mong doi bang phan mem */
    for (t = 0; t < T; t++) for (i = 0; i < SA_N; i++) for (j = 0; j < SA_N; j++) {
        int64_t acc = 0;
        for (k = 0; k < K; k++) acc += (int32_t)A[(t * SA_N + i) * K + k] * (int32_t)B[k * SA_N + j];
        expv[(t * SA_N + i) * SA_N + j] = (uint8_t)sa_post_ref(acc, bias[j], m0, sh, 1);
    }

    sa_set_layer(K, m0, sh, bias, flags);
    sa_load_b(0, B, K);
    for (i = 0; i < SA_N; i++) {
        for (t = 0; t < T; t++) for (k = 0; k < K; k++) bank[i][t * K + k] = (uint8_t)A[(t * SA_N + i) * K + k];
        sa_load_a_bank(i, bank[i], T * K);
    }

    r->k = K; r->t = T;
    for (pass = 0; pass < 2; pass++) {          /* 0: SEQ, 1: OVL, cung du lieu */
        uint32_t cyc = 0;
        rc = sa_run(T, (int)pass, flags, &cyc);
        if (rc != SA_OK) return rc;
        bad = 0;
        for (i = 0; i < SA_N; i++) {
            static uint32_t words[56];
            sa_read_c(i, 0, T, words);
            for (t = 0; t < T; t++) for (j = 0; j < SA_N; j++)
                if ((uint8_t)(words[t] >> (8u * j)) != expv[(t * SA_N + i) * SA_N + j]) bad++;
        }
        if (pass == 0) { r->cyc_seq = cyc; r->bad_seq = bad; } else { r->cyc_ovl = cyc; r->bad_ovl = bad; }
    }
    return SA_OK;
}
