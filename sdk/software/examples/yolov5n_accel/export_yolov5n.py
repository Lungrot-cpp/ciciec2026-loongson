#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import shutil
from pathlib import Path


def quantize_symmetric_int8(tensor):
    import torch

    max_abs = tensor.detach().abs().max().item()
    scale = 1.0 if max_abs == 0.0 else max_abs / 127.0
    q = torch.clamp(torch.round(tensor / scale), -128, 127).to(torch.int8)
    return q.cpu(), scale


def iter_conv_modules(model):
    import torch.nn as nn

    root = getattr(model, "model", model)
    root = getattr(root, "model", root)
    for name, module in root.named_modules():
        if isinstance(module, nn.Conv2d):
            yield name, module


def load_ultralytics_model(checkpoint: Path):
    try:
        from ultralytics import YOLO
    except ImportError as exc:
        raise SystemExit("ultralytics is required: pip install ultralytics") from exc

    return YOLO(str(checkpoint))


def export_onnx(yolo, out_dir: Path, imgsz: int, opset: int, simplify: bool) -> str | None:
    try:
        exported = yolo.export(format="onnx", imgsz=imgsz, opset=opset, simplify=simplify)
    except Exception as exc:
        print(f"ONNX_EXPORT_SKIPPED={exc}")
        return None

    exported_path = Path(exported)
    if exported_path.exists():
        dst = out_dir / exported_path.name
        if exported_path.resolve() != dst.resolve():
            shutil.copy2(exported_path, dst)
        return str(dst)
    return str(exported)


def write_int8_mem(path: Path, values) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="ascii") as f:
        for v in values:
            f.write(f"{int(v) & 0xff:02x}\n")


def main() -> None:
    parser = argparse.ArgumentParser(description="Export YOLOv5n model artifacts for FPGA conv2d_int8 bring-up.")
    parser.add_argument("--checkpoint", required=True, type=Path, help="YOLOv5n checkpoint, e.g. models/yolov5n.pt")
    parser.add_argument("--out-dir", required=True, type=Path)
    parser.add_argument("--imgsz", type=int, default=640)
    parser.add_argument("--opset", type=int, default=12)
    parser.add_argument("--simplify", action="store_true")
    parser.add_argument("--skip-onnx", action="store_true")
    args = parser.parse_args()

    if not args.checkpoint.exists():
        raise SystemExit(f"checkpoint not found: {args.checkpoint}")

    args.out_dir.mkdir(parents=True, exist_ok=True)
    yolo = load_ultralytics_model(args.checkpoint)

    onnx_path = None
    if not args.skip_onnx:
        onnx_path = export_onnx(yolo, args.out_dir, args.imgsz, args.opset, args.simplify)

    convs = list(iter_conv_modules(yolo))
    if not convs:
        raise SystemExit("no Conv2d layer found in checkpoint")

    first_name, first_conv = convs[0]
    weight = first_conv.weight.detach().cpu()
    q_weight, weight_scale = quantize_symmetric_int8(weight)
    flat = q_weight.contiguous().view(-1).tolist()
    weight_mem = args.out_dir / "first_conv_weight_int8.mem"
    write_int8_mem(weight_mem, flat)

    bias = first_conv.bias.detach().cpu().tolist() if first_conv.bias is not None else []
    meta = {
        "checkpoint": str(args.checkpoint),
        "onnx": onnx_path,
        "imgsz": args.imgsz,
        "first_conv": {
            "name": first_name,
            "weight_shape": list(weight.shape),
            "stride": list(first_conv.stride),
            "padding": list(first_conv.padding),
            "kernel_size": list(first_conv.kernel_size),
            "in_channels": first_conv.in_channels,
            "out_channels": first_conv.out_channels,
            "weight_scale_symmetric_int8": weight_scale,
            "weight_mem": str(weight_mem),
            "bias": bias,
        },
        "note": "This export is for hardware bring-up. Full YOLOv5n execution still needs layer scheduling, activation quantization, DMA, and postprocess.",
    }
    meta_path = args.out_dir / "yolov5n_export_meta.json"
    meta_path.write_text(json.dumps(meta, indent=2), encoding="utf-8")

    print(f"EXPORT_DIR={args.out_dir}")
    if onnx_path:
        print(f"ONNX={onnx_path}")
    print(f"FIRST_CONV={first_name}")
    print(f"FIRST_CONV_SHAPE={list(weight.shape)}")
    print(f"FIRST_CONV_INT8_MEM={weight_mem}")
    print(f"META={meta_path}")


if __name__ == "__main__":
    main()
