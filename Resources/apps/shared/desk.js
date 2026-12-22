// The channel between built-in apps and PocketDesk. Every call returns a promise.
'use strict';
window.desk = {
  handlers: {},
  call(method, args = {}) { return window.webkit.messageHandlers.desk.postMessage({ method, args }); },
  on(name, fn) { (this.handlers[name] = this.handlers[name] || []).push(fn); },
  emit(name, data) { for (const fn of this.handlers[name] || []) fn(data); },
  toast(text) { return this.call('toast', { text }); },
  confirm(title, message, ok) { return this.call('ui.confirm', { title, message, ok }); },
  prompt(title, value, ok) { return this.call('ui.prompt', { title, value, ok }); },
  async load(key, fallback) {
    const s = await this.call('store.get', { key });
    try { return s == null ? fallback : JSON.parse(s); } catch (e) { return fallback; }
  },
  save(key, value) { return this.call('store.set', { key, value: JSON.stringify(value) }); },
  theme(p) {
    document.documentElement.dataset.theme = p.dark ? 'dark' : 'light';
    document.documentElement.style.setProperty('--accent', p.accent);
  },
  /// Runs `start` with the current settings. PocketDesk holds back what is typed until that is done.
  async ready(start) {
    this.on('prefs', (p) => this.theme(p));
    const p = await this.call('ready');
    this.theme(p);
    try { await start(p); } finally { this.call('started'); }
  },
  // Shows why something failed instead of failing silently.
  async attempt(promise) { try { return await promise; } catch (e) { this.toast(String((e && e.message) || e)); return undefined; } },
};
window.$ = (s) => document.querySelector(s);
window.el = (tag, props = {}, ...kids) => {
  const n = Object.assign(document.createElement(tag), props);
  n.append(...kids.filter((k) => k != null));
  return n;
};
