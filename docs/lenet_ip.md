# LeNet Fixed-Parameter IP

This document describes the first deployable LeNet IP stage in this repository. The IP is intentionally fixed-shape and fixed-parameter for early SoC integration: the CPU writes one 28x28 image plus one LeNet parameter set into memory-mapped registers, starts the accelerator, polls completion, and reads the predicted class and FC outputs.

## Source Layout

- RTL core: `rtl/ip/lenet/lenet_fixed_core.v`
- AXI slave wrapper: `rtl/ip/lenet/lenet_axi_slave.v`
- APB slave wrapper: `rtl/ip/lenet/lenet_apb_slave.v`
- SoC integration: `rtl/soc_top.v`, AXI slave 6
- Standalone simulation: `sim/lenet_fixed_core_tb.v`
- SoC simulation: `sim/lenet_soc_tb.v`
- Software driver example: `sdk/software/examples/lenet/main.c`
- Vivado simulation scripts: `sdk/software/examples/lenet/run_lenet_fixed_example.tcl`, `sdk/software/examples/lenet/run_lenet_soc_example.tcl`
- OOC synthesis script: `fpga/synth_lenet_ip.tcl`
- IP package script: `fpga/package_lenet_ip.tcl`

## SoC Address

The AXI wrapper is connected to AXI slave 6 in `soc_top.v`.

CPU virtual base address:

```c
#define LENET_BASE_ADDR 0xbf400000u
```

Only single-beat AXI accesses are supported in this first stage. Software should use 32-bit aligned word accesses.

## Register Map

| Offset | Name | Access | Description |
| --- | --- | --- | --- |
| `0x0000` | `CTRL` | W | bit0 `start`, bit1 `clear_done_error` |
| `0x0004` | `STATUS` | R | bit0 `busy`, bit1 `done`, bit2 `error`, bits `[7:4]` stage, bits `[11:8]` predicted digit |
| `0x0008` | `VERSION` | R | `0x4c454e31` (`LEN1`) |
| `0x0100` | `IMAGE` | W/R | 784 words, signed int8 value sign-extended into each 32-bit word |
| `0x1000` | `C1_W` | W | 54 words, signed int8 weights |
| `0x1100` | `C1_B` | W | 6 words, signed int32 bias |
| `0x1200` | `C2_W` | W | 864 words, signed int8 weights |
| `0x2000` | `C2_B` | W | 16 words, signed int32 bias |
| `0x2100` | `FC_W` | W | 5760 words, signed int8 weights |
| `0x7c00` | `FC_B` | W | 10 words, signed int32 bias |
| `0x7d00` | `FC_OUT` | R | 10 words, signed int32 class scores |

## Data Contract

The first-stage core implements a fixed LeNet-like network:

1. 28x28 input image
2. Conv1: 6 output channels, 3x3 kernel
3. ReLU and average-pool
4. Conv2: 16 output channels, 6 input channels, 3x3 kernel
5. ReLU and average-pool
6. FC: 576 inputs to 10 outputs

All image and int8 weight values are written as sign-extended 32-bit words. Biases and FC outputs are signed 32-bit words.

## Minimal Driver Flow

1. Read `VERSION`, expect `0x4c454e31`.
2. Write `CTRL = 0x2` to clear stale status.
3. Write image, weights, and biases to the memory windows above.
4. Write `CTRL = 0x1` to start.
5. Poll `STATUS.done` until set.
6. Check `STATUS.error == 0`.
7. Read `STATUS[11:8]` as predicted class and optionally read `FC_OUT[0..9]`.

The reference driver in `sdk/software/examples/lenet/main.c` prints `LENET_PASS` when the predicted digit matches `test_target[0]`.

## Simulation

Standalone fixed-core real-vector simulation:

```tcl
cd D:/path/to/repo/sdk/software/examples/lenet
source run_lenet_fixed_example.tcl
```

SoC-level simulation:

```bash
cd /mnt/d/ciciec2026_loongson_regional93.77?/sdk/software/examples/lenet
make lenet_soc_image
```

Then in Vivado Tcl Console:

```tcl
cd D:/path/to/repo/sdk/software/examples/lenet
source run_lenet_soc_example.tcl
```

Expected SoC UART markers:

```text
LENET_VERSION=4c454e31
LENET_LOAD_DONE
LENET_PRED=4
LENET_TARGET=4
LENET_PASS
LENET_DONE
[LENET_SOC_TB] PASS
LeNet SoC example passed.
```

## Synthesis

Out-of-context synthesis for the AXI LeNet IP:

```tcl
cd D:/ciciec2026_loongson_regional93.77?/fpga
source synth_lenet_ip.tcl
```

This writes reports and a checkpoint under `fpga/build/lenet_ip_ooc/`.

Full SoC bitstream generation keeps using the existing project flow:

```tcl
cd D:/ciciec2026_loongson_regional93.77?/fpga
source create_project.tcl
source generate_bit.tcl
```

Before full bitstream generation, rebuild the intended boot image and ensure `sdk/axi_ram.mif` is the LeNet software image.

## Board Verification Flow

1. Build the LeNet software image:
   ```bash
   cd /mnt/d/ciciec2026_loongson_regional93.77?/sdk/software/examples/lenet
   make lenet_soc_image
   ```
2. Confirm `sdk/axi_ram.mif` is updated by `run_lenet_soc_example.tcl` or copy `obj/axi_ram.mif` to `sdk/axi_ram.mif`.
3. In Vivado, regenerate the SoC bitstream with `fpga/create_project.tcl` and `fpga/generate_bit.tcl`.
4. Program the FPGA.
5. Open the serial terminal connected to UART at the board's expected baud setting. The example initializes UART divisor for the simulation/board BSP path.
6. Reset the SoC and check for:
   ```text
   LENET_SOC_START
   LENET_VERSION=4c454e31
   LENET_LOAD_DONE
   LENET_PASS
   LENET_DONE
   ```
7. If `LENET_TIMEOUT`, `LENET_ERROR`, or `LENET_FAIL` appears, read `LENET_STATUS` and `LENET_FC` from UART output first; those are the primary debug values.

## Current Stage Limits

- Fixed 28x28 image and fixed LeNet layer sizes.
- CPU-loaded parameters; no DMA parameter loading yet.
- AXI wrapper supports simple single-beat register accesses.
- No runtime layer configuration registers in this stage.

## External Photo Input

The fixed-core simulation can also classify an external handwritten-digit image. This is intended for MNIST-like digit photos only; the first-stage fixed LeNet weights do not implement general object recognition.

Vivado Tcl Console usage:

```tcl
cd D:/path/to/repo/sdk/software/examples/lenet
set LENET_IMAGE_FILE D:/images/digit4.png
set LENET_IMAGE_TARGET 4
source run_lenet_fixed_example.tcl
```

If the true label is unknown, omit `LENET_IMAGE_TARGET`; the testbench prints `RESULT: predicted_digit=... target=-1` and does not fail on label mismatch.

Batch usage:

```sh
make lenet_fixed_sim IMAGE_FILE=D:/images/digit4.png IMAGE_TARGET=4
```

PNG/JPG/BMP input requires Pillow in the Python used by Vivado, for example `py -3 -m pip install pillow`. Without Pillow, provide a `.pgm` grayscale image. Use `LENET_IMAGE_INVERT=1` or `IMAGE_INVERT=1` for light digits on a dark background.

