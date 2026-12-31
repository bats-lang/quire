/**
 * Waiting for the page to be still without waiting a time (quire#985, keyword:
 * quiet). A step that "lets the app settle" waits for an event: the app's own
 * short timers (a debounce, the recount of a chapter's pages every 250 ms) have
 * all fired and none is set, the requests the page made have ended, the writes the app
 * started are kept (`writesDone`). The timers and the requests are
 * kept from the first moment a page of the context exists, so nothing a step
 * began is missed, and what is asked is a state that holds, not a duration.
 *
 * Under a fake clock (`page.clock.install()`) the page's timers are the clock's:
 * the test runs them (`page.clock.runFor`, `settled` and `rested` of
 * e2e/relaunch.js), and `timersDrained` is then true at once.
 */

/** Wraps setTimeout and clearTimeout in every page of the context, before its scripts run, and keeps the delay of
    each timer set and not yet fired or cleared (window.__timersLive(limit) counts those under limit ms). The callback
    is called as it was: the timer leaves the set as it fires, before the callback runs, so a callback that sets the
    next timer (a chain) leaves the set empty only when the chain ends. */
export async function trackTimers(context) {
  await context.addInitScript(() => {
    const live = new Map();
    const set = window.setTimeout;
    const clear = window.clearTimeout;
    window.setTimeout = function (callback, delay, ...rest) {
      const wrapped = typeof callback === 'function'
        ? function (...given) { live.delete(id); return callback.apply(this, given); }
        : callback;
      const id = set.call(window, wrapped, delay, ...rest);
      live.set(id, Number(delay) || 0);
      return id;
    };
    window.clearTimeout = function (id) { live.delete(id); return clear.call(window, id); };
    Object.defineProperty(window, '__timerDelays', { value: () => [...live.values()] });
    Object.defineProperty(window, '__timersLive', {
      value: limit => [...live.values()].filter(delay => delay < limit).length,
    });
  });
}

/** The longest chain of the app's short timers (`_settle`: 12 x 250 ms) with room for the debounces it is followed by */
const SHORT_TIMERS_MS = 3500;

/** The timers of the app that are due in under `limit` ms are none: a debounce has fired, a chain of re-counts
    has ended. The timers of a moment of the app's own (a toast's 2 s, the back button's 10 s) are not looked at. */
export async function timersDrained(page, { limit = 1000, timeout = 30000 } = {}) {
  // under a fake clock the app's timers are the clock's, not the real ones this file wraps (the only real timers
  // are the clock's own): they fire when the test runs the clock, which is run over the span every short timer
  // of the app is due in, the recount's chain (12 x 250 ms, `_settle` of src/reader.bats) the longest, and the
  // network and IndexedDB, which are not the clock's, are left alone
  if (await page.evaluate(() => globalThis.__pwClock !== undefined)) {
    await page.clock.runFor(SHORT_TIMERS_MS);
    return;
  }
  await page.waitForFunction(bound => {
    if (typeof window.__timersLive !== 'function') throw new Error('the page\'s timers are not tracked (trackTimers of e2e/quiet.js)');
    return window.__timersLive(bound) === 0;
  }, limit, { timeout, polling: 'raf' });
}

/** Both of the above for a context a spec makes itself (the test's own context has them from the fixture) */
export async function observe(context) {
  await trackTimers(context);
  trackRequests(context);
}

const inFlight = new WeakMap();

/** Keeps the requests of every page of the context that are begun and not ended (a response, a failure). */
export function trackRequests(context) {
  const watch = page => {
    if (inFlight.has(page)) return;
    const open = new Set();
    inFlight.set(page, open);
    page.on('request', request => open.add(request));
    page.on('requestfinished', request => open.delete(request));
    page.on('requestfailed', request => open.delete(request));
    // a document that is gone takes its requests with it: one that was held (a route that never answers) is
    // neither finished nor failed after the page goes elsewhere, and would be waited for to the limit. The
    // navigation request of the new document is kept; it is begun before the frame commits.
    page.on('framenavigated', frame => {
      if (frame !== page.mainFrame()) return;
      for (const request of open) if (!request.isNavigationRequest()) open.delete(request);
    });
  };
  context.on('page', watch);
  for (const page of context.pages()) watch(page);
}

/** Resolves when the page has no request begun and not ended: each one is waited for to be answered and its body
    read (a request that fails ends too). A request that is never answered is the test's limit. */
export async function requestsDone(page, { timeout = 30000 } = {}) {
  const open = inFlight.get(page);
  if (!open) throw new Error('requestsDone: the page\'s context is not tracked (trackRequests of e2e/quiet.js)');
  const deadline = Date.now() + timeout;
  while (open.size > 0) {
    const remaining = deadline - Date.now();
    // the limit is the test's budget (it is no part of what is waited for)
    let limit;
    const over = new Promise(done => { limit = setTimeout(() => { done('over'); }, Math.max(remaining, 0)); });
    const ended = await Promise.race([over, ...[...open].map(async request => {
      const response = await request.response().catch(() => null);
      if (response) await response.finished().catch(() => null);
    })]);
    clearTimeout(limit);
    if (ended === 'over') throw new Error(`requests still open after ${timeout} ms: ${[...open].map(request => request.url()).join(', ')}`);
    // the events that take a request out of the set are delivered on the event loop's next turns
    await new Promise(next => setImmediate(next));
  }
}

/** The calls of the device's files not answered yet, whichever stand-in plays them (fixtures.js's deviceFiles, sync-stores.js's
    capacitorPlayed), an init script each of them installs: a page has one count, the last installed, which the stand-ins look up at
    each call. window.__deviceFilesCounted(answer) counts a call until its answer settles, window.__deviceFilesRested() resolves
    when none is open, looked at a task after an answer, when a chain has made its next call, and window.__deviceFilesTell(go)
    calls go in a task of its own (quire#1523) */
export function deviceCalls() {
  const messages = new MessageChannel(), told = [];
  messages.port1.onmessage = () => told.shift()();
  const tell = go => { told.push(go); messages.port2.postMessage(null); };
  let open = 0;
  const resting = [];
  const look = () => { if (!open) for (const go of resting.splice(0)) go(); };
  window.__deviceFilesTell = tell;
  window.__deviceFilesCounted = answer => { open += 1; return answer.finally(() => { open -= 1; if (resting.length) tell(look); }); };
  window.__deviceFilesRested = () => new Promise(resolve => { resting.push(resolve); tell(look); });
}

/** Waits until every write the app has started has reached what keeps it:
    IndexedDB (a read-write transaction on a store completes only after
    every one created before it), and in the app the device's files (a chain
    of calls has none open, `deviceCalls`, quire#1523) */
export async function writesDone(page) {
  await page.evaluate(async () => {
    for (const { name } of await indexedDB.databases()) {
      await new Promise((resolve, reject) => {
        const request = indexedDB.open(name);
        request.onerror = () => reject(request.error);
        request.onsuccess = () => {
          const db = request.result;
          const stores = [...db.objectStoreNames];
          if (!stores.length) { db.close(); resolve(); return; }
          const tx = db.transaction(stores, 'readwrite');
          tx.oncomplete = () => { db.close(); resolve(); };
          tx.onerror = () => { db.close(); reject(tx.error); };
        };
      });
    }
    // a context in which no stand-in plays the device's files (a browser's, which a spec makes) has no call to count
    if (window.__deviceFilesRested) await window.__deviceFilesRested();
  });
}

/** Holds the browser's decompression of each text that has one of the marks, at the mark, until it is let go: a load is kept under way
    for as long as a test needs it, whatever the machine's speed (quire#1538, keyword: load-superseded). held waits until the text with
    the mark is being read, letGo lets it be read to its end and waits for that and for the app's short timers, and delivered waits the same
    way until the text has been read to its end that many times: the app reads a style sheet twice, for its imports and then to add it. */
export async function holdTexts(page, marks) {
  await page.evaluate(marks => {
    const Real = window.DecompressionStream;
    window.heldTexts = Object.fromEntries(marks.map(mark => {
      const text = { held: false, ends: 0 };
      text.gate = new Promise(resolve => { text.letGo = resolve; });
      return [mark, text];
    }));
    window.DecompressionStream = function (format) {
      const real = new Real(format);
      let text = null;
      const pass = new TransformStream({
        async transform(chunk, controller) {
          const read = new TextDecoder().decode(chunk);
          const mark = marks.find(mark => read.includes(mark));
          if (mark) { text = window.heldTexts[mark]; text.held = true; await text.gate; }
          controller.enqueue(chunk);
        },
        flush() { if (text) text.ends++; },
      });
      return { writable: real.writable, readable: real.readable.pipeThrough(pass) };
    };
  }, marks);
  const delivered = async (mark, times) => {
    await page.waitForFunction(([mark, times]) => window.heldTexts[mark].ends >= times, [mark, times], { polling: 'raf' });
    // the text's end is delivered to the app by promise reactions of the page (a Response's arrayBuffer, then the callback into the app, whose
    // chain runs on at once): they are all run before a task that is begun after them, so a load that ends with the text has ended its own chain
    // when this one is answered, as far as the app's short timers, which timersDrained waits for (keyword: letgo-delivered, quire#1573)
    await page.evaluate(() => new Promise(resolve => {
      const channel = new MessageChannel();
      channel.port1.onmessage = () => resolve();
      channel.port2.postMessage(null);
    }));
    await timersDrained(page);
  };
  return {
    held: mark => page.waitForFunction(mark => window.heldTexts[mark].held, mark, { polling: 'raf' }),
    delivered,
    letGo: async mark => {
      await page.evaluate(mark => window.heldTexts[mark].letGo(), mark);
      await delivered(mark, 1);
    },
  };
}

/** Damaged data is held once the browser finds it cannot be read, and the app is told after window.damaged.release(): run in the page, by
    page.addInitScript before the app starts, or by page.evaluate for what is read from then on, before holdTexts */
export function holdDamaged() {
  const Real = window.DecompressionStream;
  window.damaged = { held: 0 };
  const gate = new Promise(resolve => { window.damaged.release = resolve; });
  window.DecompressionStream = function (format) {
    const real = new Real(format);
    const reader = real.readable.getReader();
    const readable = new ReadableStream({ async pull(controller) {
      const { done, value } = await reader.read().catch(async error => {
        window.damaged.held++;
        await gate;
        throw error;
      });
      if (done) controller.close();
      else controller.enqueue(value);
    } });
    return { writable: real.writable, readable };
  };
}

/** A style sheet holdTexts can hold by its mark: the head of a chapter that links it, and the file for the book's extraFiles (deflated, as a chapter is) */
export const markedSheet = (name, mark) => ({
  head: `<link rel="stylesheet" type="text/css" href="${name}"/>`,
  file: { name, mediaType: 'text/css', data: Buffer.from(`/* ${mark} */ p { color: #123456; }\n`.repeat(5)) },
});

/** Holds the slices of a chapter that follow the one shown: each waits for a timer of no delay (_slice_step of src/reader.bats). The page's
    other timers run, so the book can be left and opened again meanwhile; `window.letSlicesGo()` ends the hold */
export async function holdSlices(page) {
  await page.evaluate(() => {
    const set = window.setTimeout;
    window.heldSlices = [];
    window.setTimeout = function (callback, delay, ...given) {
      if (delay === 0) { window.heldSlices.push(() => callback(...given)); return 0; }
      return set.call(window, callback, delay, ...given);
    };
    window.letSlicesGo = () => {
      window.setTimeout = set;
      for (const slice of window.heldSlices.splice(0)) slice();
    };
  });
}

/** Holds the answer of the page's first read, from now on, of a stored book's record, until it is let go (quire#1541, keyword:
    load-superseded): 'file' its EPUB, 'outside' the copy its styles are read from, 'annotations' its highlights. In the app the read is
    the device's file, in a browser IndexedDB's. held waits until the read is asked for; letGo answers it, as if no such file were kept
    with gone, and waits for the app's short timers. Later reads answer at once. */
export async function holdStored(page, what, { gone = false } = {}) {
  await page.evaluate(([what, gone]) => {
    const [folder, store, begins] = { file: ['store', 'kv', 'b'], outside: ['outside', 'files', 'b'], annotations: ['store', 'kv', 'annotations(/|%2F)'] }[what];
    const isKey = key => new RegExp(`^${begins}[0-9a-f]{14}$`).test(key);
    const read = (window.heldStored ??= {})[what] = { held: false, letGo: null };
    const hold = answer => { read.held = true; read.letGo = answer; };
    window.__deviceFilesHold = (go, { path }) => {
      const [at, key] = String(path).split('/');
      if (read.held || at !== folder || !isKey(key)) go();
      else hold(() => { if (gone) window.__deviceFiles.delete(path); go(); });
    };
    const get = IDBObjectStore.prototype.get;
    IDBObjectStore.prototype.get = function (key) {
      const request = get.call(this, key);
      if (read.held || this.name !== store || !isKey(key)) return request;
      const own = Object.getOwnPropertyDescriptor(IDBRequest.prototype, 'onsuccess');
      if (gone) Object.defineProperty(request, 'result', { value: undefined });
      Object.defineProperty(request, 'onsuccess', { set(answer) { own.set.call(request, event => hold(() => answer.call(request, event))); } });
      return request;
    };
  }, [what, gone]);
  return {
    held: () => page.waitForFunction(what => window.heldStored[what].held, what, { polling: 'raf' }),
    letGo: async () => {
      await page.evaluate(what => window.heldStored[what].letGo(), what);
      await timersDrained(page);
    },
  };
}
