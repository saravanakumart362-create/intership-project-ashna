/* start.S - reset entry point for C programs
 *
 * Sets up gp and sp, clears .bss, calls main() and reports the result to
 * the SIM CTRL register: 1 = pass, (code << 1) | 1 = fail.
 */
    .section .text.start
    .globl _start
_start:
    .option push
    .option norelax
    la      gp, __global_pointer$
    .option pop
    la      sp, __stack_top

    la      t0, __bss_start
    la      t1, __bss_end
1:  bgeu    t0, t1, 2f
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       1b
2:
    call    main

    /* wait until the UART has sent the last character */
    li      t0, 0x20000104
3:  lw      t1, 0(t0)
    andi    t1, t1, 1
    bnez    t1, 3b

    /* exit code -> SIM CTRL */
    li      t0, 0x20000F00
    beqz    a0, 4f
    slli    a0, a0, 1
    ori     a0, a0, 1
    j       5f
4:  li      a0, 1
5:  sw      a0, 0(t0)
6:  j       6b
