#include <stdint.h>
#include "first_conv_vectors.h"

#define UART_BASE_ADDR 0xbf000000u
#define CONV_BASE_ADDR 0xbf300000u

unsigned long UART_BASE = UART_BASE_ADDR;
unsigned long CONFREG_TIMER_BASE = 0xbf20f100;
unsigned long CONFREG_CLOCKS_PER_SEC = 50000000L;
unsigned long CORE_CLOCKS_PER_SEC = 33000000L;

#define REG_CTRL      0x0000u
#define REG_STATUS    0x0004u
#define REG_IN_W      0x0008u
#define REG_IN_H      0x000cu
#define REG_IN_C      0x0010u
#define REG_OUT_C     0x0014u
#define REG_KERNEL    0x0018u
#define REG_STRIDE    0x001cu
#define REG_PAD       0x0020u
#define REG_OUT_W     0x0024u
#define REG_OUT_H     0x0028u
#define REG_VERSION   0x0030u
#define REG_DMA_CTRL  0x0040u
#define REG_DMA_STAT  0x0044u
#define REG_DMA_SRC   0x0048u
#define REG_DMA_DST   0x004cu
#define REG_DMA_WORDS 0x0050u
#define REG_DMA_VER   0x0054u

#define INPUT_BASE  0x1000u
#define WEIGHT_BASE 0x4000u
#define BIAS_BASE   0x8000u
#define OUTPUT_BASE 0xc000u

#define CONV_VERSION     0x43324931u
#define CONV_DMA_VERSION 0x444d4131u
#define CONV_PHYS_BASE   0x1f300000u
#define CONV_INPUT_PHYS  (CONV_PHYS_BASE + INPUT_BASE)
#define CONV_WEIGHT_PHYS (CONV_PHYS_BASE + WEIGHT_BASE)
#define CONV_BIAS_PHYS   (CONV_PHYS_BASE + BIAS_BASE)
#define CONV_OUTPUT_PHYS (CONV_PHYS_BASE + OUTPUT_BASE)

#define DMA_STAT_DONE  0x2u
#define DMA_STAT_ERROR 0x4u

#define EXT_INPUT_ADDR  0x1c400000u
#define EXT_OUTPUT_ADDR 0x1c410000u
#define EXT_WEIGHT_ADDR 0x1c430000u
#define EXT_BIAS_ADDR   0x1c432000u

static inline void conv_write(uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(uintptr_t)(CONV_BASE_ADDR + offset) = value;
}

static inline uint32_t conv_read(uint32_t offset)
{
    return *(volatile uint32_t *)(uintptr_t)(CONV_BASE_ADDR + offset);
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

static void copy_const_words(volatile uint32_t *dst, const uint32_t *src, uint32_t count)
{
    uint32_t i;

    for (i = 0; i < count; i++) {
        dst[i] = src[i];
    }
}

static uint32_t dma_copy_words(uint32_t src_addr, uint32_t dst_addr, uint32_t words)
{
    uint32_t status;
    uint32_t timeout = 40000000u + (words << 4);

    conv_write(REG_DMA_CTRL, 2u);
    conv_write(REG_DMA_SRC, src_addr);
    conv_write(REG_DMA_DST, dst_addr);
    conv_write(REG_DMA_WORDS, words);
    conv_write(REG_DMA_CTRL, 1u);

    do {
        status = conv_read(REG_DMA_STAT);
        if ((status & DMA_STAT_ERROR) != 0u) {
            return 2u;
        }
        timeout--;
    } while (((status & DMA_STAT_DONE) == 0u) && timeout != 0u);

    return (timeout == 0u) ? 1u : 0u;
}

static uint32_t run_l0_smoke(void)
{
    uint32_t status;
    uint32_t timeout = 20000000u;

    conv_write(REG_IN_W, Y5_IN_W);
    conv_write(REG_IN_H, Y5_IN_H);
    conv_write(REG_IN_C, Y5_IN_C);
    conv_write(REG_OUT_C, Y5_OUT_C);
    conv_write(REG_KERNEL, Y5_KERNEL);
    conv_write(REG_STRIDE, Y5_STRIDE);
    conv_write(REG_PAD, Y5_PAD);
    conv_write(REG_OUT_W, Y5_OUT_W);
    conv_write(REG_OUT_H, Y5_OUT_H);

    if (dma_copy_words(EXT_INPUT_ADDR, CONV_INPUT_PHYS, Y5_INPUT_WORDS) != 0u) {
        return 10u;
    }
    if (dma_copy_words(EXT_WEIGHT_ADDR, CONV_WEIGHT_PHYS, Y5_WEIGHT_WORDS) != 0u) {
        return 11u;
    }
    if (dma_copy_words(EXT_BIAS_ADDR, CONV_BIAS_PHYS, Y5_BIAS_WORDS) != 0u) {
        return 12u;
    }

    conv_write(REG_CTRL, 3u);
    do {
        status = conv_read(REG_STATUS);
        timeout--;
    } while (((status & 2u) == 0u) && timeout != 0u);
    if (timeout == 0u) {
        return 20u;
    }

    if (dma_copy_words(CONV_OUTPUT_PHYS, EXT_OUTPUT_ADDR, Y5_OUTPUT_WORDS) != 0u) {
        return 30u;
    }
    return 0u;
}

int main(void)
{
    volatile uint32_t *input = (volatile uint32_t *)EXT_INPUT_ADDR;
    volatile uint32_t *weight = (volatile uint32_t *)EXT_WEIGHT_ADDR;
    volatile uint32_t *bias = (volatile uint32_t *)EXT_BIAS_ADDR;
    uint32_t rc;

    uart_init();
    uart_puts("PIPE_SOC_SMOKE_START\n");

    uart_puts("PIPE_VERSION=");
    uart_put_hex32(conv_read(REG_VERSION));
    uart_putc('\n');
    if (conv_read(REG_VERSION) != CONV_VERSION) {
        uart_puts("CONV_FAIL\n");
        uart_puts("CONV_DONE\n");
        return 1;
    }

    uart_puts("PIPE_DMA_VERSION=");
    uart_put_hex32(conv_read(REG_DMA_VER));
    uart_putc('\n');
    if (conv_read(REG_DMA_VER) != CONV_DMA_VERSION) {
        uart_puts("CONV_FAIL\n");
        uart_puts("CONV_DONE\n");
        return 1;
    }

    copy_const_words(input, y5_input_words, Y5_INPUT_WORDS);
    copy_const_words(weight, y5_weight_words, Y5_WEIGHT_WORDS);
    copy_const_words(bias, y5_bias_words, Y5_BIAS_WORDS);
    uart_puts("PIPE_EXT_INIT_DONE\n");

    uart_puts("PIPE_L0_START\n");
    rc = run_l0_smoke();
    if (rc != 0u) {
        uart_puts("PIPE_L0_FAIL_CODE=");
        uart_put_dec(rc);
        uart_putc('\n');
        uart_puts("CONV_FAIL\n");
        uart_puts("CONV_DONE\n");
        return 1;
    }

    uart_puts("PIPE_L0_DONE\n");
    uart_puts("CONV_PASS\n");
    uart_puts("CONV_DONE\n");
    return 0;
}
