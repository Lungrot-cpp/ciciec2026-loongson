#include <stdint.h>
#include "first_conv_vectors.h"

#define UART_BASE_ADDR 0xbf000000u

unsigned long UART_BASE = 0xbf000000;
unsigned long CONFREG_TIMER_BASE = 0xbf20f100;
unsigned long CONFREG_CLOCKS_PER_SEC = 50000000L;
unsigned long CORE_CLOCKS_PER_SEC = 33000000L;

#define CONV_BASE_ADDR 0xbf300000u

#define REG_CTRL    0x0000u
#define REG_STATUS  0x0004u
#define REG_IN_W    0x0008u
#define REG_IN_H    0x000cu
#define REG_IN_C    0x0010u
#define REG_OUT_C   0x0014u
#define REG_KERNEL  0x0018u
#define REG_STRIDE  0x001cu
#define REG_PAD     0x0020u
#define REG_OUT_W   0x0024u
#define REG_OUT_H   0x0028u
#define REG_VERSION 0x0030u

#define INPUT_BASE  0x1000u
#define WEIGHT_BASE 0x4000u
#define BIAS_BASE   0x8000u
#define OUTPUT_BASE 0xc000u

#define CONV_VERSION 0x43324931u

static inline void conv_write(uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(CONV_BASE_ADDR + offset) = value;
}

static inline uint32_t conv_read(uint32_t offset)
{
    return *(volatile uint32_t *)(CONV_BASE_ADDR + offset);
}

static void uart_putc(char ch)
{
    volatile unsigned char *uart = (volatile unsigned char *)UART_BASE_ADDR;

    while ((uart[5] & 0x20u) == 0u) {
    }
    uart[0] = (unsigned char)ch;
}

static void uart_puts(const char *s)
{
    while (*s != '\0') {
        uart_putc(*s++);
    }
}

static void uart_put_hex32(uint32_t value)
{
    static const char hex[] = "0123456789abcdef";
    int shift;

    for (shift = 28; shift >= 0; shift -= 4) {
        uart_putc(hex[(value >> shift) & 0xfu]);
    }
}

static void uart_put_dec(uint32_t value)
{
    char buf[11];
    int pos = 0;

    if (value == 0u) {
        uart_putc('0');
        return;
    }
    while (value != 0u && pos < 10) {
        buf[pos++] = (char)('0' + (value % 10u));
        value /= 10u;
    }
    while (pos > 0) {
        uart_putc(buf[--pos]);
    }
}

static void uart_init(void)
{
    volatile unsigned char *uart = (volatile unsigned char *)UART_BASE_ADDR;

    uart[2] = 0x07;
    uart[3] = 0x80;
    uart[1] = 0x00;
    uart[0] = 0x1b;
    uart[3] = 0x03;
    uart[4] = 0x00;
}

static void load_vectors(void)
{
    uint32_t i;

    for (i = 0; i < Y5_INPUT_WORDS; i++) {
        conv_write(INPUT_BASE + (i << 2), y5_input_words[i]);
    }
    for (i = 0; i < Y5_WEIGHT_WORDS; i++) {
        conv_write(WEIGHT_BASE + (i << 2), y5_weight_words[i]);
    }
    for (i = 0; i < Y5_BIAS_WORDS; i++) {
        conv_write(BIAS_BASE + (i << 2), y5_bias_words[i]);
    }
}

int main(void)
{
    uint32_t i;
    uint32_t version;
    uint32_t status;
    uint32_t timeout;
    uint32_t mismatches;
    uint32_t got;

    uart_init();
    uart_puts("CONV_SOC_START\n");

    version = conv_read(REG_VERSION);
    uart_puts("CONV_VERSION=");
    uart_put_hex32(version);
    uart_putc('\n');
    if (version != CONV_VERSION) {
        uart_puts("CONV_VERSION_FAIL\n");
        uart_puts("CONV_DONE\n");
        return 1;
    }

    conv_write(REG_IN_W, Y5_IN_W);
    conv_write(REG_IN_H, Y5_IN_H);
    conv_write(REG_IN_C, Y5_IN_C);
    conv_write(REG_OUT_C, Y5_OUT_C);
    conv_write(REG_KERNEL, Y5_KERNEL);
    conv_write(REG_STRIDE, Y5_STRIDE);
    conv_write(REG_PAD, Y5_PAD);
    conv_write(REG_OUT_W, Y5_OUT_W);
    conv_write(REG_OUT_H, Y5_OUT_H);
    load_vectors();
    uart_puts("CONV_LOAD_DONE\n");

    conv_write(REG_CTRL, 3u);
    timeout = 10000000u;
    do {
        status = conv_read(REG_STATUS);
        timeout--;
    } while (((status & 2u) == 0u) && timeout != 0u);

    uart_puts("CONV_STATUS=");
    uart_put_hex32(status);
    uart_putc('\n');

    if (timeout == 0u) {
        uart_puts("CONV_TIMEOUT\n");
        uart_puts("CONV_DONE\n");
        return 1;
    }

    mismatches = 0u;
    for (i = 0; i < Y5_OUTPUT_WORDS; i++) {
        got = conv_read(OUTPUT_BASE + (i << 2));
        if (got != y5_expected_words[i]) {
            mismatches++;
            if (mismatches <= 4u) {
                uart_puts("CONV_MISMATCH_IDX=");
                uart_put_dec(i);
                uart_puts(" GOT=");
                uart_put_hex32(got);
                uart_puts(" EXP=");
                uart_put_hex32(y5_expected_words[i]);
                uart_putc('\n');
            }
        }
    }

    uart_puts("CONV_MISMATCHES=");
    uart_put_dec(mismatches);
    uart_putc('\n');
    if (mismatches == 0u) {
        uart_puts("CONV_PASS\n");
    } else {
        uart_puts("CONV_FAIL\n");
    }
    uart_puts("CONV_DONE\n");
    return 0;
}
