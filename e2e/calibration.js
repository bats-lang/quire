/**
 * A fixed piece of work in the page, timed (quire#1422): a script loop and a wasm loop that no app code is in. A renderer whose app ran 2.4 times
 * slower than the others' (the opening of ten thousand paragraphs, 3.6 s against 1.4 s in one job) is either slow for everything it runs (these two
 * are slow too: the process or the machine) or slow for the app's module only (these are at the usual speed: the app's tier or its work); the
 * test logs both beside its opening. The wasm module is made in the page the way the app's is (bytes, `WebAssembly.instantiate`), so it takes the
 * tier the app's takes in the same page (a watch that holds a page's wasm in its debugging tier holds this one too).
 */

// a module of one function, export `f(n)`: a loop of n rounds of arithmetic on a local
export const LOOP_MODULE = [0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00, 0x01, 0x06, 0x01, 0x60, 0x01, 0x7f, 0x01, 0x7f, 0x03, 0x02, 0x01, 0x00, 0x07, 0x05, 0x01, 0x01, 0x66, 0x00, 0x00,
  0x0a, 0x2e, 0x01, 0x2c, 0x01, 0x02, 0x7f, 0x02, 0x40, 0x03, 0x40, 0x20, 0x02, 0x20, 0x00, 0x4e, 0x0d, 0x01, 0x20, 0x01, 0x41, 0x1f, 0x6c, 0x20, 0x02, 0x6a,
  0x20, 0x01, 0x41, 0x03, 0x76, 0x73, 0x21, 0x01, 0x20, 0x02, 0x41, 0x01, 0x6a, 0x21, 0x02, 0x0c, 0x00, 0x0b, 0x0b, 0x20, 0x01, 0x0b];

export const CALIBRATION_ROUNDS = 20;
export const CALIBRATION_STEPS = 1000000;

/** { scriptMs, wasmMs, wasmFirstMs } in the page: CALIBRATION_ROUNDS rounds of CALIBRATION_STEPS steps of each (the first wasm round alone is `wasmFirstMs`). */
export function calibrate(page) {
  return page.evaluate(async ({ bytes, rounds, steps }) => {
    const scriptLoop = (n) => { let sum = 0; for (let i = 0; i < n; i += 1) sum = (Math.imul(sum, 31) + i) ^ (sum >> 3); return sum; };
    let began = performance.now();
    let sum = 0;
    for (let round = 0; round < rounds; round += 1) sum = (sum + scriptLoop(steps)) | 0;
    const scriptMs = performance.now() - began;
    const { instance } = await WebAssembly.instantiate(new Uint8Array(bytes), {});
    began = performance.now();
    sum = (sum + instance.exports.f(steps)) | 0;
    const wasmFirstMs = performance.now() - began;
    began = performance.now();
    for (let round = 1; round < rounds; round += 1) sum = (sum + instance.exports.f(steps)) | 0;
    const wasmMs = performance.now() - began + wasmFirstMs;
    return { scriptMs: Math.round(scriptMs), wasmMs: Math.round(wasmMs), wasmFirstMs: Math.round(wasmFirstMs), checksum: sum };
  }, { bytes: LOOP_MODULE, rounds: CALIBRATION_ROUNDS, steps: CALIBRATION_STEPS });
}
