/* soc_model.js - cycle-accurate JavaScript model of the RV32-CAN-SoC
 *
 * A register-transfer-level port of rtl/soc.v and the modules under it:
 *   rv32_core.v     5-stage pipeline, forwarding, load-use stall, branch flush
 *   rv32_decoder.v  RV32I decode and control signals
 *   rv32_alu.v      ALU
 *   rv32_regfile.v  32 x 32 register file with WB -> ID bypass
 *   imem.v, dmem.v  synchronous block RAMs (1-cycle read latency)
 *   uart_tx.v       8N1 transmitter
 *   can_crc15.v     CAN CRC-15 accelerator, BITS_PER_CYCLE = 1/2/4/8
 *
 * Every clock is evaluated in two phases, like the hardware: evalComb()
 * computes the combinational signals from the current register state, then
 * clock() applies the posedge updates. Values are unsigned 32-bit numbers.
 *
 * Works in the browser (global RV32Model) and in Node (require).
 */
(function (root) {
'use strict';

const WORDS = 4096;                       // 16 KiB per memory
const ABI = ['zero', 'ra', 'sp', 'gp', 'tp', 't0', 't1', 't2', 's0', 's1',
  'a0', 'a1', 'a2', 'a3', 'a4', 'a5', 'a6', 'a7', 's2', 's3', 's4', 's5',
  's6', 's7', 's8', 's9', 's10', 's11', 't3', 't4', 't5', 't6'];

// ------------------------------------------------------------ rv32_decoder.v
function decode(ins) {
  ins >>>= 0;
  const op = ins & 0x7f, f3 = (ins >>> 12) & 7, f7 = ins >>> 25;
  const immI = ins >> 20;
  const immS = ((ins >> 25) << 5) | ((ins >>> 7) & 31);
  const immB = ((ins >> 31) << 12) | (((ins >>> 7) & 1) << 11) |
               (((ins >>> 25) & 63) << 5) | (((ins >>> 8) & 15) << 1);
  const immU = ins & 0xfffff000;
  const immJ = ((ins >> 31) << 20) | (((ins >>> 12) & 255) << 12) |
               (((ins >>> 20) & 1) << 11) | (((ins >>> 21) & 1023) << 1);
  let aluF;
  switch (f3) {
    case 0: aluF = (op === 0x33 && (f7 & 32)) ? 1 : 0; break;   // SUB : ADD
    case 1: aluF = 2; break;                                     // SLL
    case 2: aluF = 3; break;                                     // SLT
    case 3: aluF = 4; break;                                     // SLTU
    case 4: aluF = 5; break;                                     // XOR
    case 5: aluF = (f7 & 32) ? 7 : 6; break;                     // SRA : SRL
    case 6: aluF = 8; break;                                     // OR
    default: aluF = 9;                                           // AND
  }
  // defaults describe a NOP
  const d = { word: ins, rs1: (ins >>> 15) & 31, rs2: (ins >>> 20) & 31,
    rd: (ins >>> 7) & 31, f3, imm: immI, alu: 0, srcA: 0, bImm: 1, rw: 0,
    mr: 0, mw: 0, br: 0, jal: 0, jalr: 0, u1: 0, u2: 0, ill: 0 };
  switch (op) {
    case 0x37: d.imm = immU; d.srcA = 2; d.rw = 1; break;                   // LUI
    case 0x17: d.imm = immU; d.srcA = 1; d.rw = 1; break;                   // AUIPC
    case 0x6f: d.imm = immJ; d.jal = 1; d.rw = 1; break;                    // JAL
    case 0x67: d.jalr = 1; d.rw = 1; d.u1 = 1; break;                       // JALR
    case 0x63: d.imm = immB; d.br = 1; d.bImm = 0; d.u1 = 1; d.u2 = 1; break; // BRANCH
    case 0x03: d.mr = 1; d.rw = 1; d.u1 = 1; break;                         // LOAD
    case 0x23: d.imm = immS; d.mw = 1; d.u1 = 1; d.u2 = 1; break;           // STORE
    case 0x13: d.alu = aluF; d.rw = 1; d.u1 = 1; break;                     // OP-IMM
    case 0x33: d.alu = aluF; d.bImm = 0; d.rw = 1; d.u1 = 1; d.u2 = 1; break; // OP
    case 0x0f: case 0x73: break;                                            // FENCE, SYSTEM
    default: d.ill = 1;
  }
  d.imm >>>= 0;
  return d;
}

// ---------------------------------------------------------------- rv32_alu.v
function alu(op, a, b) {
  switch (op) {
    case 1: return (a - b) >>> 0;
    case 2: return (a << (b & 31)) >>> 0;
    case 3: return (a | 0) < (b | 0) ? 1 : 0;
    case 4: return a < b ? 1 : 0;
    case 5: return (a ^ b) >>> 0;
    case 6: return a >>> (b & 31);
    case 7: return (a >> (b & 31)) >>> 0;
    case 8: return (a | b) >>> 0;
    case 9: return (a & b) >>> 0;
    default: return (a + b) >>> 0;
  }
}

function branchTaken(f3, a, b) {
  switch (f3) {
    case 0: return a === b;
    case 1: return a !== b;
    case 4: return (a | 0) < (b | 0);
    case 5: return (a | 0) >= (b | 0);
    case 6: return a < b;
    case 7: return a >= b;
    default: return false;
  }
}

// --------------------------------------------------------------- CRC model
// scripts/can_crc15.py, bit-serial golden reference
function crc15Bits(crc, value, nbits, poly) {
  poly = poly === undefined ? 0x4599 : poly;
  for (let i = nbits - 1; i >= 0; i--) {
    const nxt = ((value >>> i) ^ (crc >>> 14)) & 1;
    crc = (crc << 1) & 0x7fff;
    if (nxt) crc ^= poly;
  }
  return crc;
}
function canFrameCrc(id, data) {
  let crc = crc15Bits(0, ((id & 0x7ff) << 7) | data.length, 19);
  for (const b of data) crc = crc15Bits(crc, b & 0xff, 8);
  return crc;
}

// ------------------------------------------------------------- disassembler
function hex(v, n) { return (v >>> 0).toString(16).padStart(n || 1, '0'); }
function sx(v) { v |= 0; return v < 0 ? '-' + (-v) : String(v); }

function disasm(ins, pc, symName) {
  ins >>>= 0;
  const d = decode(ins), op = ins & 0x7f, f3 = d.f3, f7 = ins >>> 25;
  const rd = ABI[d.rd], r1 = ABI[d.rs1], r2 = ABI[d.rs2], imm = d.imm | 0;
  const tgt = (t) => { t >>>= 0; const s = symName && symName(t); return hex(t) + (s ? ' <' + s + '>' : ''); };
  switch (op) {
    case 0x37: return `lui ${rd},0x${hex(ins >>> 12)}`;
    case 0x17: return `auipc ${rd},0x${hex(ins >>> 12)}`;
    case 0x6f:
      if (d.rd === 0) return `j ${tgt(pc + imm)}`;
      return d.rd === 1 ? `jal ${tgt(pc + imm)}` : `jal ${rd},${tgt(pc + imm)}`;
    case 0x67:
      if (d.rd === 0 && d.rs1 === 1 && imm === 0) return 'ret';
      if (d.rd === 0 && imm === 0) return `jr ${r1}`;
      return `jalr ${rd},${sx(imm)}(${r1})`;
    case 0x63: {
      const n = ['beq', 'bne', '?', '?', 'blt', 'bge', 'bltu', 'bgeu'][f3];
      if (d.rs2 === 0 && (f3 === 0 || f3 === 1)) return `${n}z ${r1},${tgt(pc + imm)}`;
      return `${n} ${r1},${r2},${tgt(pc + imm)}`;
    }
    case 0x03: return `${['lb', 'lh', 'lw', '?', 'lbu', 'lhu'][f3] || '?'} ${rd},${sx(imm)}(${r1})`;
    case 0x23: return `${['sb', 'sh', 'sw'][f3] || '?'} ${r2},${sx(imm)}(${r1})`;
    case 0x13: {
      if (f3 === 0) {
        if (ins === 0x13) return 'nop';
        if (d.rs1 === 0) return `li ${rd},${sx(imm)}`;
        if (imm === 0) return `mv ${rd},${r1}`;
        return `addi ${rd},${r1},${sx(imm)}`;
      }
      if (f3 === 3 && imm === 1) return `seqz ${rd},${r1}`;
      if (f3 === 4 && imm === -1) return `not ${rd},${r1}`;
      if (f3 === 1) return `slli ${rd},${r1},${imm & 31}`;
      if (f3 === 5) return `${f7 & 32 ? 'srai' : 'srli'} ${rd},${r1},${imm & 31}`;
      return `${['', '', 'slti', 'sltiu', 'xori', '', 'ori', 'andi'][f3]} ${rd},${r1},${sx(imm)}`;
    }
    case 0x33: {
      if (f3 === 0 && (f7 & 32) && d.rs1 === 0) return `neg ${rd},${r2}`;
      if (f3 === 3 && d.rs1 === 0) return `snez ${rd},${r2}`;
      const n = f3 === 0 ? (f7 & 32 ? 'sub' : 'add') : f3 === 5 ? (f7 & 32 ? 'sra' : 'srl')
        : ['', 'sll', 'slt', 'sltu', 'xor', '', 'or', 'and'][f3];
      return `${n} ${rd},${r1},${r2}`;
    }
    case 0x0f: return 'fence';
    case 0x73: return ins === 0x73 ? 'ecall' : ins === 0x100073 ? 'ebreak' : 'system';
    default: return ins === 0 ? 'illegal (0)' : 'illegal';
  }
}

// --------------------------------------------------------------------- soc.v
const TRACE = 1024;                        // cycles kept for the waveform

class SoC {
  /* cfg: imem, dmem (arrays of words), bpc (1/2/4/8), uartDiv,
   *      gpioIn, crcPoly, mut {fwdM, fwdW, bypass, stall, flush}, onUart(byte) */
  constructor(cfg) {
    this.cfg = cfg;
    this.imem = new Uint32Array(WORDS);
    this.imem.set(cfg.imem.slice(0, WORDS));
    this.idec = Array.from(this.imem, decode);
    this.dmemInit = new Uint32Array(WORDS);
    this.dmemInit.set(cfg.dmem.slice(0, WORDS));
    this.dmem = new Uint32Array(WORDS);
    this.regs = new Uint32Array(32);
    this.bpc = cfg.bpc || 4;
    this.uartDiv = cfg.uartDiv || 8;
    this.gpioIn = cfg.gpioIn === undefined ? 0x00a5 : cfg.gpioIn;
    this.crcPoly = cfg.crcPoly === undefined ? 0x4599 : cfg.crcPoly;
    this.mut = Object.assign({ fwdM: true, fwdW: true, bypass: true, stall: true, flush: true }, cfg.mut || {});
    this.onUart = cfg.onUart || null;
    this.tail = 12 * this.uartDiv;         // tb_soc.v waits UART_DIV * 12 after sim_done
    const I = (n) => new Int32Array(n), U = (n) => new Uint32Array(n);
    this.t = { pcF: U(TRACE), pcD: U(TRACE), pcE: U(TRACE), pcM: U(TRACE), pcW: U(TRACE),
      sF: I(TRACE), sD: I(TRACE), sE: I(TRACE), sM: I(TRACE), sW: I(TRACE),
      fl: U(TRACE), addr: U(TRACE), wdata: U(TRACE), wb: U(TRACE), rdW: U(TRACE),
      crc: U(TRACE), rem: U(TRACE), cyc: Float64Array.from({ length: TRACE }, () => -1) };
    this.seqPc = new Uint32Array(4096);
    this.reset();
  }

  reset() {
    const nop = decode(0x13);
    this.dmem.set(this.dmemInit);
    this.regs.fill(0);
    // IF / ID
    this.pc_f = 0; this.pc_d = 0; this.valid_d = 0;
    this.deD = this.idec[0];               // BRAM output after the reset cycles
    // ID/EX
    this.deE = nop; this.pc_e = 0; this.rs1v_e = 0; this.rs2v_e = 0;
    this.valid_e = 0; this.rw_e = 0; this.mr_e = 0; this.mw_e = 0;
    this.br_e = 0; this.jal_e = 0; this.jalr_e = 0;
    // EX/MEM
    this.result_m = 0; this.store_m = 0; this.rd_m = 0; this.f3_m = 0;
    this.valid_m = 0; this.rw_m = 0; this.mr_m = 0; this.mw_m = 0; this.pc_m = 0;
    // MEM/WB
    this.result_w = 0; this.rd_w = 0; this.f3_w = 0;
    this.valid_w = 0; this.rw_w = 0; this.mr_w = 0; this.pc_w = 0;
    // bus
    this.dmemRdata = 0; this.ioRdataQ = 0; this.rdFromIoQ = 0;
    // peripherals
    this.cycle = 0; this.instret = 0;
    this.gpioOut = 0; this.crcNbits = 8; this.simDone = 0; this.simCode = 0;
    this.uShift = 0x3ff; this.uBits = 0; this.uCnt = 0; this.uByte = 0;
    this.crc = 0; this.crcSh = 0; this.crcRem = 0;
    // bookkeeping for the demo page (no effect on behaviour)
    this.doneAt = -1; this.finished = false;
    this.hits = { imem: 0, dmem: 0, gpio: 0, uart: 0, timer: 0, crc: 0, sim: 0 };
    this.ioLog = []; this.uartText = ''; this.lastDAddr = 0; this.lastDWe = 0;
    this.seq = 0; this.sF = this.newSeq(0); this.sD = -1; this.sE = -1; this.sM = -1; this.sW = -1;
    this.kD = 0; this.kE = 0;              // stage holds a flushed instruction
    this.t.cyc.fill(-1);
    this.evalComb();
  }

  newSeq(pc) { const s = this.seq++; this.seqPc[s & 4095] = pc; return s; }
  pcOfSeq(s) { return this.seqPc[s & 4095]; }

  ioRead(ofs) {
    switch (ofs) {
      case 0x000: return this.gpioOut;
      case 0x004: return this.gpioIn & 0xffff;
      case 0x104: return this.uBits !== 0 ? 1 : 0;
      case 0x200: return this.cycle;
      case 0x204: return this.instret;
      case 0x308: return this.crcNbits;
      case 0x30c: return this.crcRem !== 0 ? 1 : 0;
      case 0x310: return this.crc;
      default: return 0;
    }
  }

  // ---------------------------------------------- combinational logic (one cycle)
  evalComb() {
    const m = this.mut;
    // WB: load alignment and sign extension
    const bus = this.rdFromIoQ ? this.ioRdataQ : this.dmemRdata;
    let wb = this.result_w;
    if (this.mr_w) {
      const sh = bus >>> ((this.result_w & 3) << 3);
      switch (this.f3_w) {
        case 0: wb = ((sh << 24) >> 24) >>> 0; break;
        case 1: wb = ((sh << 16) >> 16) >>> 0; break;
        case 4: wb = sh & 0xff; break;
        case 5: wb = sh & 0xffff; break;
        default: wb = bus;
      }
    }
    const weW = this.rw_w && this.rd_w !== 0;
    this.c_wb = wb; this.c_weW = weW;

    // ID: register read with WB -> ID bypass, load-use hazard
    const d = this.deD, R = this.regs, byp = weW && m.bypass;
    this.c_rs1v = d.rs1 === 0 ? 0 : (byp && this.rd_w === d.rs1 ? wb : R[d.rs1]);
    this.c_rs2v = d.rs2 === 0 ? 0 : (byp && this.rd_w === d.rs2 ? wb : R[d.rs2]);
    const rdE = this.deE.rd;
    this.c_stall = !!(m.stall && this.valid_d && this.mr_e && rdE !== 0 &&
      ((d.u1 && d.rs1 === rdE) || (d.u2 && d.rs2 === rdE)));

    // EX: forwarding, ALU, branch resolution
    const e = this.deE, rwM = this.rw_m && this.rd_m !== 0;
    const fam = !!(m.fwdM && rwM && this.rd_m === e.rs1);
    const fbm = !!(m.fwdM && rwM && this.rd_m === e.rs2);
    const faw = !!(m.fwdW && weW && this.rd_w === e.rs1);
    const fbw = !!(m.fwdW && weW && this.rd_w === e.rs2);
    const a1 = fam ? this.result_m : faw ? wb : this.rs1v_e;
    const a2 = fbm ? this.result_m : fbw ? wb : this.rs2v_e;
    const A = e.srcA === 1 ? this.pc_e : e.srcA === 2 ? 0 : a1;
    const B = e.bImm ? e.imm : a2;
    const y = alu(e.alu, A, B);
    const jump = this.jal_e || this.jalr_e;
    this.c_redirect = !!(this.valid_e && (jump || (this.br_e && branchTaken(e.f3, a1, a2))));
    this.c_target = this.jalr_e ? (y & ~1) >>> 0 : (this.pc_e + e.imm) >>> 0;
    this.c_result = jump ? (this.pc_e + 4) >>> 0 : y;
    this.c_a2 = a2;
    this.c_fam = fam; this.c_faw = faw; this.c_fbm = fbm; this.c_fbw = fbw;

    // MEM: store data replication and byte strobes
    const addr = this.result_m, s = this.store_m;
    switch (this.f3_m & 3) {
      case 0: this.c_wdata = Math.imul(s & 0xff, 0x01010101) >>> 0; this.c_wstrb = 1 << (addr & 3); break;
      case 1: this.c_wdata = (((s & 0xffff) << 16) | (s & 0xffff)) >>> 0; this.c_wstrb = (addr & 2) ? 12 : 3; break;
      default: this.c_wdata = s; this.c_wstrb = 15;
    }
  }

  // ---------------------------------------------------- posedge clk updates
  clock() {
    const m = this.mut;
    if (this.c_weW) this.regs[this.rd_w] = this.c_wb;

    // data bus: DMEM (read-first BRAM) and registered I/O reads
    const addr = this.result_m, re = this.mr_m, we = this.mw_m;
    const top = addr >>> 28, selD = top === 1, selIO = top === 2, ofs = addr & 0xfff;
    const wdata = this.c_wdata;
    if (re) { this.ioRdataQ = this.ioRead(ofs); this.rdFromIoQ = selIO ? 1 : 0; }
    if (selD && (re || we)) {
      const i = (addr >>> 2) & (WORDS - 1), old = this.dmem[i];
      this.dmemRdata = old;
      if (we) {
        const st = this.c_wstrb;
        const mask = ((st & 1 ? 0xff : 0) | (st & 2 ? 0xff00 : 0) | (st & 4 ? 0xff0000 : 0) | (st & 8 ? 0xff000000 : 0)) >>> 0;
        this.dmem[i] = ((old & ~mask) | (wdata & mask)) >>> 0;
      }
      this.hits.dmem++; this.lastDAddr = addr; this.lastDWe = we;
    }
    if (selIO && (re || we)) this.logIo(we, addr, we ? wdata : this.ioRdataQ, ofs);
    const ioWe = we && selIO;

    // performance counters (use the pre-edge retire)
    this.cycle = (this.cycle + 1) >>> 0;
    if (this.valid_w) this.instret = (this.instret + 1) >>> 0;

    // uart_tx.v
    const uBusy = this.uBits !== 0;
    if (ioWe && ofs === 0x100 && !uBusy) {
      this.uByte = wdata & 0xff;
      this.uShift = 0x200 | (this.uByte << 1); this.uBits = 10; this.uCnt = 0;
    } else if (uBusy) {
      if (this.uCnt === this.uartDiv - 1) {
        this.uCnt = 0; this.uShift = 0x200 | (this.uShift >>> 1); this.uBits--;
        if (this.uBits === 0) {
          const ch = String.fromCharCode(this.uByte);
          this.uartText += ch;
          if (this.onUart) this.onUart(ch);
        }
      } else this.uCnt++;
    }

    // can_crc15.v (uses the pre-edge CRC_NBITS)
    const cBusy = this.crcRem !== 0;
    if (ioWe && ofs === 0x300 && (wdata & 1)) {
      this.crc = 0; this.crcRem = 0; this.crcSh = 0;
    } else if (ioWe && ofs === 0x304 && !cBusy) {
      this.crcSh = wdata; this.crcRem = this.crcNbits > 32 ? 32 : this.crcNbits;
    } else if (cBusy) {
      let c = this.crc, sh = this.crcSh;
      const n = Math.min(this.bpc, this.crcRem);
      for (let i = 0; i < n; i++) {
        const fb = (sh >>> 31) ^ (c >>> 14);
        c = ((c << 1) & 0x7fff) ^ (fb ? this.crcPoly : 0);
        sh = (sh << 1) >>> 0;
      }
      this.crc = c; this.crcSh = sh;
      this.crcRem = this.crcRem > this.bpc ? this.crcRem - this.bpc : 0;
    }

    // writable I/O registers
    if (ioWe) {
      if (ofs === 0x000) this.gpioOut = wdata & 0xffff;
      else if (ofs === 0x308) this.crcNbits = wdata & 0x3f;
      else if (ofs === 0xf00 && !this.simDone) { this.simDone = 1; this.simCode = wdata; this.doneAt = this.cycle; }
    }

    // ---- pipeline registers (each reads the pre-edge value of the stage before)
    const stall = this.c_stall, redirect = this.c_redirect;
    const flush = redirect && m.flush;
    // MEM/WB
    this.result_w = this.result_m; this.rd_w = this.rd_m; this.f3_w = this.f3_m;
    this.valid_w = this.valid_m; this.rw_w = this.rw_m; this.mr_w = this.mr_m; this.pc_w = this.pc_m;
    this.sW = this.valid_m ? this.sM : -1;
    // EX/MEM
    this.result_m = this.c_result; this.store_m = this.c_a2; this.rd_m = this.deE.rd; this.f3_m = this.deE.f3;
    this.valid_m = this.valid_e; this.rw_m = this.rw_e; this.mr_m = this.mr_e; this.mw_m = this.mw_e; this.pc_m = this.pc_e;
    this.sM = this.valid_e ? this.sE : -1;
    // ID/EX (data captured every cycle, control cleared for bubbles)
    const d = this.deD;
    this.pc_e = this.pc_d; this.rs1v_e = this.c_rs1v; this.rs2v_e = this.c_rs2v; this.deE = d;
    if (flush || stall || !this.valid_d) {
      this.valid_e = 0; this.rw_e = 0; this.mr_e = 0; this.mw_e = 0;
      this.br_e = 0; this.jal_e = 0; this.jalr_e = 0;
      this.sE = (flush && this.valid_d) ? this.sD : -1; this.kE = flush && this.valid_d ? 1 : 0;
    } else {
      this.valid_e = 1; this.rw_e = d.rw; this.mr_e = d.mr; this.mw_e = d.mw;
      this.br_e = d.br; this.jal_e = d.jal; this.jalr_e = d.jalr;
      this.sE = this.sD; this.kE = 0;
    }
    // IF and the instruction BRAM (its output register is IF/ID)
    if (!stall) {
      const i = (this.pc_f >>> 2) & (WORDS - 1);
      this.deD = this.idec[i];
      this.hits.imem++;
    }
    if (flush) {
      this.sD = this.sF; this.kD = 1;
      this.pc_f = this.c_target; this.valid_d = 0;
      this.sF = this.newSeq(this.pc_f);
    } else if (!stall) {
      this.pc_d = this.pc_f; this.sD = this.sF; this.kD = 0; this.valid_d = 1;
      this.pc_f = redirect ? this.c_target : (this.pc_f + 4) >>> 0;   // redirect without flush = mutation
      this.sF = this.newSeq(this.pc_f);
    }

    if (this.doneAt >= 0 && this.cycle >= this.doneAt + this.tail) this.finished = true;
  }

  logIo(we, addr, data, ofs) {
    const g = ofs < 0x100 ? 'gpio' : ofs < 0x200 ? 'uart' : ofs < 0x300 ? 'timer' : ofs < 0x400 ? 'crc' : 'sim';
    this.hits[g]++;
    const L = this.ioLog, last = L[L.length - 1];
    if (last && last.we === we && last.addr === addr && last.data === data && !we) { last.n++; last.c1 = this.cycle; return; }
    L.push({ c: this.cycle, c1: this.cycle, we, addr, data, n: 1 });
    if (L.length > 400) L.splice(0, 100);
  }

  record() {
    const t = this.t, k = this.cycle & (TRACE - 1);
    t.cyc[k] = this.cycle;
    t.pcF[k] = this.pc_f; t.pcD[k] = this.pc_d; t.pcE[k] = this.pc_e; t.pcM[k] = this.pc_m; t.pcW[k] = this.pc_w;
    t.sF[k] = this.sF; t.sD[k] = this.sD; t.sE[k] = this.sE; t.sM[k] = this.sM; t.sW[k] = this.sW;
    t.fl[k] = (this.c_stall ? 1 : 0) | (this.c_redirect ? 2 : 0) | (this.c_fam ? 4 : 0) |
      (this.c_faw ? 8 : 0) | (this.c_fbm ? 16 : 0) | (this.c_fbw ? 32 : 0) |
      (this.mw_m ? 64 : 0) | (this.mr_m ? 128 : 0) | (this.crcRem ? 256 : 0) |
      ((this.uShift & 1) ? 512 : 0) | (this.c_weW ? 1024 : 0) | (this.valid_d ? 2048 : 0) |
      (this.valid_e ? 4096 : 0) | (this.valid_m ? 8192 : 0) | (this.valid_w ? 16384 : 0) |
      (this.kD ? 32768 : 0) | (this.kE ? 65536 : 0);
    t.addr[k] = this.result_m; t.wdata[k] = this.c_wdata; t.wb[k] = this.c_wb; t.rdW[k] = this.rd_w;
    t.crc[k] = this.crc; t.rem[k] = this.crcRem;
  }

  step() { this.evalComb(); this.record(); this.clock(); }

  /* Fast loop without tracing; stops at the end of the test. */
  run(maxCycles) {
    let n = 0;
    while (n < maxCycles && !this.finished) { this.evalComb(); this.clock(); n++; }
    if (n) { this.evalComb(); this.record(); }
    return n;
  }

  /* The line tb_soc.v prints at the end of a run */
  tbResult() {
    if (!this.finished) return '';
    return this.simCode === 1
      ? `TB_RESULT: PASS cycles=${this.cycle} instret=${this.instret}`
      : `TB_RESULT: FAIL test=${this.simCode >>> 1} (code 0x${hex(this.simCode, 8)}) cycles=${this.cycle}`;
  }
}

const api = { SoC, decode, disasm, alu, crc15Bits, canFrameCrc, ABI, hex };
if (typeof module !== 'undefined' && module.exports) module.exports = api;
else root.RV32Model = api;
})(this);
