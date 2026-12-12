await new Promise((resolve) => { waiters.push(resolve); limit = setTimeout(() => { resolve(); }, remaining); });
clearTimeout(limit);
