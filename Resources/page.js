// Runs inside each web page. Makes sites treat this as a desktop browser with a mouse, and lets their
// full-screen buttons fill the monitor.
(() => {
  'use strict';
  const PD = 77777; // pointerId used by input.js
  const def = (o, k, v) => { try { Object.defineProperty(o, k, { configurable: true, ...v }); } catch (e) {} };
  const inFrame = window !== window.top;
  const app = (msg) => { try { window.webkit.messageHandlers.pdPage.postMessage(msg); } catch (e) {} };

  def(Navigator.prototype, 'maxTouchPoints', { get: () => 0 });
  def(Document.prototype, 'hasFocus', { value: () => true, writable: true });

  // input.js then sends the events that iOS leaves out for windows on the monitor.
  for (const P of [HTMLElement.prototype, SVGElement.prototype]) {
    for (const n of ['focus', 'blur']) {
      const native = P[n];
      P[n] = function (options) { native.call(this, options); document.dispatchEvent(new CustomEvent('__pdfocus')); };
    }
  }

  // input.js makes the same change to style sheets.
  const mm = window.matchMedia;
  window.matchMedia = function (q) {
    const s = String(q)
      .replace(/\((any-)?hover:\s*hover\)|\((any-)?hover\)/g, '(min-width: 0px)').replace(/\((any-)?hover:\s*none\)/g, '(max-width: 0px)')
      .replace(/\((any-)?pointer:\s*fine\)/g, '(min-width: 0px)').replace(/\((any-)?pointer:\s*(coarse|none)\)/g, '(max-width: 0px)');
    return mm.call(window, s);
  };

  // Capturing a pointer that input.js made up would throw, so it is tracked here instead.
  const captured = new WeakSet();
  const E = Element.prototype;
  const set = E.setPointerCapture, rel = E.releasePointerCapture, has = E.hasPointerCapture;
  E.setPointerCapture = function (id) {
    if (id !== PD) return set.call(this, id);
    captured.add(this);
    this.dispatchEvent(new CustomEvent('__pdcapture', { bubbles: true, composed: true }));
  };
  E.releasePointerCapture = function (id) {
    if (id !== PD) return rel.call(this, id);
    captured.delete(this);
    this.dispatchEvent(new CustomEvent('__pdrelease', { bubbles: true, composed: true }));
  };
  E.hasPointerCapture = function (id) { return id === PD ? captured.has(this) : has.call(this, id); };

  // An iPhone plays a video full screen, on the phone, unless it is marked like this. Desktop sites don't mark theirs.
  const inline = (v) => { if (v && v.localName === 'video' && !v.hasAttribute('playsinline')) v.setAttribute('playsinline', ''); };
  const M = HTMLMediaElement.prototype, play = M.play;
  M.play = function () { inline(this); return play.call(this); };
  window.addEventListener('loadstart', (e) => inline(e.target), true);
  document.addEventListener('DOMContentLoaded', () => document.querySelectorAll('video').forEach(inline));

  // Before iOS 18.4 the app can't bring the file picker to the phone, and iOS would open it on the monitor, out of reach.
  if (window.__pdNoUpload) {
    const click = HTMLInputElement.prototype.click;
    HTMLInputElement.prototype.click = function () { if (this.type === 'file') app({ upload: false }); else click.call(this); };
    window.addEventListener('click', (e) => { const t = e.composedPath()[0]; if (t.localName === 'input' && t.type === 'file') { e.preventDefault(); app({ upload: false }); } }, true);
  }

  // Full screen: iOS would put the video on the phone, so the element fills its window and the window fills the monitor.
  // Inside a frame, the frame's own page is asked to do the same with the frame.
  const ATTR = 'data-pd-fullscreen';
  const CSS = `[${ATTR}]{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;box-sizing:border-box!important;` +
    `max-width:none!important;max-height:none!important;min-width:0!important;min-height:0!important;margin:0!important;border:0!important;z-index:2147483646!important;background:#000;transform:none!important}` +
    `video[${ATTR}]{object-fit:contain!important}`;
  let current = null, sheet = null;
  const outward = (on) => { if (inFrame) window.parent.postMessage({ __pdFullscreen: on }, '*'); else app({ fullscreen: on }); };
  const changed = (el) => {
    for (const n of ['fullscreenchange', 'webkitfullscreenchange']) (el && el.isConnected ? el : document).dispatchEvent(new Event(n, { bubbles: true, composed: true }));
    window.dispatchEvent(new Event('resize'));
  };
  function enter() {
    if (!sheet) { sheet = new CSSStyleSheet(); sheet.replaceSync(CSS); }
    const root = this.getRootNode();
    if (root.adoptedStyleSheets && !root.adoptedStyleSheets.includes(sheet)) root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
    if (current) current.removeAttribute(ATTR);
    current = this;
    if (this !== document.documentElement && this !== document.body) this.setAttribute(ATTR, '');
    outward(true);
    setTimeout(() => changed(this), 60);
    return Promise.resolve();
  }
  function leave(tell) {
    const el = current;
    if (!el) return;
    current = null;
    el.removeAttribute(ATTR);
    if (tell) outward(false);
    if (el.localName === 'iframe' && el.contentWindow) el.contentWindow.postMessage({ __pdFullscreen: false }, '*');
    setTimeout(() => changed(el), 60);
  }
  const exit = () => { leave(true); return Promise.resolve(); };
  for (const n of ['requestFullscreen', 'webkitRequestFullscreen', 'webkitRequestFullScreen']) def(E, n, { value: enter, writable: true });
  for (const n of ['webkitEnterFullscreen', 'webkitEnterFullScreen']) def(HTMLVideoElement.prototype, n, { value: enter, writable: true });
  for (const n of ['exitFullscreen', 'webkitExitFullscreen', 'webkitCancelFullScreen']) def(Document.prototype, n, { value: exit, writable: true });
  for (const n of ['fullscreenElement', 'webkitFullscreenElement', 'webkitCurrentFullScreenElement']) def(Document.prototype, n, { get: () => current });
  for (const n of ['fullscreenEnabled', 'webkitFullscreenEnabled']) def(Document.prototype, n, { get: () => true });
  document.addEventListener('__pdexitfullscreen', exit);
  window.addEventListener('message', (e) => {
    const on = e.data && typeof e.data === 'object' ? e.data.__pdFullscreen : undefined;
    if (typeof on !== 'boolean') return;
    e.stopImmediatePropagation();
    if (inFrame && e.source === window.parent) { if (!on) leave(false); return; }
    const f = [...document.querySelectorAll('iframe')].find((n) => n.contentWindow === e.source);
    if (!f) return;
    if (!on) { if (current === f) exit(); } else if (f.allowFullscreen || /fullscreen/.test(f.allow || '')) enter.call(f);
  }, true);
})();
