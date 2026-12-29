// The page must work as one file: copy index.html alone to an empty folder, open it
// as file://, load an export, edit, and export a .ext with no server and no other files.
// Usage: node tests/standalone_test.mjs <out-dir> <exports-dir>
import { createRequire } from 'node:module';
import fs from 'node:fs';
import path from 'node:path';

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright-core');
const toolDir = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const outDir = path.resolve(process.argv[2]);
const exportsDir = path.resolve(process.argv[3]);
const pageDir = path.join(outDir, 'page');
fs.mkdirSync(pageDir, { recursive: true });
fs.copyFileSync(path.join(toolDir, 'index.html'), path.join(pageDir, 'index.html'));

let failures = 0;
const check = (ok, msg) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${msg}`); if (!ok) failures++; };

const browser = await chromium.launch({ executablePath: process.env.CHROMIUM || '/usr/bin/chromium', args: ['--no-sandbox'], headless: true });
const page = await (await browser.newContext({ acceptDownloads: true })).newPage();
const errors = [], requests = [];
page.on('pageerror', e => errors.push(e.message));
page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
page.on('request', r => requests.push(r.url()));
page.on('dialog', d => d.accept());
await page.goto('file://' + path.join(pageDir, 'index.html'));

await page.fill('#campaign', 'Standalone Test');
await page.setInputFiles('#in-chars', path.join(exportsDir, 'Alice.xml'));
await page.waitForSelector('.char-pill');
await page.click('[data-tab=feat]');
await page.click('#list tbody tr');
await page.fill('#e-auto', '[EFFECT char PERC: +1 status]');
await page.waitForTimeout(400);
await page.click('[data-tab=export]');
const [dl] = await Promise.all([page.waitForEvent('download'), page.click('#x-export')]);
const extPath = path.join(outDir, dl.suggestedFilename());
await dl.saveAs(extPath);
check(fs.existsSync(extPath), `exported ${dl.suggestedFilename()} from file://`);
const other = requests.filter(u => !u.endsWith('/page/index.html') && !u.startsWith('blob:'));
check(other.length === 0, `page requested nothing else${other.length ? ': ' + other.join(', ') : ''}`);
check(errors.length === 0, `no page errors${errors.length ? ': ' + errors.join(' | ') : ''}`);

await browser.close();
process.exit(failures ? 1 : 0);
