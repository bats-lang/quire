export const lasting = (ms) => new Promise((resolve) => { setTimeout(() => { resolve(); }, ms); });
await lasting(600);
