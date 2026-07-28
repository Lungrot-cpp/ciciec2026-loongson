# YOLOv5n Acceleration Bring-Up

This example is the first hardware step toward running YOLO on FPGA.

Current scope:

- export a YOLOv5n checkpoint to ONNX when the local Python environment supports it;
- extract and symmetric-INT8-quantize the first Conv2d weights;
- prepare a YOLOv5n first-layer patch test with Python golden output;
- verify the `conv2d_int8_axi_slave` IP in Vivado xsim.

It is not a full YOLO accelerator yet. Full YOLO execution still needs layer scheduling, activation quantization, DMA, feature-map memory planning, and YOLO detect/NMS postprocess.

Run the small golden IP simulation in Vivado:

```tcl
cd D:/ciciec2026_loongson_regional93.77·Ö/sdk/software/examples/yolov5n_accel
source run_conv2d_int8_example.tcl
```

Prepare and verify the YOLOv5n first Conv2d layer on a small input patch:

```powershell
python prepare_yolov5n_first_conv.py --checkpoint models/yolov5n.pt --out-dir obj/yolov5n_first_conv
```

```tcl
cd D:/ciciec2026_loongson_regional93.77·Ö/sdk/software/examples/yolov5n_accel
source run_yolov5n_first_conv_example.tcl
```

Export model artifacts after placing `yolov5n.pt` in `models/`:

```powershell
python export_yolov5n.py --checkpoint models/yolov5n.pt --out-dir obj/yolov5n_export
```