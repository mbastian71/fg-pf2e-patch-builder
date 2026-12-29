// Headless check of spell action patching on Alice's Force Barrage, then writes
// fixtures for tests/spell_runtime_test.lua: the copies' action trees + signatures
// (as computed by the page) and the generated patch_data.lua.
// Usage: node tests/spell_ui_test.mjs <out-dir> <export.xml>
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright-core');
const toolDir = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const outDir = path.resolve(process.argv[2]);
const exportFile = path.resolve(process.argv[3]);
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
  page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
  await page.goto(`http://127.0.0.1:${port}/index.html`);
  await page.setInputFiles('#in-chars', exportFile);
  await page.waitForSelector('.char-pill');

  const KEY = 'spell|force barrage|';
  const info = await page.evaluate(k => {
    const r = rows.get(k);
    return r && { name: r.recName, copies: r.chars.size, variants: r.actVariants.size, issues: rowIssues(r).map(i => i.msg) };
  }, KEY);
  check(info && info.name === 'Force Barrage', 'tagged copies ("*(S) (B) Force Barrage *") merge into one Force Barrage row');
  check(info && info.variants >= 3, `copies grouped by action set (${info && info.variants} variants)`);
  check(info && info.issues.some(m => /Heightens \(\+2\).*Odd SLs/.test(m)), 'health: heightened (+2) without rank scaling, suggests Odd SLs');

  const nHeighten = await page.evaluate(() => [...rows.values()].filter(r => r.rt === 'spell' &&
    rowIssues(r).some(i => /^Heightens/.test(i.msg))).map(r => r.recName));
  console.log(`     ${nHeighten.length} spells flagged for missing rank scaling: ${nHeighten.slice(0, 12).join(', ')}${nHeighten.length > 12 ? ', ...' : ''}`);

  // Edit through the UI: pick the stock (rank 1) copy, scale it, add the 2- and 3-action lines.
  await page.click('#tabs button[data-tab="spell"]');
  await page.click(`#list tr[data-key="${KEY}"]`);
  const stockSig = await page.evaluate(k => [...rows.get(k).actVariants].find(([, v]) => v.ranks.has(1))[0], KEY);
  await page.click(`#editor button[data-usesig="${stockSig.replace(/"/g, '\\"')}"]`);
  await page.click('#editor button[data-sp="scale"]');
  await page.click('#editor button[data-sp="dup"][data-a="0"]');
  await page.click('#editor button[data-sp="dup"][data-a="1"]');
  await page.fill('#editor input[data-a="1"][data-l="0"][data-k="dice"]', '2d4');
  await page.fill('#editor input[data-a="1"][data-l="0"][data-k="statmult"]', '2');
  await page.fill('#editor input[data-a="2"][data-l="0"][data-k="dice"]', '3d4');
  await page.fill('#editor input[data-a="2"][data-l="0"][data-k="statmult"]', '3');

  const patched = await page.evaluate(k => {
    const p = project.patches[k];
    return { include: p.include, summary: actionsSummary(p.actions), issues: spellIssues(p.actions, p.heighten, p.level).map(i => i.msg),
      rowIssues: rowIssues(rows.get(k)).map(i => i.msg), sig: actionsSig(p.actions) };
  }, KEY);
  console.log(`     patch: ${patched.summary}`);
  check(patched.include, 'editing includes the spell in the patch');
  check(/damage: d4×Odd SLs \+Odd SLs force · damage: 2d4×Odd SLs \+Odd SLs×2 force · damage: 3d4×Odd SLs \+Odd SLs×3 force/.test(patched.summary),
    'scale + duplicate + edit gives 1/2/3-action lines × Odd SLs');
  check(!patched.issues.length && !patched.rowIssues.some(m => /^Heightens/.test(m)), 'heighten warning gone once the lines scale');

  // Bon Mot: its effects live in the feat's activity; fix SKILL: perception -> PERC: there.
  const BM = 'feat|bon mot|';
  const bm = await page.evaluate(k => rowIssues(rows.get(k)).map(i => i.msg), BM);
  check(bm.some(m => /never applies: Perception reads PERC/.test(m)), 'feat Bon Mot: activity effect "SKILL: -2 perception" flagged on the feat');
  const act = await page.evaluate(() => [...rows.values()].filter(r => r.tab === 'activity' && r.name === 'Bon Mot').flatMap(r => rowIssues(r).map(i => i.msg)));
  check(act.some(m => /Fix it on the feat "Bon Mot"/.test(m)), 'activity row points to the feat for the fix');
  await page.click('#tabs button[data-tab="feat"]');
  await page.click(`#list tr[data-key="${BM}"]`);
  const labels = await page.$$eval('#editor input[data-k="label"]', xs => xs.map(x => [x.dataset.a, x.value]));
  check(labels.length === 2, `editor shows the activity's 2 effect labels`);
  for (const [a, v] of labels) {
    await page.fill(`#editor input[data-a="${a}"][data-k="label"]`, v.replace(/SKILL: (-\d) perception, status/, 'PERC: $1 status'));
  }
  const bmp = await page.evaluate(k => ({ p: project.patches[k], issues: rowIssues(rows.get(k)).map(i => i.msg) }), BM);
  check(bmp.p.include && bmp.p.autoSet === false, 'actions edit includes the feat without touching its automation string');
  check(!bmp.issues.some(m => /Perception reads PERC/.test(m)), 'warning gone once the labels read PERC:');

  const fixture = await page.evaluate(k => {
    const r = rows.get(k);
    return {
      variants: [...r.actVariants].map(([sig, v]) => ({ sig, lua: luaActions(v.tree), ranks: [...v.ranks].sort((a, b) => a - b) })),
      bonmot: [...rows.get('feat|bon mot|').actVariants].map(([sig, v]) => ({ sig, lua: luaActions(v.tree) })),
      bonmotSig: actionsSig(project.patches['feat|bon mot|'].actions),
      data: genPatchData(extSettings()),
    };
  }, KEY);
  const fx = ['return {', '\tvariants = {'];
  for (const v of fixture.variants) fx.push(`\t\t{ sig = ${JSON.stringify(v.sig)}, ranks = { ${v.ranks.join(', ')} }, actions = ${v.lua} },`);
  fx.push('\t},', '\tbonmot = {');
  for (const v of fixture.bonmot) fx.push(`\t\t{ sig = ${JSON.stringify(v.sig)}, actions = ${v.lua} },`);
  fx.push('\t},', `\tbonmotSig = ${JSON.stringify(fixture.bonmotSig)},`, `\tpatchSig = ${JSON.stringify(patched.sig)},`, '};', '');
  fs.writeFileSync(path.join(outDir, 'spell_fixture.lua'), fx.join('\n'));
  fs.writeFileSync(path.join(outDir, 'spell_patch_data.lua'), fixture.data);
  check(/recordtype = "feat", name = "Bon Mot".*actions = /.test(fixture.data) && !/name = "Bon Mot"[^\n]*automation =/.test(fixture.data),
    'Bon Mot exported as an actions patch only');
  check(/recordtype = "spell"/.test(fixture.data) && /sig = "/.test(fixture.data) && /original = \{/.test(fixture.data),
    'patch_data.lua carries the spell actions, signature and the copies\' signatures');
  check(!errors.length, `no page errors${errors.length ? ': ' + errors.join(' | ') : ''}`);
} finally {
  await browser.close();
  server.kill();
}
if (failures) { console.log(`${failures} FAILED`); process.exit(1); }
console.log('spell UI: all passed');
