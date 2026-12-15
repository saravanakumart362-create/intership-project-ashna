/* pipeline_hazards.S - directed tests for the pipeline hazard logic
 *
 * Each test puts a result in a register and compares it with the expected
 * value. On a mismatch the test number is reported through SIM CTRL as
 * (n << 1) | 1; if everything passes, 1 is written.
 *
 * Covered: EX->EX and MEM->EX forwarding, forwarding priority, WB->ID
 * bypass, load-use stalls (ALU, store data, branch, jalr base), flushing of
 * wrong-path instructions after taken branches and jumps, link registers,
 * x0 behaviour, byte/half-word loads and stores, LUI/AUIPC.
 */
#define SIM_CTRL 0x20000F00

/* x28 = current test number, x29 = expected value */
#define CHECK(n, reg, val)  \
    li   x28, n;            \
    li   x29, val;          \
    bne  reg, x29, fail

    .section .text.start
    .globl _start
_start:
    li   x30, SIM_CTRL
    la   x31, tdata               /* base address of the data area */

    /* 1: EX -> EX forwarding */
    addi x1, x0, 5
    addi x2, x1, 3
    CHECK(1, x2, 8)

    /* 2: MEM -> EX forwarding (one instruction in between) */
    addi x1, x0, 7
    addi x3, x0, 1
    add  x4, x1, x1
    CHECK(2, x4, 14)

    /* 3: WB -> ID bypass (two instructions in between) */
    addi x5, x0, 9
    addi x6, x0, 0
    addi x7, x0, 0
    add  x8, x5, x5
    CHECK(3, x8, 18)

    /* 4: forwarding priority, the youngest producer wins */
    addi x1, x0, 1
    addi x1, x0, 2
    addi x9, x1, 0
    CHECK(4, x9, 2)

    /* 5: both operands forwarded from different stages */
    addi x10, x0, 100
    addi x11, x0, 23
    sub  x12, x10, x11
    CHECK(5, x12, 77)

    /* 6: load-use stall, ALU consumer */
    li   x1, 0x12345678
    sw   x1, 0(x31)
    lw   x2, 0(x31)
    addi x3, x2, 1
    CHECK(6, x3, 0x12345679)

    /* 7: load-use stall, store-data consumer */
    lw   x4, 0(x31)
    sw   x4, 4(x31)
    lw   x5, 4(x31)
    CHECK(7, x5, 0x12345678)

    /* 8: load followed by a dependent branch */
    li   x6, 0x12345678
    lw   x7, 0(x31)
    beq  x7, x6, 1f
    li   x28, 8
    j    fail
1:
    /* 9: taken branch flushes the two wrong-path instructions */
    addi x8, x0, 0
    beq  x0, x0, 2f
    addi x8, x8, 1                /* must not execute */
    addi x8, x8, 2                /* must not execute */
2:  CHECK(9, x8, 0)

    /* 10: not-taken branch, following instructions execute */
    addi x9, x0, 0
    bne  x0, x0, fail
    addi x9, x9, 1
    addi x9, x9, 2
    CHECK(10, x9, 3)

    /* 11: JAL writes pc+4 and flushes the shadow */
    addi x10, x0, 0
    jal  x11, 3f
    addi x10, x10, 1              /* must not execute */
3:  la   x12, 3b
    addi x12, x12, -4             /* address of the addi after the jal */
    CHECK(11, x10, 0)
    li   x28, 12
    bne  x11, x12, fail           /* 12: link register value */

    /* 13: JALR with a base register from a load (load-use) */
    la   x1, 4f
    sw   x1, 8(x31)
    lw   x2, 8(x31)
    jalr x3, 0(x2)
    li   x28, 13
    j    fail
4:
    /* 14: writes to x0 are ignored and never forwarded */
    addi x0, x0, 55
    addi x4, x0, 0
    CHECK(14, x4, 0)

    /* 15-18: byte/half-word stores and sign/zero-extending loads */
    li   x1, 0x00000000
    sw   x1, 12(x31)
    li   x2, 0x80
    sb   x2, 13(x31)
    lb   x3, 13(x31)
    CHECK(15, x3, 0xFFFFFF80)
    lbu  x4, 13(x31)
    CHECK(16, x4, 0x80)
    li   x5, 0x8001
    sh   x5, 14(x31)
    lh   x6, 14(x31)
    CHECK(17, x6, 0xFFFF8001)
    lw   x7, 12(x31)
    CHECK(18, x7, 0x80018000)

    /* 19: LUI and AUIPC */
    lui  x8, 0xABCDE
    CHECK(19, x8, 0xABCDE000)
5:  auipc x9, 0
    la   x10, 5b
    li   x28, 20
    bne  x9, x10, fail            /* 20: AUIPC = address of itself */

    /* 21: loop with a backward branch (sum 1..10) */
    addi x11, x0, 0
    addi x12, x0, 10
6:  add  x11, x11, x12
    addi x12, x12, -1
    bnez x12, 6b
    CHECK(21, x11, 55)

    /* 22: back-to-back load-use chain */
    li   x1, 3
    sw   x1, 16(x31)
    lw   x2, 16(x31)
    lw   x3, 16(x31)
    add  x4, x2, x3
    add  x4, x4, x4
    CHECK(22, x4, 12)

pass:
    li   x1, 1
    sw   x1, 0(x30)
7:  j    7b

fail:
    slli x28, x28, 1
    ori  x28, x28, 1
    sw   x28, 0(x30)
8:  j    8b

    .data
    .align 4
tdata:
    .space 64
