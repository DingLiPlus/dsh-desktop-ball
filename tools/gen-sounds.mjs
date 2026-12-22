// Regenerate the plugin's bundled notification sounds as 16-bit PCM mono WAVs.
// Usage: node tools/gen-sounds.mjs   (writes assets/sounds/*.wav)
//
// Every sound is built with a short raised-cosine attack and a generous
// release ramp down to exact silence, so neither the first nor the last
// sample can produce an audible click or a chopped-off tail.
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const RATE = 44100;
const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const OUT = join(ROOT, 'assets', 'sounds');
const TAU = 2 * Math.PI;

function encodeWav(samples) {
  const n = samples.length;
  const dataSize = n * 2;
  const buffer = Buffer.alloc(44 + dataSize);
  buffer.write('RIFF', 0, 'ascii');
  buffer.writeUInt32LE(36 + dataSize, 4);
  buffer.write('WAVE', 8, 'ascii');
  buffer.write('fmt ', 12, 'ascii');
  buffer.writeUInt32LE(16, 16); // fmt chunk size
  buffer.writeUInt16LE(1, 20); // PCM
  buffer.writeUInt16LE(1, 22); // mono
  buffer.writeUInt32LE(RATE, 24);
  buffer.writeUInt32LE(RATE * 2, 28); // byte rate
  buffer.writeUInt16LE(2, 32); // block align
  buffer.writeUInt16LE(16, 34); // bits per sample
  buffer.write('data', 36, 'ascii');
  buffer.writeUInt32LE(dataSize, 40);
  for (let i = 0; i < n; i += 1) {
    const v = Math.max(-1, Math.min(1, samples[i]));
    buffer.writeInt16LE(Math.round(v * 32767), 44 + i * 2);
  }
  return buffer;
}

// Smooth raised-cosine fades at both ends. Returns 0 at t=0 and at t=duration.
function edgeFade(t, duration, attack, release) {
  let env = 1;
  if (attack > 0 && t < attack) {
    const x = Math.min(1, t / attack);
    env *= 0.5 - 0.5 * Math.cos(Math.PI * x);
  }
  const tail = duration - t;
  if (release > 0 && tail < release) {
    const x = Math.max(0, tail / release);
    env *= 0.5 - 0.5 * Math.cos(Math.PI * x);
  }
  return Math.max(0, env);
}

function makeSound(seconds, sampleFn) {
  const n = Math.round(seconds * RATE);
  const out = new Float64Array(n);
  for (let i = 0; i < n; i += 1) {
    out[i] = sampleFn(i / RATE, seconds);
  }
  // Guarantee exact digital silence at both boundaries.
  out[0] = 0;
  out[n - 1] = 0;
  return encodeWav(out);
}

// "Soft" — gentle single sine with a quiet octave shimmer and a long airy tail.
function soft() {
  const D = 0.46;
  return makeSound(D, (t) => {
    const tone = Math.sin(TAU * 659.25 * t) + 0.16 * Math.sin(TAU * 1318.51 * t);
    const decay = Math.exp(-3.4 * t);
    return 0.30 * edgeFade(t, D, 0.02, 0.16) * decay * tone;
  });
}

// "Crisp" — a short bright chime that still rings out smoothly instead of stopping.
function crisp() {
  const D = 0.24;
  return makeSound(D, (t) => {
    const tone = 0.72 * Math.sin(TAU * 1567.98 * t) + 0.28 * Math.sin(TAU * 2093.0 * t);
    const decay = Math.exp(-13 * t);
    return 0.46 * edgeFade(t, D, 0.003, 0.12) * decay * tone;
  });
}

// "Ding" — a two-partial bell with a slow exponential decay and a soft release.
function ding() {
  const D = 1.12;
  return makeSound(D, (t) => {
    const tone = 0.56 * Math.sin(TAU * 880.0 * t) + 0.34 * Math.sin(TAU * 1318.51 * t) + 0.10 * Math.sin(TAU * 1760.0 * t);
    const decay = Math.exp(-3.1 * t);
    return 0.34 * edgeFade(t, D, 0.004, 0.28) * decay * tone;
  });
}

// "Alert" — two rising, individually faded beeps (A5 then B5) with clear separation.
function alert() {
  const D = 0.62;
  const beeps = [{ start: 0, freq: 783.99 }, { start: 0.24, freq: 987.77 }];
  const BE = 0.21;
  return makeSound(D, (t) => {
    let sum = 0;
    for (const beep of beeps) {
      const local = t - beep.start;
      if (local < 0 || local >= BE) continue;
      const env = edgeFade(local, BE, 0.012, 0.09) * Math.exp(-2.2 * local);
      sum += env * Math.sin(TAU * beep.freq * local);
    }
    return 0.34 * sum;
  });
}

mkdirSync(OUT, { recursive: true });
const files = {
  soft: soft(),
  crisp: crisp(),
  ding: ding(),
  alert: alert(),
};
for (const [name, buffer] of Object.entries(files)) {
  writeFileSync(join(OUT, `${name}.wav`), buffer);
  const data = buffer.subarray(44);
  const samples = data.length / 2;
  const last = buffer.readInt16LE(buffer.length - 2);
  const first = buffer.readInt16LE(44);
  let peak = 0;
  for (let i = 0; i < samples; i += 1) peak = Math.max(peak, Math.abs(buffer.readInt16LE(44 + i * 2)));
  console.log(`${name}.wav  ${(samples / RATE).toFixed(2)}s  peak=${peak}  first=${first}  last=${last}`);
}
console.log('wrote', Object.keys(files).map((n) => `${n}.wav`).join(', '), 'to', OUT);
