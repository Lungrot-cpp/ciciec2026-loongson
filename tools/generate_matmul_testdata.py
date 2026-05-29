#!/usr/bin/env python3
import argparse
import json
import random
import struct
from pathlib import Path


DEFAULT_GROUPS = 10
MIN_GROUPS = 1
MAX_GROUPS = 10000


def u32(value):
    return value & 0xFFFFFFFF


def split_u66(value):
    return [
        value & 0xFFFFFFFF,
        (value >> 32) & 0xFFFFFFFF,
        (value >> 64) & 0x3,
    ]


def matmul4x4(a, b):
    c = []
    for row in range(4):
        for col in range(4):
            acc = 0
            for k in range(4):
                acc += a[row * 4 + k] * b[k * 4 + col]
            c.append(acc)
    return c


def write_words_bin(path, words):
    with path.open("wb") as f:
        for word in words:
            f.write(struct.pack("<I", u32(word)))


def write_words_hex(path, words):
    with path.open("w", encoding="utf-8") as f:
        for word in words:
            f.write(f"{u32(word):08x}\n")


def prompt_groups(default=DEFAULT_GROUPS, min_groups=MIN_GROUPS, max_groups=MAX_GROUPS):
    while True:
        text = input(
            f"请输入生成数据组数量 groups，范围 {min_groups}~{max_groups}，"
            f"直接回车默认 {default}："
        ).strip()

        if text == "":
            return default

        try:
            value = int(text, 0)
        except ValueError:
            print("输入无效，请输入整数，例如 10、100、1000。")
            continue

        if min_groups <= value <= max_groups:
            return value

        print(f"输入超出范围，请输入 {min_groups}~{max_groups} 之间的整数。")


def build_vectors(groups, rng, max_value, keep_vectors, include_zero_matrix):
    vectors = []
    source_words = []
    result_words = []

    for group in range(groups):
        if include_zero_matrix and group == 0:
            a = [0] * 16
            b = [0] * 16
        else:
            a = [rng.randrange(max_value + 1) for _ in range(16)]
            b = [rng.randrange(max_value + 1) for _ in range(16)]

        c = matmul4x4(a, b)

        source_words.extend(a)
        source_words.extend(b)

        for value in c:
            result_words.extend(split_u66(value))

        if keep_vectors:
            vectors.append({
                "group": group,
                "A": a,
                "B": b,
                "C_u66": [str(value) for value in c],
                "C_words": [split_u66(value) for value in c],
            })

    return vectors, source_words, result_words


def print_output_summary(args, dst_base_word, result_end_word, memory_words):
    dst_base_offset = dst_base_word * 4
    unused_tail_words = memory_words - result_end_word

    print()
    print("生成完成")
    print(f"生成数据组数量 groups：{args.groups}")
    print(f"输出目录：{args.out_dir}")
    print(f"完整镜像大小：{args.memory_bytes} bytes = {args.memory_bytes // 1024 // 1024} MB")
    print(f"SRC_BASE offset：0x00000000")
    print(f"DST_BASE offset：{dst_base_offset} bytes = 0x{dst_base_offset:X}")
    print(f"尾部未使用区域：{unused_tail_words} words")
    print()

    print("输出文件含义：")
    print("matmul_source_ab.bin / matmul_source_ab.hex")
    print("  只包含输入矩阵 A 和 B。")
    print()
    print("matmul_expected_c.bin / matmul_expected_c.hex")
    print("  只包含期望输出矩阵 C。")
    print()
    print("extram_input_4mb.bin / extram_input_4mb.hex")
    print("  完整 4MB ExtRAM 初始镜像：前面放 A/B，结果区和空白区全是 0。")
    print()
    print("extram_expected_4mb.bin / extram_expected_4mb.hex")
    print("  完整 4MB 期望镜像：前面保留 A/B，结果区填入正确 C，尾部补 0。")
    print()
    print("matmul_vectors.json")
    print("  保存本次生成参数、地址信息、数据布局说明；如果使用 --dump-vectors，还会保存完整 A/B/C 矩阵。")
    print()

    print("数据布局说明：")
    print("输入区：A0,B0,A1,B1,...")
    print("输出区：C0,C1,...")
    print("每个 A/B 元素：32 位无符号数")
    print("每个 C 元素：66 位，拆成 3 个 32 位 word")
    print("C 元素拆分顺序：低 32 位 word，中间 32 位 word，最高 2 位 word")
    print("默认 SRC_BASE = 0")
    print("默认 groups=10 时 DST_BASE = 0x500")
    print("完整镜像大小：4MB")


def main():
    parser = argparse.ArgumentParser(
        description="Generate full 4MB 32-bit ExtRAM images for the matrix-multiply task."
    )
    parser.add_argument(
        "--groups",
        type=int,
        default=None,
        help="number of A/B matrix groups, range 1~10000; if omitted, prompt input, default is 10"
    )
    parser.add_argument("--seed", type=int, default=1, help="random seed")
    parser.add_argument(
        "--max-value",
        type=lambda x: int(x, 0),
        default=0xFFFFFFFF,
        help="maximum unsigned 32-bit input value, inclusive"
    )
    parser.add_argument(
        "--no-zero-matrix",
        action="store_true",
        help="do not force group0 A/B to be all-zero matrices"
    )
    parser.add_argument(
        "--memory-bytes",
        type=lambda x: int(x, 0),
        default=4 * 1024 * 1024,
        help="ExtRAM image size in bytes"
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=Path("matmul_testdata"),
        help="output directory"
    )
    parser.add_argument(
        "--dump-vectors",
        action="store_true",
        help="include every A/B/C matrix in matmul_vectors.json"
    )
    args = parser.parse_args()

    if args.memory_bytes <= 0 or args.memory_bytes % 4 != 0:
        raise SystemExit("--memory-bytes must be a positive multiple of 4")

    memory_words = args.memory_bytes // 4
    max_groups_for_memory = memory_words // 80
    allowed_max_groups = min(MAX_GROUPS, max_groups_for_memory)

    if allowed_max_groups < MIN_GROUPS:
        raise SystemExit("memory size is too small for even one group")

    if args.groups is None:
        args.groups = prompt_groups(
            default=DEFAULT_GROUPS,
            min_groups=MIN_GROUPS,
            max_groups=allowed_max_groups
        )
    else:
        if args.groups < MIN_GROUPS or args.groups > MAX_GROUPS:
            raise SystemExit(f"--groups must be in range {MIN_GROUPS}..{MAX_GROUPS}")
        if args.groups > max_groups_for_memory:
            raise SystemExit(
                f"--groups={args.groups} does not fit in {args.memory_bytes} bytes; "
                f"max is {max_groups_for_memory}"
            )

    if args.max_value < 0 or args.max_value > 0xFFFFFFFF:
        raise SystemExit("--max-value must be in range 0..0xffffffff")

    rng = random.Random(args.seed)

    vectors, source_words, result_words = build_vectors(
        args.groups,
        rng,
        args.max_value,
        args.dump_vectors,
        not args.no_zero_matrix
    )

    dst_base_word = len(source_words)
    result_end_word = dst_base_word + len(result_words)

    input_image_words = [0] * memory_words
    expected_image_words = [0] * memory_words

    input_image_words[0:len(source_words)] = source_words
    expected_image_words[0:len(source_words)] = source_words
    expected_image_words[dst_base_word:result_end_word] = result_words

    args.out_dir.mkdir(parents=True, exist_ok=True)

    write_words_bin(args.out_dir / "matmul_source_ab.bin", source_words)
    write_words_bin(args.out_dir / "matmul_expected_c.bin", result_words)
    write_words_bin(args.out_dir / "extram_input_4mb.bin", input_image_words)
    write_words_bin(args.out_dir / "extram_expected_4mb.bin", expected_image_words)

    write_words_hex(args.out_dir / "matmul_source_ab.hex", source_words)
    write_words_hex(args.out_dir / "matmul_expected_c.hex", result_words)
    write_words_hex(args.out_dir / "extram_input_4mb.hex", input_image_words)
    write_words_hex(args.out_dir / "extram_expected_4mb.hex", expected_image_words)

    metadata = {
        "groups": args.groups,
        "seed": args.seed,
        "max_value": args.max_value,
        "zero_matrix_group": None if args.no_zero_matrix else 0,
        "memory_bytes": args.memory_bytes,
        "memory_words": memory_words,
        "max_groups_limit": MAX_GROUPS,
        "max_groups_for_memory": max_groups_for_memory,
        "source_words": len(source_words),
        "result_words": len(result_words),
        "src_base_offset": 0,
        "dst_base_offset": dst_base_word * 4,
        "unused_tail_words": memory_words - result_end_word,
        "bytes_per_source_group": 128,
        "bytes_per_result_group": 192,
        "words_per_source_group": 32,
        "words_per_result_group": 48,
        "words_per_total_group": 80,
        "input_image": "source region filled, result region and unused tail filled with 0",
        "expected_image": "source region preserved, result region filled, unused tail filled with 0",
        "layout": "A0,B0,A1,B1,...,A(n-1),B(n-1),C0,C1,...,C(n-1),zero padding",
        "c_element_format": "each C element is 66-bit unsigned value split into 3 words: low32, high32, top2",
    }

    if args.dump_vectors:
        metadata["vectors"] = vectors

    (args.out_dir / "matmul_vectors.json").write_text(
        json.dumps(metadata, indent=2),
        encoding="utf-8"
    )

    print_output_summary(args, dst_base_word, result_end_word, memory_words)


if __name__ == "__main__":
    main()