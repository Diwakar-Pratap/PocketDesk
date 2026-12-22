'use strict';
// A plain desk calculator: each operator applies as soon as the next one is pressed.
class Calc {
  constructor() { this.reset(); }
  reset() { this.entry = '0'; this.total = null; this.op = null; this.fresh = true; this.text = ''; this.last = null; }
  get shown() { return this.entry; }
  static format(n) {
    if (!Number.isFinite(n)) return 'Error';
    // 12 digits hides binary rounding, so 0.1 + 0.2 shows 0.3.
    const r = Number(n.toPrecision(12));
    return Math.abs(r) >= 1e15 || (r !== 0 && Math.abs(r) < 1e-9) ? r.toExponential(6).replace(/\.?0+e/, 'e') : String(r);
  }
  static apply(a, op, b) {
    if (op === '×') return a * b;
    if (op === '÷') return b === 0 ? NaN : a / b;
    const r = op === '+' ? a + b : a - b;
    // What is left of 0.1 + 0.2 − 0.3 is rounding error, not an answer.
    return Math.abs(r) < 1e-13 * Math.max(Math.abs(a), Math.abs(b)) ? 0 : r;
  }
  press(k) {
    if (this.entry === 'Error' && k !== 'C') this.reset();
    if (/^\d$/.test(k)) {
      if (this.fresh) { this.entry = k; this.fresh = false; if (!this.op) this.text = ''; } else if (this.entry.replace(/\D/g, '').length < 15) this.entry = this.entry === '0' ? k : this.entry === '-0' ? '-' + k : this.entry + k;
    } else if (k === '.') {
      if (this.fresh) { this.entry = '0.'; this.fresh = false; if (!this.op) this.text = ''; } else if (!this.entry.includes('.')) this.entry += '.';
    } else if (k === 'C') this.reset();
    else if (k === '⌫') { if (!this.fresh) { this.entry = this.entry.slice(0, -1); if (this.entry === '' || this.entry === '-') this.entry = '0'; } }
    else if (k === '±') { if (Number(this.entry) !== 0) this.entry = this.entry.startsWith('-') ? this.entry.slice(1) : '-' + this.entry; }
    else if (k === '%') {
      // As on pocket calculators: 200 + 10 % means 10 % of 200.
      const v = Number(this.entry) / 100;
      this.entry = Calc.format(this.op && (this.op === '+' || this.op === '−') ? this.total * v : v);
      this.fresh = false;
    } else if (k === '=') {
      if (this.op) { this.last = [this.op, Number(this.entry)]; this.text = `${Calc.format(this.total)} ${this.op} ${Calc.format(this.last[1])} =`; this.entry = Calc.format(Calc.apply(this.total, ...this.last)); }
      else if (this.last) { this.text = `${this.entry} ${this.last[0]} ${Calc.format(this.last[1])} =`; this.entry = Calc.format(Calc.apply(Number(this.entry), ...this.last)); }
      this.op = null; this.total = null; this.fresh = true;
    } else {
      if (this.op && !this.fresh) this.total = Calc.apply(this.total, this.op, Number(this.entry));
      else if (!this.op) this.total = Number(this.entry);
      if (Number.isNaN(this.total)) { this.reset(); this.entry = 'Error'; return; }
      this.op = k; this.last = null; this.entry = Calc.format(this.total); this.text = `${this.entry} ${k}`; this.fresh = true;
    }
  }
}
if (typeof module !== 'undefined') module.exports = Calc;
