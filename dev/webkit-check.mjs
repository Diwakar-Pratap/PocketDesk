// Opens input-test.html in WebKit, the engine behind every browser on iOS. Needs dev/preview.py to be running.
import { webkit } from 'playwright';

const browser = await webkit.launch();
const page = await browser.newPage({ viewport: { width: 1300, height: 1400 } });
page.on('pageerror', (e) => console.log('error:', e.stack || e.message));
page.on('console', (m) => console.log(`${m.type()}: ${m.text()}`));
page.on('framenavigated', (f) => { if (f === page.mainFrame()) console.log('went to', f.url()); });
page.on('crash', () => console.log('error: the page crashed'));
page.on('requestfailed', (r) => console.log('error: did not load', r.url(), r.failure()?.errorText));
await page.goto('http://localhost:8799/dev/input-test.html#wait', { waitUntil: 'commit' });
// WebKit lets a frame from another site take the keyboard only after a real click in it. In the app each event counts as one.
await page.waitForFunction(() => window.go, null, { timeout: 20000 });
const frame = await page.locator('#other').boundingBox();
await page.mouse.click(frame.x + 260, frame.y + 210);
await page.evaluate(() => window.go());
const done = await page.waitForFunction(() => /^(PASS|FAIL)/.test(document.title), null, { timeout: 60000 }).then(() => true, () => false);
const title = done ? await page.title() : 'FAIL the checks never finished';
console.log(`${title}\n${await page.locator('#out').textContent({ timeout: 3000 }).catch(String)}\nWebKit ${browser.version()}`);
await browser.close();
process.exit(title.startsWith('PASS') ? 0 : 1);
