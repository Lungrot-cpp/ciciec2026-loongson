#include <stdint.h>
#include "weights.h"
#include "test_image.h"

unsigned long UART_BASE = 0xbf000000;
unsigned long CONFREG_TIMER_BASE = 0xbf20f100;
unsigned long CONFREG_CLOCKS_PER_SEC = 50000000L;
unsigned long CORE_CLOCKS_PER_SEC = 33000000L;

#define LENET_BASE_ADDR       0xbf400000u
#define LENET_CTRL            0x0000u
#define LENET_STATUS          0x0004u
#define LENET_VERSION         0x0008u
#define LENET_IMAGE           0x0100u
#define LENET_C1_W            0x1000u
#define LENET_C1_B            0x1100u
#define LENET_C2_W            0x1200u
#define LENET_C2_B            0x2000u
#define LENET_FC_W            0x2100u
#define LENET_FC_B            0x7c00u
#define LENET_FC_OUT          0x7d00u

#define LENET_STATUS_BUSY     0x00000001u
#define LENET_STATUS_DONE     0x00000002u
#define LENET_STATUS_ERROR    0x00000004u
#define LENET_STATUS_PRED_S   8u

static inline void mmio_write(uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(LENET_BASE_ADDR + offset) = value;
}

static inline uint32_t mmio_read(uint32_t offset)
{
    return *(volatile uint32_t *)(LENET_BASE_ADDR + offset);
}

static void uart_putc(char ch)
{
    volatile unsigned char *uart = (volatile unsigned char *)UART_BASE;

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

static void lenet_uart_init(void)
{
    volatile unsigned char *uart = (volatile unsigned char *)UART_BASE;

    uart[2] = 0x07;
    uart[3] = 0x80;
    uart[1] = 0x00;
    uart[0] = 0x1b;
    uart[3] = 0x03;
    uart[4] = 0x00;
}

static void write_i8_block(uint32_t base, const int8_t *data, uint32_t count)
{
    uint32_t i;

    for (i = 0; i < count; i++) {
        mmio_write(base + (i << 2), (uint32_t)(int32_t)data[i]);
    }
}

static void write_i32_block(uint32_t base, const int32_t *data, uint32_t count)
{
    uint32_t i;

    for (i = 0; i < count; i++) {
        mmio_write(base + (i << 2), (uint32_t)data[i]);
    }
}

int main(void)
{
    const int image_index = 0;
    uint32_t version;
    uint32_t status;
    uint32_t pred;
    uint32_t timeout;
    uint32_t i;

    lenet_uart_init();
    uart_puts("LENET_SOC_START\n");

    version = mmio_read(LENET_VERSION);
    uart_puts("LENET_VERSION=");
    uart_put_hex32(version);
    uart_putc('\n');

    mmio_write(LENET_CTRL, 2u);
    write_i8_block(LENET_IMAGE, &test_image[image_index][0][0], 28u * 28u);
    write_i8_block(LENET_C1_W, &w_conv1[0][0][0], 6u * 3u * 3u);
    write_i32_block(LENET_C1_B, &b_conv1[0], 6u);
    write_i8_block(LENET_C2_W, &w_conv2[0][0][0][0], 16u * 6u * 3u * 3u);
    write_i32_block(LENET_C2_B, &b_conv2[0], 16u);
    write_i8_block(LENET_FC_W, &w_fc1[0][0], 10u * 576u);
    write_i32_block(LENET_FC_B, &b_fc1[0], 10u);

    uart_puts("LENET_LOAD_DONE\n");
    mmio_write(LENET_CTRL, 1u);

    timeout = 2000000u;
    do {
        status = mmio_read(LENET_STATUS);
        timeout--;
    } while (((status & LENET_STATUS_DONE) == 0u) && timeout != 0u);

    pred = (status >> LENET_STATUS_PRED_S) & 0xfu;
    uart_puts("LENET_STATUS=");
    uart_put_hex32(status);
    uart_putc('\n');
    uart_puts("LENET_PRED=");
    uart_put_dec(pred);
    uart_putc('\n');
    uart_puts("LENET_TARGET=");
    uart_put_dec((uint32_t)test_target[image_index]);
    uart_putc('\n');

    uart_puts("LENET_FC=");
    for (i = 0; i < 10u; i++) {
        if (i != 0u) {
            uart_putc(',');
        }
        uart_put_hex32(mmio_read(LENET_FC_OUT + (i << 2)));
    }
    uart_putc('\n');

    if (timeout == 0u) {
        uart_puts("LENET_TIMEOUT\n");
    } else if ((status & LENET_STATUS_ERROR) != 0u) {
        uart_puts("LENET_ERROR\n");
    } else if (pred == (uint32_t)test_target[image_index]) {
        uart_puts("LENET_PASS\n");
    } else {
        uart_puts("LENET_FAIL\n");
    }

    uart_puts("LENET_DONE\n");
    return 0;
}
