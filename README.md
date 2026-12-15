# RV32-CAN-SoC

**A 5-stage pipelined RISC-V (RV32I) processor in Verilog, built into a small system-on-chip with a memory-mapped CAN CRC-15 hardware accelerator. Verified in simulation and targeted at Xilinx 7-series FPGAs with Vivado.**

The processor runs C programs compiled with GCC. A demo program computes the CRC of classical CAN frames twice, once in software on the core and once with the custom accelerator. It checks both against a Python reference model and measures the speed-up with the processor's own cycle counters.

| | |
|---|---|
| **ISA** | RV32I (unprivileged base integer instruction set) |
| **Pipeline** | 5 stages (IF, ID, EX, MEM, WB) with full forwarding, load-use stall and branch flush |
| **Compliance** | **41/41** applicable official `riscv-tests` (rv32ui) pass |
| **Hazard tests** | **22/22** directed pipeline hazard cases pass |
| **Accelerator** | CAN 2.0 CRC-15 (ISO 11898-1), parameterised at 1/2/4/8 bits per clock |
| **Speed-up** | **7.3×** over the optimised software CRC (same core, same frames) |
| **Target** | Digilent Basys 3 (Artix-7 XC7A35T) at 50 MHz, Vivado non-project flow |
| **Runs on** | Linux, Windows (including Windows on ARM laptops) and Vivado |
| **Languages** | Verilog-2005, RISC-V assembly, C, Python, Tcl, Windows batch |

---

## Contents

1. [Results at a glance](#1-results-at-a-glance)
2. [System architecture](#2-system-architecture)
3. [Processor pipeline](#3-processor-pipeline)
4. [CAN CRC-15 accelerator](#4-can-crc-15-accelerator)
5. [Software](#5-software)
6. [Verification](#6-verification)
7. [FPGA implementation](#7-fpga-implementation)
8. [How to run](#8-how-to-run)
9. [Viewing waveforms in GTKWave](#9-viewing-waveforms-in-gtkwave)
10. [Repository structure](#10-repository-structure)
11. [Troubleshooting](#11-troubleshooting)
12. [Limitations and future work](#12-limitations-and-future-work)

---

## 1. Results at a glance

Output of the CAN CRC demo running on the simulated SoC (`sim/run_all.bat` or `make sim-demo`):

```
=== RV32-CAN-SoC: CAN CRC-15 software vs. hardware ===
Known-answer test  CRC("123456789") = 0x059E  OK

Frame                   ID    DLC  SW CRC  HW CRC  Ref     SW cyc  HW cyc
----------------------  ----  ---  ------  ------  ------  ------  ------
ECU-01 Pressure         0x55C   4   0x36B1  0x36B1  0x36B1     689      95  OK
ECU-02 Speed motor      0x406   4   0x4F3C  0x4F3C  0x4F3C     689      95  OK
ECU-03 Temperature      0x456   4   0x59E7  0x59E7  0x59E7     689      95  OK
ECU-04 Fluid flow       0x390   4   0x10D4  0x10D4  0x10D4     689      95  OK
ECU-05 Battery voltage  0x222   4   0x2625  0x2625  0x2625     689      95  OK
ECU-01 ABS trigger      0x679   1   0x627E  0x627E  0x627E     365      59  OK
Max ID, 8 bytes         0x7FF   8   0x4C89  0x4C89  0x4C89    1121     150  OK
Empty frame             0x000   0   0x0000  0x0000  0x0000     255      34  OK
Pattern, 8 bytes        0x123   8   0x2CAC  0x2CAC  0x2CAC    1121     150  OK

Total cycles: software 6307, hardware 868  ->  speed-up x7.3
Software CRC on the pipeline: 5450 instructions in 6307 cycles, CPI 1.2

RESULT: all CRCs match
TB_RESULT: PASS cycles=124815 instret=70871
```

| Measurement | Value | How it was obtained |
|---|---|---|
| Official RISC-V tests | 41 / 41 pass | `make riscv-tests` |
| Pipeline hazard tests | 22 / 22 pass | `sw/tests/pipeline_hazards.S` |
| CRC unit test | known answer + 2000 random sequences pass | `sim/tb_can_crc15.v` |
| Accelerator speed-up | 7.3× | demo program, cycle counters |
| CPI of the software CRC loop | 1.16 | demo program, CYCLE / INSTRET |
| Whole SoC size | ≈ 1550 LUTs, 583 FFs, 8 BRAM36 | Yosys estimate (`make synth-yosys`) |

---

## 2. System architecture

### 2.1 Block diagram

```mermaid
flowchart LR
    subgraph BOARD["Basys 3 board: fpga/basys3_top.v"]
        OSC["100 MHz oscillator"] --> MMCM["MMCM<br/>100 to 50 MHz"]
        BTN["btnC button"] --> RSTS["Reset synchroniser"]
        subgraph SOC["soc.v"]
            CORE["rv32_core<br/>5-stage RV32I pipeline"]
            IMEM["IMEM 16 KiB<br/>block RAM"]
            DEC["Address decoder<br/>bits 31:28"]
            DMEM["DMEM 16 KiB<br/>block RAM"]
            GPIO["GPIO"]
            UART["UART TX"]
            TMR["CYCLE / INSTRET<br/>counters"]
            CRC["CAN CRC-15<br/>accelerator"]
            CORE -- "instruction port" --> IMEM
            CORE -- "data port" --> DEC
            DEC --> DMEM
            DEC --> GPIO
            DEC --> UART
            DEC --> TMR
            DEC --> CRC
        end
        MMCM --> SOC
        RSTS --> SOC
    end
    SW["16 switches"] --> GPIO
    GPIO --> LED["16 LEDs"]
    UART --> USB["USB-UART<br/>115200 8N1"]
    USB --> TERM["PC serial terminal"]
```

The core has two separate memory ports (a **Harvard** design): one fetches instructions from IMEM, the other reads and writes data. All data accesses, whether to RAM or to a peripheral, have the same one-cycle read latency as FPGA block RAM. The core therefore needs no wait states.

### 2.2 Memory map

| Address | Register | Access | Description |
|---|---|---|---|
| `0x0000_0000` – `0x0000_3FFF` | IMEM | fetch | 16 KiB instruction memory |
| `0x1000_0000` – `0x1000_3FFF` | DMEM | R/W | 16 KiB data memory (constants, data, stack) |
| `0x2000_0000` | GPIO_OUT | R/W | LEDs |
| `0x2000_0004` | GPIO_IN | R | Switches |
| `0x2000_0100` | UART_TXDATA | W | Byte to transmit |
| `0x2000_0104` | UART_STATUS | R | bit 0 = busy |
| `0x2000_0200` | CYCLE | R | Clock cycles since reset |
| `0x2000_0204` | INSTRET | R | Instructions retired since reset |
| `0x2000_0300` | CRC_CTRL | W | bit 0 = clear the CRC register |
| `0x2000_0304` | CRC_DATA | W | Bits to process, left-aligned (starts the unit) |
| `0x2000_0308` | CRC_NBITS | R/W | Number of bits in the next CRC_DATA write (1–32) |
| `0x2000_030C` | CRC_STATUS | R | bit 0 = busy |
| `0x2000_0310` | CRC_RESULT | R | 15-bit CRC |
| `0x2000_0F00` | SIM_CTRL | W | End of test in simulation: 1 = pass, (n << 1) \| 1 = fail in test n |

### 2.3 Data access timing

A load is sent to the bus in the MEM stage, and the data is registered and returned in the WB stage, exactly like a block RAM read.

```mermaid
sequenceDiagram
    participant MEM as Core MEM stage
    participant BUS as Bus / peripheral
    participant WB as Core WB stage
    MEM->>BUS: cycle n: address, read enable
    Note over BUS: RAM or I/O register<br/>is read and registered
    BUS->>WB: cycle n+1: read data
    Note over WB: byte select and sign extension,<br/>then register write
```

---

## 3. Processor pipeline

### 3.1 Pipeline structure

```mermaid
flowchart LR
    subgraph IF["IF: fetch"]
        PC["PC register<br/>pc_f"]
        IM["Instruction BRAM<br/>synchronous read"]
        PC --> IM
    end
    subgraph ID["ID: decode"]
        DECO["Decoder and<br/>immediate generator"]
        RF["Register file<br/>32 x 32 bit"]
        HZ["Hazard unit<br/>load-use detect"]
    end
    subgraph EX["EX: execute"]
        FWD["Forwarding<br/>multiplexers"]
        ALU["ALU"]
        BRU["Branch compare<br/>and target adder"]
    end
    subgraph MEMS["MEM: memory"]
        DBUS["Data bus<br/>DMEM and I/O"]
    end
    subgraph WBS["WB: write-back"]
        LAL["Load align<br/>and sign extend"]
    end
    IM -- "IF/ID = BRAM output" --> DECO
    DECO --> RF
    RF -- "ID/EX" --> FWD
    FWD --> ALU
    FWD --> BRU
    ALU -- "EX/MEM" --> DBUS
    DBUS -- "MEM/WB" --> LAL
    LAL -- "write rd" --> RF
    ALU -. "forward EX/MEM to EX" .-> FWD
    LAL -. "forward MEM/WB to EX" .-> FWD
    BRU -- "redirect and flush" --> PC
    HZ -- "stall" --> PC
```

| Stage | Source file | Work done |
|---|---|---|
| IF | `rv32_core.v` | `pc_f` is sent to the instruction BRAM; next PC is `pc_f + 4` or a branch target |
| ID | `rv32_decoder.v`, `rv32_regfile.v` | decode, immediate generation, register read, load-use hazard check |
| EX | `rv32_alu.v`, `rv32_core.v` | operand forwarding, ALU, branch condition, jump/branch target, redirect |
| MEM | `rv32_core.v`, `soc.v` | address decode, byte strobes, data RAM or I/O access |
| WB | `rv32_core.v` | load byte/half-word selection, sign extension, register write |

Every stage carries a **valid** bit. Bubbles and flushed instructions have all side effects (register write, memory write, branch) switched off.

### 3.2 Hazard handling

| Hazard | Example | Handling | Cost |
|---|---|---|---|
| Result needed by the next instruction | `addi x1,…` then `add x2,x1,…` | Forwarding EX/MEM → EX | 0 cycles |
| Result needed two instructions later | one instruction in between | Forwarding MEM/WB → EX | 0 cycles |
| Result needed three instructions later | two instructions in between | Write-through bypass in the register file (WB → ID) | 0 cycles |
| Load result needed by the next instruction | `lw x2,0(x1)` then `addi x3,x2,1` | Hazard unit stalls IF/ID, inserts a bubble into EX | 1 cycle |
| Taken branch, JAL, JALR | `beq` taken | Resolved in EX; the 2 younger wrong-path instructions are flushed (predict not-taken) | 2 cycles |

Cycle-by-cycle view:

```
Forwarding
cycle            1    2    3    4    5    6    7
addi x1,x0,5     IF   ID   EX   MEM  WB
addi x2,x1,3          IF   ID   EX   MEM  WB          x1 from EX/MEM  (fwd_a_m)
add  x3,x1,x1              IF   ID   EX   MEM  WB     x1 from MEM/WB  (fwd_a_w)

Load-use stall
cycle            1    2    3    4    5    6    7
lw   x2,0(x1)    IF   ID   EX   MEM  WB
addi x3,x2,1          IF   ID   ID   EX   MEM  WB     cycle 5: x2 from MEM/WB = load data
next                       IF   IF   ID   EX   MEM

Taken branch
cycle            1    2    3    4    5    6
beq  (taken)     IF   ID   EX   MEM  WB
pc+4                  IF   ID   --              flushed: bubble into EX
pc+8                       IF   --              flushed: valid_d cleared
target                          IF   ID   EX
```

### 3.3 The hazards in a real waveform

The figure below is drawn from the actual simulation of `sw/tests/pipeline_hazards.S` (`scripts/plot_waves.py`):

![Pipeline waveform: load-use stall and two taken branches](docs/img/pipeline_hazards_waveform.png)

- **Cycle 59 (load-use stall):** `lw x7` is in EX and the `beq` in ID needs x7. `stall_d` goes high, the `beq` stays in ID for one more cycle, and a bubble enters EX (`valid_e` = 0 in cycle 60).
- **Cycle 61 (taken branch):** the `beq` reaches EX and receives x7 straight from write-back (`fwd_a_w` = 1). It's taken, so `redirect_e` goes high. The instruction behind it is flushed (`valid_d` = 0 in cycle 62), and the branch target (`e0`) arrives in ID in cycle 63.
- **Cycle 65 (taken branch):** `beq x0,x0` is always taken. The two `addi` instructions behind it (`e8`, `ec`) never execute, as `valid_e` = 0 in cycles 66 and 67 shows.
- **Forwarding:** the `fwd_*` signals pulse whenever an operand is taken from a younger pipeline stage instead of the register file.

### 3.4 Supported instructions

| Group | Instructions | Notes |
|---|---|---|
| Arithmetic and logic | `ADD SUB AND OR XOR SLL SRL SRA SLT SLTU` and the immediate forms `ADDI ANDI ORI XORI SLLI SRLI SRAI SLTI SLTIU` | one cycle in EX |
| Upper immediates | `LUI AUIPC` | |
| Loads | `LB LH LW LBU LHU` | data arrives in WB |
| Stores | `SB SH SW` | byte strobes |
| Branches | `BEQ BNE BLT BGE BLTU BGEU` | resolved in EX |
| Jumps | `JAL JALR` | write pc + 4 |
| Executed as NOP | `FENCE ECALL EBREAK` | no CSR or trap support |

---

## 4. CAN CRC-15 accelerator

### 4.1 What the CRC protects

Every classical CAN frame ends its data part with a 15-bit CRC. It covers the destuffed bits of the start of frame, the arbitration field, the control field and the data field:

| Field | SOF | Identifier | RTR | IDE | r0 | DLC | Data | **CRC** | … |
|---|---|---|---|---|---|---|---|---|---|
| Bits | 1 | 11 | 1 | 1 | 1 | 4 | 0–64 | **15** | |
| Covered by CRC | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | | |

The first 19 bits (SOF to DLC) are sent to the accelerator as one write, then the data bytes four at a time.

Generator polynomial (ISO 11898-1):

```
x^15 + x^14 + x^10 + x^8 + x^7 + x^4 + x^3 + 1     (0x4599)

for each bit:   crc_nxt = bit XOR crc[14]
                crc     = crc << 1
                if crc_nxt: crc = crc XOR 0x4599
```

### 4.2 Hardware structure

```mermaid
flowchart LR
    W["CPU store to CRC_DATA<br/>bits left-aligned"] --> SH["Shift register<br/>shreg, 32 bit"]
    N["CRC_NBITS"] --> CNT["Bit counter<br/>remaining"]
    SH -- "next BITS_PER_CYCLE bits" --> U["Unrolled CRC logic<br/>BITS_PER_CYCLE steps of<br/>crc_nxt = bit XOR crc 14"]
    CR["CRC register<br/>15 bit"] --> U
    U --> CR
    CNT -- "enables only the<br/>remaining steps" --> U
    CR --> RES["CRC_RESULT"]
    CNT --> BSY["CRC_STATUS busy<br/>remaining not 0"]
    CTRL["CRC_CTRL clear"] --> CR
```

`BITS_PER_CYCLE` is a parameter (1, 2, 4 or 8). A 32-bit write is processed in 32 / `BITS_PER_CYCLE` clock cycles while `busy` is high.

### 4.3 Software / hardware handshake

```mermaid
sequenceDiagram
    participant SW as Software (can_crc_hw)
    participant CRC as CRC accelerator
    SW->>CRC: CRC_CTRL = 1 (clear)
    SW->>CRC: CRC_NBITS = 19
    SW->>CRC: CRC_DATA = header << 13
    Note over CRC: busy for 5 cycles (19 bits, 4 per cycle)
    loop until busy = 0
        SW->>CRC: read CRC_STATUS
    end
    SW->>CRC: CRC_NBITS = 32, CRC_DATA = data bytes 0 to 3
    Note over CRC: busy for 8 cycles
    loop until busy = 0
        SW->>CRC: read CRC_STATUS
    end
    SW->>CRC: read CRC_RESULT
    CRC-->>SW: 15-bit CRC
```

```c
CRC_CTRL  = CRC_CLEAR;                         // start a new frame
CRC_NBITS = 19;                                // SOF + ID + RTR + IDE + r0 + DLC
CRC_DATA  = header << (32 - 19);               // left-aligned, MSB first
while (CRC_STATUS & CRC_BUSY) ;                // a few clock cycles
CRC_NBITS = 32;  CRC_DATA = data_bytes_0_3;    // data field, 4 bytes per write
...
crc = CRC_RESULT;
```

Data is written **left-aligned**, so the hardware needs no 32-bit barrel shifter. Software aligns the bits with a single shift instruction. Measured with Yosys, this reduced the unit from 133 to 51 LUTs at 1 bit/cycle.

The demo frames reuse the CAN IDs of my 5-node STM32 CAN network ([CAN-Automation-Dashboard](https://github.com/Ashna-2021/CAN-Automation-Dashboard)): 0x55C pressure, 0x406 speed, 0x456 temperature, 0x390 fluid flow, 0x222 battery voltage and 0x679 ABS.

### 4.4 Design-space exploration: accelerator width

| Bits per cycle | LUTs* | FFs* | HW cycles, 9 frames | Speed-up vs. software |
|---:|---:|---:|---:|---:|
| 1 | 51 | 53 | 1057 | 6.0× |
| 2 | 100 | 53 | 910 | 6.9× |
| **4 (default)** | **162** | **53** | **868** | **7.3×** |
| 8 | 299 | 53 | 814 | 7.7× |

\*Yosys `synth_xilinx` estimate for 7-series, not a Vivado result.

Going from 4 to 8 bits per cycle almost doubles the area for a 6 % gain. Once the CRC itself takes only a few cycles, the rest of the time is **software overhead**: the function call, loading the frame bytes, the bus writes and polling the busy flag (Amdahl's law). That's why 4 bits/cycle is the default. A larger speed-up would need a different interface, for example an accelerator that fetches the frame from memory itself.

---

## 5. Software

### 5.1 Build flow

```mermaid
flowchart LR
    SRC["C or assembly<br/>sw/"] --> GCC["riscv64-unknown-elf-gcc<br/>-march=rv32i"]
    LDS["link.ld<br/>IMEM and DMEM layout"] --> GCC
    GCC --> ELF["prog.elf"]
    ELF -- "objcopy .text" --> IB["imem.bin"]
    ELF -- "objcopy .data" --> DB["dmem.bin"]
    IB -- "bin2mem.py" --> IMM["imem.mem"]
    DB -- "bin2mem.py" --> DMM["dmem.mem"]
    IMM --> SIMU["Simulation<br/>readmemh in tb_soc.v"]
    DMM --> SIMU
    IMM --> BIT["FPGA bitstream<br/>block RAM contents"]
    DMM --> BIT
```

Ready-built images are included in `sw/prebuilt/`, so **no RISC-V compiler is needed** to run the simulations.

### 5.2 Programs

| Program | File | Purpose |
|---|---|---|
| CAN CRC demo | `sw/app/can_crc_demo.c` | Software vs. hardware CRC, cycle counts, self-check against the Python model |
| Pipeline hazard tests | `sw/tests/pipeline_hazards.S` | 22 directed tests of forwarding, stalls and flushes |
| Official ISA tests | `riscv-tests/isa/rv32ui/*.S` | Downloaded by `scripts/run_riscv_tests.sh`, run with `sw/riscv-tests-env/riscv_test.h` |

### 5.3 Program memory layout

| Region | Address | Contents |
|---|---|---|
| IMEM | `0x0000_0000` | `.text` (code), starting with `start.S` |
| DMEM | `0x1000_0000` | `.rodata`, `.data`, `.sdata` |
| DMEM | after `.data` | `.bss` (cleared by `start.S`) |
| DMEM | top, `0x1000_4000` | stack, growing down |

The core cannot load data from instruction memory, so constants (`.rodata`) are placed in DMEM.

---

## 6. Verification

```mermaid
flowchart TB
    subgraph UNIT["Unit level"]
        T1["tb_can_crc15.v<br/>known answer 0x059E<br/>2000 random sequences<br/>vs bit-serial reference model<br/>for 1, 2, 4 and 8 bits per cycle"]
    end
    subgraph CORE["Core level"]
        T2["pipeline_hazards.S<br/>22 directed hazard cases"]
        T3["riscv-tests rv32ui<br/>41 official ISA tests"]
    end
    subgraph SYSTEM["System level"]
        T4["can_crc_demo.c<br/>software = hardware = Python model"]
    end
    T1 --> T4
    T2 --> T4
    T3 --> T4
    MUT["Mutation check<br/>disable a forwarding path or the stall<br/>and the tests fail"] -.-> T2
```

| Test | What it checks | Result |
|---|---|---|
| `riscv-tests` rv32ui (official) | Every RV32I instruction: arithmetic, logic, shifts, compares, branches, jumps, loads/stores, LUI/AUIPC, load–store ordering | **41/41 pass** |
| `sw/tests/pipeline_hazards.S` | Forwarding paths and priority, WB→ID bypass, load-use with ALU/store/branch/JALR consumers, flushes after taken branches and jumps, link registers, x0, byte/half-word accesses | **22/22 pass** |
| `sim/tb_can_crc15.v` | Known-answer test plus 2000 random sequences of 1–32-bit chunks against a reference model | **pass** |
| `sw/app/can_crc_demo.c` | 9 CAN frames: software CRC = hardware CRC = Python golden model (`scripts/can_crc15.py`) | **9/9 match** |

`fence_i` (self-modifying code) and `ma_data` (misaligned accesses) are the only rv32ui tests not run, because this Harvard design has no Zifencei or trap support. The official tests run through a small custom environment that replaces the standard one (which needs machine-mode CSRs) and reports pass or fail through SIM_CTRL.

---

## 7. FPGA implementation

### 7.1 Vivado build flow

```mermaid
flowchart LR
    SRC["rtl/*.v<br/>basys3_top.v<br/>firmware_*.mem<br/>basys3.xdc"] --> SYN["synth_design"]
    SYN --> IMPL["opt_design<br/>place_design<br/>phys_opt_design<br/>route_design"]
    IMPL --> REP["Reports<br/>utilization, timing, power"]
    REP --> BITS["write_bitstream<br/>rv32_can_soc.bit"]
    BITS --> PROG["program.tcl<br/>to the Basys 3"]
```

The FPGA top level (`fpga/basys3_top.v`) generates 50 MHz from the board's 100 MHz clock with an MMCM, synchronises the reset button, and connects the switches, LEDs and USB-UART. The demo firmware is built into the block RAMs as part of the bitstream.

### 7.2 Resources

Yosys estimate for Xilinx 7-series (`make synth-yosys`):

| Block | LUTs | FFs | LUT-RAM | BRAM36 |
|---|---:|---:|---:|---:|
| `rv32_core` (pipeline, register file) | 1086 | 349 | 12 × RAM32M | 0 |
| `can_crc15` (4 bits/cycle) | 162 | 53 | 0 | 0 |
| `soc` (core, memories, all peripherals) | 1552 | 583 | 12 × RAM32M | 8 |

The XC7A35T has 20,800 LUTs, so the whole SoC uses roughly 7.5 % of the device.

Vivado implementation results (`vivado -mode batch -source fpga/build.tcl`, reports in `build/vivado/`):

| Metric | Value |
|---|---|
| Slice LUTs | *fill in from utilization.rpt* |
| Slice registers | *fill in* |
| Block RAM tiles | *fill in* |
| Worst negative slack @ 50 MHz | *fill in from timing_summary.rpt* |
| Total on-chip power | *fill in from power.rpt* |

---

## 8. How to run

### 8.1 Which option should I use?

| Your computer | Simulation | FPGA build |
|---|---|---|
| Windows on ARM (Snapdragon) | Section 8.2: MSYS2 + Icarus Verilog | Not possible: Vivado needs an Intel/AMD (x86-64) PC |
| Windows on Intel/AMD | Section 8.2 or 8.4 (Vivado simulator) | Section 8.4 |
| Linux or WSL | Section 8.3 (all tests, including the official RISC-V suite) | Section 8.4 |

### 8.2 Windows (including Windows on ARM)

```mermaid
flowchart TD
    A["setup_windows_arm.bat<br/>run once"] --> B["Download MSYS2 ARM64 installer<br/>from GitHub"]
    B --> C["Check SHA-256 checksum"]
    C --> D["Install MSYS2 to E:/msys64"]
    D --> E["Install Icarus Verilog<br/>native ARM64 build"]
    E --> F["run_all.bat"]
    F --> G["results.txt"]
    H["view_waves.bat"] --> I["Simulate with waveform recording"]
    I --> J["GTKWave opens with waves.gtkw"]
```

**One-time setup.** The project is expected in `E:\rv32-can-soc` and MSYS2 in `E:\msys64`; edit the paths at the top of the scripts if yours differ.

1. Open `E:\rv32-can-soc\sim` in File Explorer.
2. Double-click **`setup_windows_arm.bat`**. It downloads the official MSYS2 installer (76.6 MB) from GitHub, verifies its SHA-256 checksum, installs MSYS2 to `E:\msys64`, installs Icarus Verilog and runs all simulations. Details are written to `sim\setup_log.txt`.

On an Intel/AMD Windows PC, install MSYS2 from [msys2.org](https://www.msys2.org) and run `pacman -S mingw-w64-ucrt-x86_64-iverilog` in the "MSYS2 UCRT64" terminal instead, and add `E:\msys64\ucrt64\bin` to the PATH line in the scripts.

**Run all tests (double-click):**

1. Double-click **`sim\run_all.bat`**.
2. A window shows the three test results; press any key to close it. The same output is saved in `sim\results.txt`.

**Run one test at a time (Command Prompt):**

```bat
set PATH=E:\msys64\clangarm64\bin;%PATH%
cd /d E:\rv32-can-soc\sim
run_iverilog.bat                    :: CAN CRC demo
run_iverilog.bat pipeline_hazards   :: pipeline hazard tests
run_iverilog.bat crc                :: CRC accelerator unit test
```

Each test ends with `TB_RESULT: PASS`.

**View waveforms:** double-click **`sim\view_waves.bat`** (see section 9).

### 8.3 Linux or WSL

```bash
sudo apt install iverilog gcc-riscv64-unknown-elf yosys gtkwave python3 make git

make              # build the firmware and run all three simulations
make riscv-tests  # clone and run the official RISC-V rv32ui tests -> 41 passed
make synth-yosys  # resource estimates
make waves        # hazard test with waveforms, opens GTKWave
make sim-demo     # only the CAN CRC demo
```

### 8.4 Vivado (Intel/AMD PC)

Vivado 2025.2 (free ML Standard edition, no license file needed) is enough. Select only the **7 Series** devices during installation.

**Simulation in the Vivado simulator:**

```bat
cd sim
run_xsim.bat                   :: CAN CRC demo
run_xsim.bat pipeline_hazards  :: hazard tests
```

Or in the Vivado GUI: create an RTL project, add `rtl/*.v` as design sources and `sim/tb_soc.v` as a simulation source, set `tb_soc` as the top, and in *Simulation Settings → xsim.simulate.xsim.more_options* add
`-testplusarg imem=<path>/sw/prebuilt/can_crc_demo/imem.mem -testplusarg dmem=<path>/sw/prebuilt/can_crc_demo/dmem.mem`.
Start the behavioural simulation with *Run All*; the testbench stops by itself and the UART output appears in the Tcl console.

**Build and program the Basys 3:**

```bash
vivado -mode batch -source fpga/build.tcl     # synthesis, implementation, reports, bitstream
vivado -mode batch -source fpga/program.tcl   # program the board over USB
```

Open a serial terminal (PuTTY, Tera Term) at **115200 8N1** on the board's USB-UART port and press the centre button to restart. The demo table is printed, and all 16 LEDs light up when every CRC check passes. For a different board, edit the pins in `fpga/basys3.xdc` and the part number in `fpga/build.tcl`.

---

## 9. Viewing waveforms in GTKWave

`sim/view_waves.bat` (Windows) or `make waves` (Linux) runs the hazard test with waveform recording and opens GTKWave with a prepared signal list (`sim/waves.gtkw`). On Windows it installs GTKWave into MSYS2 the first time.

1. Click **Zoom Fit** (the square icon left of the ⊕ button) to see the whole run.
2. Click anywhere in the waveform to place a cursor; the values at that moment appear next to the signal names.
3. Use ⊕ / ⊖ to zoom and scroll sideways to move through time. Red areas mean "unknown" and appear only before reset.

| Group | Signals | What to look for |
|---|---|---|
| Clock and reset | `clk`, `rst` | the processor starts when `rst` drops to 0 |
| IF / ID | `pc_f`, `pc_d`, `instr_d`, `valid_d` | addresses counting up by 4; each instruction entering decode |
| Hazard unit | `stall_d`, `redirect_e`, `target_e`, `fwd_a_m`, `fwd_a_w`, `fwd_b_m`, `fwd_b_w` | one-cycle stalls after loads, redirects on taken branches, forwarding pulses |
| EX | `pc_e`, `valid_e`, `alu_y` | ALU results; `valid_e` = 0 for bubbles |
| MEM | `dmem_we`, `dmem_addr`, `dmem_wdata` | stores to memory and to I/O registers |
| WB | `valid_w`, `reg_write_w`, `rd_w`, `wb_data` | which register gets which value |
| CRC accelerator | `busy`, `remaining`, `crc` | the CRC being computed (in the CAN demo run) |
| UART and counters | `uart_tx`, `instret_cnt`, `sim_done` | `sim_done` = 1 at the end of a passing test |

To see the CRC accelerator, run `view_waves.bat can_crc_demo` from Command Prompt. It's a long run (about 100 MB of waveforms), so zoom into a small region.

---

## 10. Repository structure

```
rtl/
  rv32_core.v          5-stage pipeline: hazard unit, forwarding, branch resolution
  rv32_decoder.v       instruction decode, immediates, control signals
  rv32_alu.v           ALU
  rv32_regfile.v       32x32 register file with WB->ID bypass
  imem.v, dmem.v       block RAMs (dmem with byte write enables)
  uart_tx.v            UART transmitter 8N1
  can_crc15.v          CAN CRC-15 accelerator (parameterised bits/cycle)
  soc.v                SoC: core + memories + memory-mapped peripherals
sim/
  tb_soc.v             system testbench (UART decoder, pass/fail, timeout, +vcd)
  tb_can_crc15.v       self-checking accelerator testbench
  setup_windows_arm.bat  one-time Windows setup: MSYS2 + Icarus Verilog
  run_all.bat          runs all three simulations, saves results.txt
  run_iverilog.bat     runs one simulation with Icarus Verilog
  view_waves.bat       records waveforms and opens GTKWave
  waves.gtkw           GTKWave signal list
  run_xsim.bat/.sh     Vivado simulator scripts
sw/
  common/              start-up code, linker script, register definitions
  app/                 can_crc_demo.c
  tests/               pipeline_hazards.S
  riscv-tests-env/     environment for the official riscv-tests
  prebuilt/            ready-built memory images
fpga/
  basys3_top.v         MMCM 100->50 MHz, reset synchroniser, board I/O
  basys3.xdc           pin and timing constraints
  build.tcl            Vivado build script
  program.tcl          board programming script
  firmware_*.mem       demo firmware for the bitstream
scripts/
  can_crc15.py         Python golden model of the CAN CRC
  run_riscv_tests.sh   official test runner
  plot_waves.py        draws docs/img/pipeline_hazards_waveform.png from a VCD
  bin2mem.py           binary -> $readmemh image
  yosys_stat.py        resource summary
docs/
  architecture.md      pipeline timing diagrams and design notes
  img/                 figures used in this README
Makefile               Linux build and test targets
```

---

## 11. Troubleshooting

| Problem | Cause and fix |
|---|---|
| `iverilog was not found` | Run `sim\setup_windows_arm.bat` once, or add the MSYS2 `bin` folder to `PATH` (section 8.2). |
| Antivirus blocks a download from bleyer.org | Use the MSYS2 route in section 8.2, which installs Icarus Verilog from the official MSYS2 repository. |
| Vivado won't install or run | Vivado supports only Intel/AMD (x86-64) processors. Use an x86 PC or a lab computer for the FPGA flow; simulation works everywhere. |
| Vivado 2026.x asks for a license | From 2026.1 Vivado needs a license file, even for the free tier. Version 2025.2 needs none. |
| `TB_RESULT: TIMEOUT` | The program didn't reach SIM_CTRL. Re-run with `+vcd` and look at `pc_f` in GTKWave. |
| GTKWave shows only red at the start | Click **Zoom Fit**; the red part is before reset. |
| Disk full during setup | MSYS2 with Icarus Verilog needs about 300 MB and GTKWave about 320 MB on the install drive. |

---

## 12. Limitations and future work

**Current limitations:** no CSRs, interrupts or exceptions (FENCE, ECALL and EBREAK execute as NOPs), no misaligned accesses, no M extension (multiply/divide via `libgcc`), and static not-taken branch prediction with a 2-cycle penalty.

**Next steps**
1. **Branch prediction** (BTB + 2-bit counters), measuring the CPI improvement with the existing counters.
2. **Zicsr and interrupts**, so the accelerator can raise a "done" interrupt instead of being polled.
3. **RV32M** (hardware multiply/divide).
4. **A complete CAN controller**: bit stuffing, bit timing and arbitration on top of the CRC unit, connected to a transceiver such as the MCP2551 used in my STM32 network.
5. **A bus-master accelerator** that reads frames from memory itself, removing the software overhead identified in section 4.4.

---

**Author:** Ashna George, M.Eng. Electrical and Microsystems Engineering, OTH Regensburg
**License:** MIT (see `LICENSE`). The official tests are downloaded at run time from [riscv-software-src/riscv-tests](https://github.com/riscv-software-src/riscv-tests) under their own licence.
