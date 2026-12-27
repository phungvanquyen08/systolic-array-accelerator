/* app_opt.h - Phan bo sung: ban C toi uu, trinh dieu khien IP toi uu va bo tu kiem tra IP tren kit. */
#ifndef APP_OPT_H
#define APP_OPT_H
#include <stdint.h>
#include "app.h"

enum { MODE_OPT_SEQ = 3, MODE_OPT_OVL = 4 };

/* Cung phep tinh, cung lich lo nhu conv2d_ip(MODE_BATCH_*), chi khac cach viet phan mem.
 * out phai can theo bien 4 byte. */
int  conv2d_ip_opt(const uint8_t *img, uint8_t *out, int ovl, conv_stats_t *st);
/* Cung phep tinh nhu conv2d_sw(), bo cong don 32 bit, vong lap trai phang. */
void conv2d_sw_opt(const uint8_t *img, uint8_t *out);

#define SELF_COUNT 7u
typedef struct { uint32_t checked, bad; } self_res_t;
void selftest_run(self_res_t r[SELF_COUNT]);
#endif
