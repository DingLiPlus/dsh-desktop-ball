import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const harness = resolve(root, 'test', 'dock-harness.ps1');
const powershell = process.env.DSH_BALL_POWERSHELL || 'powershell.exe';
// Dock geometry lives in a Windows PowerShell harness; skip the suite on
// non-Windows CI runners where powershell.exe does not exist.
const winOnly = process.platform === 'win32' ? { } : { skip: 'dock geometry needs Windows PowerShell' };

function call(mode, data) {
  const result = spawnSync(powershell, ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', harness, '-Mode', mode, '-Data', JSON.stringify(data)], { encoding: 'utf8', timeout: 15000 });
  assert.equal(result.status, 0, result.stderr || result.stdout);
  return JSON.parse(result.stdout.trim());
}
function callBatch(ops) {
  return call('batch', ops);
}

const near = (actual, expected) => assert.ok(Math.abs(actual - expected) < 0.001, `${actual} != ${expected}`);
const wide = { left: 0, top: 0, right: 1920, bottom: 1080 };
const leftMonitor = { left: -1920, top: 40, right: 0, bottom: 1120 };

test('dock side names normalize to a small canonical vocabulary', winOnly, () => {
  const cases = [
    ['', ''], ['left', 'left'], [' RIGHT ', 'right'], ['top', 'top'], ['bottom', 'bottom'],
    ['bottom+right', 'right+bottom'], ['TOP+LEFT', 'left+top'], ['right+bottom', 'right+bottom'],
    ['left+right', ''], ['top+bottom', ''], ['left+left', ''], ['middle', ''], ['left+bogus', ''], ['left+top+bottom', ''],
  ];
  const results = callBatch(cases.map(([side]) => ({ mode: 'normalize', side })));
  cases.forEach(([input, expected], index) => assert.equal(results[index].side, expected, input));
});

test('magnet range scales gently with ball diameter and has release hysteresis', winOnly, () => {
  const cases = [[48, false, 45.6], [50, false, 47.5], [96, false, 91.2], [30, false, 44], [48, true, 63.6]];
  const results = callBatch(cases.map(([size, sticky]) => ({ mode: 'threshold', size, sticky })));
  cases.forEach(([, , expected], index) => near(results[index].value, expected));
});

test('free-ball panel placement uses the ball monitor and flips before crossing its edge', winOnly, () => {
  const base = { mode: 'panelleft', cardWidth: 352, gap: 10, margin: 8 };
  const results = callBatch([
    // Right edge of a left-side secondary monitor: right would cross into primary.
    { ...base, leftEdge: -113, rightEdge: -53, centerX: -83, workLeft: -1920, workRight: 0 },
    // Left side of primary: the card opens right; right side opens left.
    { ...base, leftEdge: 20, rightEdge: 80, centerX: 50, workLeft: 0, workRight: 1920 },
    { ...base, leftEdge: 1830, rightEdge: 1890, centerX: 1860, workLeft: 0, workRight: 1920 },
    // Center of the primary monitor prefers the right side.
    { ...base, leftEdge: 800, rightEdge: 860, centerX: 830, workLeft: 0, workRight: 1920 },
  ]);
  near(results[0].value, -475);
  near(results[1].value, 90);
  near(results[2].value, 1468);
  near(results[3].value, 870);
  assert.ok(results[0].value >= -1920 + 8 && results[0].value + 352 <= 0 - 8);
});

test('magnetic hit detects each side from the visible contour, not the transparent window margin', winOnly, () => {
  const cases = [[68, 500, 'left'], [90, 500, ''], [1876, 500, 'right'], [1840, 500, ''], [800, 68, 'top'], [800, 1036, 'bottom']];
  const results = callBatch(cases.map(([centerX, centerY]) => ({ mode: 'hit', centerX, centerY, size: 48, threshold: 45, work: wide })));
  cases.forEach(([, , expected], index) => assert.equal(results[index].side, expected));
});

test('corners combine two sides and bleed across a monitor work-area boundary', winOnly, () => {
  const cases = [
    [68, 1038, wide, 'left+bottom'], [1876, 40, wide, 'right+top'],
    [-28, 500, leftMonitor, 'right'], [-1900, 500, leftMonitor, 'left'],
  ];
  const results = callBatch(cases.map(([centerX, centerY, work]) => ({ mode: 'hit', centerX, centerY, work, size: 48, threshold: 45 })));
  cases.forEach(([, , , expected], index) => assert.equal(results[index].side, expected));
});

test('docking pins the visible contour to left, right, top and bottom with a four-DIP breathing gap', winOnly, () => {
  const base = { centerX: 960, centerY: 540, size: 48, windowSize: 96, work: wide, gap: 4 };
  const [left, right, top, bottom] = callBatch(['left', 'right', 'top', 'bottom'].map((side) => ({ ...base, mode: 'position', side })));
  near(left.x, -20); near(left.y, 492);
  near(right.x, 1844); near(right.y, 492);
  near(top.x, 912); near(top.y, -20);
  near(bottom.x, 912); near(bottom.y, 1004);
});

test('corner docks pin both axes and the free axis stays on the monitor work area', winOnly, () => {
  const base = { centerY: 540, size: 48, windowSize: 96, work: wide, gap: 4 };
  const [bottomRight, topLeft, rightLow] = callBatch([
    { ...base, mode: 'position', centerX: 1900, side: 'bottom+right' },
    { ...base, mode: 'position', centerX: -2000, side: 'left+top' },
    { ...base, mode: 'position', centerX: 1876, centerY: 2000, side: 'right' },
  ]);
  near(bottomRight.x, 1844); near(bottomRight.y, 1004); assert.equal(bottomRight.side, 'right+bottom');
  near(topLeft.x, -20); near(topLeft.y, -20);
  near(rightLow.x, 1844); near(rightLow.y, 1004);
});

test('saved dock geometry can be recomputed on the secondary monitor and after size changes', winOnly, () => {
  const base = { centerX: -100, centerY: 500, size: 48, windowSize: 96, work: leftMonitor, gap: 4 };
  const [right, larger, unknown] = callBatch([
    { ...base, mode: 'position', side: 'right' },
    { ...base, mode: 'position', centerX: -24, size: 96, windowSize: 168, side: 'right' },
    { ...base, mode: 'position', side: 'unknown' },
  ]);
  near(right.x, -76); near(right.y, 452);
  near(larger.x, -136); near(larger.y, 416);
  assert.equal(unknown, null);
});

test('ghost badge hover target covers the badge and a small forgiving margin', winOnly, () => {
  const bounds = { left: 2002, top: 1100, width: 28, height: 26.3 };
  const cases = [
    [2016, 1113.15, bounds, 4, true],
    [2002, 1100, bounds, 4, true],
    [1998.1, 1113, bounds, 4, true],
    [1997.9, 1113, bounds, 4, false],
    [2034, 1130.3, bounds, 4, true],
    [2034.1, 1113, bounds, 4, false],
    [2016, 1113, null, 4, false],
    [1998.1, 1113, bounds, 0, false],
  ];
  const results = callBatch(cases.map(([x, y, b, inflate]) => ({ mode: 'badge', x, y, bounds: b, inflate })));
  cases.forEach(([, , , , expected], index) => assert.equal(results[index].hit, expected, `case ${index}`));
});

test('top edge can carry the rail; corners pick the nearer edge and bottom stays free', winOnly, () => {
  const cases = [
    [{ xSide: '', ySide: 'top', topGap: 12 }, 'top'],
    [{ xSide: 'right', ySide: 'bottom', rightGap: 5 }, 'right'],
    [{ xSide: 'left', ySide: 'top', leftGap: 20, topGap: 10 }, 'top'],
    [{ xSide: 'right', ySide: 'top', rightGap: 5, topGap: 30 }, 'right'],
    [{ xSide: '', ySide: 'bottom', bottomGap: 3 }, ''],
    [null, ''],
  ];
  const results = callBatch(cases.map(([hit]) => ({ mode: 'railside', hit })));
  cases.forEach(([, expected], index) => assert.equal(results[index].side, expected, `case ${index}`));
});
