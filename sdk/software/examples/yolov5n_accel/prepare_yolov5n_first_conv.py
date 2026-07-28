#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import random
from pathlib import Path


def load_first_conv(checkpoint: Path):
    import torch.nn as nn
    from ultralytics import YOLO

    yolo = YOLO(str(checkpoint))
    root = getattr(yolo, "model", yolo)
    root = getattr(root, "model", root)
    for name, module in root.named_modules():
        if isinstance(module, nn.Conv2d):
            return name, module
    raise SystemExit("no Conv2d layer found in checkpoint")


def quantize_symmetric_int8(tensor):
    import torch

    max_abs = tensor.detach().abs().max().item()
    scale = 1.0 if max_abs == 0.0 else max_abs / 127.0
    q = torch.clamp(torch.round(tensor / scale), -128, 127).to(torch.int8)
    return q.cpu(), scale


def s8(value: int) -> int:
    value = int(value) & 0xFF
    return value - 256 if value & 0x80 else value


def u32(value: int) -> int:
    return int(value) & 0xFFFFFFFF


def pack_u8_words(values):
    words = []
    for i in range(0, len(values), 4):
        word = 0
        for lane in range(4):
            if i + lane < len(values):
                word |= (int(values[i + lane]) & 0xFF) << (8 * lane)
        words.append(word)
    return words


def write_hex_words(path: Path, words, width: int = 8) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="ascii", newline="\n") as f:
        for word in words:
            f.write(f"{int(word) & ((1 << (width * 4)) - 1):0{width}x}\n")


def make_input_nhwc(in_h: int, in_w: int, in_c: int, seed: int):
    rnd = random.Random(seed)
    data = []
    for y in range(in_h):
        for x in range(in_w):
            for c in range(in_c):
                # Deterministic nontrivial signed INT8 pattern.
                value = ((y * 17 + x * 11 + c * 29 + rnd.randrange(0, 31)) % 255) - 127
                data.append(value)
    return data


def conv2d_int32_nhwc(input_nhwc, weight_oihw, bias, in_h, in_w, in_c, out_c, kernel, stride, pad):
    out_h = (in_h + 2 * pad - kernel) // stride + 1
    out_w = (in_w + 2 * pad - kernel) // stride + 1
    out = []
    for oc in range(out_c):
        for oh in range(out_h):
            for ow in range(out_w):
                acc = int(bias[oc]) if bias else 0
                for ic in range(in_c):
                    for kh in range(kernel):
                        for kw in range(kernel):
                            iy = oh * stride + kh - pad
                            ix = ow * stride + kw - pad
                            if 0 <= iy < in_h and 0 <= ix < in_w:
                                in_idx = (iy * in_w + ix) * in_c + ic
                                wt_idx = ((oc * in_c + ic) * kernel + kh) * kernel + kw
                                acc += s8(input_nhwc[in_idx]) * s8(weight_oihw[wt_idx])
                out.append(acc)
    return out_h, out_w, out


def main() -> None:
    parser = argparse.ArgumentParser(description="Prepare YOLOv5n first-conv INT8 vectors for conv2d_int8 RTL.")
    parser.add_argument("--checkpoint", required=True, type=Path)
    parser.add_argument("--out-dir", required=True, type=Path)
    parser.add_argument("--in-w", type=int, default=16)
    parser.add_argument("--in-h", type=int, default=16)
    parser.add_argument("--seed", type=int, default=2026)
    args = parser.parse_args()

    if not args.checkpoint.exists():
        raise SystemExit(f"checkpoint not found: {args.checkpoint}")

    first_name, conv = load_first_conv(args.checkpoint)
    q_weight, weight_scale = quantize_symmetric_int8(conv.weight)

    out_c = int(conv.out_channels)
    in_c = int(conv.in_channels)
    kernel_h, kernel_w = [int(v) for v in conv.kernel_size]
    stride_h, stride_w = [int(v) for v in conv.stride]
    pad_h, pad_w = [int(v) for v in conv.padding]
    if kernel_h != kernel_w or stride_h != stride_w or pad_h != pad_w:
        raise SystemExit("current RTL bring-up supports square kernel/stride/pad only")

    kernel = kernel_h
    stride = stride_h
    pad = pad_h
    out_h = (args.in_h + 2 * pad - kernel) // stride + 1
    out_w = (args.in_w + 2 * pad - kernel) // stride + 1
    if out_h <= 0 or out_w <= 0:
        raise SystemExit("input patch is too small for the first conv configuration")

    input_nhwc = make_input_nhwc(args.in_h, args.in_w, in_c, args.seed)
    weight_oihw = q_weight.contiguous().view(-1).tolist()
    bias = [0 for _ in range(out_c)]
    if conv.bias is not None:
        # The common YOLOv5 Conv block has no conv bias because BN follows it.
        bias = [int(round(v)) for v in conv.bias.detach().cpu().tolist()]

    out_h, out_w, expected = conv2d_int32_nhwc(
        input_nhwc, weight_oihw, bias, args.in_h, args.in_w, in_c, out_c, kernel, stride, pad
    )

    args.out_dir.mkdir(parents=True, exist_ok=True)
    input_words = pack_u8_words(input_nhwc)
    weight_words = pack_u8_words(weight_oihw)
    bias_words = [u32(v) for v in bias]
    expected_words = [u32(v) for v in expected]

    write_hex_words(args.out_dir / "input_words.mem", input_words)
    write_hex_words(args.out_dir / "weight_words.mem", weight_words)
    write_hex_words(args.out_dir / "bias_words.mem", bias_words)
    write_hex_words(args.out_dir / "expected_words.mem", expected_words)

    cfg = {
        "checkpoint": str(args.checkpoint),
        "first_conv": first_name,
        "weight_scale_symmetric_int8": weight_scale,
        "in_w": args.in_w,
        "in_h": args.in_h,
        "in_c": in_c,
        "out_c": out_c,
        "kernel": kernel,
        "stride": stride,
        "pad": pad,
        "out_w": out_w,
        "out_h": out_h,
        "input_bytes": len(input_nhwc),
        "input_words": len(input_words),
        "weight_bytes": len(weight_oihw),
        "weight_words": len(weight_words),
        "bias_words": len(bias_words),
        "output_words": len(expected_words),
        "seed": args.seed,
    }
    (args.out_dir / "first_conv_config.json").write_text(json.dumps(cfg, indent=2), encoding="utf-8")

    with (args.out_dir / "yolov5n_first_conv_cfg.vh").open("w", encoding="ascii", newline="\n") as f:
        f.write("`ifndef YOLOV5N_FIRST_CONV_CFG_VH\n")
        f.write("`define YOLOV5N_FIRST_CONV_CFG_VH\n")
        for key in [
            "in_w", "in_h", "in_c", "out_c", "kernel", "stride", "pad", "out_w", "out_h",
            "input_bytes", "input_words", "weight_bytes", "weight_words", "bias_words", "output_words",
        ]:
            f.write(f"localparam integer Y5_{key.upper()} = {cfg[key]};\n")
        f.write("`endif\n")

    print(f"YOLOV5N_FIRST_CONV={first_name}")
    print(f"CFG={args.out_dir / 'first_conv_config.json'}")
    print(f"INPUT_WORDS={len(input_words)} WEIGHT_WORDS={len(weight_words)} OUTPUT_WORDS={len(expected_words)}")
    print(f"SHAPE in={args.in_h}x{args.in_w}x{in_c} out={out_h}x{out_w}x{out_c} k={kernel} stride={stride} pad={pad}")


if __name__ == "__main__":
    main()
