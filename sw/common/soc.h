/* soc.h - register map and small helpers for the RV32-CAN-SoC */
#ifndef SOC_H
#define SOC_H

#include <stdint.h>

#define REG32(addr) (*(volatile uint32_t *)(addr))

/* GPIO */
#define GPIO_OUT     REG32(0x20000000)
#define GPIO_IN      REG32(0x20000004)

/* UART */
#define UART_TXDATA  REG32(0x20000100)
#define UART_STATUS  REG32(0x20000104)
#define UART_BUSY    0x1u

/* Performance counters */
#define TIMER_CYCLE    REG32(0x20000200)
#define TIMER_INSTRET  REG32(0x20000204)

/* CAN CRC-15 accelerator */
#define CRC_CTRL     REG32(0x20000300)
#define CRC_DATA     REG32(0x20000304)
#define CRC_NBITS    REG32(0x20000308)
#define CRC_STATUS   REG32(0x2000030C)
#define CRC_RESULT   REG32(0x20000310)
#define CRC_CLEAR    0x1u
#define CRC_BUSY     0x1u

/* ---- UART output ------------------------------------------------------- */
static inline void uart_putc(char c)
{
    while (UART_STATUS & UART_BUSY)
        ;
    UART_TXDATA = (uint8_t)c;
}

static inline void uart_puts(const char *s)
{
    while (*s) {
        if (*s == '\n')
            uart_putc('\r');
        uart_putc(*s++);
    }
}

static inline void uart_puthex(uint32_t v, int digits)
{
    static const char hex[] = "0123456789ABCDEF";
    for (int i = digits - 1; i >= 0; i--)
        uart_putc(hex[(v >> (4 * i)) & 0xF]);
}

/* Unsigned decimal, right-aligned in 'width' characters */
static inline void uart_putdec(uint32_t v, int width)
{
    char buf[11];
    int n = 0;
    do {
        buf[n++] = (char)('0' + (v % 10u));
        v /= 10u;
    } while (v != 0);
    for (int i = n; i < width; i++)
        uart_putc(' ');
    while (n > 0)
        uart_putc(buf[--n]);
}

/* String padded with spaces to 'width' characters */
static inline void uart_putpad(const char *s, int width)
{
    int n = 0;
    while (s[n]) {
        uart_putc(s[n]);
        n++;
    }
    for (; n < width; n++)
        uart_putc(' ');
}

#endif /* SOC_H */
