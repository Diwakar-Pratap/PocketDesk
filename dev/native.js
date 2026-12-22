// Stands in for WebPane.swift, so input.js and page.js can be checked in an ordinary browser.
(() => {
  const isTop = window === window.top;
  const toTop = (m) => window.top.postMessage(m, '*');
  window.told = []; // What the page told the app.
  window.webkit = { messageHandlers: {
    pdInput: { postMessage: (m) => toTop({ claimed: m }) },
    pdPage: { postMessage: (m) => (isTop ? window.told.push(m) : toTop({ told: m })) },
  } };
  // Frames run what the top page sends them: input, or a question about their contents.
  window.addEventListener('message', async (e) => {
    const d = e.data;
    if (!d || typeof d !== 'object') return;
    if (d.exec) toTop({ n: d.n, answer: await window.__pd.run(d.exec) });
    if (d.ask) toTop({ n: d.n, answer: String((0, eval)(d.ask)) });
    if (!isTop) return;
    if (d.told) window.told.push(d.told);
    if (d.claimed) (waiting[d.claimed.claim] || (() => {}))({ id: d.claimed.id, source: e.source });
    if (d.n && 'answer' in d) answers[d.n](d.answer);
  });
  const waiting = {}, answers = {};
  let n = 0, over = [], last = null;
  const talk = (source, m) => new Promise((done) => { answers[++n] = done; source.postMessage({ ...m, n }, '*'); });
  window.ask = (source, code) => talk(source, { ask: code });
  window.send = async (e) => {
    const path = [];
    let r = JSON.parse(await window.__pd.run(e));
    while (r.frame) {
      const f = await new Promise((done) => { waiting[r.frame] = done; });
      path.push(f);
      if (r.nx !== undefined) e = { ...e, nx: r.nx, ny: r.ny };
      r = JSON.parse(await talk(f.source, { exec: e }));
    }
    if (e.t === 'up') last = path.at(-1);
    if (e.t === 'move' || e.t === 'leave') {
      for (const f of over) if (!path.some((p) => p.id === f.id)) await talk(f.source, { exec: { t: 'leave' } });
      over = path;
    }
    if (r.error) window.failures.push(`${e.t}: ${r.error}`);
    return r;
  };
  window.failures = [];
  window.reply = (e) => (last ? talk(last.source, { exec: e }) : window.__pd.run(e));
})();
