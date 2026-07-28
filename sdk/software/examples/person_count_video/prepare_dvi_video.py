from __future__ import annotations

import argparse
import json
from pathlib import Path

import cv2
import numpy as np


BAYER8 = (
    np.array(
        [
            [0, 48, 12, 60, 3, 51, 15, 63],
            [32, 16, 44, 28, 35, 19, 47, 31],
            [8, 56, 4, 52, 11, 59, 7, 55],
            [40, 24, 36, 20, 43, 27, 39, 23],
            [2, 50, 14, 62, 1, 49, 13, 61],
            [34, 18, 46, 30, 33, 17, 45, 29],
            [10, 58, 6, 54, 9, 57, 5, 53],
            [42, 26, 38, 22, 41, 25, 37, 21],
        ],
        dtype=np.float32,
    )
    / 64.0
    - 0.5
)


def enhance_rgb(rgb: np.ndarray, gamma: float, contrast: float, saturation: float, sharpen: float) -> np.ndarray:
    data = rgb.astype(np.float32) / 255.0
    if gamma > 0.0 and abs(gamma - 1.0) > 1e-6:
        data = np.power(np.clip(data, 0.0, 1.0), 1.0 / gamma)
    if abs(contrast - 1.0) > 1e-6:
        data = (data - 0.5) * contrast + 0.5
    if abs(saturation - 1.0) > 1e-6:
        gray = (
            data[:, :, 0:1] * 0.299
            + data[:, :, 1:2] * 0.587
            + data[:, :, 2:3] * 0.114
        )
        data = gray + (data - gray) * saturation
    data = np.clip(data, 0.0, 1.0)
    if sharpen > 0.0:
        blurred = cv2.GaussianBlur(data, (0, 0), 0.7)
        data = np.clip(data + (data - blurred) * sharpen, 0.0, 1.0)
    return (data * 255.0 + 0.5).astype(np.uint8)


def quantize_channel_ordered(channel: np.ndarray, bits: int) -> np.ndarray:
    levels = (1 << bits) - 1
    threshold = np.tile(
        BAYER8,
        (int(np.ceil(channel.shape[0] / 8)), int(np.ceil(channel.shape[1] / 8))),
    )[: channel.shape[0], : channel.shape[1]]
    normalized = channel.astype(np.float32) / 255.0
    quantized = np.floor(normalized * levels + threshold + 0.5)
    return np.clip(quantized, 0, levels).astype(np.uint8)


def quantize_rgb332_fs(rgb: np.ndarray) -> np.ndarray:
    data = rgb.astype(np.float32) / 255.0
    levels = np.array([7.0, 7.0, 3.0], dtype=np.float32)
    height, width = data.shape[:2]
    out = np.zeros((height, width, 3), dtype=np.uint8)
    for y in range(height):
        for x in range(width):
            old = data[y, x].copy()
            q = np.clip(np.round(old * levels), 0.0, levels)
            out[y, x] = q.astype(np.uint8)
            err = old - (q / levels)
            if x + 1 < width:
                data[y, x + 1] += err * (7.0 / 16.0)
            if y + 1 < height:
                if x > 0:
                    data[y + 1, x - 1] += err * (3.0 / 16.0)
                data[y + 1, x] += err * (5.0 / 16.0)
                if x + 1 < width:
                    data[y + 1, x + 1] += err * (1.0 / 16.0)
    r = out[:, :, 0]
    g = out[:, :, 1]
    b = out[:, :, 2]
    return ((r << 5) | (g << 2) | b).astype(np.uint8)


def rgb332_frame(
    frame_bgr: np.ndarray,
    width: int,
    height: int,
    gamma: float,
    contrast: float,
    saturation: float,
    sharpen: float,
    quant_mode: str,
) -> np.ndarray:
    interpolation = cv2.INTER_AREA
    if width >= frame_bgr.shape[1] or height >= frame_bgr.shape[0]:
        interpolation = cv2.INTER_LANCZOS4
    resized = cv2.resize(frame_bgr, (width, height), interpolation=interpolation)
    rgb = cv2.cvtColor(resized, cv2.COLOR_BGR2RGB)
    rgb = enhance_rgb(rgb, gamma=gamma, contrast=contrast, saturation=saturation, sharpen=sharpen)
    if quant_mode == "fs":
        return quantize_rgb332_fs(rgb)
    if quant_mode == "ordered":
        r = quantize_channel_ordered(rgb[:, :, 0], 3)
        g = quantize_channel_ordered(rgb[:, :, 1], 3)
        b = quantize_channel_ordered(rgb[:, :, 2], 2)
        return ((r << 5) | (g << 2) | b).astype(np.uint8)
    return (
        (rgb[:, :, 0] & 0xE0)
        | ((rgb[:, :, 1] & 0xE0) >> 3)
        | (rgb[:, :, 2] >> 6)
    ).astype(np.uint8)


def clamp(value: int, lower: int, upper: int) -> int:
    return max(lower, min(upper, value))


def emit_byte_array(out, name: str, data: np.ndarray, size_macro: str) -> None:
    flat = data.reshape(-1)
    out.write(
        f"static const uint8_t {name}[{size_macro}] "
        "__attribute__((section(\".text.video_frames\"), aligned(4), used)) = {\n"
    )
    for pos in range(0, len(flat), 16):
        values = ", ".join(f"0x{int(v):02x}u" for v in flat[pos : pos + 16])
        out.write(f"    {values},\n")
    out.write("};\n\n")


def emit_boxes(out, frame_index: int | str, boxes: list[tuple[int, int, int, int]]) -> None:
    prefix = frame_index if isinstance(frame_index, str) else f"video_frame_{frame_index}"
    size = max(1, len(boxes))
    out.write(
        f"static const video_box_t {prefix}_boxes[{size}] "
        "__attribute__((section(\".text.video_frames\"), aligned(4), used)) = {\n"
    )
    if boxes:
        for x1, y1, x2, y2 in boxes:
            out.write(f"    {{{x1}u, {y1}u, {x2}u, {y2}u}},\n")
    else:
        out.write("    {0u, 0u, 0u, 0u},\n")
    out.write("};\n\n")


def emit_detections(out, frame_index: int | str, detections: list[tuple[int, int, int, int]]) -> None:
    prefix = frame_index if isinstance(frame_index, str) else f"video_frame_{frame_index}"
    size = max(1, len(detections) * 4)
    out.write(
        f"static const uint32_t {prefix}_detections[{size}] "
        "__attribute__((section(\".text.video_frames\"), aligned(4), used)) = {\n"
    )
    if detections:
        for meta, xy1, xy2, reserved in detections:
            out.write(f"    0x{meta:08x}u, 0x{xy1:08x}u, 0x{xy2:08x}u, 0x{reserved:08x}u,\n")
    else:
        out.write("    0x00000000u,\n")
    out.write("};\n\n")


def build_frame_record(
    frame: np.ndarray,
    result,
    args: argparse.Namespace,
    source_width: int,
    source_height: int,
    time_ms: int,
    target_width: int,
    target_height: int,
    gamma: float,
    contrast: float,
    saturation: float,
    sharpen: float,
    dither: bool,
    quant_mode: str,
) -> tuple[dict, np.ndarray | None]:
    packed = rgb332_frame(
        frame,
        target_width,
        target_height,
        gamma=gamma,
        contrast=contrast,
        saturation=saturation,
        sharpen=sharpen,
        quant_mode=quant_mode,
    )
    boxes = []
    detections = []
    result_boxes = getattr(result, "boxes", None)
    if result_boxes is not None:
        for box in result_boxes:
            class_id = int(box.cls[0])
            confidence = float(box.conf[0])
            if class_id != 0 or confidence < args.conf:
                continue
            x1, y1, x2, y2 = [float(v) for v in box.xyxy[0].tolist()]
            dx1 = clamp(int(round(x1 * 320.0 / source_width)), 0, 319)
            dy1 = clamp(int(round(y1 * 180.0 / source_height)) + 30, 30, 209)
            dx2 = clamp(int(round(x2 * 320.0 / source_width)), 0, 319)
            dy2 = clamp(int(round(y2 * 180.0 / source_height)) + 30, 30, 209)
            if dx2 < dx1:
                dx1, dx2 = dx2, dx1
            if dy2 < dy1:
                dy1, dy2 = dy2, dy1
            boxes.append((dx1, dy1, dx2, dy2))
            conf_q = clamp(int(round(confidence * 1000.0)), 0, 1000)
            detections.append(
                (
                    0x80000000 | ((class_id & 0xFF) << 16) | conf_q,
                    ((dx1 & 0xFFFF) << 16) | (dy1 & 0xFFFF),
                    ((dx2 & 0xFFFF) << 16) | (dy2 & 0xFFFF),
                    0,
                )
            )

    preview = None
    if args.preview is not None:
        preview_image = cv2.resize(frame, (320, 180), interpolation=cv2.INTER_AREA)
        canvas = np.zeros((240, 320, 3), dtype=np.uint8)
        canvas[30:210, :, :] = preview_image
        for x1, y1, x2, y2 in boxes:
            cv2.rectangle(canvas, (x1, y1), (x2, y2), (0, 255, 255), 1)
        cv2.putText(
            canvas,
            f"PERSON: {len(boxes)}",
            (6, 21),
            cv2.FONT_HERSHEY_SIMPLEX,
            0.55,
            (255, 255, 255),
            1,
            cv2.LINE_AA,
        )
        preview = canvas

    return (
        {
            "pixels": packed,
            "boxes": boxes,
            "detections": detections,
            "time_ms": time_ms,
            "target_width": target_width,
            "target_height": target_height,
        },
        preview,
    )
def main() -> None:
    parser = argparse.ArgumentParser(description="Generate an FPGA RGB332 video and YOLO metadata header.")
    parser.add_argument("--video", required=True, type=Path)
    parser.add_argument("--model", required=True, type=Path)
    parser.add_argument("--image", action="append", type=Path, default=[])
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--summary", type=Path)
    parser.add_argument("--preview", type=Path)
    parser.add_argument("--sample-fps", type=float, default=4.0)
    parser.add_argument("--max-samples", type=int, default=None)
    parser.add_argument("--width", type=int, default=160)
    parser.add_argument("--height", type=int, default=90)
    parser.add_argument("--image-width", type=int, default=0)
    parser.add_argument("--image-height", type=int, default=0)
    parser.add_argument("--conf", type=float, default=0.25)
    parser.add_argument("--iou", type=float, default=0.45)
    parser.add_argument("--imgsz", type=int, default=640)
    parser.add_argument("--max-det", type=int, default=64)
    parser.add_argument("--gamma", type=float, default=1.14)
    parser.add_argument("--contrast", type=float, default=1.18)
    parser.add_argument("--saturation", type=float, default=1.18)
    parser.add_argument("--sharpen", type=float, default=0.75)
    parser.add_argument("--no-dither", action="store_true")
    parser.add_argument("--image-gamma", type=float, default=1.12)
    parser.add_argument("--image-contrast", type=float, default=1.28)
    parser.add_argument("--image-saturation", type=float, default=1.22)
    parser.add_argument("--image-sharpen", type=float, default=1.00)
    parser.add_argument("--image-quant", choices=["ordered", "fs", "plain"], default="fs")
    args = parser.parse_args()

    if not args.video.exists():
        raise SystemExit(f"video not found: {args.video}")
    if not args.model.exists():
        raise SystemExit(f"model not found: {args.model}")
    if args.sample_fps <= 0.0:
        raise SystemExit("sample-fps must be positive")
    image_width = args.image_width if args.image_width > 0 else args.width
    image_height = args.image_height if args.image_height > 0 else args.height

    capture = cv2.VideoCapture(str(args.video))
    if not capture.isOpened():
        raise SystemExit(f"could not open video: {args.video}")
    source_fps = float(capture.get(cv2.CAP_PROP_FPS))
    source_count = int(capture.get(cv2.CAP_PROP_FRAME_COUNT))
    source_width = int(capture.get(cv2.CAP_PROP_FRAME_WIDTH))
    source_height = int(capture.get(cv2.CAP_PROP_FRAME_HEIGHT))
    duration = source_count / source_fps
    sample_count = max(1, int(np.ceil(duration * args.sample_fps)))
    source_indices = [
        min(source_count - 1, int(round(index * source_fps / args.sample_fps)))
        for index in range(sample_count)
    ]
    if args.max_samples is not None:
        if args.max_samples <= 0:
            raise SystemExit("max-samples must be positive")
        source_indices = source_indices[: args.max_samples]

    frames: list[np.ndarray] = []
    for source_index in source_indices:
        capture.set(cv2.CAP_PROP_POS_FRAMES, source_index)
        ok, frame = capture.read()
        if not ok:
            raise SystemExit(f"failed to decode source frame {source_index}")
        frames.append(frame)
    capture.release()
    image_frames: list[np.ndarray] = []
    for image_path in args.image:
        if not image_path.exists():
            raise SystemExit(f"image not found: {image_path}")
        image = cv2.imread(str(image_path), cv2.IMREAD_COLOR)
        if image is None:
            raise SystemExit(f"could not decode image: {image_path}")
        image_frames.append(image)
    from ultralytics import YOLO

    model = YOLO(str(args.model))
    inference_frames = frames + image_frames
    results = model(
        inference_frames,
        conf=args.conf,
        iou=args.iou,
        imgsz=args.imgsz,
        classes=[0],
        max_det=args.max_det,
        verbose=False,
    )

    frame_records = []
    image_records = []
    preview_frames: list[np.ndarray] = []
    video_results = results[: len(frames)]
    image_results = results[len(frames) :]
    for frame_index, (frame, result) in enumerate(zip(frames, video_results)):
        record, preview = build_frame_record(
            frame,
            result,
            args,
            source_width,
            source_height,
            int(round(frame_index * 1000.0 / args.sample_fps)),
            args.width,
            args.height,
            args.gamma,
            args.contrast,
            args.saturation,
            args.sharpen,
            not args.no_dither,
            "ordered" if not args.no_dither else "plain",
        )
        record["source_frame"] = source_indices[frame_index]
        frame_records.append(record)
        if preview is not None:
            preview_frames.append(preview)

    for image_index, (image_path, frame, result) in enumerate(zip(args.image, image_frames, image_results)):
        height, width = frame.shape[:2]
        record, preview = build_frame_record(
            frame,
            result,
            args,
            width,
            height,
            0,
            image_width,
            image_height,
            args.image_gamma,
            args.image_contrast,
            args.image_saturation,
            args.image_sharpen,
            args.image_quant != "plain",
            args.image_quant,
        )
        record["source"] = str(image_path)
        image_records.append(record)
        if preview is not None:
            preview_frames.append(preview)

    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("w", encoding="ascii", newline="\n") as out:
        out.write("#ifndef DVI_VIDEO_RGB332_H\n#define DVI_VIDEO_RGB332_H\n\n")
        out.write("#include <stdint.h>\n\n")
        out.write(f"#define VIDEO_SOURCE_WIDTH {args.width}u\n")
        out.write(f"#define VIDEO_SOURCE_HEIGHT {args.height}u\n")
        out.write(f"#define VIDEO_FRAME_BYTES {args.width * args.height}u\n")
        out.write(f"#define IMAGE_SOURCE_WIDTH {image_width}u\n")
        out.write(f"#define IMAGE_SOURCE_HEIGHT {image_height}u\n")
        out.write(f"#define IMAGE_FRAME_BYTES {image_width * image_height}u\n")
        out.write(f"#define VIDEO_FRAME_COUNT {len(frame_records)}u\n")
        out.write(f"#define IMAGE_CASE_COUNT {len(image_records)}u\n")
        out.write(f"#define VIDEO_SAMPLE_FPS {int(round(args.sample_fps))}u\n")
        out.write(f"#define VIDEO_QUALITY_GAMMA_X100 {int(round(args.gamma * 100.0))}u\n")
        out.write(f"#define VIDEO_QUALITY_CONTRAST_X100 {int(round(args.contrast * 100.0))}u\n")
        out.write(f"#define VIDEO_QUALITY_SATURATION_X100 {int(round(args.saturation * 100.0))}u\n")
        out.write(f"#define VIDEO_QUALITY_SHARPEN_X100 {int(round(args.sharpen * 100.0))}u\n")
        out.write(f"#define IMAGE_QUALITY_GAMMA_X100 {int(round(args.image_gamma * 100.0))}u\n")
        out.write(f"#define IMAGE_QUALITY_CONTRAST_X100 {int(round(args.image_contrast * 100.0))}u\n")
        out.write(f"#define IMAGE_QUALITY_SATURATION_X100 {int(round(args.image_saturation * 100.0))}u\n")
        out.write(f"#define IMAGE_QUALITY_SHARPEN_X100 {int(round(args.image_sharpen * 100.0))}u\n")
        out.write(f"#define IMAGE_QUALITY_QUANT_FS {1 if args.image_quant == 'fs' else 0}u\n")
        out.write("#define VIDEO_DET_WORDS_PER_BOX 4u\n\n")
        out.write("typedef struct { uint16_t x1; uint16_t y1; uint16_t x2; uint16_t y2; } video_box_t;\n")
        out.write(
            "typedef struct { const uint8_t *pixels; const video_box_t *boxes; "
            "const uint32_t *detections; uint16_t box_count; uint16_t det_count; "
            "uint16_t source_width; uint16_t source_height; uint32_t time_ms; } video_frame_t;\n\n"
        )
        for index, record in enumerate(frame_records):
            emit_byte_array(out, f"video_frame_{index}_pixels", record["pixels"], "VIDEO_FRAME_BYTES")
            emit_boxes(out, index, record["boxes"])
            emit_detections(out, index, record["detections"])
        for index, record in enumerate(image_records):
            emit_byte_array(out, f"image_case_{index}_pixels", record["pixels"], "IMAGE_FRAME_BYTES")
            emit_boxes(out, f"image_case_{index}", record["boxes"])
            emit_detections(out, f"image_case_{index}", record["detections"])
        out.write(
            "static const video_frame_t video_frames[VIDEO_FRAME_COUNT] "
            "__attribute__((section(\".text.video_frames\"), aligned(4), used)) = {\n"
        )
        for index, record in enumerate(frame_records):
            count = len(record["detections"])
            out.write(
                f"    {{video_frame_{index}_pixels, video_frame_{index}_boxes, "
                f"video_frame_{index}_detections, {len(record['boxes'])}u, {count}u, "
                f"{record['target_width']}u, {record['target_height']}u, {record['time_ms']}u}},\n"
            )
        out.write("};\n\n")
        if image_records:
            out.write(
                "static const video_frame_t image_cases[IMAGE_CASE_COUNT] "
                "__attribute__((section(\".text.video_frames\"), aligned(4), used)) = {\n"
            )
            for index, record in enumerate(image_records):
                count = len(record["detections"])
                out.write(
                    f"    {{image_case_{index}_pixels, image_case_{index}_boxes, "
                    f"image_case_{index}_detections, {len(record['boxes'])}u, {count}u, "
                    f"{record['target_width']}u, {record['target_height']}u, {record['time_ms']}u}},\n"
                )
            out.write("};\n\n")
        else:
            out.write(
                "static const video_frame_t image_cases[1] "
                "__attribute__((section(\".text.video_frames\"), aligned(4), used)) = {\n"
                "    {0, 0, 0, 0u, 0u, 0u, 0u, 0u},\n"
                "};\n\n"
            )
        out.write("#endif /* DVI_VIDEO_RGB332_H */\n")

    summary = {
        "source": str(args.video),
        "model": str(args.model),
        "source_width": source_width,
        "source_height": source_height,
        "source_fps": source_fps,
        "source_frames": source_count,
        "duration_seconds": duration,
        "sample_fps": args.sample_fps,
        "sample_frames": len(frame_records),
        "image_cases": len(image_records),
        "image_width": image_width,
        "image_height": image_height,
        "video_format": "RGB332_ORDERED_DITHER" if not args.no_dither else "RGB332",
        "video_gamma": args.gamma,
        "video_contrast": args.contrast,
        "video_saturation": args.saturation,
        "video_sharpen": args.sharpen,
        "image_format": "RGB332_FLOYD_STEINBERG" if args.image_quant == "fs" else ("RGB332_ORDERED_DITHER" if args.image_quant == "ordered" else "RGB332"),
        "image_gamma": args.image_gamma,
        "image_contrast": args.image_contrast,
        "image_saturation": args.image_saturation,
        "image_sharpen": args.image_sharpen,
        "counts": [len(record["detections"]) for record in frame_records],
        "image_counts": [len(record["detections"]) for record in image_records],
        "image_sources": [record.get("source", "") for record in image_records],
        "sample_source_frames": source_indices,
    }
    summary_path = args.summary or args.out.with_suffix(".json")
    summary_path.write_text(json.dumps(summary, indent=2), encoding="utf-8")

    if args.preview is not None and preview_frames:
        columns = 4
        rows = int(np.ceil(len(preview_frames) / columns))
        sheet = np.zeros((rows * 240, columns * 320, 3), dtype=np.uint8)
        for index, preview in enumerate(preview_frames):
            row, column = divmod(index, columns)
            sheet[row * 240 : (row + 1) * 240, column * 320 : (column + 1) * 320] = preview
        args.preview.parent.mkdir(parents=True, exist_ok=True)
        cv2.imwrite(str(args.preview), sheet)

    print(f"VIDEO_SOURCE={source_width}x{source_height} frames={source_count} fps={source_fps:.3f}")
    print(f"VIDEO_SAMPLES={len(frame_records)} fps={args.sample_fps:.3f}")
    print("PERSON_COUNTS=" + ",".join(str(v) for v in summary["counts"]))
    if image_records:
        print("IMAGE_COUNTS=" + ",".join(str(v) for v in summary["image_counts"]))
    print(f"HEADER_OUT={args.out}")
    print(f"SUMMARY_OUT={summary_path}")
    if args.preview is not None:
        print(f"PREVIEW_OUT={args.preview}")


if __name__ == "__main__":
    main()
