/* platform_mb.c - Hien thuc lop phan cung cho MicroBlaze tren Arty A7 (truy cap thanh ghi truc tiep).
 * Dia chi theo Address Editor cua soc (build_soc.tcl): */
#include "platform.h"

#define IP_BASE    0x44A00000u     /* acc_0 (systolic_accel), 16 KB */
#define UART_BASE  0x40600000u     /* axi_uartlite_0 */
#define TMR_BASE   0x41C00000u     /* axi_timer_0 */
#define GPIO_BASE  0x40000000u     /* axi_gpio_0, 4 LED */

#define REG(a) (*(volatile uint32_t *)(a))

/* UART Lite: RX FIFO 0x0, TX FIFO 0x4, STATUS 0x8 (bit0 co du lieu, bit3 TX day), CTRL 0xC */
#define UART_RX    (UART_BASE + 0x0u)
#define UART_TX    (UART_BASE + 0x4u)
#define UART_STAT  (UART_BASE + 0x8u)
#define UART_CTRL  (UART_BASE + 0xCu)
/* AXI Timer kenh 0: TCSR0 0x0, TLR0 0x4, TCR0 0x8 */
#define TMR_TCSR0  (TMR_BASE + 0x0u)
#define TMR_TLR0   (TMR_BASE + 0x4u)
#define TMR_TCR0   (TMR_BASE + 0x8u)
#define TCSR_ARHT  (1u << 4)       /* tu nap lai khi tran: chay tu do */
#define TCSR_LOAD  (1u << 5)
#define TCSR_ENT   (1u << 7)
/* AXI GPIO kenh 1: DATA 0x0, TRI 0x4 (0 = ra) */
#define GPIO_DATA  (GPIO_BASE + 0x0u)
#define GPIO_TRI   (GPIO_BASE + 0x4u)

uint32_t hw_rd(uint32_t off)             { return REG(IP_BASE + off); }
void     hw_wr(uint32_t off, uint32_t v) { REG(IP_BASE + off) = v; }

void tmr_init(void)
{
    REG(TMR_TCSR0) = 0;
    REG(TMR_TLR0)  = 0;
    REG(TMR_TCSR0) = TCSR_LOAD;             /* nap 0 vao bo dem */
    REG(TMR_TCSR0) = TCSR_ENT | TCSR_ARHT;  /* dem len, chay tu do */
    REG(GPIO_TRI)  = 0;
    REG(UART_CTRL) = 3u;                    /* xoa FIFO phat va thu */
}

uint32_t tmr_now(void) { return REG(TMR_TCR0); }

int uart_getc(void)
{
    while (!(REG(UART_STAT) & 1u)) { }
    return (int)(REG(UART_RX) & 0xFFu);
}

void uart_putc(uint8_t c)
{
    while (REG(UART_STAT) & (1u << 3)) { }
    REG(UART_TX) = c;
}

void led_set(uint32_t v) { REG(GPIO_DATA) = v & 0xFu; }
