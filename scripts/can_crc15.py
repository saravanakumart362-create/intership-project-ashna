#!/usr/bin/env python3
"""Golden reference model for the CAN CRC-15.

Computes the CRC of the test frames used by sw/app/can_crc_demo.c so that the
software result, the hardware accelerator and an independent Python model can
all be compared.

    python3 scripts/can_crc15.py          # print the table
    python3 scripts/can_crc15.py --c      # print the C array of expected CRCs
"""
import sys

POLY = 0x4599  # x^15 + x^14 + x^10 + x^8 + x^7 + x^4 + x^3 + 1


def crc15_bits(crc, value, nbits):
    """Process the low 'nbits' bits of 'value', MSB first (ISO 11898-1)."""
    for i in range(nbits - 1, -1, -1):
        bit = (value >> i) & 1
        nxt = bit ^ ((crc >> 14) & 1)
        crc = (crc << 1) & 0x7FFF
        if nxt:
            crc ^= POLY
    return crc


def can_frame_crc(can_id, data):
    """CRC over SOF, 11-bit ID, RTR, IDE, r0, DLC and the data bytes."""
    header = (can_id << 7) | len(data)  # SOF=0 | ID | RTR=0 IDE=0 r0=0 | DLC
    crc = crc15_bits(0, header, 19)
    for byte in data:
        crc = crc15_bits(crc, byte, 8)
    return crc


# Must match the 'frames' table in sw/app/can_crc_demo.c
FRAMES = [
    ("ECU-01 Pressure",        0x55C, [0x00, 0x00, 0x09, 0xC4]),
    ("ECU-02 Speed motor",     0x406, [0x00, 0x00, 0x0B, 0xB8]),
    ("ECU-03 Temperature",     0x456, [0x00, 0x00, 0x00, 0x5A]),
    ("ECU-04 Fluid flow",      0x390, [0x00, 0x00, 0x01, 0x2C]),
    ("ECU-05 Battery voltage", 0x222, [0x00, 0x00, 0x31, 0x10]),
    ("ECU-01 ABS trigger",     0x679, [0x01]),
    ("Max ID, 8 bytes",        0x7FF, [0xFF] * 8),
    ("Empty frame",            0x000, []),
    ("Pattern, 8 bytes",       0x123, [0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF]),
]


def main():
    # Known-answer check from the CRC catalogue: CRC-15/CAN("123456789") = 0x059E
    check = 0
    for ch in b"123456789":
        check = crc15_bits(check, ch, 8)
    assert check == 0x059E, hex(check)

    if "--c" in sys.argv:
        values = ", ".join(f"0x{can_frame_crc(i, d):04X}" for _, i, d in FRAMES)
        print(f"static const uint16_t expected_crc[NUM_FRAMES] = {{ {values} }};")
        return

    print("Known answer CRC-15/CAN(\"123456789\") = 0x%04X  OK" % check)
    for name, can_id, data in FRAMES:
        print(f"{name:24s} ID=0x{can_id:03X} DLC={len(data)}  CRC=0x{can_frame_crc(can_id, data):04X}")


if __name__ == "__main__":
    main()
