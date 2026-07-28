#!/usr/bin/env python3
from __future__ import annotations

import json
from pathlib import Path


def read_words(path: Path):
    return [int(line.strip(), 16) for line in path.read_text(encoding="ascii").splitlines() if line.strip()]


def write_array(f, ctype: str, name: str, values) -> None:
    f.write(f"static const {ctype} {name}[] = {{\n")
    for i, value in enumerate(values):
        if i % 4 == 0:
            f.write("    ")
        f.write(f"0x{value & 0xFFFFFFFF:08x}u")
        if i + 1 != len(values):
            f.write(", ")
        if i % 4 == 3 or i + 1 == len(values):
            f.write("\n")
    f.write("};\n\n")


def main() -> None:
    vec_dir = Path("obj/yolov5n_first_conv")
    out = Path("first_conv_vectors.h")
    cfg = json.loads((vec_dir / "first_conv_config.json").read_text(encoding="utf-8"))
    input_words = read_words(vec_dir / "input_words.mem")
    weight_words = read_words(vec_dir / "weight_words.mem")
    bias_words = read_words(vec_dir / "bias_words.mem")
    expected_words = read_words(vec_dir / "expected_words.mem")

    with out.open("w", encoding="ascii", newline="\n") as f:
        f.write("#ifndef FIRST_CONV_VECTORS_H\n#define FIRST_CONV_VECTORS_H\n\n")
        f.write("#include <stdint.h>\n\n")
        for key in [
            "in_w", "in_h", "in_c", "out_c", "kernel", "stride", "pad", "out_w", "out_h",
            "input_words", "weight_words", "bias_words", "output_words",
        ]:
            f.write(f"#define Y5_{key.upper()} {int(cfg[key])}u\n")
        f.write("\n")
        write_array(f, "uint32_t", "y5_input_words", input_words)
        write_array(f, "uint32_t", "y5_weight_words", weight_words)
        write_array(f, "uint32_t", "y5_bias_words", bias_words)
        write_array(f, "uint32_t", "y5_expected_words", expected_words)
        f.write("#endif /* FIRST_CONV_VECTORS_H */\n")

    print(f"Wrote {out}")


if __name__ == "__main__":
    main()
