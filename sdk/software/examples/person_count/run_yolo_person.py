#!/usr/bin/env python3
import argparse
import json
from pathlib import Path


def load_model(checkpoint):
    try:
        from ultralytics import YOLO
    except ImportError as exc:
        raise SystemExit(
            "ultralytics is required for YOLO inference. Install it with `pip install ultralytics`, "
            "then rerun this script."
        ) from exc
    return YOLO(str(checkpoint))


def box_to_record(box, names, person_class_id, conf_threshold):
    cls_id = int(box.cls[0])
    conf = float(box.conf[0])
    if cls_id != person_class_id or conf < conf_threshold:
        return None

    xyxy = box.xyxy[0].tolist()
    track_id = None
    if getattr(box, "id", None) is not None:
        try:
            track_id = int(box.id[0])
        except TypeError:
            track_id = None

    return {
        "class_id": cls_id,
        "class_name": names.get(cls_id, str(cls_id)) if isinstance(names, dict) else str(cls_id),
        "confidence": conf,
        "bbox_xyxy": [float(v) for v in xyxy],
        "track_id": track_id,
    }


def extract_person_records(result, person_class_id, conf_threshold):
    records = []
    boxes = getattr(result, "boxes", None)
    if boxes is None:
        return records
    names = getattr(result, "names", {})
    for box in boxes:
        rec = box_to_record(box, names, person_class_id, conf_threshold)
        if rec is not None:
            records.append(rec)
    return records


def clamp_u16(value):
    value = int(round(value))
    if value < 0:
        return 0
    if value > 65535:
        return 65535
    return value


def write_detection_mem(path, records, max_det, person_class_id):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="ascii") as f:
        for i in range(max_det):
            if i < len(records):
                rec = records[i]
                x1, y1, x2, y2 = rec["bbox_xyxy"]
                conf_q = max(0, min(1000, int(round(rec["confidence"] * 1000))))
                meta = 0x80000000 | ((int(rec["class_id"]) & 0xff) << 16) | (conf_q & 0xffff)
                f.write(f"{meta:08x}\n")
                f.write(f"{((clamp_u16(x1) << 16) | clamp_u16(y1)):08x}\n")
                f.write(f"{((clamp_u16(x2) << 16) | clamp_u16(y2)):08x}\n")
                f.write("00000000\n")
            else:
                f.write("00000000\n00000000\n00000000\n00000000\n")
    print(f"DETECTION_MEM={path}")
    print(f"DETECTION_MEM_FORMAT=meta(valid,class,conf1000),x1y1,x2y2,reserved max_det={max_det} person_class={person_class_id}")


def run_image(args):
    model = load_model(args.checkpoint)
    results = model(str(args.image), conf=args.conf, iou=args.iou, imgsz=args.imgsz, verbose=False)
    result = results[0]
    records = extract_person_records(result, args.person_class_id, args.conf)

    print(f"PERSON_COUNT={len(records)}")
    for i, rec in enumerate(records):
        x1, y1, x2, y2 = rec["bbox_xyxy"]
        print(
            f"PERSON_BOX{i} x1={x1:.1f} y1={y1:.1f} x2={x2:.1f} y2={y2:.1f} "
            f"conf={rec['confidence']:.4f} class={rec['class_id']}"
        )

    if args.json_out:
        out = {"source": str(args.image), "person_count": len(records), "persons": records}
        Path(args.json_out).write_text(json.dumps(out, indent=2), encoding="utf-8")
        print(f"JSON_OUT={args.json_out}")

    if args.mem_out:
        write_detection_mem(args.mem_out, records, args.max_det, args.person_class_id)


def run_video(args):
    model = load_model(args.checkpoint)
    if args.track:
        stream = model.track(
            source=str(args.video),
            stream=True,
            persist=True,
            conf=args.conf,
            iou=args.iou,
            imgsz=args.imgsz,
            verbose=False,
        )
    else:
        stream = model(
            source=str(args.video),
            stream=True,
            conf=args.conf,
            iou=args.iou,
            imgsz=args.imgsz,
            verbose=False,
        )

    seen_ids = set()
    frame_idx = 0
    max_count = 0
    for result in stream:
        records = extract_person_records(result, args.person_class_id, args.conf)
        ids = []
        for rec in records:
            if rec["track_id"] is not None:
                ids.append(rec["track_id"])
                seen_ids.add(rec["track_id"])
        max_count = max(max_count, len(records))
        if args.every_frame or frame_idx == 0:
            if ids:
                print(f"FRAME={frame_idx} PERSON_COUNT={len(records)} IDS={','.join(str(v) for v in ids)}")
            else:
                print(f"FRAME={frame_idx} PERSON_COUNT={len(records)}")
        frame_idx += 1

    print(f"VIDEO_FRAMES={frame_idx}")
    print(f"VIDEO_MAX_PERSON_COUNT={max_count}")
    if args.track:
        print(f"VIDEO_UNIQUE_TRACK_IDS={len(seen_ids)}")


def main():
    parser = argparse.ArgumentParser(description="YOLO person counting first-stage utility")
    parser.add_argument("--checkpoint", required=True, type=Path, help="YOLO checkpoint, for example best.pt")
    parser.add_argument("--image", type=Path, help="Input image for single-frame person counting")
    parser.add_argument("--video", type=Path, help="Input video for frame-by-frame person counting")
    parser.add_argument("--person-class-id", type=int, default=0, help="COCO person class id is 0")
    parser.add_argument("--conf", type=float, default=0.25)
    parser.add_argument("--iou", type=float, default=0.45)
    parser.add_argument("--imgsz", type=int, default=640)
    parser.add_argument("--json-out", type=Path)
    parser.add_argument("--mem-out", type=Path, help="Optional image detection mem for person_count_core")
    parser.add_argument("--max-det", type=int, default=64)
    parser.add_argument("--track", action="store_true", help="Use YOLO tracking mode for video")
    parser.add_argument("--every-frame", action="store_true", help="Print every frame count in video mode")
    args = parser.parse_args()

    if args.image is None and args.video is None:
        raise SystemExit("provide --image or --video")
    if args.image is not None and args.video is not None:
        raise SystemExit("provide only one of --image or --video")
    if not args.checkpoint.exists():
        raise SystemExit(f"checkpoint not found: {args.checkpoint}")
    if args.image is not None and not args.image.exists():
        raise SystemExit(f"image not found: {args.image}")
    if args.video is not None and not args.video.exists():
        raise SystemExit(f"video not found: {args.video}")

    if args.image is not None:
        run_image(args)
    else:
        run_video(args)


if __name__ == "__main__":
    main()
