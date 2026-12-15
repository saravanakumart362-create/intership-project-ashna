#!/usr/bin/env bash
# Run the official RISC-V unprivileged integer tests (riscv-tests, isa/rv32ui)
# on the RV32-CAN-SoC in simulation.
#
# Usage (from the repository root):  bash scripts/run_riscv_tests.sh
#
# Skipped tests:
#   fence_i  - self-modifying code; this is a Harvard design (no Zifencei)
#   ma_data  - misaligned data accesses; not supported (no trap handling)
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build/riscv-tests"
SUITE="$ROOT/build/riscv-tests-src"
CROSS=${CROSS:-riscv64-unknown-elf-}
SKIP="fence_i ma_data"

mkdir -p "$BUILD"
if [ ! -d "$SUITE" ]; then
    git clone --depth 1 https://github.com/riscv-software-src/riscv-tests.git "$SUITE"
fi

if [ ! -f "$ROOT/build/tb_soc.vvp" ]; then
    iverilog -g2005 -o "$ROOT/build/tb_soc.vvp" "$ROOT"/rtl/*.v "$ROOT/sim/tb_soc.v" || exit 1
fi

pass=0; fail=0; failed_list=""
for src in "$SUITE"/isa/rv32ui/*.S; do
    name=$(basename "$src" .S)
    case " $SKIP " in *" $name "*) continue ;; esac

    out="$BUILD/$name"
    mkdir -p "$out"
    if ! "${CROSS}gcc" -march=rv32i -mabi=ilp32 -nostdlib -nostartfiles \
            -I "$ROOT/sw/riscv-tests-env" -I "$SUITE/isa/macros/scalar" \
            -T "$ROOT/sw/common/link.ld" "$src" -o "$out/prog.elf" 2> "$out/build.log"; then
        printf "  %-8s BUILD ERROR (see %s)\n" "$name" "$out/build.log"
        fail=$((fail + 1)); failed_list="$failed_list $name"
        continue
    fi
    "${CROSS}objcopy" -O binary -j .text "$out/prog.elf" "$out/imem.bin"
    "${CROSS}objcopy" -O binary -j .data "$out/prog.elf" "$out/dmem.bin"
    python3 "$ROOT/scripts/bin2mem.py" "$out/imem.bin" "$out/imem.mem"
    python3 "$ROOT/scripts/bin2mem.py" "$out/dmem.bin" "$out/dmem.mem"

    result=$(vvp -n "$ROOT/build/tb_soc.vvp" +imem="$out/imem.mem" +dmem="$out/dmem.mem" \
             +max_cycles=200000 | grep TB_RESULT)
    if echo "$result" | grep -q "PASS"; then
        printf "  %-8s PASS  %s\n" "$name" "$(echo "$result" | sed 's/.*PASS //')"
        pass=$((pass + 1))
    else
        printf "  %-8s %s\n" "$name" "$result"
        fail=$((fail + 1)); failed_list="$failed_list $name"
    fi
done

echo
echo "riscv-tests rv32ui: $pass passed, $fail failed (skipped: $SKIP)"
[ $fail -eq 0 ] || { echo "failed:$failed_list"; exit 1; }
