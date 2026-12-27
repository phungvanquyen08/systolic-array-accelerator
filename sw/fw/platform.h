/* platform.h - Lop truu tuong phan cung: truy cap IP, bo dem thoi gian, UART, LED.
 * Hien thuc cho MicroBlaze tren Arty A7: platform_mb.c. */
#ifndef PLATFORM_H
#define PLATFORM_H
#include <stdint.h>

uint32_t hw_rd(uint32_t off);              /* doc thanh ghi IP tai offset (byte) */
void     hw_wr(uint32_t off, uint32_t v);  /* ghi thanh ghi IP */

void     tmr_init(void);                   /* bat bo dem 32 bit chay tu do, 100 MHz */
uint32_t tmr_now(void);                    /* gia tri bo dem hien tai (so chu ky) */
#define  TMR_HZ 100000000u

int      uart_getc(void);                  /* doc mot byte (cho den khi co) */
void     uart_putc(uint8_t c);             /* gui mot byte */
void     led_set(uint32_t v);              /* 4 LED: bit0 dang tinh, bit1 PASS, bit2 FAIL, bit3 nhip tim */

#endif
