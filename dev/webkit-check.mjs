// Opens input-test.html in WebKit, the engine behind every browser on iOS. Needs dev/preview.py to be running.
import { webkit } from 'playwright';

const browser = await webkit.launch();
const page = await browser.newPage({ viewport: { width: 1300, height: 1400 } });
page.on('pageerror', (e) => console.log('error:', e.message));
page.on('console', (m) => { if (m.type() === 'error') console.log('error:', m.text()); });
await page.goto('http://localhost:8799/dev/input-test.html');
await page.waitForFunction(() => /^(PASS|FAIL)/.test(document.title), null, { timeout: 90000 });
const title = await page.title();
console.log(`${title}\n${await page.locator('#out').textContent()}\nWebKit ${browser.version()}`);
await browser.close();
process.exit(title.startsWith('PASS') ? 0 : 1);
