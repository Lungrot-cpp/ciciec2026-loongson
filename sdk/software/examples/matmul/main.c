#include <stdint.h>

#ifndef MATMUL_GROUP_NUM
#ifdef SIMULATION
#define MATMUL_GROUP_NUM 20u
#else
#define MATMUL_GROUP_NUM 5000u
#endif
#endif

unsigned long UART_BASE = 0xbf000000;
unsigned long CONFREG_TIMER_BASE = 0xbf20f100;
unsigned long CONFREG_CLOCKS_PER_SEC = 50000000L;
unsigned long CORE_CLOCKS_PER_SEC = 33000000L;

#define MATMUL_BASE_ADDR       0xbf500000u
#define EXTRAM_BASE_ADDR       0x1c400000u

#define MATMUL_CTRL            0x00u
#define MATMUL_STATUS          0x04u
#define MATMUL_SRC_BASE        0x08u
#define MATMUL_DST_BASE        0x0cu
#define MATMUL_GROUP_NUM_REG   0x10u
#define MATMUL_CRC32           0x14u

#define WORDS_PER_INPUT_GROUP  32u

static inline void mmio_write(uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(MATMUL_BASE_ADDR + offset) = value;
}

static inline uint32_t mmio_read(uint32_t offset)
{
    return *(volatile uint32_t *)(MATMUL_BASE_ADDR + offset);
}

static inline void uart_putc(char ch)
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

static void matmul_uart_init(void)
{
    volatile unsigned char *uart = (volatile unsigned char *)UART_BASE;

    uart[2] = 0x07;
    uart[3] = 0x80;
    uart[1] = 0x00;
    uart[0] = 0x1b;
    uart[3] = 0x03;
    uart[4] = 0x00;
}

int main(void)
{
    const uint32_t groups = (uint32_t)MATMUL_GROUP_NUM;
    const uint32_t result_base_word = groups * WORDS_PER_INPUT_GROUP;
    const uint32_t result_base_addr = EXTRAM_BASE_ADDR + (result_base_word << 2);
    uint32_t status;
    uint32_t crc;

    matmul_uart_init();
    uart_puts("MATMUL_START\n");

    mmio_write(MATMUL_SRC_BASE, EXTRAM_BASE_ADDR);
    mmio_write(MATMUL_DST_BASE, result_base_addr);
    mmio_write(MATMUL_GROUP_NUM_REG, groups);
    mmio_write(MATMUL_CTRL, 1u);

    do {
        status = mmio_read(MATMUL_STATUS);
    } while ((status & 0x2u) == 0u);

    crc = mmio_read(MATMUL_CRC32);
    uart_puts("MATMUL_CRC32=");
    uart_put_hex32(crc);
    uart_putc('\n');
    uart_puts("MATMUL_DONE\n");

    return 0;
}
