"""Builds app/thumbnailer/build, the directory Terraform zips for Lambda.

Runs the same way on Windows and in CI: the Linux wheels are downloaded
explicitly, so the package never depends on the machine that built it.
"""

import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "app" / "thumbnailer"
BUILD = SOURCE / "build"

shutil.rmtree(BUILD, ignore_errors=True)
BUILD.mkdir()

subprocess.run(
    [
        sys.executable, "-m", "pip", "install",
        "--requirement", str(SOURCE / "requirements.txt"),
        "--target", str(BUILD),
        "--platform", "manylinux2014_x86_64",
        "--implementation", "cp",
        "--python-version", "3.13",
        "--only-binary=:all:",
        "--no-compile",
        "--quiet",
    ],
    check=True,
)

shutil.copy(SOURCE / "handler.py", BUILD / "handler.py")
print(f"built {BUILD}")
