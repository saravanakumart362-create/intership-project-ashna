#!/usr/bin/env python3
"""Convert a raw binary into a $readmemh memory image (one 32-bit word per line).

    python3 bin2mem.py input.bin output.mem [words]

The image is padded with zeros to 'words' entries (default 4096 = 16 KiB).
"""
import sys


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)
    src, dst = sys.argv[1], sys.argv[2]
    words = int(sys.argv[3]) if len(sys.argv) > 3 else 4096

    data = open(src, "rb").read()
    data += b"\x00" * (-len(data) % 4)
    if len(data) // 4 > words:
        sys.exit(f"error: {src} is {len(data)} bytes, larger than {words * 4} bytes")

    with open(dst, "w") as f:
        for i in range(words):
            w = int.from_bytes(data[4 * i:4 * i + 4], "little") if 4 * i < len(data) else 0
            f.write(f"{w:08x}\n")


if __name__ == "__main__":
    main()
