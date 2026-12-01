export const lasting = (ms) => new Promise((resolve) => { setTimeout(() => { resolve(); }, ms); });
