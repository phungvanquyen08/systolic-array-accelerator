/* selftest.c - Kiem tra tren kit cac chuc nang cua IP ma lop loc anh va bo GEMM khong dung toi.
 *   0  dau ra INT32 tho (POST_EN = 0), SEQ va OVL
 *   1  cuc tri: a = b = -128, K = 512 (tong 2^23, khong tran)
 *   2  doi nhom cot bang B_BASE, khong nap lai trong so
 *   3  hau xu ly voi nhieu bo (M0, s, bias, ReLU), ke ca M0 = 2^17 - 1 va s = 31
 *   4  tham so sai: bat ERR, khong chay; lenh dung ke tiep chay lai binh thuong
 *   5  ghi cau hinh va START khi BUSY: bi bo qua
 *   6  SOFT_RST giua lo: loi dung, cau hinh va bo dem con nguyen
 */
#include "app_opt.h"
#include "sa_driver.h"
#include "platform.h"

static int8_t   A[2048];
static int8_t   B[SA_KMAX * SA_N];
static uint8_t  bank[SA_N][SA_KMAX + 4u];
static uint32_t words[SA_CDEPTH];
static uint32_t rng;

static int8_t rnd8(void) { rng = rng * 1664525u + 1013904223u; return (int8_t)(rng >> 24); }

static void load_a(uint32_t K, uint32_t T)
{
    uint32_t i, t, k;
    for (i = 0; i < SA_N; i++) {
        for (t = 0; t < T; t++) for (k = 0; k < K; k++) bank[i][t * K + k] = (uint8_t)A[(t * SA_N + i) * K + k];
        sa_load_a_bank(i, bank[i], T * K);
    }
}
static void fill(uint32_t K, uint32_t T, uint32_t seed)
{
    uint32_t i;
    rng = seed;
    for (i = 0; i < T * SA_N * K; i++) A[i] = rnd8();
    for (i = 0; i < K * SA_N; i++) B[i] = rnd8();
}
static int32_t dot(const int8_t *b, uint32_t K, uint32_t row, uint32_t j)
{
    int32_t s = 0; uint32_t k;
    for (k = 0; k < K; k++) s += (int32_t)A[row * K + k] * (int32_t)b[k * SA_N + j];
    return s;
}
static void chk(self_res_t *r, int ok) { r->checked++; if (!ok) r->bad++; }

static void cmp_raw(self_res_t *r, const int8_t *b, uint32_t K, uint32_t T)
{
    uint32_t i, t, j;
    for (i = 0; i < SA_N; i++) {
        sa_read_c(i, 0, T * SA_N, words);
        for (t = 0; t < T; t++) for (j = 0; j < SA_N; j++)
            chk(r, (int32_t)words[t * SA_N + j] == dot(b, K, t * SA_N + i, j));
    }
}
static void cmp_post(self_res_t *r, const int8_t *b, uint32_t K, uint32_t T,
                     const int32_t *bias, uint32_t m0, uint32_t sh, int relu)
{
    uint32_t i, t, j;
    for (i = 0; i < SA_N; i++) {
        sa_read_c(i, 0, T, words);
        for (t = 0; t < T; t++) for (j = 0; j < SA_N; j++)
            chk(r, (uint8_t)(words[t] >> (8u * j)) ==
                   (uint8_t)sa_post_ref(dot(b, K, t * SA_N + i, j), bias[j], m0, sh, relu));
    }
}

void selftest_run(self_res_t r[SELF_COUNT])
{
    static int8_t B2[27u * SA_N];
    static const int32_t bz[SA_N] = {0, 0, 0, 0};
    static const int32_t bs[SA_N] = {1000, -20000, 300000, -400000};
    static const uint32_t PM[8] = {1, 3, 77, 255, 1021, 65537, 131071, 131071};
    static const uint32_t PS[8] = {0, 1, 13, 15, 17, 24, 25, 31};
    uint32_t i, k, j, cyc;
    int o;

    for (i = 0; i < SELF_COUNT; i++) r[i].checked = r[i].bad = 0;

    /* 0: INT32 tho */
    fill(27, 8, 0xA5A50001u);
    sa_set_layer(27, 1, 0, bz, 0);
    sa_load_b(0, B, 27); load_a(27, 8);
    for (o = 0; o < 2; o++) { chk(&r[0], sa_run(8, o, 0, &cyc) == SA_OK); cmp_raw(&r[0], B, 27, 8); }

    /* 1: cuc tri */
    for (i = 0; i < 2048u; i++) A[i] = -128;
    for (i = 0; i < SA_KMAX * SA_N; i++) B[i] = -128;
    sa_set_layer(512, 1, 0, bz, 0);
    sa_load_b(0, B, 512); load_a(512, 1);
    chk(&r[1], sa_run(1, 0, 0, &cyc) == SA_OK);
    for (i = 0; i < SA_N; i++) {
        sa_read_c(i, 0, SA_N, words);
        for (j = 0; j < SA_N; j++) chk(&r[1], words[j] == 8388608u);
    }

    /* 2: hai nhom cot, nhom 1 tai byte 28 */
    fill(27, 4, 0xA5A50003u);
    for (k = 0; k < 27u; k++) for (j = 0; j < SA_N; j++) B2[k * SA_N + j] = rnd8();
    sa_set_layer(27, 1, 0, bz, 0);
    sa_load_b(0, B, 27); sa_load_b(28, B2, 27); load_a(27, 4);
    hw_wr(SA_B_BASE, 0);  chk(&r[2], sa_run(4, 1, 0, &cyc) == SA_OK); cmp_raw(&r[2], B, 27, 4);
    hw_wr(SA_B_BASE, 28); chk(&r[2], sa_run(4, 1, 0, &cyc) == SA_OK); cmp_raw(&r[2], B2, 27, 4);
    hw_wr(SA_B_BASE, 0);  chk(&r[2], sa_run(4, 1, 0, &cyc) == SA_OK); cmp_raw(&r[2], B, 27, 4);

    /* 3: hau xu ly */
    fill(9, 8, 0xA5A50004u);
    for (i = 0; i < 16u; i++) {
        uint32_t fl = SA_CTRL_POST | ((i & 1u) ? SA_CTRL_RELU : 0u);
        sa_set_layer(9, PM[i >> 1], PS[i >> 1], bs, fl);
        if (i == 0) { sa_load_b(0, B, 9); load_a(9, 8); }
        chk(&r[3], sa_run(8, 1, fl, &cyc) == SA_OK);
        cmp_post(&r[3], B, 9, 8, bs, PM[i >> 1], PS[i >> 1], (int)(i & 1u));
    }

    /* 4: tham so sai */
    fill(27, 8, 0xA5A50005u);
    sa_set_layer(27, 1, 0, bz, 0);
    sa_load_b(0, B, 27); load_a(27, 8);
    hw_wr(SA_CFG_K, 0);   chk(&r[4], sa_run(8, 1, 0, 0) == SA_E_HW);           /* K = 0 */
    hw_wr(SA_CFG_K, 27);  chk(&r[4], sa_run(0, 1, 0, 0) == SA_E_HW);           /* T = 0 */
                          chk(&r[4], sa_run(19, 1, SA_CTRL_POST, 0) == SA_E_HW);  /* T.K = 513 */
    hw_wr(SA_B_BASE, 486); chk(&r[4], sa_run(8, 1, 0, 0) == SA_E_HW);          /* B_BASE + K = 513 */
    chk(&r[4], (hw_rd(SA_STATUS) & SA_ST_BUSY) == 0u);
    hw_wr(SA_B_BASE, 0);  chk(&r[4], sa_run(8, 1, 0, &cyc) == SA_OK); cmp_raw(&r[4], B, 27, 8);
    chk(&r[4], (hw_rd(SA_STATUS) & SA_ST_ERR) == 0u);

    /* 5: ghi khi BUSY (lo SEQ dai 1.288 chu ky) */
    fill(9, 56, 0xA5A50006u);
    sa_set_layer(9, 5, 8, bs, SA_CTRL_POST);
    sa_load_b(0, B, 9); load_a(9, 56);
    hw_wr(SA_CFG_T, 56);
    hw_wr(SA_CTRL, SA_CTRL_START | SA_CTRL_POST);
    hw_wr(SA_CFG_K, 5); hw_wr(SA_QUANT_M0, 99); hw_wr(SA_A_WIN(0), 0x11223344u);
    hw_wr(SA_CTRL, SA_CTRL_START | SA_CTRL_POST);
    for (i = 0; i < 100000u && !(hw_rd(SA_STATUS) & SA_ST_DONE); i++) { }
    chk(&r[5], (hw_rd(SA_STATUS) & 7u) == SA_ST_DONE);
    chk(&r[5], hw_rd(SA_CFG_K) == 9u);
    chk(&r[5], hw_rd(SA_QUANT_M0) == 5u);
    chk(&r[5], hw_rd(SA_CYCLES) == 1288u);
    cmp_post(&r[5], B, 9, 56, bs, 5, 8, 0);

    /* 6: SOFT_RST giua lo, chay lai khong nap lai gi */
    hw_wr(SA_CTRL, SA_CTRL_START | SA_CTRL_POST);
    hw_wr(SA_CTRL, SA_CTRL_SOFTRST | SA_CTRL_POST);
    chk(&r[6], (hw_rd(SA_STATUS) & 7u) == 0u);
    chk(&r[6], hw_rd(SA_CFG_K) == 9u && hw_rd(SA_CFG_T) == 56u && hw_rd(SA_QUANT_M0) == 5u);
    chk(&r[6], sa_run(56, 1, SA_CTRL_POST, &cyc) == SA_OK && cyc == 518u);
    cmp_post(&r[6], B, 9, 56, bs, 5, 8, 0);
}
