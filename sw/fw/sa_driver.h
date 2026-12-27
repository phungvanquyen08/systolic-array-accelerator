#ifndef SA_DRIVER_H
#define SA_DRIVER_H
#include <stdint.h>
#include "sa_regs.h"

#define SA_OK        0
#define SA_E_PARAMS (-1)   /* PARAMS khong khop ban build */
#define SA_E_HW     (-2)   /* ERR = 1 */
#define SA_E_TIMEOUT (-3)  /* khong thay DONE */

typedef struct { uint32_t n, kmax, ovl_en, version; } sa_info_t;

/* Doc PARAMS, kiem tra N va KMAX khop firmware, reset mem (SOFT_RST). */
int  sa_init(sa_info_t *info);
/* Cau hinh lop: K, M0, s, bias[N] (24 bit co dau); flags gom SA_CTRL_POST, SA_CTRL_RELU. */
void sa_set_layer(uint32_t k, uint32_t m0, uint32_t shift, const int32_t bias[SA_N], uint32_t flags);
/* Nap ma tran B (K x N, hang k cot j = b[k*SA_N+j]) vao buf_b tai B_BASE = base. */
void sa_load_b(uint32_t base, const int8_t *b, uint32_t k);
/* Ghi nbytes byte vao bank i cua buf_a (bat dau tu byte 0); byte cuoi thieu duoc dem 0. */
void sa_load_a_bank(uint32_t bank, const uint8_t *bytes, uint32_t nbytes);
/* Chay mot lo T tile: ghi CFG_NTILES, START; cho DONE; tra CYCLES. */
int  sa_run(uint32_t t, int ovl, uint32_t flags, uint32_t *cycles);
/* Doc nwords tu cua bank (C_WIN) bat dau tu tu word0. */
void sa_read_c(uint32_t bank, uint32_t word0, uint32_t nwords, uint32_t *dst);

/* Mo hinh phan mem cua khoi hau xu ly (cong thuc (eq_pp), lam tron nua len, dich so hoc, kep). */
int32_t sa_post_ref(int64_t acc, int32_t bias, uint32_t m0, uint32_t shift, int relu);

#endif
