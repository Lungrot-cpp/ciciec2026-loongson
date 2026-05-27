#!/usr/bin/env python3
from lxml import etree
import chardet
import sys
import os
from pathlib import Path
from typing import Tuple, List, Set
import shutil
import subprocess
import tempfile
import traceback

def usage():
    print("Usage: python3 run-linter.py <path-to-vivado-xpr>", file=sys.stderr)

def is_header(f: Path):
    with f.open('rb') as fd:
        return -1 == fd.read().find(b'endmodule')

def transcoding(src: Path, target: Path):
    with src.open("rb") as fd:
        rawdata = fd.read()
        res = chardet.detect(rawdata)
        detected = res['encoding'] if res['confidence'] > 0.5 else None
        encodings = ["utf-8", "gb18030"]
        if detected and detected.lower() not in ("utf-8", "gb18030"):
            encodings.append(detected)

        for encoding in encodings:
            try:
                s = rawdata.decode(encoding)
                break
            except UnicodeDecodeError:
                continue
        else:
            print("Transcoding", src, "with replacement characters")
            s = rawdata.decode("utf-8", "replace")
        with target.open("wb") as wfd:
            wfd.write(s.encode('utf-8'))

def parse_project(xpr: Path) -> Tuple[str, Set[str], Set[str], Set[str]]:
    prjname = os.path.splitext(xpr.name)[0]
    prjdir = xpr.parent.resolve()
    repo_root = prjdir.parent.parent
    srcdir = prjdir / (prjname + ".srcs")
    topname = ''
    target = prjdir / '.lint'

    tree = etree.parse(str(xpr))
    srclist = set()
    headerlist = set()
    inclist = set()
    skipped_ip_count = 0
    for fileset in tree.xpath("/Project/FileSets/FileSet"):
        if fileset.attrib['Type'] != 'DesignSrcs' and \
            fileset.attrib['Type'] != 'BlockSrcs':
            continue
        for child in fileset:
            if child.tag == 'File':
                tmp = child.attrib['Path']
                if tmp.endswith((".xci", ".xcix")):
                    skipped_ip_count += 1
                    continue
                tmp = tmp.replace('$PSRCDIR', str(srcdir))
                tmp = tmp.replace('$PPRDIR', str(prjdir))
                vlog = Path(tmp).resolve()
                if not vlog.is_file():
                    print("Source file", vlog, "does not exist")
                    continue
                vlog_target = target / vlog.relative_to(repo_root)
                vlog_target.parent.mkdir(exist_ok=True, parents=True)
                # shutil.copy(vlog, vlog_target)
                transcoding(vlog, vlog_target)
                inclist.add(str(vlog_target.parent))
                if is_header(vlog_target):
                    headerlist.add(str(vlog_target))
                else:
                    srclist.add(str(vlog_target))
            elif child.tag == 'Config' and fileset.attrib['Type'] == 'DesignSrcs':
                topname = child.xpath("./Option[@Name='TopModule']")[0].attrib['Val']

    return (topname, headerlist, srclist, inclist)

def verilator_supports_warning(verilator: str, env, warning: str) -> bool:
    with tempfile.TemporaryDirectory() as tmpdir:
        probe = Path(tmpdir) / "verilator_warning_probe.v"
        probe.write_text("module verilator_warning_probe; endmodule\n", encoding="utf-8")
        res = subprocess.run(
            [verilator, "--lint-only", "-Wno-" + warning, str(probe)],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            universal_newlines=True,
            env=env,
        )
        return "Unknown warning specified" not in res.stdout

def run_linter(prjdir: Path, topname: str, headerlist: Set[str], srclist: Set[str], inclist: Set[str]):
    linter_log = prjdir / "linter.log"
    verilator = os.environ.get("VERILATOR") or shutil.which("verilator") or shutil.which("verilator_bin.exe")
    if not verilator:
        print("ERROR: verilator was not found in PATH.", file=sys.stderr)
        print("Install verilator in the CI image, set VERILATOR, or remove the HDL lint step from .gitlab-ci.yml.", file=sys.stderr)
        sys.exit(127)

    env = os.environ.copy()
    if os.name == "nt" and "VERILATOR_ROOT" not in env:
        verilator_root = Path(verilator).resolve().parent.parent / "share" / "verilator"
        if verilator_root.is_dir():
            env["VERILATOR_ROOT"] = str(verilator_root)

    timescale_warning = None
    for warning in ("TIMESCALEMOD", "TIMESCALE"):
        if verilator_supports_warning(verilator, env, warning):
            timescale_warning = warning
            break

    args = [
        verilator,
        "--lint-only",
        "-Wall",
        "-Wno-fatal",
        "-Wno-DECLFILENAME",
        "-Wno-PINCONNECTEMPTY",
        "-Wno-UNUSED",
        "-GSIMULATION=1",
    ]
    if timescale_warning:
        args.append("-Wno-" + timescale_warning)
    args += ['--top-module', topname]
    incargs = [ '-I' + i for i in inclist]
    args += incargs
    args += sorted(headerlist)
    args += srclist

    with linter_log.open("w", encoding="utf-8") as log:
        res = subprocess.run(args, stdout=log, stderr=subprocess.STDOUT, env=env)
    if res.returncode != 0:
        log_text = linter_log.read_text(encoding="utf-8", errors="replace")
        error_lines = [
            line for line in log_text.splitlines()
            if "%Error" in line or "Error:" in line or "ERROR:" in line
        ]
        print("HDL lint failed.")
        if error_lines:
            print("Key errors:")
            for line in error_lines[:20]:
                print(line)
            if len(error_lines) > 20:
                print("... {} more error lines omitted".format(len(error_lines) - 20))
        else:
            print("No explicit error line found in Verilator output.")
        print("Return code:", res.returncode)
        print("Full log:", linter_log)
        sys.exit(res.returncode)
    print("HDL lint passed.")

if __name__ == "__main__":
    try:
        if len(sys.argv) != 2:
            usage()
            sys.exit(2)
        xpr = Path(sys.argv[1])
        if not xpr.is_file():
            print("Vivado project file does not exist:", xpr, file=sys.stderr)
            sys.exit(2)
        topname, headerlist, srclist, inclist = parse_project(xpr)
        if not topname:
            print("Top module was not found in project:", xpr, file=sys.stderr)
            sys.exit(1)
        if not srclist:
            print("No Verilog source files were found in project:", xpr, file=sys.stderr)
            sys.exit(1)
        run_linter(xpr.parent, topname, headerlist, srclist, inclist)
    except Exception:
        traceback.print_exc()
        sys.exit(1)
