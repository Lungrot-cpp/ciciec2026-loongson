#include <stdint.h>
#include "dvi_video_rgb332.h"

#define UART_BASE_ADDR          0xbf000000u

unsigned long UART_BASE = UART_BASE_ADDR;
unsigned long CONFREG_TIMER_BASE = 0xbf20f100;
unsigned long CONFREG_CLOCKS_PER_SEC = 50000000L;
unsigned long CORE_CLOCKS_PER_SEC = 33000000L;

#define PERSON_BASE_ADDR        0xbf400000u
#define PERSON_CTRL             0x0000u
#define PERSON_STATUS           0x0004u
#define PERSON_DET_NUM          0x0008u
#define PERSON_CONF_THRES       0x000cu
#define PERSON_CLASS            0x0010u
#define PERSON_COUNT            0x0014u
#define PERSON_VERSION          0x0018u
#define PERSON_CORE_CYCLES      0x001cu
#define PERSON_DET_BASE         0x0100u

#define DVI_BASE_ADDR           0xbf100000u
#define DVI_VERSION             0x0000u
#define DVI_CTRL                0x0004u
#define DVI_STATUS              0x0010u
#define DVI_FRAME_COUNTER       0x0014u
#define DVI_CAPS                0x0018u
#define DVI_FB0_BASE            0x10000u
#define DVI_FB1_BASE            0x30000u

#define DVI_VERSION_VALUE       0x44564931u
#define PERSON_VERSION_VALUE    0x50434e31u
#define DVI_CAP_DOUBLE_BUFFER   0x00000001u
#define DVI_CAP_VSYNC_SWAP      0x00000002u
#define DVI_CTRL_ENABLE         0x00000001u
#define DVI_CTRL_SWAP           0x00000002u
#define DVI_STATUS_ACTIVE       0x00000001u
#define DVI_STATUS_PENDING      0x00000002u

#define DVI_WIDTH               320u
#define DVI_HEIGHT              240u
#define DVI_WORDS_PER_ROW       80u
#define DVI_VIDEO_Y             30u
#define DVI_VIDEO_WIDTH         320u
#define DVI_VIDEO_HEIGHT        180u
#define PERSON_CONF_THRESHOLD   250u
#define PERSON_STATUS_DONE      0x00000002u
#define SWAP_TIMEOUT            4000000u
#define PERSON_TIMEOUT          1000000u
#define FRAME_PERIOD_CYCLES     (33000000u / VIDEO_SAMPLE_FPS)
#define PERSON_BENCH_DET_COUNT  64u
#define PERSON_BENCH_REPEAT     128u

#define COLOR_BLACK             0x00u
#define COLOR_WHITE             0xffu
#define COLOR_YELLOW            0xfcu
#define COLOR_CYAN              0x1fu
#define COLOR_GREEN             0x1cu
#define COLOR_GRAY              0x92u
#define COLOR_DARK_GRAY         0x49u
#define HISTORY_LENGTH          16u
#define HISTORY_X               196u
#define HISTORY_Y               214u
#define HISTORY_W               112u
#define HISTORY_H               20u

enum serial_command {
    SERIAL_NONE = 0,
    SERIAL_PAUSE,
    SERIAL_PLAY,
    SERIAL_PREV,
    SERIAL_NEXT,
    SERIAL_RESTART,
    SERIAL_IMAGE,
    SERIAL_VIDEO,
    SERIAL_BENCH
};

static inline void person_write(uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(PERSON_BASE_ADDR + offset) = value;
}

static inline uint32_t person_read(uint32_t offset)
{
    return *(volatile uint32_t *)(PERSON_BASE_ADDR + offset);
}

static inline void dvi_write32(uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(DVI_BASE_ADDR + offset) = value;
}

static inline uint32_t dvi_read32(uint32_t offset)
{
    return *(volatile uint32_t *)(DVI_BASE_ADDR + offset);
}

static inline uint32_t read_cpu_cycles(void)
{
    uint32_t value;

    asm volatile("rdcntvl.w %0\n\t" : "=r"(value));
    return value;
}

static void uart_putc(char ch)
{
    volatile unsigned char *uart = (volatile unsigned char *)UART_BASE_ADDR;

    while ((uart[5] & 0x20u) == 0u) {
    }
    uart[0] = (unsigned char)ch;
}

static void uart_puts(const char *text)
{
    while (*text != '\0') {
        uart_putc(*text++);
    }
}

static void uart_put_dec(uint32_t value)
{
    char digits[10];
    uint32_t length = 0u;
    uint32_t index;

    if (value == 0u) {
        uart_putc('0');
        return;
    }
    while (value != 0u && length < sizeof(digits)) {
        digits[length++] = (char)('0' + (value % 10u));
        value /= 10u;
    }
    for (index = 0u; index < length; index++) {
        uart_putc(digits[length - index - 1u]);
    }
}
static void uart_put_fixed1(uint32_t value_x10)
{
    uart_put_dec(value_x10 / 10u);
    uart_putc('.');
    uart_putc((char)('0' + (value_x10 % 10u)));
}

static void uart_put_x100(uint32_t value_x100)
{
    uint32_t frac = value_x100 % 100u;

    uart_put_dec(value_x100 / 100u);
    uart_putc('.');
    uart_putc((char)('0' + (frac / 10u)));
    uart_putc((char)('0' + (frac % 10u)));
}

static uint32_t cycle_delta(uint32_t start, uint32_t end)
{
    return end - start;
}

static uint32_t ratio_x100(uint32_t numerator, uint32_t denominator)
{
    if (denominator == 0u) {
        return 0u;
    }
    return (uint32_t)(((uint64_t)numerator * 100u) / denominator);
}

static void uart_put_hex32(uint32_t value)
{
    static const char hex[] = "0123456789abcdef";
    int shift;

    for (shift = 28; shift >= 0; shift -= 4) {
        uart_putc(hex[(value >> shift) & 0x0fu]);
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

static int uart_try_getc(char *ch)
{
    volatile unsigned char *uart = (volatile unsigned char *)UART_BASE_ADDR;

    if ((uart[5] & 0x01u) == 0u) {
        return 0;
    }
    *ch = (char)uart[0];
    return 1;
}

static enum serial_command serial_poll_command(void)
{
    static char command[8];
    static uint32_t length;
    char ch;

    while (uart_try_getc(&ch)) {
        if (ch >= 'A' && ch <= 'Z') {
            ch = (char)(ch - 'A' + 'a');
        }
        if (ch == ' ' || ch == '\r' || ch == '\n' || ch == '\t') {
            length = 0u;
            continue;
        }
        if (length >= sizeof(command) - 1u) {
            length = 0u;
        }
        command[length++] = ch;
        command[length] = '\0';

        if (length == 4u && command[0] == 'p' && command[1] == 'l' &&
            command[2] == 'a' && command[3] == 'y') {
            length = 0u;
            return SERIAL_PLAY;
        }
        if (length == 4u && command[0] == 'l' && command[1] == 'e' &&
            command[2] == 'f' && command[3] == 't') {
            length = 0u;
            return SERIAL_PREV;
        }
        if (length == 5u && command[0] == 'p' && command[1] == 'a' &&
            command[2] == 'u' && command[3] == 's' && command[4] == 'e') {
            length = 0u;
            return SERIAL_PAUSE;
        }
        if (length == 5u && command[0] == 'r' && command[1] == 'i' &&
            command[2] == 'g' && command[3] == 'h' && command[4] == 't') {
            length = 0u;
            return SERIAL_NEXT;
        }
        if (length == 5u && command[0] == 'b' && command[1] == 'e' &&
            command[2] == 'n' && command[3] == 'c' && command[4] == 'h') {
            length = 0u;
            return SERIAL_BENCH;
        }
        if (length == 5u && command[0] == 'i' && command[1] == 'm' &&
            command[2] == 'a' && command[3] == 'g' && command[4] == 'e') {
            length = 0u;
            return SERIAL_IMAGE;
        }
        if (length == 5u && command[0] == 'v' && command[1] == 'i' &&
            command[2] == 'd' && command[3] == 'e' && command[4] == 'o') {
            length = 0u;
            return SERIAL_VIDEO;
        }
        if (length == 7u && command[0] == 'r' && command[1] == 'e' &&
            command[2] == 's' && command[3] == 't' && command[4] == 'a' &&
            command[5] == 'r' && command[6] == 't') {
            length = 0u;
            return SERIAL_RESTART;
        }
    }
    return SERIAL_NONE;
}

static uint8_t glyph_row(char ch, uint32_t row)
{
    static const uint8_t digits[10][7] = {
        {14, 17, 19, 21, 25, 17, 14},
        {4, 12, 4, 4, 4, 4, 14},
        {14, 17, 1, 2, 4, 8, 31},
        {30, 1, 1, 14, 1, 1, 30},
        {2, 6, 10, 18, 31, 2, 2},
        {31, 16, 16, 30, 1, 1, 30},
        {14, 16, 16, 30, 17, 17, 14},
        {31, 1, 2, 4, 8, 8, 8},
        {14, 17, 17, 14, 17, 17, 14},
        {14, 17, 17, 15, 1, 1, 14}
    };
    static const uint8_t letter_a[7] = {14, 17, 17, 31, 17, 17, 17};
    static const uint8_t letter_c[7] = {14, 17, 16, 16, 16, 17, 14};
    static const uint8_t letter_d[7] = {30, 17, 17, 17, 17, 17, 30};
    static const uint8_t letter_e[7] = {31, 16, 16, 30, 16, 16, 31};
    static const uint8_t letter_f[7] = {31, 16, 16, 30, 16, 16, 16};
    static const uint8_t letter_g[7] = {14, 17, 16, 23, 17, 17, 14};
    static const uint8_t letter_h[7] = {17, 17, 17, 31, 17, 17, 17};
    static const uint8_t letter_i[7] = {14, 4, 4, 4, 4, 4, 14};
    static const uint8_t letter_l[7] = {16, 16, 16, 16, 16, 16, 31};
    static const uint8_t letter_m[7] = {17, 27, 21, 21, 17, 17, 17};
    static const uint8_t letter_n[7] = {17, 25, 25, 21, 19, 19, 17};
    static const uint8_t letter_o[7] = {14, 17, 17, 17, 17, 17, 14};
    static const uint8_t letter_p[7] = {30, 17, 17, 30, 16, 16, 16};
    static const uint8_t letter_r[7] = {30, 17, 17, 30, 20, 18, 17};
    static const uint8_t letter_s[7] = {15, 16, 16, 14, 1, 1, 30};
    static const uint8_t letter_t[7] = {31, 4, 4, 4, 4, 4, 4};
    static const uint8_t letter_v[7] = {17, 17, 17, 17, 17, 10, 4};
    static const uint8_t letter_w[7] = {17, 17, 17, 21, 21, 21, 10};
    static const uint8_t colon[7] = {0, 4, 4, 0, 4, 4, 0};

    if (row >= 7u) {
        return 0u;
    }
    if (ch >= '0' && ch <= '9') {
        return digits[(uint32_t)(ch - '0')][row];
    }
    if (ch == 'A') return letter_a[row];
    if (ch == 'C') return letter_c[row];
    if (ch == 'D') return letter_d[row];
    if (ch == 'E') return letter_e[row];
    if (ch == 'F') return letter_f[row];
    if (ch == 'G') return letter_g[row];
    if (ch == 'H') return letter_h[row];
    if (ch == 'I') return letter_i[row];
    if (ch == 'L') return letter_l[row];
    if (ch == 'M') return letter_m[row];
    if (ch == 'N') return letter_n[row];
    if (ch == 'O') return letter_o[row];
    if (ch == 'P') return letter_p[row];
    if (ch == 'R') return letter_r[row];
    if (ch == 'S') return letter_s[row];
    if (ch == 'T') return letter_t[row];
    if (ch == 'V') return letter_v[row];
    if (ch == 'W') return letter_w[row];
    if (ch == ':') return colon[row];
    return 0u;
}
static void dvi_write_pixel(uint32_t fb_base, uint32_t x, uint32_t y, uint8_t color)
{
    if (x < DVI_WIDTH && y < DVI_HEIGHT) {
        *(volatile uint8_t *)(DVI_BASE_ADDR + fb_base + y * DVI_WIDTH + x) = color;
    }
}

static void draw_character(uint32_t fb_base, uint32_t x, uint32_t y, char ch, uint8_t color)
{
    uint32_t row;
    uint32_t column;
    uint32_t sx;
    uint32_t sy;

    for (row = 0u; row < 7u; row++) {
        uint8_t bits = glyph_row(ch, row);
        for (column = 0u; column < 5u; column++) {
            if ((bits & (1u << (4u - column))) != 0u) {
                for (sy = 0u; sy < 2u; sy++) {
                    for (sx = 0u; sx < 2u; sx++) {
                        dvi_write_pixel(fb_base, x + column * 2u + sx, y + row * 2u + sy, color);
                    }
                }
            }
        }
    }
}

static void draw_text(uint32_t fb_base, uint32_t x, uint32_t y, const char *text, uint8_t color)
{
    while (*text != '\0') {
        draw_character(fb_base, x, y, *text++, color);
        x += 12u;
    }
}

static void draw_uint(uint32_t fb_base, uint32_t x, uint32_t y, uint32_t value, uint8_t color)
{
    char digits[10];
    uint32_t length = 0u;
    uint32_t index;

    if (value == 0u) {
        digits[length++] = '0';
    } else {
        while (value != 0u && length < sizeof(digits)) {
            digits[length++] = (char)('0' + (value % 10u));
            value /= 10u;
        }
    }
    for (index = 0u; index < length; index++) {
        draw_character(fb_base, x + index * 12u, y, digits[length - index - 1u], color);
    }
}

static uint32_t draw_uint_compact(uint32_t fb_base, uint32_t x, uint32_t y, uint32_t value, uint8_t color)
{
    char digits[10];
    uint32_t length = 0u;
    uint32_t index;

    if (value == 0u) {
        digits[length++] = '0';
    } else {
        while (value != 0u && length < sizeof(digits)) {
            digits[length++] = (char)('0' + (value % 10u));
            value /= 10u;
        }
    }
    for (index = 0u; index < length; index++) {
        draw_character(fb_base, x, y, digits[length - index - 1u], color);
        x += 8u;
    }
    return x;
}

static void draw_count(uint32_t fb_base, uint32_t count)
{
    draw_text(fb_base, 6u, 7u, "PERSON:", COLOR_WHITE);
    draw_uint(fb_base, 90u, 7u, count, COLOR_CYAN);
}
static void draw_hline_color(uint32_t fb_base, uint32_t x1, uint32_t x2, uint32_t y, uint8_t color)
{
    uint32_t x;

    if (y >= DVI_HEIGHT) return;
    if (x2 >= DVI_WIDTH) x2 = DVI_WIDTH - 1u;
    for (x = x1; x <= x2; x++) {
        dvi_write_pixel(fb_base, x, y, color);
    }
}

static void draw_vline_color(uint32_t fb_base, uint32_t x, uint32_t y1, uint32_t y2, uint8_t color)
{
    uint32_t y;

    if (x >= DVI_WIDTH) return;
    if (y2 >= DVI_HEIGHT) y2 = DVI_HEIGHT - 1u;
    for (y = y1; y <= y2; y++) {
        dvi_write_pixel(fb_base, x, y, color);
    }
}

static void draw_dashed_hline(uint32_t fb_base, uint32_t x1, uint32_t x2, uint32_t y)
{
    uint32_t x;

    if (y >= DVI_HEIGHT) return;
    if (x2 >= DVI_WIDTH) x2 = DVI_WIDTH - 1u;
    for (x = x1; x <= x2; x++) {
        if (((x - x1) & 7u) < 5u) {
            dvi_write_pixel(fb_base, x, y, COLOR_YELLOW);
        }
    }
}

static void draw_dashed_vline(uint32_t fb_base, uint32_t x, uint32_t y1, uint32_t y2)
{
    uint32_t y;

    if (x >= DVI_WIDTH) return;
    if (y2 >= DVI_HEIGHT) y2 = DVI_HEIGHT - 1u;
    for (y = y1; y <= y2; y++) {
        if (((y - y1) & 7u) < 5u) {
            dvi_write_pixel(fb_base, x, y, COLOR_YELLOW);
        }
    }
}

static void draw_line(uint32_t fb_base, int x0, int y0, int x1, int y1, uint8_t color)
{
    int dx = x1 > x0 ? x1 - x0 : x0 - x1;
    int sx = x0 < x1 ? 1 : -1;
    int dy = y1 > y0 ? y0 - y1 : y1 - y0;
    int sy = y0 < y1 ? 1 : -1;
    int err = dx + dy;

    while (1) {
        if (x0 >= 0 && y0 >= 0) {
            dvi_write_pixel(fb_base, (uint32_t)x0, (uint32_t)y0, color);
        }
        if (x0 == x1 && y0 == y1) break;
        if ((err << 1) >= dy) {
            err += dy;
            x0 += sx;
        }
        if ((err << 1) <= dx) {
            err += dx;
            y0 += sy;
        }
    }
}

static void draw_box_label(uint32_t fb_base, const video_frame_t *frame, uint32_t index)
{
    const video_box_t *box = &frame->boxes[index];
    uint32_t meta = frame->detections[index * VIDEO_DET_WORDS_PER_BOX];
    uint32_t conf = meta & 0xffffu;
    uint32_t percent = (conf + 5u) / 10u;
    uint32_t label_x = box->x1;
    uint32_t label_y = box->y1 > 17u ? box->y1 - 17u : box->y1 + 3u;

    if (label_x > DVI_WIDTH - 52u) {
        label_x = DVI_WIDTH - 52u;
    }
    draw_dashed_hline(fb_base, box->x1, box->x2, box->y1);
    draw_dashed_hline(fb_base, box->x1, box->x2, box->y2);
    draw_dashed_vline(fb_base, box->x1, box->y1, box->y2);
    draw_dashed_vline(fb_base, box->x2, box->y1, box->y2);

    label_x = draw_uint_compact(fb_base, label_x, label_y, index + 1u, COLOR_CYAN);
    draw_character(fb_base, label_x, label_y, ':', COLOR_WHITE);
    label_x += 8u;
    draw_uint_compact(fb_base, label_x, label_y, percent, COLOR_WHITE);
}

static void draw_status_bar(uint32_t fb_base, uint32_t fps_x10, uint32_t core_cycles, uint32_t frame_index)
{
    uint32_t x = 132u;

    draw_text(fb_base, x, 7u, "FPS:", COLOR_WHITE);
    x += 48u;
    draw_uint(fb_base, x, 7u, fps_x10 / 10u, COLOR_CYAN);
    x += 24u;
    draw_text(fb_base, x, 7u, "HW:", COLOR_WHITE);
    x += 36u;
    draw_uint(fb_base, x, 7u, core_cycles, COLOR_CYAN);
    x += 36u;
    draw_text(fb_base, x, 7u, "FR:", COLOR_WHITE);
    x += 36u;
    draw_uint(fb_base, x, 7u, frame_index, COLOR_CYAN);
}

static void draw_mode_badge(uint32_t fb_base, uint32_t image_mode)
{
    draw_text(fb_base, 6u, 222u, image_mode != 0u ? "IMG" : "VID", image_mode != 0u ? COLOR_GREEN : COLOR_CYAN);
}
static void draw_count_history(uint32_t fb_base, const uint8_t *history, uint32_t head, uint32_t valid)
{
    uint32_t index;
    int prev_x = 0;
    int prev_y = 0;

    draw_hline_color(fb_base, HISTORY_X, HISTORY_X + HISTORY_W, HISTORY_Y + HISTORY_H, COLOR_DARK_GRAY);
    draw_vline_color(fb_base, HISTORY_X, HISTORY_Y, HISTORY_Y + HISTORY_H, COLOR_DARK_GRAY);
    if (valid < 2u) return;

    for (index = 0u; index < valid; index++) {
        uint32_t slot = (head + HISTORY_LENGTH - valid + index) & (HISTORY_LENGTH - 1u);
        uint32_t count = history[slot];
        int x = (int)(HISTORY_X + 4u + index * 6u);
        int y;

        if (count > 8u) count = 8u;
        y = (int)(HISTORY_Y + HISTORY_H - 1u - count * 2u);
        if (index != 0u) {
            draw_line(fb_base, prev_x, prev_y, x, y, COLOR_GREEN);
        }
        dvi_write_pixel(fb_base, (uint32_t)x, (uint32_t)y, COLOR_CYAN);
        prev_x = x;
        prev_y = y;
    }
}

static inline uint8_t scaled_source_pixel(const uint8_t *source, uint32_t source_width, uint32_t *source_x, uint32_t *x_error)
{
    uint8_t value = source[*source_x];

    *x_error += source_width;
    while (*x_error >= DVI_VIDEO_WIDTH) {
        *x_error -= DVI_VIDEO_WIDTH;
        if (*source_x + 1u < source_width) {
            (*source_x)++;
        }
    }
    return value;
}

static void upload_frame_pixels(uint32_t fb_base, const uint8_t *pixels, uint32_t source_width, uint32_t source_height)
{
    uint32_t y;
    uint32_t word_x;
    uint32_t source_y = 0u;
    uint32_t y_error = 0u;

    for (y = 0u; y < DVI_HEIGHT; y++) {
        uint32_t row_base = fb_base + y * DVI_WIDTH;
        if (y < DVI_VIDEO_Y || y >= DVI_VIDEO_Y + DVI_VIDEO_HEIGHT) {
            for (word_x = 0u; word_x < DVI_WORDS_PER_ROW; word_x++) {
                dvi_write32(row_base + (word_x << 2), 0u);
            }
        } else {
            const uint8_t *source = pixels + source_y * source_width;
            uint32_t source_x = 0u;
            uint32_t x_error = 0u;

            for (word_x = 0u; word_x < DVI_WORDS_PER_ROW; word_x++) {
                uint8_t p0 = scaled_source_pixel(source, source_width, &source_x, &x_error);
                uint8_t p1 = scaled_source_pixel(source, source_width, &source_x, &x_error);
                uint8_t p2 = scaled_source_pixel(source, source_width, &source_x, &x_error);
                uint8_t p3 = scaled_source_pixel(source, source_width, &source_x, &x_error);
                uint32_t packed = (uint32_t)p0 | ((uint32_t)p1 << 8) |
                                  ((uint32_t)p2 << 16) | ((uint32_t)p3 << 24);
                dvi_write32(row_base + (word_x << 2), packed);
            }

            y_error += source_height;
            while (y_error >= DVI_VIDEO_HEIGHT) {
                y_error -= DVI_VIDEO_HEIGHT;
                if (source_y + 1u < source_height) {
                    source_y++;
                }
            }
        }
    }
}

static uint32_t person_run(const video_frame_t *frame, uint32_t *core_cycles, uint32_t *status_out)
{
    uint32_t index;
    uint32_t status = 0u;
    uint32_t timeout = PERSON_TIMEOUT;

    person_write(PERSON_CTRL, 2u);
    person_write(PERSON_DET_NUM, frame->det_count);
    person_write(PERSON_CONF_THRES, PERSON_CONF_THRESHOLD);
    person_write(PERSON_CLASS, 0u);
    for (index = 0u; index < frame->det_count * VIDEO_DET_WORDS_PER_BOX; index++) {
        person_write(PERSON_DET_BASE + (index << 2), frame->detections[index]);
    }
    person_write(PERSON_CTRL, 1u);
    do {
        status = person_read(PERSON_STATUS);
        timeout--;
    } while ((status & PERSON_STATUS_DONE) == 0u && timeout != 0u);

    *core_cycles = person_read(PERSON_CORE_CYCLES);
    *status_out = status;
    return person_read(PERSON_COUNT);
}

static volatile uint32_t benchmark_sink;

static uint32_t generated_detection_word(const video_frame_t *frame, uint32_t det_index, uint32_t field)
{
    const volatile uint32_t *detections = (const volatile uint32_t *)frame->detections;
    uint32_t source_index;

    if (frame->det_count == 0u) {
        return 0u;
    }
    source_index = det_index % frame->det_count;
    return detections[source_index * VIDEO_DET_WORDS_PER_BOX + field];
}

static uint32_t software_count_generated(const video_frame_t *frame, uint32_t det_count) __attribute__((noinline));
static uint32_t software_count_generated(const video_frame_t *frame, uint32_t det_count)
{
    uint32_t i;
    uint32_t count = 0u;

    for (i = 0u; i < det_count; i++) {
        uint32_t meta = generated_detection_word(frame, i, 0u);
        uint32_t valid = (meta >> 31) & 1u;
        uint32_t cls = (meta >> 16) & 0xffu;
        uint32_t conf = meta & 0xffffu;

        if (valid != 0u && cls == 0u && conf >= PERSON_CONF_THRESHOLD) {
            count++;
        }
    }
    return count;
}

static void person_load_generated_frame(const video_frame_t *frame, uint32_t det_count)
{
    uint32_t i;
    uint32_t field;

    person_write(PERSON_CTRL, 2u);
    person_write(PERSON_DET_NUM, det_count);
    person_write(PERSON_CONF_THRES, PERSON_CONF_THRESHOLD);
    person_write(PERSON_CLASS, 0u);

    for (i = 0u; i < det_count; i++) {
        for (field = 0u; field < VIDEO_DET_WORDS_PER_BOX; field++) {
            person_write(PERSON_DET_BASE + (((i * VIDEO_DET_WORDS_PER_BOX) + field) << 2),
                         generated_detection_word(frame, i, field));
        }
    }
}

static uint32_t person_start_wait(uint32_t *status_out, uint32_t *core_cycles_out)
{
    uint32_t status;
    uint32_t timeout = PERSON_TIMEOUT;

    person_write(PERSON_CTRL, 2u);
    person_write(PERSON_CTRL, 1u);
    do {
        status = person_read(PERSON_STATUS);
        timeout--;
    } while (((status & PERSON_STATUS_DONE) == 0u) && timeout != 0u);

    *status_out = status;
    *core_cycles_out = person_read(PERSON_CORE_CYCLES);
    return person_read(PERSON_COUNT);
}

static void person_print_accel_benchmark(const video_frame_t *frame, uint32_t display_index, uint32_t image_mode)
{
    uint32_t repeat;
    uint32_t sw_count = 0u;
    uint32_t hw_count = 0u;
    uint32_t status = 0u;
    uint32_t core_cycles = 0u;
    uint32_t hw_core_total = 0u;
    uint32_t sw_start;
    uint32_t sw_cycles;
    uint32_t load_start;
    uint32_t load_cycles;
    uint32_t hw_start;
    uint32_t hw_wait_cycles;

    uart_puts("ACCEL_DEMO_BEGIN\n");
    uart_puts("ACCEL_MODE=");
    uart_puts(image_mode != 0u ? "IMAGE\n" : "VIDEO\n");
    uart_puts("ACCEL_INDEX=");
    uart_put_dec(display_index);
    uart_putc('\n');

    if (frame->det_count == 0u) {
        uart_puts("ACCEL_DEMO_SKIP=NO_DETECTIONS\n");
        uart_puts("ACCEL_DEMO_END\n");
        return;
    }

    uart_puts("ACCEL_SOURCE_DET_COUNT=");
    uart_put_dec(frame->det_count);
    uart_putc('\n');
    uart_puts("ACCEL_DET_COUNT=");
    uart_put_dec(PERSON_BENCH_DET_COUNT);
    uart_putc('\n');
    uart_puts("ACCEL_REPEAT=");
    uart_put_dec(PERSON_BENCH_REPEAT);
    uart_putc('\n');

    sw_start = read_cpu_cycles();
    for (repeat = 0u; repeat < PERSON_BENCH_REPEAT; repeat++) {
        sw_count = software_count_generated(frame, PERSON_BENCH_DET_COUNT);
        benchmark_sink ^= sw_count + repeat;
    }
    sw_cycles = cycle_delta(sw_start, read_cpu_cycles());

    load_start = read_cpu_cycles();
    person_load_generated_frame(frame, PERSON_BENCH_DET_COUNT);
    load_cycles = cycle_delta(load_start, read_cpu_cycles());

    hw_start = read_cpu_cycles();
    for (repeat = 0u; repeat < PERSON_BENCH_REPEAT; repeat++) {
        hw_count = person_start_wait(&status, &core_cycles);
        hw_core_total += core_cycles;
        benchmark_sink ^= hw_count + core_cycles;
    }
    hw_wait_cycles = cycle_delta(hw_start, read_cpu_cycles());

    uart_puts("SW_COUNT=");
    uart_put_dec(sw_count);
    uart_putc('\n');
    uart_puts("SW_TOTAL_CYCLES=");
    uart_put_dec(sw_cycles);
    uart_putc('\n');
    uart_puts("HW_COUNT=");
    uart_put_dec(hw_count);
    uart_putc('\n');
    uart_puts("HW_STATUS=");
    uart_put_hex32(status);
    uart_putc('\n');
    uart_puts("HW_LOAD_CYCLES=");
    uart_put_dec(load_cycles);
    uart_putc('\n');
    uart_puts("HW_WAIT_TOTAL_CYCLES=");
    uart_put_dec(hw_wait_cycles);
    uart_putc('\n');
    uart_puts("HW_CORE_TOTAL_CYCLES=");
    uart_put_dec(hw_core_total);
    uart_putc('\n');
    uart_puts("SPEEDUP_CORE=");
    uart_put_x100(ratio_x100(sw_cycles, hw_core_total));
    uart_puts("x\n");
    uart_puts("SPEEDUP_CPU_OBSERVED=");
    uart_put_x100(ratio_x100(sw_cycles, hw_wait_cycles));
    uart_puts("x\n");

    if (sw_count == hw_count) {
        uart_puts("ACCEL_DEMO_PASS\n");
    } else {
        uart_puts("ACCEL_DEMO_FAIL\n");
    }
    uart_puts("ACCEL_DEMO_END\n");
}
static int display_frame(const video_frame_t *frame, uint32_t count, uint32_t frame_index,
                         uint32_t fps_x10, uint32_t core_cycles, uint32_t image_mode,
                         const uint8_t *history, uint32_t history_head,
                         uint32_t history_valid, uint32_t *upload_cycles)
{
    uint32_t status = dvi_read32(DVI_STATUS);
    uint32_t target_bank = (status & DVI_STATUS_ACTIVE) ^ 1u;
    uint32_t fb_base = target_bank ? DVI_FB1_BASE : DVI_FB0_BASE;
    uint32_t start = read_cpu_cycles();
    uint32_t timeout = SWAP_TIMEOUT;
    uint32_t index;

    while ((status & DVI_STATUS_PENDING) != 0u && timeout != 0u) {
        status = dvi_read32(DVI_STATUS);
        timeout--;
    }
    if (timeout == 0u) return 0;

    upload_frame_pixels(fb_base, frame->pixels, frame->source_width, frame->source_height);
    for (index = 0u; index < frame->box_count; index++) {
        draw_box_label(fb_base, frame, index);
    }
    draw_count(fb_base, count);
    draw_status_bar(fb_base, fps_x10, core_cycles, frame_index);
    draw_mode_badge(fb_base, image_mode);
    draw_count_history(fb_base, history, history_head, history_valid);

    dvi_write32(DVI_CTRL, DVI_CTRL_ENABLE | DVI_CTRL_SWAP);
    timeout = SWAP_TIMEOUT;
    do {
        status = dvi_read32(DVI_STATUS);
        timeout--;
    } while ((((status & DVI_STATUS_ACTIVE) != target_bank) ||
              ((status & DVI_STATUS_PENDING) != 0u)) && timeout != 0u);
    *upload_cycles = read_cpu_cycles() - start;
    return timeout != 0u;
}

static uint32_t previous_second(uint32_t frame_index)
{
    if (frame_index >= VIDEO_SAMPLE_FPS) {
        return frame_index - VIDEO_SAMPLE_FPS;
    }
    return VIDEO_FRAME_COUNT - (VIDEO_SAMPLE_FPS - frame_index);
}

static uint32_t next_second(uint32_t frame_index)
{
    frame_index += VIDEO_SAMPLE_FPS;
    if (frame_index >= VIDEO_FRAME_COUNT) {
        frame_index -= VIDEO_FRAME_COUNT;
    }
    return frame_index;
}

int main(void)
{
    uint32_t frame_index = 0u;
    uint32_t paused = 0u;
    uint32_t image_mode = 0u;
    uint32_t image_index = 0u;
    uint32_t dvi_version;
    uint32_t dvi_caps;
    uint32_t person_version;
    uint8_t count_history[HISTORY_LENGTH] = {0u};
    uint32_t history_head = 0u;
    uint32_t history_valid = 0u;
    uint32_t stats_start = 0u;
    uint32_t stats_frames = 0u;
    uint32_t stats_upload_cycles = 0u;
    uint32_t stats_core_cycles = 0u;
    uint32_t stats_idle_cycles = 0u;
    uint32_t display_fps_x10 = VIDEO_SAMPLE_FPS * 10u;
    uint32_t bench_request = 0u;

    uart_init();
    uart_puts("PERSON_VIDEO_SOC_START\n");
    uart_puts("VIDEO_SOURCE=");
    uart_put_dec(VIDEO_SOURCE_WIDTH);
    uart_putc('x');
    uart_put_dec(VIDEO_SOURCE_HEIGHT);
    uart_puts("_RGB332_DITHER\n");
    uart_puts("VIDEO_RENDER=320x180_NEAREST\n");
    uart_puts("IMAGE_SOURCE=");
    uart_put_dec(IMAGE_SOURCE_WIDTH);
    uart_putc('x');
    uart_put_dec(IMAGE_SOURCE_HEIGHT);
    uart_puts("_RGB332\n");
    uart_puts("VIDEO_OUTPUT=640x480_DVI\n");
    uart_puts("VIDEO_SAMPLE_FPS=");
    uart_put_dec(VIDEO_SAMPLE_FPS);
    uart_putc('\n');
    uart_puts("VIDEO_FRAME_COUNT=");
    uart_put_dec(VIDEO_FRAME_COUNT);
    uart_putc('\n');
    uart_puts("SERIAL_COMMANDS=pause,play,left,right,restart,image,video,bench\n");
    uart_puts("IMAGE_CASE_COUNT=");
    uart_put_dec(IMAGE_CASE_COUNT);
    uart_putc('\n');
    uart_puts("VIDEO_QUALITY=ORDERED gamma=");
    uart_put_x100(VIDEO_QUALITY_GAMMA_X100);
    uart_puts(" contrast=");
    uart_put_x100(VIDEO_QUALITY_CONTRAST_X100);
    uart_puts(" saturation=");
    uart_put_x100(VIDEO_QUALITY_SATURATION_X100);
    uart_puts(" sharpen=");
    uart_put_x100(VIDEO_QUALITY_SHARPEN_X100);
    uart_putc('\n');
    uart_puts("IMAGE_QUALITY=");
    uart_puts(IMAGE_QUALITY_QUANT_FS != 0u ? "FLOYD_STEINBERG" : "ORDERED");
    uart_puts(" gamma=");
    uart_put_x100(IMAGE_QUALITY_GAMMA_X100);
    uart_puts(" contrast=");
    uart_put_x100(IMAGE_QUALITY_CONTRAST_X100);
    uart_puts(" saturation=");
    uart_put_x100(IMAGE_QUALITY_SATURATION_X100);
    uart_puts(" sharpen=");
    uart_put_x100(IMAGE_QUALITY_SHARPEN_X100);
    uart_putc('\n');

    dvi_version = dvi_read32(DVI_VERSION);
    dvi_caps = dvi_read32(DVI_CAPS);
    person_version = person_read(PERSON_VERSION);
    uart_puts("DVI_VERSION=");
    uart_put_hex32(dvi_version);
    uart_putc('\n');
    uart_puts("DVI_CAPS=");
    uart_put_hex32(dvi_caps);
    uart_putc('\n');
    uart_puts("PERSON_VERSION=");
    uart_put_hex32(person_version);
    uart_putc('\n');

    if (dvi_version != DVI_VERSION_VALUE ||
        (dvi_caps & (DVI_CAP_DOUBLE_BUFFER | DVI_CAP_VSYNC_SWAP)) !=
        (DVI_CAP_DOUBLE_BUFFER | DVI_CAP_VSYNC_SWAP) ||
        person_version != PERSON_VERSION_VALUE) {
        uart_puts("VIDEO_HW_MISMATCH\n");
        while (1) {
        }
    }

    stats_start = read_cpu_cycles();

    while (1) {
        enum serial_command command = serial_poll_command();
        uint32_t frame_start;
        uint32_t core_cycles;
        uint32_t person_status;
        uint32_t count;
        uint32_t upload_cycles;
        uint32_t display_index;
        const video_frame_t *frame;

        if (command == SERIAL_PAUSE) {
            paused = 1u;
            uart_puts("VIDEO_PAUSE\n");
        } else if (command == SERIAL_PLAY) {
            paused = 0u;
            uart_puts("VIDEO_PLAY\n");
        } else if (command == SERIAL_BENCH) {
            bench_request = 1u;
            uart_puts("BENCH_REQUEST\n");
        } else if (command == SERIAL_IMAGE) {
            image_mode = 1u;
            paused = 0u;
            history_head = 0u;
            history_valid = 0u;
            uart_puts("DISPLAY_MODE=IMAGE\n");
        } else if (command == SERIAL_VIDEO) {
            image_mode = 0u;
            paused = 0u;
            history_head = 0u;
            history_valid = 0u;
            uart_puts("DISPLAY_MODE=VIDEO\n");
        } else if (command == SERIAL_PREV) {
            if (image_mode != 0u && IMAGE_CASE_COUNT > 0u) {
                image_index = image_index == 0u ? IMAGE_CASE_COUNT - 1u : image_index - 1u;
                uart_puts("IMAGE_SEEK_LEFT\n");
            } else {
                frame_index = previous_second(frame_index);
                uart_puts("VIDEO_SEEK_LEFT\n");
            }
            paused = 0u;
            history_head = 0u;
            history_valid = 0u;
        } else if (command == SERIAL_NEXT) {
            if (image_mode != 0u && IMAGE_CASE_COUNT > 0u) {
                image_index++;
                if (image_index >= IMAGE_CASE_COUNT) {
                    image_index = 0u;
                }
                uart_puts("IMAGE_SEEK_RIGHT\n");
            } else {
                frame_index = next_second(frame_index);
                uart_puts("VIDEO_SEEK_RIGHT\n");
            }
            paused = 0u;
            history_head = 0u;
            history_valid = 0u;
        } else if (command == SERIAL_RESTART) {
            frame_index = 0u;
            image_index = 0u;
            paused = 0u;
            history_head = 0u;
            history_valid = 0u;
            uart_puts("DISPLAY_RESTART\n");
        }

        if (paused != 0u) {
            continue;
        }

        frame_start = read_cpu_cycles();
        if (image_mode != 0u && IMAGE_CASE_COUNT > 0u) {
            frame = &image_cases[image_index];
            display_index = image_index;
        } else {
            frame = &video_frames[frame_index];
            display_index = frame_index;
        }
        count = person_run(frame, &core_cycles, &person_status);

        count_history[history_head] = (uint8_t)(count > 255u ? 255u : count);
        history_head = (history_head + 1u) & (HISTORY_LENGTH - 1u);
        if (history_valid < HISTORY_LENGTH) {
            history_valid++;
        }

        if (!display_frame(frame, count, display_index, display_fps_x10, core_cycles, image_mode,
                           count_history, history_head, history_valid, &upload_cycles)) {
            uart_puts("DVI_SWAP_TIMEOUT\n");
        }

        {
            uint32_t active_cycles = read_cpu_cycles() - frame_start;
            uint32_t idle_cycles = 0u;

            if (active_cycles < FRAME_PERIOD_CYCLES) {
                idle_cycles = FRAME_PERIOD_CYCLES - active_cycles;
            }
            while ((read_cpu_cycles() - frame_start) < FRAME_PERIOD_CYCLES) {
            }

            stats_frames++;
            stats_upload_cycles += upload_cycles;
            stats_core_cycles += core_cycles;
            stats_idle_cycles += idle_cycles;

            if (stats_frames >= VIDEO_SAMPLE_FPS) {
                uint32_t elapsed = read_cpu_cycles() - stats_start;
                uint32_t fps_x10 = elapsed == 0u ? 0u :
                    (stats_frames * CORE_CLOCKS_PER_SEC * 10u) / elapsed;
                uint32_t avg_upload = stats_upload_cycles / stats_frames;
                uint32_t avg_core = stats_core_cycles / stats_frames;
                uint32_t avg_idle = stats_idle_cycles / stats_frames;

                display_fps_x10 = fps_x10;
                uart_puts("PERF_PANEL_BEGIN\n");
                uart_puts("DISPLAY_MODE=");
                uart_puts(image_mode != 0u ? "IMAGE\n" : "VIDEO\n");
                uart_puts("DISPLAY_INDEX=");
                uart_put_dec(display_index);
                uart_putc('\n');
                uart_puts("FPS=");
                uart_put_fixed1(fps_x10);
                uart_putc('\n');
                uart_puts("VIDEO_FRAME=");
                uart_put_dec(frame_index);
                uart_putc('\n');
                uart_puts("VIDEO_TIME_MS=");
                uart_put_dec(frame->time_ms);
                uart_putc('\n');
                uart_puts("PERSON_DETECTIONS=");
                uart_put_dec(frame->det_count);
                uart_putc('\n');
                uart_puts("PERSON_COUNT=");
                uart_put_dec(count);
                uart_putc('\n');
                uart_puts("DVI_UPLOAD_CYCLES=");
                uart_put_dec(avg_upload);
                uart_putc('\n');
                uart_puts("PERSON_CORE_CYCLES=");
                uart_put_dec(avg_core);
                uart_putc('\n');
                uart_puts("CPU_IDLE_CYCLES=");
                uart_put_dec(avg_idle);
                uart_putc('\n');
                uart_puts("PERSON_STATUS=");
                uart_put_hex32(person_status);
                uart_putc('\n');
                uart_puts("DVI_FRAME_COUNTER=");
                uart_put_dec(dvi_read32(DVI_FRAME_COUNTER));
                uart_putc('\n');
                uart_puts(count == frame->det_count ? "VIDEO_PERSON_PASS\n" : "VIDEO_PERSON_FAIL\n");
                uart_puts("PERF_PANEL_END\n");

                stats_start = read_cpu_cycles();
                stats_frames = 0u;
                stats_upload_cycles = 0u;
                stats_core_cycles = 0u;
                stats_idle_cycles = 0u;
            }
        }

        if (image_mode == 0u) {
            frame_index++;
            if (frame_index >= VIDEO_FRAME_COUNT) {
                frame_index = 0u;
                uart_puts("VIDEO_LOOP\n");
            }
        }
    }
}
