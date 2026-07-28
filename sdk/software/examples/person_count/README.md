# Person Count First Stage

This example is the first person-counting stage for the project. It separates the problem into two parts:

1. YOLO inference in software: `run_yolo_person.py` loads a YOLO checkpoint and produces person boxes.
2. Hardware-friendly counting core: `person_count_core.v` counts valid person detections whose confidence is above a threshold.

This is not a full YOLO accelerator yet. It is the deployable interface prototype that future YOLO/NPU IP can feed.

## Detection Record Format

Each detection uses four 32-bit words, starting at register window offset `0x100 + index * 0x10`:

| Offset | Name | Bits |
|---:|---|---|
| `+0x0` | META | bit31 valid, bits23:16 class_id, bits15:0 conf in 0..1000 |
| `+0x4` | X1Y1 | bits31:16 x1, bits15:0 y1 |
| `+0x8` | X2Y2 | bits31:16 x2, bits15:0 y2 |
| `+0xc` | reserved | unused |

Control registers:

| Offset | Name | Description |
|---:|---|---|
| `0x00` | CTRL | bit0 start, bit1 clear |
| `0x04` | STATUS | bit0 busy, bit1 done |
| `0x08` | DET_NUM | number of detections, max 64 |
| `0x0c` | CONF_THRES | confidence threshold in 0..1000 |
| `0x10` | PERSON_CLASS | COCO person class is 0 |
| `0x14` | COUNT | filtered person count |

## Vivado Simulation

From this directory:

```tcl
source run_person_count_core.tcl
```

Or in batch mode:

```sh
make sim_core
```

Expected marker:

```text
[PERSON_TB] PASS: YOLO person detection boxes counted correctly
```

## YOLO Checkpoint Image Count

Install the Python dependency in the environment used for this script:

```sh
pip install ultralytics
```

Run image person counting:

```sh
python run_yolo_person.py --checkpoint models/yolov8n.pt --image test.jpg --person-class-id 0 --conf 0.25 --json-out obj/persons.json --mem-out obj/detections.mem
```

Typical output:

```text
PERSON_COUNT=3
PERSON_BOX0 x1=... y1=... x2=... y2=... conf=... class=0
```

## Video Count

Current-frame person count:

```sh
python run_yolo_person.py --checkpoint models/yolov8n.pt --video input.mp4 --every-frame
```

Tracking mode, useful for unique IDs across frames:

```sh
python run_yolo_person.py --checkpoint models/yolov8n.pt --video input.mp4 --track --every-frame
```

For a future FPGA version, YOLO or an NPU IP should write detection records in the same format, and the CPU or this counting core can produce `PERSON_COUNT`.

