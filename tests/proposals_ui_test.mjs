// Headless check: a proposals file opens in Patch Builder as unticked patches.
// Usage: node tests/proposals_ui_test.mjs <out-dir> <proposals.json> <export.xml>
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright-core');
const toolDir = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const outDir = path.resolve(process.argv[2]);
const proposalsFile = path.resolve(process.argv[3]);
const exportFile = path.resolve(process.argv[4]);
fs.mkdirSync(outDir, { recursive: true });

let failures = 0;
const check = (ok, msg) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${msg}`); if (!ok) failures++; };

const port = await new Promise(res => { const s = net.createServer(); s.listen(0, () => { const p = s.address().port; s.close(() => res(p)); }); });
const server = spawn('python3', ['-m', 'http.server', String(port), '--bind', '127.0.0.1'], { cwd: toolDir, stdio: 'ignore' });
await new Promise(r => setTimeout(r, 700));
const browser = await chromium.launch({ executablePath: process.env.CHROMIUM || '/usr/bin/chromium', args: ['--no-sandbox'], headless: true });

try {
  const page = await browser.newPage();
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.goto(`http://127.0.0.1:${port}/index.html`);
  await page.setInputFiles('#in-chars', exportFile);
  await page.waitForSelector('.char-pill');
  await page.setInputFiles('#in-project', proposalsFile);
  await page.waitForFunction(() => Object.keys(project.patches).length > 0);
  const want = JSON.parse(fs.readFileSync(proposalsFile, 'utf8')).proposals;
  const got = await page.evaluate(() => Object.entries(project.patches).map(([k, p]) => ({ k, inc: p.include, prop: !!p.proposal, row: rows.has(k) })));
  check(got.length === want.length, `all ${want.length} proposals imported`);
  check(got.every(p => p.prop && !p.inc), 'imported as unticked, marked as proposals');
  const alice = want.filter(p => p.chars.includes('Alice'));
  check(alice.every(p => got.find(g => g.k === p.key && g.row)), `keys match Patch Builder rows for Alice's ${alice.length} proposals`);
  const k = alice[0].key;
  await page.evaluate(k => { selectedKey = k; currentTab = rows.get(k).tab; renderAll(); }, k);
  const ed = await page.textContent('#editor');
  check(/Proposed by rule/.test(ed), 'editor shows the proposal with its rule and evidence');
  await page.check('#e-include');
  check(await page.evaluate(k => project.patches[k].include, k), 'ticking Include puts it in the patch');
  const eq = await page.evaluate(() => validate('[EFFECT equip SKILL: 1 item,crafting]').filter(i => i.lvl !== 'info').length);
  check(eq === 0, 'EFFECT equip is accepted (valid type in 21c)');
  check(!errors.length, `no page errors${errors.length ? ': ' + errors.join(' | ') : ''}`);
} finally {
  await browser.close();
  server.kill();
}
if (failures) { console.log(`${failures} FAILED`); process.exit(1); }
console.log('proposals UI: all passed');
