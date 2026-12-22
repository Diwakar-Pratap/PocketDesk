// Recreates mouse and keyboard input inside a page. It runs in its own script world, so pages can't see or call it.
//
// Frames: a page can't reach into a frame from another site, and must not be able to fake clicks there. So when input
// lands on a frame, a one-time code is posted to it; this same script inside the frame hands the code to the app over
// a channel pages don't have, and the app then sends the input to that frame directly.
(() => {
  'use strict';
  if (window.__pd) return;
  const PD = 77777;
  const native = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pdInput;
  const S = { hover: null, down: null, prevented: false, capture: null, drag: null, buttons: 0, x: 0, y: 0 };
  const TEXT = new Set(['text', 'search', 'url', 'tel', 'email', 'password', 'number', '']);
  const PICK = new Set(['date', 'time', 'datetime-local', 'month', 'week', 'color']);

  window.addEventListener('message', (e) => {
    const code = e.data && typeof e.data === 'object' && e.data.__pd;
    if (typeof code === 'string' && e.source === window.parent && window !== window.top && native) {
      e.stopImmediatePropagation();
      native.postMessage({ claim: code });
    }
  }, true);
  window.addEventListener('__pdcapture', (e) => { S.capture = e.composedPath()[0]; }, true);
  window.addEventListener('__pdrelease', () => { S.capture = null; }, true);

  const isFrame = (el) => el && (el.localName === 'iframe' || el.localName === 'frame');
  const isField = (el) => el && ((el.localName === 'input' && TEXT.has(el.type)) || el.localName === 'textarea');
  const usable = (el) => isField(el) && !el.disabled && !el.readOnly;
  const editable = (el) => usable(el) || !!(el && el.isContentEditable);

  function point(e) {
    const v = window.visualViewport;
    return v ? [e.nx * v.width + v.offsetLeft, e.ny * v.height + v.offsetTop] : [e.nx * innerWidth, e.ny * innerHeight];
  }
  function at(x, y) {
    let root = document, el = null;
    for (;;) {
      const n = root.elementFromPoint(x, y);
      if (!n || n === el) return el;
      el = n;
      if (!n.shadowRoot) return el;
      root = n.shadowRoot;
    }
  }
  function up(el) { return el.parentElement || (el.getRootNode && el.getRootNode().host) || null; }
  function closest(el, test) { for (; el; el = up(el)) if (test(el)) return el; return null; }
  function active() {
    let el = document.activeElement;
    while (el && el.shadowRoot && el.shadowRoot.activeElement) el = el.shadowRoot.activeElement;
    return el;
  }
  function relay(frame, x, y) {
    const code = Array.from(crypto.getRandomValues(new Uint32Array(4)), (n) => n.toString(36)).join('');
    const r = frame.getBoundingClientRect();
    const k = frame.offsetWidth ? r.width / frame.offsetWidth : 1;
    const out = { frame: code };
    if (x !== undefined) {
      out.nx = (x - r.left - frame.clientLeft * k) / Math.max(1, frame.clientWidth * k);
      out.ny = (y - r.top - frame.clientTop * k) / Math.max(1, frame.clientHeight * k);
    }
    frame.contentWindow.postMessage({ __pd: code }, '*');
    return out;
  }

  // ---- mouse events
  function init(x, y, e, extra) {
    const m = e.m || 0;
    return {
      bubbles: true, cancelable: true, composed: true, view: window, clientX: x, clientY: y, screenX: x, screenY: y,
      shiftKey: !!(m & 1), ctrlKey: !!(m & 2), altKey: !!(m & 4), metaKey: !!(m & 8), button: 0, buttons: S.buttons, detail: 0, ...extra,
    };
  }
  function pointerInit(i) {
    return { ...i, detail: 0, pointerId: PD, pointerType: 'mouse', isPrimary: true, width: 1, height: 1, pressure: i.buttons ? 0.5 : 0 };
  }
  const fireM = (el, type, i) => el.dispatchEvent(new MouseEvent(type, i));
  const fireP = (el, type, i) => el.dispatchEvent(new PointerEvent(type, pointerInit(i)));

  function chain(el) { const a = []; for (; el; el = up(el)) a.push(el); return a; }
  function hover(el, x, y, e) {
    const old = S.hover && S.hover.isConnected ? S.hover : null;
    if (old === el) return;
    S.hover = el;
    const was = chain(old), now = chain(el);
    const left = was.filter((n) => !now.includes(n)), entered = now.filter((n) => !was.includes(n));
    const i = init(x, y, e, { button: -1 });
    if (old) {
      fireP(old, 'pointerout', { ...i, relatedTarget: el });
      fireM(old, 'mouseout', { ...i, button: 0, relatedTarget: el });
      for (const n of left) {
        fireP(n, 'pointerleave', { ...i, bubbles: false, relatedTarget: el });
        fireM(n, 'mouseleave', { ...i, button: 0, bubbles: false, relatedTarget: el });
      }
    }
    if (el) {
      fireP(el, 'pointerover', { ...i, relatedTarget: old });
      fireM(el, 'mouseover', { ...i, button: 0, relatedTarget: old });
      for (const n of entered.reverse()) {
        fireP(n, 'pointerenter', { ...i, bubbles: false, relatedTarget: old });
        fireM(n, 'mouseenter', { ...i, button: 0, bubbles: false, relatedTarget: old });
      }
    }
    hoverCSS(left, entered);
  }

  // Only a real pointer turns on :hover, so matching rules are copied to use an attribute. Style sheets loaded from
  // another site can't be read; menus that depend on those open on click where the site supports it.
  const HOVER = 'data-pd-hover';
  let hoverReady = false;
  const seen = new WeakMap();
  function hoverCSS(left, entered) {
    if (!hoverReady) { hoverReady = true; setTimeout(copyHover, 300); setInterval(copyHover, 4000); }
    for (const n of left) if (n.hasAttribute && n.hasAttribute(HOVER)) n.removeAttribute(HOVER);
    for (const n of entered) if (n.setAttribute && n !== document.documentElement && n !== document.body) n.setAttribute(HOVER, '');
  }
  function copyHover() {
    for (const sheet of [...document.styleSheets, ...(document.adoptedStyleSheets || [])]) {
      let rules;
      try { rules = sheet.cssRules; } catch (e) { continue; }
      if (!rules || seen.get(sheet) === rules.length) continue;
      walk(sheet, rules, 0);
      seen.set(sheet, rules.length);
    }
  }
  function walk(owner, rules, depth) {
    if (rules.length > 6000 || depth > 4) return;
    for (let i = rules.length - 1; i >= 0; i--) {
      const r = rules[i];
      if (r.selectorText && r.selectorText.includes(':hover') && !r.selectorText.includes(HOVER)) {
        const next = rules[i + 1];
        const sel = r.selectorText.replace(/:hover/g, `[${HOVER}]`);
        if (next && next.selectorText === sel) continue;
        try { owner.insertRule(`${sel}{${r.style.cssText}}`, i + 1); } catch (e) {}
      } else if (r.cssRules && r.insertRule && !r.selectorText) walk(r, r.cssRules, depth + 1);
    }
  }

  function cursorFor(el) {
    if (!el) return 'arrow';
    if (isFrame(el)) return 'arrow';
    const c = getComputedStyle(el).cursor;
    if (c === 'pointer') return 'hand';
    if (c === 'text') return 'text';
    if (/^(ew|e|w|col)-resize$/.test(c)) return 'resizeH';
    if (/^(ns|n|s|row)-resize$/.test(c)) return 'resizeV';
    if (/^(nwse|nw|se)-resize$/.test(c)) return 'resizeNWSE';
    if (/^(nesw|ne|sw)-resize$/.test(c)) return 'resizeNESW';
    if (c === 'move' || c === 'all-scroll') return 'move';
    if (c === 'auto') {
      if (editable(el)) return 'text';
      if (closest(el, (n) => n.localName === 'a' && n.href)) return 'hand';
      if ([...el.childNodes].some((n) => n.nodeType === 3 && n.data.trim()) && getComputedStyle(el).userSelect !== 'none') return 'text';
    }
    return 'arrow';
  }

  // ---- text position inside inputs. Pages can't be asked for it, so an invisible copy is measured.
  const COPY = ['fontFamily', 'fontSize', 'fontWeight', 'fontStyle', 'fontVariant', 'fontStretch', 'letterSpacing', 'wordSpacing', 'textTransform',
    'textIndent', 'textAlign', 'direction', 'tabSize', 'paddingTop', 'paddingRight', 'paddingBottom', 'paddingLeft',
    'borderTopWidth', 'borderRightWidth', 'borderBottomWidth', 'borderLeftWidth'];
  function withMirror(el, use) {
    const cs = getComputedStyle(el), r = el.getBoundingClientRect(), area = el.localName === 'textarea';
    const d = document.createElement('div');
    d.style.all = 'initial';
    for (const k of COPY) d.style[k] = cs[k];
    Object.assign(d.style, {
      position: 'fixed', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px', boxSizing: 'border-box',
      borderStyle: 'solid', borderColor: 'transparent', overflow: 'hidden', whiteSpace: area ? 'pre-wrap' : 'pre',
      overflowWrap: area ? 'break-word' : 'normal', zIndex: '2147483647', opacity: '0', userSelect: 'text', webkitUserSelect: 'text',
      pointerEvents: 'auto', margin: '0', display: 'block',
      lineHeight: area ? cs.lineHeight : Math.max(1, el.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom)) + 'px',
    });
    const value = el.type === 'password' ? '•'.repeat(el.value.length) : el.value;
    const t = document.createTextNode(value + '\u200b');
    d.appendChild(t);
    document.documentElement.appendChild(d);
    try {
      d.scrollTop = el.scrollTop;
      d.scrollLeft = el.scrollLeft;
      return use(t, d, r);
    } finally { d.remove(); }
  }
  function indexAt(el, x, y) {
    return withMirror(el, (t, d, r) => {
      const cy = el.localName === 'textarea' ? Math.min(Math.max(y, r.top + 2), r.bottom - 2) : r.top + r.height / 2;
      const cx = Math.min(Math.max(x, r.left + 1), r.right - 1);
      const c = document.caretRangeFromPoint ? document.caretRangeFromPoint(cx, cy) : null;
      return c && c.startContainer === t ? Math.min(c.startOffset, el.value.length) : el.value.length;
    });
  }
  const canSelect = (el) => { try { return el.selectionStart !== null; } catch (e) { return false; } };
  function select(el, a, b, dir) { try { el.setSelectionRange(Math.min(a, b), Math.max(a, b), dir || (b < a ? 'backward' : 'forward')); } catch (e) {} }

  // ---- caret and selection. iOS only draws these for a touched field, so they are drawn here.
  let host = null, layer = null, drawQueued = false, blink = 0;
  function overlay() {
    if (host && host.isConnected) return layer;
    host = document.createElement('div');
    host.style.cssText = '';
    Object.assign(host.style, { all: 'initial', position: 'fixed', left: '0', top: '0', width: '0', height: '0', zIndex: '2147483647', pointerEvents: 'none' });
    layer = host.attachShadow({ mode: 'closed' });
    document.documentElement.appendChild(host);
    return layer;
  }
  function box(r, color, opacity) {
    const d = document.createElement('div');
    Object.assign(d.style, { position: 'fixed', left: r.left + 'px', top: r.top + 'px', width: Math.max(r.width, 1) + 'px', height: r.height + 'px',
      background: color, opacity, pointerEvents: 'none' });
    layer.appendChild(d);
    return d;
  }
  function clip(r, b) {
    const left = Math.max(r.left, b.left), top = Math.max(r.top, b.top), right = Math.min(r.right, b.right), bottom = Math.min(r.bottom, b.bottom);
    return right >= left && bottom > top ? { left, top, width: right - left, height: bottom - top } : null;
  }
  function draw() {
    drawQueued = false;
    clearInterval(blink);
    const el = active(), sel = getSelection();
    const field = isField(el) && canSelect(el);
    const caretHere = field ? usable(el) : !!(el && el.isContentEditable && sel.rangeCount);
    const ranged = field ? el.selectionStart !== el.selectionEnd : sel.rangeCount > 0 && !sel.isCollapsed;
    if (!caretHere && !ranged && !(isField(el) && usable(el))) { if (layer) layer.replaceChildren(); return; }
    overlay().replaceChildren();
    const color = '#3b82f6';
    let caret = null;
    if (field) {
      withMirror(el, (t, d, r) => {
        const range = document.createRange();
        range.setStart(t, Math.min(el.selectionStart, t.length));
        range.setEnd(t, Math.min(el.selectionEnd, t.length));
        if (ranged) { for (const q of range.getClientRects()) { const c = clip(q, r); if (c) box(c, color, '0.3'); } } else {
          const q = range.getClientRects()[0] || range.getBoundingClientRect();
          const size = parseFloat(getComputedStyle(el).fontSize) * 1.25;
          if (q && q.height) caret = clip({ left: q.left, right: q.left + 2, top: q.top + (q.height - Math.min(size, q.height)) / 2, bottom: q.top + (q.height + Math.min(size, q.height)) / 2 }, r);
        }
      });
    } else if (isField(el)) {
      // Email and number inputs don't say where the caret is, so it is shown after the text.
      const r = el.getBoundingClientRect(), cs = getComputedStyle(el), g = document.createElement('canvas').getContext('2d');
      g.font = cs.font;
      const w = Math.min(g.measureText(el.value).width, r.width - 8);
      caret = { left: r.left + parseFloat(cs.paddingLeft) + parseFloat(cs.borderLeftWidth) + w + 1, top: r.top + r.height * 0.22, width: 1.5, height: r.height * 0.56 };
    } else {
      const range = sel.getRangeAt(0);
      if (ranged) {
        const all = { left: 0, top: 0, right: innerWidth, bottom: innerHeight };
        let n = 0;
        for (const q of range.getClientRects()) { const c = clip(q, all); if (c && n++ < 400) box(c, color, '0.3'); }
      } else {
        let q = range.getClientRects()[0];
        if (!q) {
          const n = range.startContainer.nodeType === 1 ? range.startContainer.childNodes[range.startOffset] || range.startContainer : range.startContainer.parentElement;
          const b = (n.getBoundingClientRect ? n : n.parentElement).getBoundingClientRect();
          q = { left: b.left, top: b.top, height: Math.min(b.height || 18, 24) };
        }
        caret = { left: q.left, top: q.top, width: 1.5, height: q.height };
      }
    }
    if (caret) {
      caret.width = 1.5;
      const c = box(caret, el && getComputedStyle(el).caretColor.startsWith('rgb') ? getComputedStyle(el).caretColor : color, '1');
      blink = setInterval(() => { c.style.opacity = c.style.opacity === '1' ? '0' : '1'; }, 530);
    }
  }
  function redraw() { if (!drawQueued) { drawQueued = true; requestAnimationFrame(draw); } }
  for (const n of ['selectionchange', 'input', 'focusin', 'focusout']) document.addEventListener(n, redraw, true);
  window.addEventListener('scroll', redraw, { capture: true, passive: true });
  window.addEventListener('resize', redraw, { passive: true });

  // ---- sliders and media, whose moving parts are hidden from scripts
  function slide(el, x) {
    const r = el.getBoundingClientRect(), min = parseFloat(el.min || 0), max = parseFloat(el.max || 100);
    let f = Math.min(Math.max((x - r.left - 8) / Math.max(1, r.width - 16), 0), 1);
    if (getComputedStyle(el).direction === 'rtl') f = 1 - f;
    const old = el.value;
    el.value = String(min + f * (max - min));
    if (el.value !== old) el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
  }
  function media(el, x, y) {
    const r = el.getBoundingClientRect();
    if (el.duration && isFinite(el.duration) && y > r.bottom - 44 && x > r.left + 60) el.currentTime = el.duration * Math.min(Math.max((x - r.left - 60) / (r.width - 120), 0), 1);
    else if (el.paused) el.play().catch(() => {});
    else el.pause();
  }

  function wordAt(s, i) {
    const w = /[\p{L}\p{N}_'’]/u;
    let a = i, b = i;
    while (a > 0 && w.test(s[a - 1])) a--;
    while (b < s.length && w.test(s[b])) b++;
    return a === b ? [i, Math.min(i + 1, s.length)] : [a, b];
  }

  // ---- pointer
  function move(e) {
    const [x, y] = point(e);
    S.x = x; S.y = y;
    let el = at(x, y);
    if (S.capture && S.capture.isConnected && S.buttons) el = S.capture;
    else if (S.buttons && !el) el = S.down;
    if (isFrame(el) && !S.buttons) { hover(el, x, y, e); return relay(el, x, y); }
    if (!el) return { cursor: 'arrow' };
    if (S.capture !== el) hover(el, x, y, e);
    const i = init(x, y, e, { button: 0 });
    fireP(el, 'pointermove', { ...i, button: -1 });
    fireM(el, 'mousemove', i);
    const d = S.drag;
    if (d) {
      if (d.kind === 'range') slide(d.el, x);
      else if (d.kind === 'field') { const n = indexAt(d.el, x, y); select(d.el, d.from, n, n < d.from ? 'backward' : 'forward'); }
      else if (d.kind === 'text') {
        const c = document.caretRangeFromPoint && document.caretRangeFromPoint(x, y);
        if (c && host && !host.contains(c.startContainer)) getSelection().setBaseAndExtent(d.node, d.offset, c.startContainer, c.startOffset);
        else if (c) getSelection().setBaseAndExtent(d.node, d.offset, c.startContainer, c.startOffset);
      }
    }
    return { cursor: cursorFor(el) };
  }

  function down(e) {
    const [x, y] = point(e), el = at(x, y), b = e.b || 0;
    S.x = x; S.y = y;
    if (!el) return {};
    hover(el, x, y, e);
    if (isFrame(el)) { if (active() !== el) el.focus({ preventScroll: true }); return relay(el, x, y); }
    S.down = el;
    S.capture = null;
    S.drag = null;
    S.buttons = b === 2 ? 2 : b === 1 ? 4 : 1;
    const i = init(x, y, e, { button: b, detail: e.n || 1 });
    fireP(el, 'pointerdown', i);
    S.prevented = !fireM(el, 'mousedown', i);
    if (S.prevented || b === 1) return { editable: editable(active()) };

    if (el.localName === 'select' || el.localName === 'option') return {};
    if (el.localName === 'input' && el.type === 'range' && !el.disabled) {
      el.focus({ preventScroll: true });
      S.drag = { kind: 'range', el, from: el.value };
      slide(el, x);
      return {};
    }
    const label = closest(el, (n) => n.localName === 'label');
    const target = closest(el, (n) => n.matches && n.matches('input,textarea,button,select,a[href],summary,[tabindex],video[controls],audio[controls],[contenteditable]:not([contenteditable="false"])'));
    const ed = el.isContentEditable ? closest(el, (n) => n.isContentEditable && !(up(n) && up(n).isContentEditable)) : null;
    const focus = ed || target;
    if (focus) { if (active() !== focus) focus.focus({ preventScroll: true }); }
    else if (!label && active() && active() !== document.body) active().blur();

    if (b === 2) {
      // Right-clicking inside a selection keeps it, so Copy still has something to copy.
      if (ed && getSelection().isCollapsed) caretTo(x, y);
      return { editable: editable(active()) };
    }
    const f = isField(el) ? el : null;
    if (f && canSelect(f)) {
      const n = indexAt(f, x, y), k = e.n || 1;
      if (k >= 3) select(f, 0, f.value.length);
      else if (k === 2) select(f, ...wordAt(f.value, n));
      else {
        const from = (e.m & 1) ? f.selectionStart : n;
        select(f, from, n);
        S.drag = { kind: 'field', el: f, from };
      }
    } else if (getComputedStyle(el).userSelect !== 'none' && getComputedStyle(el).webkitUserSelect !== 'none') caretTo(x, y, e);
    return { editable: editable(active()) };
  }
  function caretTo(x, y, e) {
    const c = document.caretRangeFromPoint && document.caretRangeFromPoint(x, y), sel = getSelection();
    if (!c) return;
    const n = c.startContainer, o = c.startOffset, k = (e && e.n) || 1;
    if (k >= 2 && n.nodeType === 3) {
      if (k >= 3) { const p = closest(n.parentElement, (q) => !getComputedStyle(q).display.startsWith('inline')) || n.parentElement; sel.selectAllChildren(p); }
      else { const [a, b] = wordAt(n.data, o); sel.setBaseAndExtent(n, a, n, b); }
      return;
    }
    if (e && (e.m & 1) && sel.anchorNode) sel.setBaseAndExtent(sel.anchorNode, sel.anchorOffset, n, o);
    else sel.collapse(n, o);
    S.drag = { kind: 'text', node: sel.anchorNode || n, offset: sel.anchorNode ? sel.anchorOffset : o };
  }

  function release(e) {
    const [x, y] = point(e), b = e.b || 0, was = S.down, drag = S.drag, cap = S.capture;
    let el = at(x, y);
    S.buttons = 0;
    S.down = null;
    S.drag = null;
    S.capture = null;
    if (!was) return isFrame(el) ? relay(el, x, y) : {};
    if (!el || isFrame(el)) el = was;
    const i = init(x, y, e, { button: b, detail: e.n || 1 }), aim = cap && cap.isConnected ? cap : el;
    fireP(aim, 'pointerup', i);
    fireM(aim, 'mouseup', i);
    if (cap) fireP(aim, 'lostpointercapture', i);
    if (drag && drag.kind === 'range') {
      if (drag.el.value !== drag.from) drag.el.dispatchEvent(new Event('change', { bubbles: true }));
      return {};
    }
    const path = chain(el), common = chain(was).find((n) => path.includes(n));
    if (!common || !common.isConnected) return {};
    if (b === 2) return context(common, x, y, i);
    const link = closest(common, (n) => n.localName === 'a' && n.href);
    if (b === 1) {
      const ok = fireM(common, 'auxclick', i);
      return ok && link && /^https?:/.test(link.href) ? { openNew: link.href } : {};
    }
    const box = closest(common, (n) => n.localName === 'select');
    if (box && !box.disabled) return choose(box);
    if (common.localName === 'input' && PICK.has(common.type) && !common.disabled && !common.readOnly) {
      if (!fireM(common, 'click', i)) return {};
      S.picking = common;
      return { ask: common.type, value: common.value };
    }
    if (link && (i.ctrlKey || i.metaKey) && /^https?:/.test(link.href)) return { openNew: link.href };
    const ok = fireM(common, 'click', i);
    if ((e.n || 1) === 2) fireM(common, 'dblclick', i);
    if (ok) {
      const label = closest(common, (n) => n.localName === 'label');
      if (label && label.control && isField(label.control)) label.control.focus({ preventScroll: true });
      if ((common.localName === 'video' || common.localName === 'audio') && common.controls) media(common, x, y);
    }
    return { editable: editable(active()), cursor: cursorFor(at(x, y)) };
  }

  function choose(box) {
    box.focus({ preventScroll: true });
    S.picking = box;
    const r = box.getBoundingClientRect();
    const options = [...box.options].slice(0, 1500).map((o, n) => ({ t: (o.parentElement.localName === 'optgroup' ? '   ' : '') + o.text, n, d: o.disabled || o.parentElement.disabled === true, s: o.selected }));
    // Offset from the pointer, which works the same inside frames.
    const v = window.visualViewport, k = v ? v.scale : 1;
    return { select: options, dx: (r.left - S.x) * k, dy: (r.bottom - S.y) * k, w: r.width * k };
  }
  function pick(e) {
    const el = S.picking;
    if (!el || !el.isConnected) return {};
    if (el.localName === 'select') {
      const o = el.options[e.i];
      if (!o) return {};
      if (el.multiple) o.selected = !o.selected; else el.selectedIndex = e.i;
    } else el.value = e.value;
    el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return {};
  }

  function selected() {
    const el = active();
    if (isField(el) && canSelect(el)) return el.type === 'password' ? '' : el.value.slice(el.selectionStart, el.selectionEnd);
    return String(getSelection());
  }
  function context(el, x, y, i) {
    if (!fireM(el, 'contextmenu', { ...i, buttons: 0 })) return {};
    const link = closest(el, (n) => n.localName === 'a' && n.href);
    const img = el.localName === 'img' ? el.currentSrc || el.src : '';
    return { menu: { link: link && /^https?:/.test(link.href) ? link.href : '', image: /^https?:/.test(img) ? img : '', text: selected().slice(0, 5000), editable: editable(active()) } };
  }

  function scroll(e) {
    const [x, y] = point(e), el = at(x, y);
    if (isFrame(el)) return relay(el, x, y);
    const w = new WheelEvent('wheel', { ...init(x, y, e, {}), deltaX: e.dx, deltaY: e.dy, deltaMode: 0 });
    if (el && !el.dispatchEvent(w)) return {};
    let dx = e.dx, dy = e.dy;
    for (let n = el; n && (dx || dy); n = up(n)) {
      if (n === document.body || n === document.documentElement) break;
      const s = getComputedStyle(n);
      const canY = dy && n.scrollHeight > n.clientHeight + 1 && /(auto|scroll|overlay)/.test(s.overflowY);
      const canX = dx && n.scrollWidth > n.clientWidth + 1 && /(auto|scroll|overlay)/.test(s.overflowX);
      if (canY) { const o = n.scrollTop; n.scrollTop += dy; if (n.scrollTop !== o || s.overscrollBehaviorY !== 'auto') dy = 0; }
      if (canX) { const o = n.scrollLeft; n.scrollLeft += dx; if (n.scrollLeft !== o || s.overscrollBehaviorX !== 'auto') dx = 0; }
    }
    if (dx || dy) (document.scrollingElement || document.documentElement).scrollBy({ left: dx, top: dy, behavior: 'instant' });
    return {};
  }

  function cancel() {
    if (S.down) { fireP(S.down, 'pointercancel', init(S.x, S.y, {}, {})); fireM(S.down, 'mouseup', init(S.x, S.y, {}, {})); }
    S.down = S.drag = S.capture = null;
    S.buttons = 0;
    return {};
  }
  function leave() { hover(null, S.x, S.y, {}); return {}; }

  // ---- keyboard
  const CODES = { Enter: 13, Backspace: 8, Tab: 9, Escape: 27, Delete: 46, ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Home: 36, End: 35, PageUp: 33, PageDown: 34, ' ': 32 };
  const PUNCT = { ';': 186, ':': 186, '=': 187, '+': 187, ',': 188, '<': 188, '-': 189, '_': 189, '.': 190, '>': 190, '/': 191, '?': 191, '`': 192, '~': 192, '[': 219, '{': 219, '\\': 220, '|': 220, ']': 221, '}': 221, "'": 222, '"': 222 };
  function keyInit(e) {
    const k = e.key, m = e.m || 0, one = k.length === 1;
    const code = CODES[k] || (one && /[a-z0-9]/i.test(k) ? k.toUpperCase().charCodeAt(0) : PUNCT[k]) || (/^F\d+$/.test(k) ? 111 + parseInt(k.slice(1), 10) : 0);
    const name = one ? (/[a-z]/i.test(k) ? 'Key' + k.toUpperCase() : /\d/.test(k) ? 'Digit' + k : k === ' ' ? 'Space' : '') : k;
    return { bubbles: true, cancelable: true, composed: true, view: window, key: k, code: name, keyCode: code, which: code,
      shiftKey: !!(m & 1), ctrlKey: !!(m & 2), altKey: !!(m & 4), metaKey: !!(m & 8) };
  }
  function insert(text) {
    const el = active();
    if (!editable(el)) return false;
    if (document.execCommand('insertText', false, text)) return true;
    if (!isField(el)) return false;
    // Email and number fields refuse the command above.
    if (canSelect(el)) el.setRangeText(text, el.selectionStart, el.selectionEnd, 'end'); else el.value += text;
    el.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, data: text, inputType: 'insertText' }));
    return true;
  }
  function erase(forward, word) {
    const el = active();
    if (!editable(el)) return;
    if (isField(el) && !canSelect(el)) { el.value = el.value.slice(0, -1); el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'deleteContentBackward' })); return; }
    if (word) {
      if (isField(el) && el.selectionStart === el.selectionEnd) {
        const i = el.selectionStart, s = el.value;
        const n = forward ? i + (/^\s*\S*/.exec(s.slice(i))[0].length) : i - (/\S*\s*$/.exec(s.slice(0, i))[0].length);
        select(el, i, n);
      } else if (getSelection().isCollapsed) getSelection().modify('extend', forward ? 'forward' : 'backward', 'word');
    }
    document.execCommand(forward ? 'forwardDelete' : 'delete');
  }
  function arrow(k, m) {
    const el = active(), ext = !!(m & 1), word = !!(m & 4) || !!(m & 2), far = !!(m & 8);
    if (isField(el) && canSelect(el)) {
      const v = el.value, back = el.selectionDirection === 'backward', a = back ? el.selectionEnd : el.selectionStart;
      let p = back ? el.selectionStart : el.selectionEnd;
      const line = (i) => v.lastIndexOf('\n', i - 1) + 1, end = (i) => { const n = v.indexOf('\n', i); return n < 0 ? v.length : n; };
      if (!ext && el.selectionStart !== el.selectionEnd && (k === 'ArrowLeft' || k === 'ArrowRight')) p = k === 'ArrowLeft' ? el.selectionStart : el.selectionEnd;
      else if (k === 'ArrowLeft') p = far ? line(p) : word ? p - /\S*\s*$/.exec(v.slice(0, p))[0].length : p - (/[\uDC00-\uDFFF]/.test(v[p - 1] || '') ? 2 : 1);
      else if (k === 'ArrowRight') p = far ? end(p) : word ? p + /^\s*\S*/.exec(v.slice(p))[0].length : p + (/[\uD800-\uDBFF]/.test(v[p] || '') ? 2 : 1);
      else if (k === 'Home') p = line(p);
      else if (k === 'End') p = end(p);
      else if (k === 'ArrowUp') { const s = line(p); if (far || s === 0) p = 0; else { const q = line(s - 1); p = Math.min(q + (p - s), s - 1); } }
      else if (k === 'ArrowDown') { const s = line(p), n = end(p); if (far || n === v.length) p = v.length; else p = Math.min(n + 1 + (p - s), end(n + 1)); }
      p = Math.min(Math.max(p, 0), v.length);
      select(el, ext ? a : p, p, ext && p < a ? 'backward' : 'forward');
      if (el.localName === 'input') el.scrollLeft = p === v.length ? el.scrollWidth : el.scrollLeft;
      return;
    }
    const sel = getSelection();
    if (!sel.rangeCount || !sel.modify) return;
    const how = ext ? 'extend' : 'move';
    if (k === 'ArrowLeft' || k === 'ArrowRight') sel.modify(how, k === 'ArrowLeft' ? 'left' : 'right', far ? 'lineboundary' : word ? 'word' : 'character');
    else if (k === 'ArrowUp' || k === 'ArrowDown') sel.modify(how, k === 'ArrowUp' ? 'backward' : 'forward', far ? 'documentboundary' : 'line');
    else sel.modify(how, k === 'Home' ? 'backward' : 'forward', 'lineboundary');
  }
  function tab(back) {
    const all = [...document.querySelectorAll('a[href],button,input,select,textarea,summary,iframe,[tabindex],[contenteditable=""],[contenteditable="true"]')]
      .filter((n) => !n.disabled && n.tabIndex >= 0 && n.type !== 'hidden' && n.getClientRects().length && getComputedStyle(n).visibility !== 'hidden')
      .map((n, i) => [n, i]).sort((a, b) => (a[0].tabIndex || 1e6) - (b[0].tabIndex || 1e6) || a[1] - b[1]).map((p) => p[0]);
    if (!all.length) return;
    const i = all.indexOf(document.activeElement);
    const n = all[(i + (back ? -1 : 1) + all.length + (i < 0 && back ? 1 : 0)) % all.length];
    n.focus();
    if (isField(n) && canSelect(n)) n.select();
  }
  function submit(el) {
    const f = el.form;
    if (!f) return;
    const b = [...f.elements].find((n) => n.type === 'submit' || n.type === 'image');
    if (b) { if (!b.disabled) b.click(); } else if ([...f.elements].filter(isField).length === 1) f.requestSubmit();
  }

  function key(e) {
    const el = active() || document.body;
    if (isFrame(el)) return relay(el);
    if (!el) return {};
    const i = keyInit(e), k = e.key, cmd = i.ctrlKey || i.metaKey;
    const go = el.dispatchEvent(new KeyboardEvent('keydown', i));
    let out = {};
    if (go && cmd) {
      const c = k.toLowerCase();
      if (c === 'a') { if (isField(el) && canSelect(el)) el.select(); else if (el.isContentEditable) document.execCommand('selectAll'); else getSelection().selectAllChildren(document.body); }
      else if (c === 'c' || c === 'x') {
        const t = selected();
        const data = new DataTransfer(), html = !isField(el) && getSelection().rangeCount ? getSelection() : null;
        const ev = new ClipboardEvent(c === 'c' ? 'copy' : 'cut', { bubbles: true, cancelable: true, composed: true, clipboardData: data });
        if (el.dispatchEvent(ev)) { if (t) out.copy = t; if (c === 'x' && t && editable(el)) document.execCommand('delete'); }
        else { const own = data.getData('text/plain') || (html && String(html)); if (own) out.copy = own; }
      } else if (c === 'v') out.wantPaste = true;
      else if (c === 'z') document.execCommand(i.shiftKey ? 'redo' : 'undo');
      else if (c === 'y') document.execCommand('redo');
      else if (c === 'b' && el.isContentEditable) document.execCommand('bold');
      else if (c === 'i' && el.isContentEditable) document.execCommand('italic');
      else if (c === 'u' && el.isContentEditable) document.execCommand('underline');
      else if (k === 'Backspace' || k === 'Delete') erase(k === 'Delete', true);
      else if (k === 'Enter' && isField(el)) submit(el);
      else if (/^(Arrow|Home|End)/.test(k)) arrow(k, e.m);
      else out.unused = true;
    } else if (go) {
      const typed = e.text || (k === 'Enter' ? '\r' : '');
      const press = !typed || el.dispatchEvent(new KeyboardEvent('keypress', { ...i, charCode: typed.charCodeAt(0), keyCode: typed.charCodeAt(0), which: typed.charCodeAt(0) }));
      if (!press) { /* the page handled it */ }
      else if (k === 'Enter') {
        if (el.localName === 'textarea') insert('\n');
        else if (el.isContentEditable) document.execCommand(i.shiftKey ? 'insertLineBreak' : 'insertParagraph');
        else if (el.localName === 'input' && !['button', 'submit', 'reset', 'checkbox', 'radio', 'file'].includes(el.type)) { el.dispatchEvent(new Event('change', { bubbles: true })); submit(el); }
        else if (el.click && el !== document.body) el.click();
      } else if (k === 'Backspace' || k === 'Delete') { if (editable(el)) erase(k === 'Delete', !!(e.m & 4)); else out.unused = true; }
      else if (k === 'Tab') tab(i.shiftKey);
      else if (/^(Arrow|Home$|End$|Page)/.test(k)) {
        if (el.localName === 'input' && el.type === 'range') { const o = el.value; if (/Right|Up/.test(k)) el.stepUp(); else el.stepDown(); if (el.value !== o) for (const n of ['input', 'change']) el.dispatchEvent(new Event(n, { bubbles: true })); }
        else if (el.localName === 'select') { const n = el.selectedIndex + (/Down|Right/.test(k) ? 1 : -1); if (n >= 0 && n < el.options.length) { S.picking = el; pick({ i: n }); } }
        else if (editable(el) && !k.startsWith('Page')) arrow(k, e.m);
        else page(k);
      } else if (e.text) {
        if (editable(el)) insert(e.text);
        else if (e.text === ' ') {
          if (el.matches && el.matches('button,input,summary,[role="button"]')) el.click();
          else if (el.localName !== 'select') page(i.shiftKey ? 'PageUp' : 'PageDown');
        }
      } else if (k === 'Escape') out.unused = true;
    }
    (el.isConnected ? el : document.body).dispatchEvent(new KeyboardEvent('keyup', i));
    out.editable = editable(active());
    return out;
  }
  function page(k) {
    const s = document.scrollingElement || document.documentElement, h = innerHeight * 0.88;
    let box = S.hover ? closest(S.hover, (n) => n !== document.body && n !== document.documentElement && n.scrollHeight > n.clientHeight + 1 && /(auto|scroll)/.test(getComputedStyle(n).overflowY)) : null;
    if (s.scrollHeight > innerHeight + 1) box = s;
    if (!box) return;
    const by = { ArrowUp: -60, ArrowDown: 60, PageUp: -h, PageDown: h, Home: -1e9, End: 1e9 }[k];
    if (by) box.scrollBy({ top: by, behavior: Math.abs(by) < 1e8 ? 'smooth' : 'instant' });
    if (k === 'ArrowLeft' || k === 'ArrowRight') box.scrollBy({ left: k === 'ArrowLeft' ? -60 : 60 });
  }
  function paste(e) {
    const el = active();
    if (isFrame(el)) return relay(el);
    if (!el) return {};
    const data = new DataTransfer();
    data.setData('text/plain', e.text);
    const ev = new ClipboardEvent('paste', { bubbles: true, cancelable: true, composed: true, clipboardData: data });
    if (el.dispatchEvent(ev)) insert(el.localName === 'input' ? e.text.replace(/[\r\n]+/g, ' ') : e.text);
    return { editable: editable(active()) };
  }

  function icon() {
    const l = [...document.querySelectorAll('link[rel~="apple-touch-icon"],link[rel="apple-touch-icon-precomposed"]')];
    const size = (n) => parseInt((n.getAttribute('sizes') || '120').split('x')[0], 10) || 120;
    l.sort((a, b) => size(b) - size(a));
    return { icon: l.length ? l[0].href : new URL('/apple-touch-icon.png', location.href).href };
  }

  const RUN = { move, down, up: release, scroll, cancel, leave, key, paste, pick, icon,
    state: () => (isFrame(active()) ? relay(active()) : { editable: editable(active()) }),
    exitFullscreen: () => { document.dispatchEvent(new CustomEvent('__pdexitfullscreen')); return {}; } };
  Object.defineProperty(window, '__pd', { value: {
    run(e) {
      let out;
      try { out = RUN[e.t](e) || {}; } catch (err) { out = { error: String(err && err.message || err) }; }
      return JSON.stringify(out);
    },
  } });
})();
