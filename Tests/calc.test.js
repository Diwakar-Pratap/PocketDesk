// Run with: node Tests/calc.test.js
const Calc = require('../Resources/apps/calculator/calc.js');
const run = (s) => { const c = new Calc(); for (const k of s.split(' ')) c.press(k); return c.shown; };
const cases = [['0 . 1 + 0 . 2 =', '0.3'], ['0 . 1 + 0 . 2 − 0 . 3 =', '0'], ['2 + 3 × 4 =', '20'], ['2 0 0 + 1 0 % =', '220'], ['5 ÷ 0 =', 'Error'],
  ['5 ÷ 0 = 7', '7'], ['2 + 3 = =', '8'], ['9 ⌫', '0'], ['5 ± =', '-5'], ['7 + =', '14'], ['1 + 2 = 4', '4'], ['6 × − 2 =', '4'], ['1 ÷ 3 × 3 =', '1'], ['0 0 7', '7'], ['5 ÷ 0 + 1', '1']];
let bad = 0;
for (const [s, want] of cases) { const got = run(s); if (got !== want) { bad++; console.log(`FAIL ${s} got ${got}, want ${want}`); } }
console.log(`${cases.length - bad}/${cases.length} calculator checks pass`);
process.exit(bad ? 1 : 0);
