"""Independent cross-validation of generated QR PNG files with zxing-cpp.

Scans the real QR images left in the repository root by the file-output
whitebox tests (qrflux_test*.png), the dynamic frames and the deep-directory
frame, decodes each with zxing-cpp and reports the decoded payload length.

The intentionally mutated fixture `qrflux_test_mutated.png` (PNG signature
corrupted by the test "file_output: mutated png fails decode") is expected to
FAIL decoding; every other PNG must decode as a QR code.

Usage:
  pip install zxing-cpp Pillow
  python scripts/verify_png_files.py

Exit code: 0 when all expectations hold, 1 otherwise.
"""
import glob
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

try:
    import zxingcpp
    from PIL import Image
except ImportError as exc:  # pragma: no cover - environment dependent
    print(f"missing dependency: {exc}")
    print("install with: pip install zxing-cpp Pillow")
    sys.exit(2)

# Files expected to fail decoding on purpose (mutation / error-path fixtures).
EXPECTED_FAIL = {
    "qrflux_test_mutated.png",
    "qrflux_test_empty_image.png",
    "qrflux_test_large_bad.png",
}


def collect_files():
    patterns = [
        "qrflux_test*.png",
        "qrflux_test_dynamic/*.png",
        "qrflux_test_deep/a/b/*.png",
    ]
    files = []
    for pattern in patterns:
        files.extend(glob.glob(os.path.join(ROOT, pattern)))
    # Stable order; dedupe (patterns are disjoint but be safe).
    return sorted(set(files))


def main() -> int:
    files = collect_files()
    if not files:
        print("no qrflux_test*.png files found; run `moon test cmd/main` first")
        return 1
    ok = 0
    fail = 0
    unexpected = 0
    for path in files:
        rel = os.path.relpath(path, ROOT).replace("\\", "/")
        name = os.path.basename(path)
        expect_fail = (
            name in EXPECTED_FAIL or rel in EXPECTED_FAIL
        )
        try:
            with Image.open(path) as img:
                gray = img.convert("L")
                results = zxingcpp.read_barcodes(gray)
        except Exception as exc:  # corrupt PNG is a legitimate expectation
            results = []
            if not expect_fail:
                print(f"ERR {rel}: {exc}")
                fail += 1
                unexpected += 1
            else:
                print(f"OK  {rel}: unreadable as expected (mutation fixture)")
            continue
        if results:
            payload = results[0].bytes
            fmt = results[0].format.name
            if expect_fail:
                print(f"UNEXPECTED {rel}: decoded {len(payload)}B, expected failure")
                fail += 1
                unexpected += 1
            else:
                print(f"OK  {rel}: format={fmt} len={len(payload)}")
                ok += 1
        else:
            if expect_fail:
                print(f"OK  {rel}: no barcode as expected (mutation fixture)")
                ok += 1
            else:
                print(f"NO  {rel}: no barcode found")
                fail += 1
                unexpected += 1
    print(f"zxing cross-validation: ok={ok} fail={fail} total={len(files)}")
    return 0 if unexpected == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
