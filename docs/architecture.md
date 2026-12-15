# Architecture notes

## 1. Pipeline stages and registers

| Stage | File / section | Work done | Register at the end of the stage |
|---|---|---|---|
| IF | `rv32_core.v` IF | `pc_f` is sent to the instruction BRAM; next PC is `pc_f + 4` or the branch target | BRAM output (`instr_d`), `pc_d`, `valid_d` |
| ID | `rv32_decoder.v`, `rv32_regfile.v` | decode, immediate generation, register read, load-use check | ID/EX: `pc_e`, `rs1_val_e`, `rs2_val_e`, `imm_e`, `rd_e`, control |
| EX | `rv32_alu.v`, core EX | forwarding muxes, ALU, branch compare, target address, redirect | EX/MEM: `result_m`, `store_data_m`, `rd_m`, control |
| MEM | core MEM, `soc.v` | address decode, byte strobes, BRAM or I/O access | MEM/WB: `result_w`, `rd_w`, `funct3_w`, control; read data registered in memory |
| WB | core WB | byte/half-word select, sign extension, register write | register file |

Every stage carries a **valid** bit. Bubbles and flushed instructions have `valid = 0` and all side-effect controls (`reg_write`, `mem_read`, `mem_write`, branch/jump) cleared, so they flow through the pipeline without changing anything.

## 2. Hazard timing diagrams

### 2.1 Forwarding (no stall)

```
cycle            1    2    3    4    5    6    7
addi x1,x0,5     IF   ID   EX   MEM  WB
addi x2,x1,3          IF   ID   EX   MEM  WB          x1 from EX/MEM  (fwd_a_m)
add  x3,x1,x1              IF   ID   EX   MEM  WB     x1 from MEM/WB  (fwd_a_w)
sub  x4,x1,x0                   IF   ID   EX   MEM    x1 bypassed inside the
                                                      register file while WB writes
```

Priority: EX/MEM (youngest) before MEM/WB before the register file value.

### 2.2 Load-use stall (1 bubble)

```
cycle            1    2    3    4    5    6    7
lw   x2,0(x1)    IF   ID   EX   MEM  WB
addi x3,x2,1          IF   ID   ID   EX   MEM  WB     cycle 5: x2 from MEM/WB = load data
next                       IF   IF   ID   EX   MEM
                                ^ stall: PC and IF/ID hold, bubble into EX
```

The load data only exists after the synchronous data RAM read, which arrives in WB. `stall_d` is raised when the instruction in EX is a load and the instruction in ID reads its destination register (`uses_rs1` / `uses_rs2` from the decoder).

### 2.3 Taken branch or jump (2 flushed instructions)

```
cycle            1    2    3    4    5    6
beq  (taken)     IF   ID   EX   MEM  WB
pc+4                  IF   ID   --              flushed: bubble into EX
pc+8                       IF   --              flushed: valid_d cleared
target                          IF   ID   EX
```

Branches are resolved in EX (`redirect_e`). On a redirect, `pc_f` takes the target, the instruction in ID becomes a bubble, and the instruction arriving from the BRAM is marked invalid. A load-use stall and a redirect can never occur in the same cycle, because the first needs a load in EX and the second a branch or jump in EX.

## 3. Key design decisions

* **Synchronous memories.** Both memories have a registered output, like FPGA block RAM. The instruction BRAM output *is* the IF/ID register, and its enable is driven low during a stall so the instruction in ID is held.
* **Branches in EX, predict not-taken.** This is simple and keeps the comparator off the ID critical path. The cost is a 2-cycle penalty per taken branch, measured as CPI 1.16 on the CRC loop.
* **Store data is replicated across the word**, and byte strobes select the lanes. This maps directly onto BRAM byte-write enables.
* **Registered I/O reads.** Peripherals respond with the same one-cycle latency as RAM, so the core needs no wait states.
* **CRC data left-aligned.** This removes a 32-bit barrel shifter from the accelerator (133 → 51 LUTs at 1 bit/cycle); software pays a single shift instruction.
* **Performance counters (CYCLE, INSTRET)** are memory-mapped, so CPI and speed-up are measured by the program itself on the real pipeline.

## 4. Software flow

```
C / assembly --gcc -march=rv32i--> ELF --objcopy .text--> imem.bin --bin2mem.py--> imem.mem
                                       --objcopy .data--> dmem.bin --bin2mem.py--> dmem.mem
```

The linker script (`sw/common/link.ld`) places code at 0x0000_0000 (IMEM) and read-only data, data, bss and the stack at 0x1000_0000 (DMEM), because the Harvard core cannot load data from instruction memory. `start.S` sets `gp` and `sp`, clears `.bss`, calls `main`, waits for the UART to finish and writes the result to SIM_CTRL.
