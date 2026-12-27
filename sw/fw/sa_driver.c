#include "sa_driver.h"
#include "platform.h"

#define POLL_LIMIT 2000000u

int sa_init(sa_info_t *info)
{
    uint32_t p = hw_rd(SA_PARAMS);
    info->n       = p & 0xFFu;
    info->kmax    = (p >> 8) & 0xFFFu;
    info->ovl_en  = (p >> 20) & 1u;
    info->version = (p >> 24) & 0xFFu;
    if (info->n != SA_N || info->kmax != SA_KMAX) return SA_E_PARAMS;
    hw_wr(SA_CTRL, SA_CTRL_SOFTRST);
    return SA_OK;
}

void sa_set_layer(uint32_t k, uint32_t m0, uint32_t shift, const int32_t bias[SA_N], uint32_t flags)
{
    uint32_t j;
    hw_wr(SA_CFG_K, k);
    hw_wr(SA_QUANT_M0, m0);
    hw_wr(SA_QUANT_SH, shift);
    for (j = 0; j < SA_N; j++) hw_wr(SA_BIAS(j), (uint32_t)bias[j] & 0xFFFFFFu);
    hw_wr(SA_B_BASE, 0);
    /* POST_EN, RELU_EN la bit cau hinh cua CTRL; ghi truoc, chua START */
    hw_wr(SA_CTRL, flags & (SA_CTRL_POST | SA_CTRL_RELU));
}

static uint32_t pack4(const uint8_t *p, uint32_t avail)
{
    uint32_t w = 0, i;
    for (i = 0; i < 4 && i < avail; i++) w |= (uint32_t)p[i] << (8u * i);
    return w;
}

void sa_load_b(uint32_t base, const int8_t *b, uint32_t k)
{
    static uint8_t col[SA_KMAX + 4u];          /* tinh (static): stack mac dinh cua Vitis chi 1 KB */
    static uint8_t img[SA_KMAX + 8u];
    uint32_t j, kk, w, words;
    hw_wr(SA_B_BASE, base);
    for (j = 0; j < SA_N; j++) {
        for (kk = 0; kk < k; kk++) col[kk] = (uint8_t)b[kk * SA_N + j];
        /* nhom cot bat dau tai byte base: ghi tu byte base/4 den het base+k */
        {
            uint32_t w0 = base / 4u;
            uint32_t w1 = (base + k + 3u) / 4u;
            uint32_t i;
            for (i = 0; i < sizeof(img); i++) img[i] = 0;
            for (kk = 0; kk < k; kk++) img[base + kk - w0 * 4u] = col[kk];
            words = w1 - w0;
            for (w = 0; w < words; w++)
                hw_wr(SA_B_WIN(j) + 4u * (w0 + w), pack4(&img[4u * w], 4u));
        }
    }
}

void sa_load_a_bank(uint32_t bank, const uint8_t *bytes, uint32_t nbytes)
{
    uint32_t w, words = (nbytes + 3u) / 4u;
    for (w = 0; w < words; w++)
        hw_wr(SA_A_WIN(bank) + 4u * w, pack4(bytes + 4u * w, nbytes - 4u * w));
}

int sa_run(uint32_t t, int ovl, uint32_t flags, uint32_t *cycles)
{
    uint32_t st, n = 0;
    hw_wr(SA_CFG_T, t);
    hw_wr(SA_CTRL, SA_CTRL_START | (flags & (SA_CTRL_POST | SA_CTRL_RELU)) | (ovl ? SA_CTRL_OVL : 0));
    do {
        st = hw_rd(SA_STATUS);
        if (st & SA_ST_ERR) return SA_E_HW;
        if (++n > POLL_LIMIT) return SA_E_TIMEOUT;
    } while (!(st & SA_ST_DONE));
    if (cycles) *cycles = hw_rd(SA_CYCLES);
    return SA_OK;
}

void sa_read_c(uint32_t bank, uint32_t word0, uint32_t nwords, uint32_t *dst)
{
    uint32_t w;
    for (w = 0; w < nwords; w++) dst[w] = hw_rd(SA_C_WIN(bank) + 4u * (word0 + w));
}

int32_t sa_post_ref(int64_t acc, int32_t bias, uint32_t m0, uint32_t shift, int relu)
{
    int64_t v = (acc + (int64_t)bias) * (int64_t)m0;
    int64_t lo = relu ? 0 : -128;
    if (shift > 0) {
        v += (int64_t)1 << (shift - 1);
        /* dich phai so hoc khong phu thuoc trinh bien dich: floor(v / 2^shift) */
        v = (v >= 0) ? (v >> shift) : ~((~v) >> shift);
    }
    if (v < lo) v = lo;
    if (v > 127) v = 127;
    return (int32_t)v;
}
