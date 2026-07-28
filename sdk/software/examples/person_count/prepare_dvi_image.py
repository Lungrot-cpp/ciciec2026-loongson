from __future__ import annotations

import argparse
import json
from pathlib import Path

try:
    from PIL import Image
except ImportError as exc:
    raise SystemExit("Pillow is required: pip install pillow") from exc


def rgb_to_rgb332(r: int, g: int, b: int) -> int:
    return ((r & 0xE0) | ((g & 0xE0) >> 3) | (b >> 6)) & 0xFF


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate a packed RGB332 DVI framebuffer header.")
    parser.add_argument("--image", required=True, help="Input image path")
    parser.add_argument("--persons-json", required=True, help="YOLO person detection JSON")
    parser.add_argument("--out", required=True, help="Output C header")
    parser.add_argument("--width", type=int, default=320)
    parser.add_argument("--height", type=int, default=240)
    args = parser.parse_args()

    image_path = Path(args.image)
    out_path = Path(args.out)
    persons_path = Path(args.persons_json)

    img = Image.open(image_path).convert("RGB")
    src_w, src_h = img.size
    resized = img.resize((args.width, args.height), Image.Resampling.BILINEAR)

    pixels = []
    for y in range(args.height):
        for x in range(args.width):
            pixels.append(rgb_to_rgb332(*resized.getpixel((x, y))))

    words = []
    for i in range(0, len(pixels), 4):
        word = pixels[i] | (pixels[i + 1] << 8) | (pixels[i + 2] << 16) | (pixels[i + 3] << 24)
        words.append(word)

    data = json.loads(persons_path.read_text(encoding="utf-8"))
    boxes = []
    sx = args.width / float(src_w)
    sy = args.height / float(src_h)
    for person in data.get("persons", []):
        x1, y1, x2, y2 = person["bbox_xyxy"]
        bx1 = max(0, min(args.width - 1, int(round(x1 * sx))))
        by1 = max(0, min(args.height - 1, int(round(y1 * sy))))
        bx2 = max(0, min(args.width - 1, int(round(x2 * sx))))
        by2 = max(0, min(args.height - 1, int(round(y2 * sy))))
        boxes.append((bx1, by1, bx2, by2))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w", encoding="ascii", newline="\n") as f:
        guard = "DVI_IMAGE_RGB332_H"
        f.write(f"#ifndef {guard}\n#define {guard}\n\n")
        f.write("#include <stdint.h>\n\n")
        f.write(f"#define DVI_IMAGE_WIDTH {args.width}u\n")
        f.write(f"#define DVI_IMAGE_HEIGHT {args.height}u\n")
        f.write(f"#define DVI_IMAGE_WORDS {len(words)}u\n")
        f.write(f"#define DVI_BOX_COUNT {len(boxes)}u\n\n")
        f.write("typedef struct { uint16_t x1; uint16_t y1; uint16_t x2; uint16_t y2; } dvi_box_t;\n\n")
        f.write("static const uint32_t dvi_image_words[DVI_IMAGE_WORDS] __attribute__((section(\".text.dvi_image\"), aligned(4), used)) = {\n")
        for i, word in enumerate(words):
            if i % 4 == 0:
                f.write("    ")
            f.write(f"0x{word:08x}u")
            if i + 1 != len(words):
                f.write(", ")
            if i % 4 == 3 or i + 1 == len(words):
                f.write("\n")
        f.write("};\n\n")
        f.write("static const dvi_box_t dvi_boxes[DVI_BOX_COUNT] __attribute__((section(\".text.dvi_image\"), aligned(4), used)) = {\n")
        for box in boxes:
            f.write(f"    {{{box[0]}u, {box[1]}u, {box[2]}u, {box[3]}u}},\n")
        f.write("};\n\n")
        f.write(f"#endif /* {guard} */\n")

    print(f"Wrote {out_path} ({len(words)} words, {len(boxes)} boxes, source {src_w}x{src_h})")


if __name__ == "__main__":
    main()
