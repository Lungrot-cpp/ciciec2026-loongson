#include <stdint.h>
#include "dvi_multi_images_rgb332.h"

#define UART_BASE_ADDR          0xbf000000u

unsigned long UART_BASE = 0xbf000000;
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
#define DVI_FB_BASE             0x10000u
#define DVI_VERSION_VALUE       0x44564931u
#define DVI_BOX_COLOR           0xfcu

#define CONFREG_BASE_ADDR       0xbf200000u
#define CONFREG_INT_EN          0xf000u
#define CONFREG_INT_EDGE        0xf004u
#define CONFREG_INT_POL         0xf008u
#define CONFREG_INT_CLR         0xf00cu
#define CONFREG_INT_STATE       0xf014u
#define CONFREG_SWITCH          0xf400u
#define CONFREG_BUTTON          0xf600u

#define PERSON_STATUS_DONE      0x00000002u
#define BUTTON_NEXT_MASK        0x00000001u
#define BUTTON_PREV_MASK        0x00000002u
#define BUTTON_USED_MASK        0x00000003u
#define SWITCH_CASE_MASK        0x00000003u
#define CASE_DEBOUNCE_DELAY     8000000u
#define DVI_SETTLE_DELAY        8000000u
#define PERSON_CONF_THRESHOLD   250u
#define PERSON_BENCH_DET_COUNT  64u
#define PERSON_BENCH_REPEAT     128u

static void uart_puts(const char *s);
static void uart_putc(char ch);
static void uart_put_dec(uint32_t value);

#define SERIAL_CMD_NONE        0u
#define SERIAL_CMD_NEXT        1u
#define SERIAL_CMD_PREV        2u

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

static inline uint32_t confreg_read(uint32_t offset)
{
    return *(volatile uint32_t *)(CONFREG_BASE_ADDR + offset);
}

static inline void confreg_write(uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(CONFREG_BASE_ADDR + offset) = value;
}

static inline void dvi_write_pixel(uint32_t x, uint32_t y, uint8_t color)
{
    if (x < DVI_IMAGE_WIDTH && y < DVI_IMAGE_HEIGHT) {
        *(volatile uint8_t *)(DVI_BASE_ADDR + DVI_FB_BASE + y * DVI_IMAGE_WIDTH + x) = color;
    }
}

static void delay_spin(uint32_t cycles)
{
    volatile uint32_t i;

    for (i = 0; i < cycles; i++) {
    }
}

static uint32_t normalize_case_index(uint32_t index)
{
    if (index >= DVI_CASE_COUNT) {
        index %= DVI_CASE_COUNT;
    }
    return index;
}

static uint32_t read_dip_case(void)
{
    return normalize_case_index(confreg_read(CONFREG_SWITCH) & SWITCH_CASE_MASK);
}

static uint32_t read_button_raw(void)
{
    return confreg_read(CONFREG_BUTTON) & BUTTON_USED_MASK;
}

static void button_switch_init(void)
{
    confreg_write(CONFREG_INT_EDGE, BUTTON_USED_MASK);
    confreg_write(CONFREG_INT_POL, BUTTON_USED_MASK);
    confreg_write(CONFREG_INT_CLR, BUTTON_USED_MASK);
    confreg_write(CONFREG_INT_EN, BUTTON_USED_MASK);
}

static void dvi_draw_hline(uint32_t x1, uint32_t x2, uint32_t y, uint8_t color)
{
    uint32_t x;
    if (y >= DVI_IMAGE_HEIGHT) {
        return;
    }
    if (x2 >= DVI_IMAGE_WIDTH) {
        x2 = DVI_IMAGE_WIDTH - 1u;
    }
    for (x = x1; x <= x2; x++) {
        dvi_write_pixel(x, y, color);
    }
}

static void dvi_draw_vline(uint32_t x, uint32_t y1, uint32_t y2, uint8_t color)
{
    uint32_t y;
    if (x >= DVI_IMAGE_WIDTH) {
        return;
    }
    if (y2 >= DVI_IMAGE_HEIGHT) {
        y2 = DVI_IMAGE_HEIGHT - 1u;
    }
    for (y = y1; y <= y2; y++) {
        dvi_write_pixel(x, y, color);
    }
}

static void dvi_draw_box(const dvi_box_t *box, uint8_t color)
{
    uint32_t t;
    uint32_t x1 = box->x1;
    uint32_t y1 = box->y1;
    uint32_t x2 = box->x2;
    uint32_t y2 = box->y2;

    for (t = 0; t < 2u; t++) {
        dvi_draw_hline(x1, x2, y1 + t, color);
        if (y2 >= t) {
            dvi_draw_hline(x1, x2, y2 - t, color);
        }
        dvi_draw_vline(x1 + t, y1, y2, color);
        if (x2 >= t) {
            dvi_draw_vline(x2 - t, y1, y2, color);
        }
    }
}

static uint8_t dvi_case_marker_color(uint32_t index)
{
    static const uint8_t colors[DVI_CASE_COUNT] = {0xe0u, 0x1cu, 0x03u};
    return colors[normalize_case_index(index)];
}

static void dvi_draw_case_marker(uint32_t index)
{
    uint32_t x;
    uint32_t y;
    uint8_t color = dvi_case_marker_color(index);

    for (y = 0u; y < 18u; y++) {
        for (x = 0u; x < DVI_IMAGE_WIDTH; x++) {
            dvi_write_pixel(x, y, color);
        }
    }

    for (y = 20u; y < 48u; y++) {
        for (x = 4u; x < 44u; x++) {
            dvi_write_pixel(x, y, color);
        }
    }
}

static void dvi_upload_case(uint32_t index)
{
    uint32_t i;
    const dvi_case_t *case_data;

    index = normalize_case_index(index);
    case_data = &dvi_cases[index];

    uart_puts("DVI_UPLOAD_BEGIN case=");
    uart_put_dec(index);
    uart_putc('\n');
    dvi_write32(DVI_CTRL, 0u);
    for (i = 0; i < DVI_IMAGE_WORDS; i++) {
        dvi_write32(DVI_FB_BASE + (i << 2), case_data->image_words[i]);
    }
    dvi_draw_case_marker(index);
    for (i = 0; i < case_data->box_count; i++) {
        dvi_draw_box(&case_data->boxes[i], DVI_BOX_COLOR);
    }
    dvi_write32(DVI_CTRL, 1u);
    delay_spin(DVI_SETTLE_DELAY);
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

static void uart_put_x100(uint32_t value_x100)
{
    uint32_t frac = value_x100 % 100u;

    uart_put_dec(value_x100 / 100u);
    uart_putc('.');
    uart_putc((char)('0' + (frac / 10u)));
    uart_putc((char)('0' + (frac % 10u)));
}

static inline uint32_t read_cpu_cycles(void)
{
    uint32_t value;

    asm volatile(
        "rdcntvl.w %0\n\t"
        : "=r"(value)
    );
    return value;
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

static uint32_t serial_poll_command(void)
{
    static char cmd[6];
    static uint32_t len = 0u;
    uint32_t last_cmd = SERIAL_CMD_NONE;
    char ch;

    while (uart_try_getc(&ch) != 0) {
        if (ch >= 'A' && ch <= 'Z') {
            ch = (char)(ch - 'A' + 'a');
        }

        if (ch == ' ' || ch == '\r' || ch == '\n' || ch == '\t') {
            len = 0u;
            continue;
        }

        if (len >= sizeof(cmd) - 1u) {
            len = 0u;
        }
        cmd[len++] = ch;
        cmd[len] = '\0';

        if (len == 4u &&
            cmd[0] == 'l' && cmd[1] == 'e' && cmd[2] == 'f' && cmd[3] == 't') {
            len = 0u;
            last_cmd = SERIAL_CMD_PREV;
        } else if (len == 5u &&
            cmd[0] == 'r' && cmd[1] == 'i' && cmd[2] == 'g' &&
            cmd[3] == 'h' && cmd[4] == 't') {
            len = 0u;
            last_cmd = SERIAL_CMD_NEXT;
        }
    }

    return last_cmd;
}

static volatile uint32_t benchmark_sink;

static uint32_t generated_detection_word(const dvi_case_t *case_data, uint32_t det_index, uint32_t field)
{
    const volatile uint32_t *detections = (const volatile uint32_t *)case_data->detections;
    uint32_t source_index = det_index % case_data->det_count;

    return detections[source_index * DVI_DET_WORDS_PER_BOX + field];
}

static uint32_t software_count_generated(const dvi_case_t *case_data, uint32_t det_count) __attribute__((noinline));
static uint32_t software_count_generated(const dvi_case_t *case_data, uint32_t det_count)
{
    uint32_t i;
    uint32_t count = 0u;

    for (i = 0u; i < det_count; i++) {
        uint32_t meta = generated_detection_word(case_data, i, 0u);
        uint32_t valid = (meta >> 31) & 1u;
        uint32_t cls = (meta >> 16) & 0xffu;
        uint32_t conf = meta & 0xffffu;

        if (valid != 0u && cls == 0u && conf >= PERSON_CONF_THRESHOLD) {
            count++;
        }
    }
    return count;
}

static void person_load_generated_case(const dvi_case_t *case_data, uint32_t det_count)
{
    uint32_t i;
    uint32_t field;

    person_write(PERSON_CTRL, 2u);
    person_write(PERSON_DET_NUM, det_count);
    person_write(PERSON_CONF_THRES, PERSON_CONF_THRESHOLD);
    person_write(PERSON_CLASS, 0u);

    for (i = 0u; i < det_count; i++) {
        for (field = 0u; field < DVI_DET_WORDS_PER_BOX; field++) {
            person_write(PERSON_DET_BASE + (((i * DVI_DET_WORDS_PER_BOX) + field) << 2),
                         generated_detection_word(case_data, i, field));
        }
    }
}

static uint32_t person_start_wait(uint32_t *status_out, uint32_t *core_cycles_out)
{
    uint32_t status;
    uint32_t timeout = 1000000u;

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

static void person_print_accel_benchmark(uint32_t index)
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
    const dvi_case_t *case_data;

    index = normalize_case_index(index);
    case_data = &dvi_cases[index];

    uart_puts("ACCEL_DEMO_BEGIN\n");
    uart_puts("ACCEL_CASE=");
    uart_put_dec(index);
    uart_putc('\n');
    uart_puts("ACCEL_DET_COUNT=");
    uart_put_dec(PERSON_BENCH_DET_COUNT);
    uart_putc('\n');
    uart_puts("ACCEL_REPEAT=");
    uart_put_dec(PERSON_BENCH_REPEAT);
    uart_putc('\n');

    sw_start = read_cpu_cycles();
    for (repeat = 0u; repeat < PERSON_BENCH_REPEAT; repeat++) {
        sw_count = software_count_generated(case_data, PERSON_BENCH_DET_COUNT);
        benchmark_sink ^= sw_count + repeat;
    }
    sw_cycles = cycle_delta(sw_start, read_cpu_cycles());

    load_start = read_cpu_cycles();
    person_load_generated_case(case_data, PERSON_BENCH_DET_COUNT);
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
static void person_run_case(uint32_t index)
{
    uint32_t i;
    uint32_t status;
    uint32_t count;
    uint32_t timeout;
    const dvi_case_t *case_data;

    index = normalize_case_index(index);
    case_data = &dvi_cases[index];

    person_write(PERSON_CTRL, 2u);
    person_write(PERSON_DET_NUM, case_data->det_count);
    person_write(PERSON_CONF_THRES, PERSON_CONF_THRESHOLD);
    person_write(PERSON_CLASS, 0u);

    for (i = 0; i < case_data->det_count * DVI_DET_WORDS_PER_BOX; i++) {
        person_write(PERSON_DET_BASE + (i << 2), case_data->detections[i]);
    }

    uart_puts("PERSON_CASE=");
    uart_put_dec(index);
    uart_putc('\n');
    uart_puts("PERSON_EXPECTED=");
    uart_put_dec(case_data->expected_person_count);
    uart_putc('\n');
    uart_puts("PERSON_LOAD_DONE\n");
    person_write(PERSON_CTRL, 1u);

    timeout = 1000000u;
    do {
        status = person_read(PERSON_STATUS);
        timeout--;
    } while (((status & PERSON_STATUS_DONE) == 0u) && timeout != 0u);

    count = person_read(PERSON_COUNT);
    uart_puts("PERSON_CORE_CYCLES=");
    uart_put_dec(person_read(PERSON_CORE_CYCLES));
    uart_putc('\n');
    uart_puts("PERSON_STATUS=");
    uart_put_hex32(status);
    uart_putc('\n');
    uart_puts("PERSON_COUNT=");
    uart_put_dec(count);
    uart_putc('\n');

    if (timeout == 0u) {
        uart_puts("PERSON_TIMEOUT\n");
    } else if (count == case_data->expected_person_count) {
        uart_puts("PERSON_PASS\n");
    } else {
        uart_puts("PERSON_FAIL\n");
    }
    uart_puts("PERSON_DONE\n");
}

static void show_case(uint32_t index, uint32_t dvi_ok)
{
    index = normalize_case_index(index);

    uart_puts("CASE_SELECT=");
    uart_put_dec(index);
    uart_putc('\n');

    if (dvi_ok != 0u) {
        dvi_upload_case(index);
        uart_puts("DVI_LOAD_DONE\n");
    }
    person_run_case(index);
    person_print_accel_benchmark(index);
}

int main(void)
{
    uint32_t version;
    uint32_t dvi_version;
    uint32_t dvi_ok;
    uint32_t image_index;
    uint32_t last_dip_index;
    uint32_t last_button_raw;

    uart_init();
    uart_puts("PERSON_SOC_START\n");
    uart_puts("INPUT_MODE=DIP_BTN_UART\n");
    button_switch_init();

    version = person_read(PERSON_VERSION);
    uart_puts("PERSON_VERSION=");
    uart_put_hex32(version);
    uart_putc('\n');

    dvi_version = dvi_read32(DVI_VERSION);
    uart_puts("DVI_VERSION=");
    uart_put_hex32(dvi_version);
    uart_putc('\n');
    dvi_ok = (dvi_version == DVI_VERSION_VALUE) ? 1u : 0u;
    if (dvi_ok == 0u) {
        uart_puts("DVI_VERSION_MISMATCH\n");
    }

    image_index = read_dip_case();
    last_dip_index = read_dip_case();
    last_button_raw = read_button_raw();
    uart_puts("BUTTON_RAW_INIT=");
    uart_put_hex32(last_button_raw);
    uart_putc('\n');
    show_case(image_index, dvi_ok);

    while (1) {
        uint32_t button_raw = read_button_raw();
        uint32_t button_irq = confreg_read(CONFREG_INT_STATE) & BUTTON_USED_MASK;
        uint32_t button_edge = ((~last_button_raw) & button_raw) | button_irq;
        uint32_t serial_cmd = serial_poll_command();
        uint32_t dip_index;

        if (serial_cmd == SERIAL_CMD_NEXT) {
            uart_puts("SERIAL_RIGHT\n");
            image_index++;
            if (image_index >= DVI_CASE_COUNT) {
                image_index = 0u;
            }
            last_dip_index = read_dip_case();
            show_case(image_index, dvi_ok);
            delay_spin(CASE_DEBOUNCE_DELAY);
        } else if (serial_cmd == SERIAL_CMD_PREV) {
            uart_puts("SERIAL_LEFT\n");
            if (image_index == 0u) {
                image_index = DVI_CASE_COUNT - 1u;
            } else {
                image_index--;
            }
            last_dip_index = read_dip_case();
            show_case(image_index, dvi_ok);
            delay_spin(CASE_DEBOUNCE_DELAY);
        } else if ((button_edge & BUTTON_NEXT_MASK) != 0u) {
            confreg_write(CONFREG_INT_CLR, BUTTON_NEXT_MASK);
            uart_puts("BUTTON_NEXT raw=");
            uart_put_hex32(button_raw);
            uart_puts(" irq=");
            uart_put_hex32(button_irq);
            uart_putc('\n');
            image_index++;
            if (image_index >= DVI_CASE_COUNT) {
                image_index = 0u;
            }
            last_dip_index = read_dip_case();
            show_case(image_index, dvi_ok);
            delay_spin(CASE_DEBOUNCE_DELAY);
        } else if ((button_edge & BUTTON_PREV_MASK) != 0u) {
            confreg_write(CONFREG_INT_CLR, BUTTON_PREV_MASK);
            uart_puts("BUTTON_PREV raw=");
            uart_put_hex32(button_raw);
            uart_puts(" irq=");
            uart_put_hex32(button_irq);
            uart_putc('\n');
            if (image_index == 0u) {
                image_index = DVI_CASE_COUNT - 1u;
            } else {
                image_index--;
            }
            last_dip_index = read_dip_case();
            show_case(image_index, dvi_ok);
            delay_spin(CASE_DEBOUNCE_DELAY);
        } else {
            dip_index = read_dip_case();
            if (dip_index != last_dip_index) {
                last_dip_index = dip_index;
                image_index = dip_index;
                show_case(image_index, dvi_ok);
                delay_spin(CASE_DEBOUNCE_DELAY);
            }
        }
        last_button_raw = button_raw;
    }
}