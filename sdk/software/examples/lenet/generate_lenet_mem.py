#!/usr/bin/env python3
import argparse
import re
from pathlib import Path

EXPECTED_LENGTHS = {
    "w_conv1": 54,
    "b_conv1": 6,
    "w_conv2": 864,
    "b_conv2": 16,
    "w_fc1": 5760,
    "b_fc1": 10,
    "test_image": 10 * 28 * 28,
    "test_target": 10,
}

OUTPUT_NAMES = {
    "w_conv1": "conv1_w.mem",
    "b_conv1": "conv1_b.mem",
    "w_conv2": "conv2_w.mem",
    "b_conv2": "conv2_b.mem",
    "w_fc1": "fc_w.mem",
    "b_fc1": "fc_b.mem",
}


def remove_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return re.sub(r"//.*", "", text)


def extract_initializer(text, name):
    pattern = re.compile(r"\b" + re.escape(name) + r"\s*\[[^;=]*=\s*\{")
    match = pattern.search(text)
    if not match:
        raise ValueError(f"array initializer not found: {name}")

    start = match.end() - 1
    depth = 0
    for idx in range(start, len(text)):
        ch = text[idx]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return text[start:idx + 1]
    raise ValueError(f"unterminated initializer: {name}")


def parse_ints(text, name):
    init = extract_initializer(text, name)
    values = [int(v, 0) for v in re.findall(r"[-+]?\d+", init)]
    expected = EXPECTED_LENGTHS[name]
    if len(values) != expected:
        raise ValueError(f"{name}: expected {expected} values, got {len(values)}")
    return values


def write_mem(path, values, width_bits):
    mask = (1 << width_bits) - 1
    hex_digits = (width_bits + 3) // 4
    with path.open("w", encoding="ascii") as f:
        for value in values:
            f.write(f"{value & mask:0{hex_digits}x}\n")


def load_pgm(path):
    data = path.read_bytes()
    tokens = []
    i = 0
    while i < len(data) and len(tokens) < 4:
        while i < len(data) and chr(data[i]).isspace():
            i += 1
        if i < len(data) and data[i] == ord("#"):
            while i < len(data) and data[i] not in (10, 13):
                i += 1
            continue
        j = i
        while j < len(data) and not chr(data[j]).isspace():
            j += 1
        tokens.append(data[i:j].decode("ascii"))
        i = j
    if len(tokens) < 4 or tokens[0] not in ("P2", "P5"):
        raise ValueError("PGM image must start with P2 or P5")
    magic, width_s, height_s, max_s = tokens
    width = int(width_s)
    height = int(height_s)
    max_value = int(max_s)
    if width <= 0 or height <= 0 or max_value <= 0:
        raise ValueError("invalid PGM header")
    while i < len(data) and chr(data[i]).isspace():
        i += 1
    if magic == "P5":
        raw = data[i:i + width * height]
        if len(raw) != width * height:
            raise ValueError("truncated PGM data")
        pixels = [round(v * 255 / max_value) for v in raw]
    else:
        body = data[i:].decode("ascii", errors="ignore")
        body = re.sub(r"#.*", "", body)
        vals = [int(v) for v in re.findall(r"\d+", body)]
        if len(vals) < width * height:
            raise ValueError("truncated PGM data")
        pixels = [round(v * 255 / max_value) for v in vals[:width * height]]
    return width, height, pixels


def load_grayscale_image(path):
    try:
        from PIL import Image
    except ImportError:
        if path.suffix.lower() == ".pgm":
            return load_pgm(path)
        raise SystemExit(
            "Pillow is required for PNG/JPG/BMP input. Install it with `py -3 -m pip install pillow`, "
            "or provide a .pgm image."
        )

    with Image.open(path) as img:
        if img.mode in ("RGBA", "LA") or "transparency" in img.info:
            rgba = img.convert("RGBA")
            background = Image.new("RGBA", rgba.size, (255, 255, 255, 255))
            background.alpha_composite(rgba)
            img = background.convert("L")
        else:
            img = img.convert("L")
        width, height = img.size
        if hasattr(img, "get_flattened_data"):
            pixels = list(img.get_flattened_data())
        else:
            pixels = list(img.getdata())
        return width, height, pixels

def resize_nearest(pixels, width, height, out_w, out_h):
    out = []
    for y in range(out_h):
        src_y = min(height - 1, int((y + 0.5) * height / out_h))
        for x in range(out_w):
            src_x = min(width - 1, int((x + 0.5) * width / out_w))
            out.append(pixels[src_y * width + src_x])
    return out


def infer_light_on_dark(gray, width, height):
    border = []
    for x in range(width):
        border.append(gray[x])
        border.append(gray[(height - 1) * width + x])
    for y in range(height):
        border.append(gray[y * width])
        border.append(gray[y * width + width - 1])
    return (sum(border) / len(border)) < 128


def preprocess_external_image(path, invert=False, autocrop=True, ink_threshold=32):
    width, height, gray = load_grayscale_image(path)
    auto_invert = (not invert) and infer_light_on_dark(gray, width, height)
    use_invert = invert or auto_invert
    darkness = [(v if use_invert else 255 - v) for v in gray]

    if autocrop:
        xs = []
        ys = []
        for y in range(height):
            row = y * width
            for x in range(width):
                if darkness[row + x] > ink_threshold:
                    xs.append(x)
                    ys.append(y)
        if xs and ys:
            x0, x1 = min(xs), max(xs)
            y0, y1 = min(ys), max(ys)
            pad = max(2, max(x1 - x0 + 1, y1 - y0 + 1) // 8)
            x0 = max(0, x0 - pad)
            y0 = max(0, y0 - pad)
            x1 = min(width - 1, x1 + pad)
            y1 = min(height - 1, y1 + pad)
            crop_w = x1 - x0 + 1
            crop_h = y1 - y0 + 1
            cropped = []
            for y in range(y0, y1 + 1):
                cropped.extend(darkness[y * width + x0:y * width + x1 + 1])
            darkness = cropped
            width = crop_w
            height = crop_h

    side = max(width, height)
    square = [0] * (side * side)
    x_off = (side - width) // 2
    y_off = (side - height) // 2
    for y in range(height):
        for x in range(width):
            square[(y + y_off) * side + x + x_off] = darkness[y * width + x]

    resized20 = resize_nearest(square, side, side, 20, 20)
    canvas = [0] * (28 * 28)
    for y in range(20):
        for x in range(20):
            canvas[(y + 4) * 28 + x + 4] = resized20[y * 20 + x]

    # Match the existing fixed-point image convention: background=-1, strong ink=8.
    quantized = [max(-1, min(8, round(v * 9 / 255) - 1)) for v in canvas]
    ink_pixels = sum(1 for v in quantized if v > 0)
    polarity = "light-on-dark" if use_invert else "dark-on-light"
    if auto_invert:
        polarity = polarity + "(auto)"
    print(f"preprocess_polarity={polarity} ink_pixels={ink_pixels}/784")
    if ink_pixels > 420:
        print("WARNING: preprocessed image is very dense; check background polarity or crop.")
    elif ink_pixels < 10:
        print("WARNING: preprocessed image has very few ink pixels; check threshold or contrast.")
    return quantized

def main():
    parser = argparse.ArgumentParser(description="Generate LeNet .mem files from weights.h and an image source")
    parser.add_argument("--lenet-dir", type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument("--out-dir", type=Path, default=None)
    parser.add_argument("--image-index", type=int, default=0)
    parser.add_argument("--image-file", type=Path, default=None, help="External digit image: PNG/JPG/BMP with Pillow, or PGM without Pillow")
    parser.add_argument("--target", type=int, default=-1, help="Optional label for --image-file; use -1 when unknown")
    parser.add_argument("--invert", action="store_true", help="Use for light digit on dark background")
    parser.add_argument("--no-autocrop", action="store_true", help="Disable digit bounding-box crop before resize")
    parser.add_argument("--ink-threshold", type=int, default=32, help="Autocrop threshold in 0..255 darkness units")
    args = parser.parse_args()

    lenet_dir = args.lenet_dir.resolve()
    out_dir = args.out_dir.resolve() if args.out_dir else (lenet_dir / "obj" / "lenet_fixed_mem")
    weights_text = remove_comments((lenet_dir / "weights.h").read_text(encoding="utf-8"))
    image_text = remove_comments((lenet_dir / "test_image.h").read_text(encoding="utf-8"))

    arrays = {}
    for name in ("w_conv1", "b_conv1", "w_conv2", "b_conv2", "w_fc1", "b_fc1"):
        arrays[name] = parse_ints(weights_text, name)
    arrays["test_image"] = parse_ints(image_text, "test_image")
    arrays["test_target"] = parse_ints(image_text, "test_target")

    image_count = len(arrays["test_target"])
    if args.image_file is None and (args.image_index < 0 or args.image_index >= image_count):
        raise SystemExit(f"--image-index must be in 0..{image_count - 1}")
    if args.image_file is not None and not args.image_file.exists():
        raise SystemExit(f"image file not found: {args.image_file}")

    out_dir.mkdir(parents=True, exist_ok=True)

    for name, filename in OUTPUT_NAMES.items():
        width = 8 if name.startswith("w_") else 32
        write_mem(out_dir / filename, arrays[name], width)

    if args.image_file is not None:
        selected_image = preprocess_external_image(
            args.image_file.resolve(),
            invert=args.invert,
            autocrop=not args.no_autocrop,
            ink_threshold=args.ink_threshold,
        )
        selected_target = args.target
        image_source = str(args.image_file.resolve())
    else:
        image_base = args.image_index * 28 * 28
        selected_image = arrays["test_image"][image_base:image_base + 28 * 28]
        selected_target = arrays["test_target"][args.image_index]
        image_source = f"test_image[{args.image_index}]"

    write_mem(out_dir / "image.mem", selected_image, 8)
    write_mem(out_dir / "target.mem", [selected_target], 32)

    manifest = out_dir / "manifest.txt"
    manifest.write_text(
        "\n".join([
            f"image_index={args.image_index}",
            f"image_source={image_source}",
            f"target={selected_target}",
            "image=image.mem",
            "conv1_w=conv1_w.mem",
            "conv1_b=conv1_b.mem",
            "conv2_w=conv2_w.mem",
            "conv2_b=conv2_b.mem",
            "fc_w=fc_w.mem",
            "fc_b=fc_b.mem",
            "target_file=target.mem",
        ]) + "\n",
        encoding="ascii",
    )
    print(f"Generated LeNet mem files in {out_dir}")
    print(f"image_source={image_source} target={selected_target}")


if __name__ == "__main__":
    main()



