# YOLOv5n Conv Pipeline Stage

This stage moves the YOLOv5n accelerator from a single golden conv case toward a deployable multi-layer pipeline.

## Current verified scope

The verified fast path is:

1. External feature-map buffer A holds the YOLOv5n first-conv input patch.
2. The scheduler/DMA model copies feature-map A into the `conv2d_int8_axi_slave` local input window.
3. The scheduler copies first-conv weights and bias into the local weight/bias windows.
4. The conv IP runs YOLOv5n first conv.
5. Output is drained into external feature-map buffer B and compared with the first-conv golden output.
6. Output B is requantized from int32 OC-major layout into int8 NHWC layout in feature-map buffer C.
7. A second 3x3 INT8 conv layer runs from feature-map C into feature-map A.
8. Layer-1 output is compared against a golden model computed in the testbench/software scheduler.

This proves the data contract needed by later YOLO layers:

- layer descriptors
- feature-map ping-pong buffers
- explicit input/weight/bias load phase
- accelerator run/poll phase
- output drain phase
- inter-layer requantization and layout conversion

## Important files

- `rtl/ip/conv2d_int8/conv2d_int8_axi_slave.v`: INT8 convolution AXI slave IP.
- `sim/conv2d_int8_pipeline_tb.v`: fast two-layer pipeline verification.
- `sdk/software/examples/yolov5n_accel/run_conv2d_pipeline_example.tcl`: Vivado xsim script for pipeline verification.
- `sdk/software/examples/yolov5n_accel/main_multilayer.c`: SoC software scheduler skeleton.
- `sdk/software/examples/yolov5n_accel/Makefile`: adds `pipeline_sim`, `multilayer_soc_image`, and `multilayer_soc_sim`.
- `rtl/soc_top.v`: instantiates `conv2d_int8_axi_slave` at CPU address `0xbf300000` with enlarged local buffers.

## Address map

Conv IP register window:

- CPU virtual base: `0xbf300000`
- SoC physical window: `0x1f300000`

Conv IP local windows:

- `0x0000`: control/status/config registers
- `0x1000`: input bytes packed as little-endian INT8 lanes
- `0x4000`: weight bytes packed as little-endian INT8 lanes
- `0x8000`: bias INT32 words
- `0xc000`: output INT32 words

Software scheduler feature-map arena:

- `0x1c400000`: feature-map A, intended to select ExtRAM in simulation/board wiring
- `0x1c410000`: feature-map B
- `0x1c420000`: feature-map C

## How to run

Fast pipeline verification:

```tcl
cd D:/ciciec2026_loongson_regional93.77分/sdk/software/examples/yolov5n_accel
source run_conv2d_pipeline_example.tcl
```

Expected PASS marker:

```text
[PIPE_TB] PASS: two-layer schedule, feature-map storage, and DMA-style loads/stores matched golden outputs
```

Build the SoC software scheduler image:

```bash
cd sdk/software/examples/yolov5n_accel
make APP=multilayer conv2d_soc_image
```

Then run the SoC simulation from Vivado:

```tcl
cd D:/ciciec2026_loongson_regional93.77分/sdk/software/examples/yolov5n_accel
source run_conv2d_soc_example.tcl
```

The full CPU SoC simulation is much slower than the fast pipeline testbench because every feature-map load/store is executed by the LoongArch CPU. It is useful as an integration smoke test, while `pipeline_sim` is the preferred fast regression.

## Next RTL DMA step

The current pipeline uses CPU/testbench code as a DMA model. The next deployable step is to add an AXI master DMA path to the conv IP or as a sibling IP:

- descriptor registers: `src_addr`, `dst_addr`, `bytes`, `direction`, `start`, `done`
- directions: external-to-local-input, external-to-local-weight, local-output-to-external
- burst length: 4 or 8 beats first, then increase after stability
- software flow: program DMA descriptors, wait done, start conv, DMA-drain output

Once the DMA master is stable, the CPU scheduler in `main_multilayer.c` can replace `dma_emulate_*` loops with real DMA register writes without changing the layer descriptor structure.
