/* riscv_test.h - test environment for running the official riscv-tests
 * (isa/rv32ui) on the RV32-CAN-SoC.
 *
 * Replaces the standard "p" environment, which needs machine-mode CSRs and
 * traps. Here a test simply starts at address 0 and reports its result
 * through SIM CTRL (0x2000_0F00): 1 = pass, (TESTNUM << 1) | 1 = fail.
 */
#ifndef RV32_CAN_SOC_RISCV_TEST_H
#define RV32_CAN_SOC_RISCV_TEST_H

#define RVTEST_RV32U .macro init; .endm
#define RVTEST_RV64U .macro init; .endm

#define TESTNUM gp

#define RVTEST_CODE_BEGIN       \
        .section .text.start;   \
        .align 2;               \
        .globl _start;          \
_start:                         \
        li TESTNUM, 0;

#define RVTEST_CODE_END         \
        unimp

#define RVTEST_PASS             \
        li  a0, 1;              \
        li  t0, 0x20000F00;     \
        sw  a0, 0(t0);          \
1:      j   1b;

#define RVTEST_FAIL             \
        slli a0, TESTNUM, 1;    \
        ori  a0, a0, 1;         \
        li   t0, 0x20000F00;    \
        sw   a0, 0(t0);         \
1:      j    1b;

#define RVTEST_DATA_BEGIN       \
        .align 4;               \
        .globl begin_signature; \
begin_signature:

#define RVTEST_DATA_END         \
        .align 4;               \
        .globl end_signature;   \
end_signature:

#endif
