/**
 * The pages the stall watch's tests keep busy or hang, shared with `main-thread-sleeps.js`, which measures what `busyRenderers` judges of them on real Chrome
 * (quire#1493, keyword: main thread sleeps), so the pages measured are the pages tested.
 */

/** A page with an endless loop to call: `spinForever` counts its turns (`turns += 1`), past 2^31 when it runs long enough. */
export const LOOPS = `<!doctype html><title>Endless loops</title><script>
function spinForever() { let turns = 0; for (;;) { turns += 1; } }
function spinForeverAnnounced() { console.log('spinning'); spinForever(); }
</script>`;

/** The loop of LOOPS, started where a test starts it. */
export const SPIN_FOREVER = 'setTimeout(spinForever, 0)';

/** The page a synchronous task keeps busy (BUSY_FOR_12_S), and an idle page beside it. */
export const BUSY_PAGE = '<!doctype html><title>Busy</title>';
export const IDLE_PAGE = '<!doctype html><title>Idle</title><p>Idle</p>';

/** A synchronous task that ends by itself after 12 s (heavy layout, a loaded runner). */
export const BUSY_FOR_12_S = 'setTimeout(() => { const end = Date.now() + 12000; while (Date.now() < end); }, 0)';

/** The page of evidence.spec.js's script spin, and its loop: an empty `for (;;)`, which allocates nothing and counts nothing. */
export const EMPTY_LOOP_PAGE = '<!doctype html><p>spin</p>';
export const EMPTY_LOOP = 'setTimeout(function spinForeverForEvidence() { for (;;) {} }, 0)';

/** The page the specs hang (their `hangPage`), and its hang: a synchronous request to the server at `port` on 127.0.0.1, which never answers. */
export const HUNG_PAGE = '<!doctype html><title>Hung</title><p>Hung</p>';
export const hungRequest = (port) => `setTimeout(() => { const request = new XMLHttpRequest(); request.open('GET', 'http://127.0.0.1:${port}/never', false); request.send(); }, 0)`;

/** The same request asked again for as long as the server at `port` answers `again`: script that ends only when the server says so, so a pause the debugger asked for is taken in it (keyword: input apart from the pause). */
export const heldUntilOver = (port) => `setTimeout(() => { let answer; do { const request = new XMLHttpRequest(); request.open('GET', 'http://127.0.0.1:${port}/held', false); request.send(); answer = request.responseText; } while (answer === 'again'); }, 0)`;

/** A page drawn green, and a promise chain that never ends: every answer is a microtask, so the page takes no task and draws no frame (quire#1523). */
export const GREEN_PAGE = '<!doctype html><title>Green</title><body style="background: green">';
export const ENDLESS_ANSWERS = 'setTimeout(() => { const next = () => Promise.resolve().then(next); next(); }, 0)';
