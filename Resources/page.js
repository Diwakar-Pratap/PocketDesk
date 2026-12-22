// Runs inside each web page. Makes sites treat this as a desktop browser with a mouse, and lets their
// full-screen buttons fill the monitor.
(() => {
  'use strict';
  const PD = 77777; // pointerId used by input.js
  const def = (o, k, v) => { try { Object.defineProperty(o, k, { configurable: true, ...v }); } catch (e) {} };

  def(Navigator.prototype, 'maxTouchPoints', { get: () => 0 });
  def(Document.prototype, 'hasFocus', { value: () => true, writable: true });

  const mm = window.matchMedia;
  window.matchMedia = function (q) {
    const s = String(q)
      .replace(/\((any-)?hover:\s*hover\)/g, '(min-width: 0px)').replace(/\((any-)?hover:\s*none\)/g, '(max-width: 0px)')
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
  document.addEventListener('__pdended', () => {}, true);

  // Full screen: iOS would put the video on the phone, so the element fills the window and the window fills the monitor.
  if (window !== window.top) return;
  const ATTR = 'data-pd-fullscreen';
  let current = null;
  const post = (on) => { try { window.webkit.messageHandlers.pdPage.postMessage({ fullscreen: on }); } catch (e) {} };
  const style = document.createElement('style');
  style.textContent = `[${ATTR}]{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;` +
    `max-width:none!important;max-height:none!important;margin:0!important;z-index:2147483646!important;background:#000;transform:none!important}` +
    `video[${ATTR}]{object-fit:contain!important}`;
  const change = (el) => {
    for (const n of ['fullscreenchange', 'webkitfullscreenchange']) (el && el.isConnected ? el : document).dispatchEvent(new Event(n, { bubbles: true, composed: true }));
    window.dispatchEvent(new Event('resize'));
  };
  const enter = function () {
    if (!style.isConnected) (document.head || document.documentElement).appendChild(style);
    if (current) current.removeAttribute(ATTR);
    current = this;
    if (this !== document.documentElement && this !== document.body) this.setAttribute(ATTR, '');
    post(true);
    setTimeout(() => change(this), 60);
    return Promise.resolve();
  };
  const exit = function () {
    const el = current;
    if (!el) return Promise.resolve();
    current = null;
    el.removeAttribute(ATTR);
    post(false);
    setTimeout(() => change(el), 60);
    return Promise.resolve();
  };
  for (const n of ['requestFullscreen', 'webkitRequestFullscreen', 'webkitRequestFullScreen']) def(E, n, { value: enter, writable: true });
  for (const n of ['webkitEnterFullscreen', 'webkitEnterFullScreen']) def(HTMLVideoElement.prototype, n, { value: enter, writable: true });
  for (const n of ['exitFullscreen', 'webkitExitFullscreen', 'webkitCancelFullScreen']) def(Document.prototype, n, { value: exit, writable: true });
  for (const n of ['fullscreenElement', 'webkitFullscreenElement', 'webkitCurrentFullScreenElement']) def(Document.prototype, n, { get: () => current });
  for (const n of ['fullscreenEnabled', 'webkitFullscreenEnabled']) def(Document.prototype, n, { get: () => true });
  document.addEventListener('__pdexitfullscreen', exit);
})();
