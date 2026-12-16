#!/usr/bin/env node
/* check_model.js - checks the browser model against the RTL simulation results
 *
 *     node demo/check_model.js
 *
 * Runs the prebuilt firmware on demo/soc_model.js and compares the output with
 * the numbers Icarus Verilog produces for tb_soc.v (README, sections 1 and 4.4).
 */
'use strict';
const path = require('path');
const M = require(path.join(__dirname, 'soc_model.js'));
const FW = require(path.join(__dirname, 'firmware.js'));

const words = (s) => (s.match(/.{8}/g) || []).map((x) => parseInt(x, 16));
let failed = 0;
function check(name, got, want) {
  const ok = got === want;
  if (!ok) failed++;
  console.log(`${ok ? 'ok  ' : 'FAIL'}  ${name}${ok ? '' : `: got ${got}, want ${want}`}`);
}
function run(prog, opts, maxCycles) {
  const fw = FW[prog];
  const soc = new M.SoC(Object.assign({ imem: words(fw.imem), dmem: words(fw.dmem) }, opts));
  soc.run(maxCycles || 20e6);
  return soc;
}

// 1. CAN CRC demo, default configuration: README section 1
const demo = run('can_crc_demo', { bpc: 4, uartDiv: 8 });
check('demo TB_RESULT', demo.tbResult(), 'TB_RESULT: PASS cycles=124815 instret=70871');
const rows = {
  'ECU-01 Pressure': '0x55C   4   0x36B1  0x36B1  0x36B1     689      95  OK',
  'ECU-02 Speed motor': '0x406   4   0x4F3C  0x4F3C  0x4F3C     689      95  OK',
  'ECU-03 Temperature': '0x456   4   0x59E7  0x59E7  0x59E7     689      95  OK',
  'ECU-04 Fluid flow': '0x390   4   0x10D4  0x10D4  0x10D4     689      95  OK',
  'ECU-05 Battery voltage': '0x222   4   0x2625  0x2625  0x2625     689      95  OK',
  'ECU-01 ABS trigger': '0x679   1   0x627E  0x627E  0x627E     365      59  OK',
  'Max ID, 8 bytes': '0x7FF   8   0x4C89  0x4C89  0x4C89    1121     150  OK',
  'Empty frame': '0x000   0   0x0000  0x0000  0x0000     255      34  OK',
  'Pattern, 8 bytes': '0x123   8   0x2CAC  0x2CAC  0x2CAC    1121     150  OK',
};
const lines = demo.uartText.replace(/\r/g, '').split('\n');
for (const [name, rest] of Object.entries(rows))
  check(`demo row "${name}"`, lines.find((l) => l.startsWith(name)), name.padEnd(24) + rest);
check('demo known-answer test', lines.find((l) => l.startsWith('Known')), 'Known-answer test  CRC("123456789") = 0x059E  OK');
check('demo totals', lines.find((l) => l.startsWith('Total')), 'Total cycles: software 6307, hardware 868  ->  speed-up x7.3');
check('demo CPI', lines.find((l) => l.startsWith('Software CRC')), 'Software CRC on the pipeline: 5450 instructions in 6307 cycles, CPI 1.2');
check('demo result', lines.find((l) => l.startsWith('RESULT')), 'RESULT: all CRCs match');
check('demo LEDs', demo.gpioOut, 0xffff);

// 2. Accelerator width sweep: README section 4.4
for (const [bpc, hw, sp] of [[1, 1057, '6.0'], [2, 910, '6.9'], [4, 868, '7.3'], [8, 814, '7.7']]) {
  const s = run('can_crc_demo', { bpc, uartDiv: 8 });
  const m = s.uartText.match(/software (\d+), hardware (\d+)\s+->\s+speed-up x([\d.]+)/);
  check(`sweep ${bpc} bit/cycle`, m && `${m[1]} ${m[2]} x${m[3]}`, `6307 ${hw} x${sp}`);
}

// 3. Pipeline hazard tests: 22/22 pass
const haz = run('pipeline_hazards', {});
check('pipeline_hazards 22/22 pass', haz.tbResult().startsWith('TB_RESULT: PASS'), true);

// 4. Mutation check: switching off a hazard mechanism must make the test fail
//    (a FAIL report, or a TIMEOUT when the report itself goes astray)
for (const mut of ['fwdM', 'fwdW', 'bypass', 'stall', 'flush']) {
  const s = run('pipeline_hazards', { mut: { [mut]: false } }, 100000);
  const res = s.finished ? `FAIL test ${s.simCode >>> 1}` : 'TIMEOUT';
  check(`mutation ${mut} is detected (${res})`, !(s.finished && s.simCode === 1), true);
}

// 5. Fault injection in the accelerator is caught by the self-check
const bad = run('can_crc_demo', { bpc: 4, uartDiv: 8, crcPoly: 0x4589 });
check('faulty accelerator reported', /RESULT: FAIL/.test(bad.uartText) && bad.gpioOut === 1, true);

// 6. Reference model known answer
let kat = 0;
for (const ch of '123456789') kat = M.crc15Bits(kat, ch.charCodeAt(0), 8);
check('CRC-15/CAN("123456789")', kat, 0x059e);

// 7. Speed of the model
const t0 = process.hrtime.bigint();
const big = run('can_crc_demo', { bpc: 4, uartDiv: 434 });
const sec = Number(process.hrtime.bigint() - t0) / 1e9;
console.log(`info  real-baud run: ${big.cycle} cycles in ${sec.toFixed(2)} s (${(big.cycle / sec / 1e6).toFixed(1)} M cycles/s)`);

console.log(failed ? `\n${failed} check(s) failed` : '\nall checks passed');
process.exit(failed ? 1 : 0);
