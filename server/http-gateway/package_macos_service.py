#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Package the two libraries linked by a freshly built Kontinuum executable."""
import argparse
import ctypes
import errno
import os
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory


def output(*args):
    return subprocess.check_output(args, text=True)


def publish(stage, destination):
    # The service and both dylibs move together. After a swap the temporary
    # directory owns the previous release and removes it during cleanup.
    if destination.exists() and {f.name for f in destination.iterdir()} != {
        "kontinuum-serve", "libgambit.dylib", "libkontinuum_substrate.dylib"
    }:
        raise ValueError(f"Refusing to replace an unrelated directory: {destination}")
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    while True:
        if rename(os.fsencode(stage), os.fsencode(destination), 0x2) == 0:  # RENAME_SWAP
            return
        error = ctypes.get_errno()
        if error != errno.ENOENT:
            raise OSError(error, os.strerror(error), destination)
        try:
            stage.rename(destination)
            return
        except OSError as exc:
            if exc.errno not in (errno.EEXIST, errno.ENOTEMPTY):
                raise


def package(server, destination):
    libraries = {"libgambit.dylib", "libkontinuum_substrate.dylib"}
    dependencies = [line.strip().split(" (compatibility version", 1)[0]
                    for line in output("/usr/bin/otool", "-L", server).splitlines()[1:]]
    linked = {Path(name).name: Path(name) for name in dependencies if Path(name).name in libraries}
    if linked.keys() != libraries or any(not path.is_absolute() for path in linked.values()):
        raise ValueError("Expected the two absolute library paths from a fresh Gerbil build")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=destination.parent) as scratch:
        stage = Path(scratch) / "release"
        stage.mkdir()
        executable = stage / "kontinuum-serve"
        shutil.copy2(server, executable)
        edits = []
        for name, library in linked.items():
            shutil.copy2(library, stage / name)
            edits.extend(["-change", str(library), "@executable_path/" + name])
        commands = output("/usr/bin/otool", "-l", executable)
        for path in re.findall(r"cmd LC_RPATH\n\s+cmdsize \d+\n\s+path (.*?) \(offset", commands):
            if Path(path) in {library.parent for library in linked.values()}:
                edits.extend(["-delete_rpath", path])
        subprocess.run(["/usr/bin/install_name_tool", *edits, executable], check=True)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", executable], check=True)
        publish(stage, destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("server", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    package(args.server, args.destination)
