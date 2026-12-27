/* sa_regs.h - Ban do thanh ghi IP systolic_accel (khop rtl/axi_lite_if.sv). */
#ifndef SA_REGS_H
#define SA_REGS_H

#define SA_N          4u            /* kich thuoc mang N x N cua ban build */
#define SA_KMAX       512u          /* so byte moi bank buf_a / buf_b */
#define SA_CDEPTH     128u          /* so tu 32 bit moi bank buf_c */

/* Offset (byte) so voi dia chi co so cua IP */
#define SA_CTRL       0x000u
#define SA_STATUS     0x004u
#define SA_CFG_K      0x008u
#define SA_CFG_T      0x00Cu
#define SA_B_BASE     0x010u
#define SA_QUANT_M0   0x014u
#define SA_QUANT_SH   0x018u
#define SA_CYCLES     0x01Cu
#define SA_PARAMS     0x020u
#define SA_BIAS(j)    (0x100u + 4u * (j))
#define SA_A_WIN(i)   (0x1000u + 0x200u * (i))
#define SA_B_WIN(j)   (0x2000u + 0x200u * (j))
#define SA_C_WIN(i)   (0x3000u + 0x200u * (i))

/* CTRL */
#define SA_CTRL_START   (1u << 0)
#define SA_CTRL_SOFTRST (1u << 1)
#define SA_CTRL_POST    (1u << 2)
#define SA_CTRL_RELU    (1u << 3)
#define SA_CTRL_OVL     (1u << 4)
/* STATUS */
#define SA_ST_BUSY      (1u << 0)
#define SA_ST_DONE      (1u << 1)
#define SA_ST_ERR       (1u << 2)

#endif
