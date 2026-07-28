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

#define CONV_VERSION 0x43324931u
#define CONV_DMA_VERSION 0x444d4131u
#define CONV_PHYS_BASE 0x1f300000u
#define CONV_INPUT_PHYS  (CONV_PHYS_BASE + INPUT_BASE)
#define CONV_WEIGHT_PHYS (CONV_PHYS_BASE + WEIGHT_BASE)
#define CONV_BIAS_PHYS   (CONV_PHYS_BASE + BIAS_BASE)
#define CONV_OUTPUT_PHYS (CONV_PHYS_BASE + OUTPUT_BASE)

#define DMA_STAT_BUSY 0x1u
#define DMA_STAT_DONE 0x2u
#define DMA_STAT_ERROR 0x4u

#define EXT_FMAP_A_ADDR 0x1c400000u
#define EXT_FMAP_B_ADDR 0x1c410000u
#define EXT_FMAP_C_ADDR 0x1c420000u
#define EXT_WGT_ADDR    0x1c430000u
#define EXT_WGT0_ADDR   (EXT_WGT_ADDR + 0x0000u)
#define EXT_BIAS0_ADDR  (EXT_WGT_ADDR + 0x2000u)
#define EXT_WGT1_ADDR   (EXT_WGT_ADDR + 0x4000u)
#define EXT_BIAS1_ADDR  (EXT_WGT_ADDR + 0x6000u)

#define L1_IN_W  8u
#define L1_IN_H  8u
#define L1_IN_C  16u
#define L1_OUT_C 8u
#define L1_KERNEL 3u
#define L1_STRIDE 1u
#define L1_PAD    1u
#define L1_OUT_W  8u
#define L1_OUT_H  8u
#define L1_INPUT_WORDS  ((L1_IN_W * L1_IN_H * L1_IN_C + 3u) / 4u)
#define L1_WEIGHT_WORDS ((L1_OUT_C * L1_IN_C * L1_KERNEL * L1_KERNEL + 3u) / 4u)
#define L1_BIAS_WORDS   L1_OUT_C
#define L1_OUTPUT_WORDS (L1_OUT_W * L1_OUT_H * L1_OUT_C)

typedef struct {
    uint32_t in_w;
    uint32_t in_h;
    uint32_t in_c;
    uint32_t out_c;
    uint32_t kernel;
    uint32_t stride;
    uint32_t pad;
    uint32_t out_w;
    uint32_t out_h;
    uint32_t input_words;
    uint32_t weight_words;
    uint32_t bias_words;
    uint32_t output_words;
    volatile uint32_t *input_fmap;
    volatile uint32_t *output_fmap;
    volatile uint32_t *weight_fmap;
    volatile uint32_t *bias_fmap;
} conv_layer_desc_t;

static uint32_t l1_weight_words[L1_WEIGHT_WORDS];
static uint32_t l1_bias_words[L1_BIAS_WORDS];

static inline void conv_write(uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(uintptr_t)(CONV_BASE_ADDR + offset) = value;
}

static inline uint32_t conv_read(uint32_t offset)
{
    return *(volatile uint32_t *)(uintptr_t)(CONV_BASE_ADDR + offset);
}
static inline uint32_t ptr_to_phys(const volatile uint32_t *ptr)
{
    return (uint32_t)(uintptr_t)ptr;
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

static int32_t sign8(uint32_t value)
{
    uint32_t v = value & 0xffu;
    return (v & 0x80u) ? (int32_t)(v | 0xffffff00u) : (int32_t)v;
}

static int32_t get_packed_s8(const volatile uint32_t *words, uint32_t byte_index)
{
    uint32_t word = words[byte_index >> 2];
    uint32_t lane = byte_index & 3u;
    return sign8(word >> (lane << 3));
}

static int32_t get_const_packed_s8(const uint32_t *words, uint32_t byte_index)
{
    uint32_t word = words[byte_index >> 2];
    uint32_t lane = byte_index & 3u;
    return sign8(word >> (lane << 3));
}

static void put_packed_u8(volatile uint32_t *words, uint32_t byte_index, uint32_t value)
{
    uint32_t word_index = byte_index >> 2;
    uint32_t lane = byte_index & 3u;
    uint32_t shift = lane << 3;
    uint32_t old_word = words[word_index];
    uint32_t mask = 0xffu << shift;
    words[word_index] = (old_word & ~mask) | ((value & 0xffu) << shift);
}

static uint32_t clamp_s32_to_s8_byte(int32_t value, uint32_t shift)
{
    int32_t rounded;

    if (shift != 0u) {
        int32_t bias = (int32_t)(1u << (shift - 1u));
        rounded = (value >= 0) ? ((value + bias) >> shift) : -(((-value) + bias) >> shift);
    } else {
        rounded = value;
    }
    if (rounded > 127) {
        rounded = 127;
    } else if (rounded < -128) {
        rounded = -128;
    }
    return (uint32_t)rounded & 0xffu;
}

static void configure_conv(const conv_layer_desc_t *layer)
{
    conv_write(REG_IN_W, layer->in_w);
    conv_write(REG_IN_H, layer->in_h);
    conv_write(REG_IN_C, layer->in_c);
    conv_write(REG_OUT_C, layer->out_c);
    conv_write(REG_KERNEL, layer->kernel);
    conv_write(REG_STRIDE, layer->stride);
    conv_write(REG_PAD, layer->pad);
    conv_write(REG_OUT_W, layer->out_w);
    conv_write(REG_OUT_H, layer->out_h);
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

    if (timeout == 0u) {
        return 1u;
    }
    return 0u;
}

static uint32_t run_conv_layer(const conv_layer_desc_t *layer)
{
    uint32_t status;
    uint32_t timeout = 20000000u;

    configure_conv(layer);
    if (dma_copy_words(ptr_to_phys(layer->input_fmap), CONV_INPUT_PHYS, layer->input_words) != 0u) {
        return 10u;
    }
    if (dma_copy_words(ptr_to_phys(layer->weight_fmap), CONV_WEIGHT_PHYS, layer->weight_words) != 0u) {
        return 11u;
    }
    if (dma_copy_words(ptr_to_phys(layer->bias_fmap), CONV_BIAS_PHYS, layer->bias_words) != 0u) {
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
    if (dma_copy_words(CONV_OUTPUT_PHYS, ptr_to_phys(layer->output_fmap), layer->output_words) != 0u) {
        return 30u;
    }
    return 0u;
}

static void init_ext_input(volatile uint32_t *dst)
{
    uint32_t i;

    for (i = 0; i < Y5_INPUT_WORDS; i++) {
        dst[i] = y5_input_words[i];
    }
}
static void copy_const_words_to_ext(volatile uint32_t *dst, const uint32_t *src, uint32_t count)
{
    uint32_t i;

    for (i = 0; i < count; i++) {
        dst[i] = src[i];
    }
}

static uint32_t compare_l0_output(volatile uint32_t *fmap)
{
    uint32_t i;
    uint32_t mismatches = 0u;

    for (i = 0; i < Y5_OUTPUT_WORDS; i++) {
        if (fmap[i] != y5_expected_words[i]) {
            mismatches++;
        }
    }
    return mismatches;
}

static void requant_l0_ocmajor_to_l1_nhwc(volatile uint32_t *src_ocmajor, volatile uint32_t *dst_nhwc)
{
    uint32_t y;
    uint32_t x;
    uint32_t c;

    for (y = 0; y < L1_IN_H; y++) {
        for (x = 0; x < L1_IN_W; x++) {
            for (c = 0; c < L1_IN_C; c++) {
                uint32_t src_index = (c * L1_IN_H + y) * L1_IN_W + x;
                uint32_t dst_byte = (y * L1_IN_W + x) * L1_IN_C + c;
                int32_t value = (int32_t)src_ocmajor[src_index];
                put_packed_u8(dst_nhwc, dst_byte, clamp_s32_to_s8_byte(value, 10u));
            }
        }
    }
}

static int32_t l1_weight_value(uint32_t oc, uint32_t ic, uint32_t kh, uint32_t kw)
{
    uint32_t raw = (oc * 17u + ic * 7u + kh * 5u + kw * 3u + 11u) % 11u;
    return (int32_t)raw - 5;
}

static void init_l1_params(void)
{
    uint32_t oc;
    uint32_t ic;
    uint32_t kh;
    uint32_t kw;
    uint32_t byte_index;

    for (byte_index = 0; byte_index < L1_WEIGHT_WORDS; byte_index++) {
        l1_weight_words[byte_index] = 0u;
    }
    for (oc = 0; oc < L1_OUT_C; oc++) {
        l1_bias_words[oc] = (uint32_t)((int32_t)oc - 4);
        for (ic = 0; ic < L1_IN_C; ic++) {
            for (kh = 0; kh < L1_KERNEL; kh++) {
                for (kw = 0; kw < L1_KERNEL; kw++) {
                    uint32_t idx = (((oc * L1_IN_C + ic) * L1_KERNEL + kh) * L1_KERNEL) + kw;
                    uint32_t word = idx >> 2;
                    uint32_t lane = idx & 3u;
                    uint32_t value = (uint32_t)l1_weight_value(oc, ic, kh, kw) & 0xffu;
                    l1_weight_words[word] |= value << (lane << 3);
                }
            }
        }
    }
}

static int32_t l1_expected_one(volatile uint32_t *input_nhwc, uint32_t oc, uint32_t oh, uint32_t ow)
{
    int32_t acc = (int32_t)l1_bias_words[oc];
    uint32_t ic;
    uint32_t kh;
    uint32_t kw;

    for (ic = 0; ic < L1_IN_C; ic++) {
        for (kh = 0; kh < L1_KERNEL; kh++) {
            for (kw = 0; kw < L1_KERNEL; kw++) {
                int32_t iy = (int32_t)oh + (int32_t)kh - (int32_t)L1_PAD;
                int32_t ix = (int32_t)ow + (int32_t)kw - (int32_t)L1_PAD;
                if (iy >= 0 && iy < (int32_t)L1_IN_H && ix >= 0 && ix < (int32_t)L1_IN_W) {
                    uint32_t in_idx = (((uint32_t)iy * L1_IN_W + (uint32_t)ix) * L1_IN_C) + ic;
                    uint32_t wt_idx = (((oc * L1_IN_C + ic) * L1_KERNEL + kh) * L1_KERNEL) + kw;
                    acc += get_packed_s8(input_nhwc, in_idx) * get_const_packed_s8(l1_weight_words, wt_idx);
                }
            }
        }
    }
    return acc;
}

static uint32_t compare_l1_output(volatile uint32_t *input_nhwc, volatile uint32_t *output_ocmajor)
{
    uint32_t oc;
    uint32_t oh;
    uint32_t ow;
    uint32_t mismatches = 0u;

    for (oc = 0; oc < L1_OUT_C; oc++) {
        for (oh = 0; oh < L1_OUT_H; oh++) {
            for (ow = 0; ow < L1_OUT_W; ow++) {
                uint32_t out_idx = (oc * L1_OUT_H + oh) * L1_OUT_W + ow;
                uint32_t got = output_ocmajor[out_idx];
                uint32_t exp = (uint32_t)l1_expected_one(input_nhwc, oc, oh, ow);
                if (got != exp) {
                    mismatches++;
                    if (mismatches <= 4u) {
                        uart_puts("PIPE_L1_MISMATCH_IDX=");
                        uart_put_dec(out_idx);
                        uart_puts(" GOT=");
                        uart_put_hex32(got);
                        uart_puts(" EXP=");
                        uart_put_hex32(exp);
                        uart_putc('\n');
                    }
                }
            }
        }
    }
    return mismatches;
}

static uint32_t checksum_words(volatile uint32_t *words, uint32_t count)
{
    uint32_t i;
    uint32_t sum = 0u;

    for (i = 0; i < count; i++) {
        sum = (sum << 5) | (sum >> 27);
        sum ^= words[i] + 0x9e3779b9u + i;
    }
    return sum;
}

int main(void)
{
    volatile uint32_t *fmap_a = (volatile uint32_t *)EXT_FMAP_A_ADDR;
    volatile uint32_t *fmap_b = (volatile uint32_t *)EXT_FMAP_B_ADDR;
    volatile uint32_t *fmap_c = (volatile uint32_t *)EXT_FMAP_C_ADDR;
    volatile uint32_t *wgt0 = (volatile uint32_t *)EXT_WGT0_ADDR;
    volatile uint32_t *bias0 = (volatile uint32_t *)EXT_BIAS0_ADDR;
    volatile uint32_t *wgt1 = (volatile uint32_t *)EXT_WGT1_ADDR;
    volatile uint32_t *bias1 = (volatile uint32_t *)EXT_BIAS1_ADDR;
    uint32_t version;
    uint32_t dma_version;
    uint32_t l0_rc;
    uint32_t l1_rc;
    uint32_t l0_mismatches;
    uint32_t l1_mismatches;
    uint32_t checksum;

    conv_layer_desc_t l0 = {
        Y5_IN_W, Y5_IN_H, Y5_IN_C, Y5_OUT_C, Y5_KERNEL, Y5_STRIDE, Y5_PAD,
        Y5_OUT_W, Y5_OUT_H, Y5_INPUT_WORDS, Y5_WEIGHT_WORDS, Y5_BIAS_WORDS, Y5_OUTPUT_WORDS,
        (volatile uint32_t *)EXT_FMAP_A_ADDR,
        (volatile uint32_t *)EXT_FMAP_B_ADDR,
        (volatile uint32_t *)EXT_WGT0_ADDR,
        (volatile uint32_t *)EXT_BIAS0_ADDR
    };
    conv_layer_desc_t l1 = {
        L1_IN_W, L1_IN_H, L1_IN_C, L1_OUT_C, L1_KERNEL, L1_STRIDE, L1_PAD,
        L1_OUT_W, L1_OUT_H, L1_INPUT_WORDS, L1_WEIGHT_WORDS, L1_BIAS_WORDS, L1_OUTPUT_WORDS,
        (volatile uint32_t *)EXT_FMAP_C_ADDR,
        (volatile uint32_t *)EXT_FMAP_A_ADDR,
        (volatile uint32_t *)EXT_WGT1_ADDR,
        (volatile uint32_t *)EXT_BIAS1_ADDR
    };

    uart_init();
    uart_puts("PIPE_SOC_START\n");

    version = conv_read(REG_VERSION);
    uart_puts("PIPE_VERSION=");
    uart_put_hex32(version);
    uart_putc('\n');
    if (version != CONV_VERSION) {
        uart_puts("PIPE_VERSION_FAIL\n");
        uart_puts("CONV_FAIL\n");
        uart_puts("CONV_DONE\n");
        return 1;
    }

    dma_version = conv_read(REG_DMA_VER);
    uart_puts("PIPE_DMA_VERSION=");
    uart_put_hex32(dma_version);
    uart_putc('\n');
    if (dma_version != CONV_DMA_VERSION) {
        uart_puts("PIPE_DMA_VERSION_FAIL\n");
        uart_puts("CONV_FAIL\n");
        uart_puts("CONV_DONE\n");
        return 1;
    }

    init_l1_params();
    init_ext_input(fmap_a);
    copy_const_words_to_ext(wgt0, y5_weight_words, Y5_WEIGHT_WORDS);
    copy_const_words_to_ext(bias0, y5_bias_words, Y5_BIAS_WORDS);
    copy_const_words_to_ext(wgt1, l1_weight_words, L1_WEIGHT_WORDS);
    copy_const_words_to_ext(bias1, l1_bias_words, L1_BIAS_WORDS);
    uart_puts("PIPE_EXT_INIT_DONE\n");

    uart_puts("PIPE_L0_START\n");
    l0_rc = run_conv_layer(&l0);
    if (l0_rc != 0u) {
        uart_puts("PIPE_L0_FAIL_CODE=");
        uart_put_dec(l0_rc);
        uart_putc('\n');
        uart_puts("CONV_FAIL\n");
        uart_puts("CONV_DONE\n");
        return 1;
    }
    l0_mismatches = compare_l0_output(fmap_b);
    uart_puts("PIPE_L0_MISMATCHES=");
    uart_put_dec(l0_mismatches);
    uart_putc('\n');

    requant_l0_ocmajor_to_l1_nhwc(fmap_b, fmap_c);
    uart_puts("PIPE_REQUANT_DONE\n");

    uart_puts("PIPE_L1_START\n");
    l1_rc = run_conv_layer(&l1);
    if (l1_rc != 0u) {
        uart_puts("PIPE_L1_FAIL_CODE=");
        uart_put_dec(l1_rc);
        uart_putc('\n');
        uart_puts("CONV_FAIL\n");
        uart_puts("CONV_DONE\n");
        return 1;
    }
    l1_mismatches = compare_l1_output(fmap_c, fmap_a);
    uart_puts("PIPE_L1_MISMATCHES=");
    uart_put_dec(l1_mismatches);
    uart_putc('\n');

    checksum = checksum_words(fmap_a, L1_OUTPUT_WORDS);
    uart_puts("PIPE_EXT_CHECKSUM=");
    uart_put_hex32(checksum);
    uart_putc('\n');

    if (l0_mismatches == 0u && l1_mismatches == 0u) {
        uart_puts("PIPE_PASS\n");
        uart_puts("CONV_PASS\n");
    } else {
        uart_puts("PIPE_FAIL\n");
        uart_puts("CONV_FAIL\n");
    }
    uart_puts("CONV_DONE\n");
    return 0;
}
