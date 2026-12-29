// Headless check of index.html: load exports, edit, export .ext, save/reopen project.
// Usage: node tests/ui_test.mjs <out-dir> <exports-dir>
// Needs playwright-core (npm install) and Chromium; PLAYWRIGHT and CHROMIUM override where they are.
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright-core');
const toolDir = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const outDir = path.resolve(process.argv[2]);
const exportsDir = path.resolve(process.argv[3]);
fs.mkdirSync(outDir, { recursive: true });

let failures = 0;
const check = (ok, msg) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${msg}`); if (!ok) failures++; };

const port = await new Promise(res => { const s = net.createServer(); s.listen(0, () => { const p = s.address().port; s.close(() => res(p)); }); });
const server = spawn('python3', ['-m', 'http.server', String(port), '--bind', '127.0.0.1'], { cwd: toolDir, stdio: 'ignore' });
await new Promise(r => setTimeout(r, 700));

const browser = await chromium.launch({ executablePath: process.env.CHROMIUM || '/usr/bin/chromium', args: ['--no-sandbox'], headless: true });
const ctx = await browser.newContext({ acceptDownloads: true });
const errors = [];
async function freshPage() {
  const page = await ctx.newPage();
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('dialog', d => d.accept());
  await page.goto(`http://127.0.0.1:${port}/index.html`);
  return page;
}
const tabCounts = page => page.$$eval('#tabs button', bs => Object.fromEntries(bs.map(b => [b.dataset.tab, +b.querySelector('.n').textContent])));

const files = fs.readdirSync(exportsDir).filter(f => f.endsWith('.xml')).map(f => path.join(exportsDir, f));

// 1. Each export on its own.
for (const f of files) {
  const page = await freshPage();
  await page.setInputFiles('#in-chars', f);
  await page.waitForSelector('.char-pill');
  const n = await tabCounts(page);
  console.log(`     ${path.basename(f)}: ${JSON.stringify(n)}`);
  check(n.feat > 5 && n.class > 3 && n.ancestry > 2 && n.background === 1 && n.item > 10 && n.skill > 10 && n.activity > 0,
    `${path.basename(f)}: tabs populated`);
  // Feat sub-types and a sample of rows
  await page.click('[data-tab=feat]');
  const subs = await page.$$eval('#list tbody tr td:nth-child(3)', tds => [...new Set(tds.map(t => t.textContent))]);
  console.log(`     feat types: ${subs.join(', ')}`);
  await page.close();
}

// A copy of one export whose Lightning Reflexes automation differs -> merge conflict.
const bob = files.find(f => f.endsWith('Bob.xml'));
if (bob) {
  const alt = path.join(outDir, 'Bob_alt.xml');
  fs.writeFileSync(alt, fs.readFileSync(bob, 'utf8').replace('[reflex expert]', '[reflex master]'));
  files.push(alt);
}

// 2. All exports together = one campaign.
const page = await freshPage();
await page.fill('#campaign', 'Test Campaign');
await page.setInputFiles('#in-chars', files);
await page.waitForFunction(n => document.querySelectorAll('.char-pill').length === n, files.length);
check(true, `${files.length} characters loaded together`);
const all = await tabCounts(page);
console.log(`     merged: ${JSON.stringify(all)}`);

// Merged chips: a feat several characters share
await page.click('[data-tab=class]');
const multi = await page.$$eval('#list tbody tr', trs => trs.map(tr => ({ name: tr.cells[1].textContent.trim(), chips: tr.cells[6].querySelectorAll('.chip').length }))
  .filter(r => r.chips > 1).slice(0, 5));
console.log(`     shared class features: ${JSON.stringify(multi)}`);
check(multi.length > 0, 'entries shared across characters show several chips');

// Conflict detection: Master Spellcaster etc. Count rows with the conflict mark.
const conflicts = await page.$$eval('#list tbody tr', trs => trs.filter(tr => tr.cells[1].textContent.includes("⇄")).map(tr => tr.cells[1].textContent.trim()));
console.log(`     class-feature conflicts: ${conflicts.join(' | ') || 'none'}`);
check(!bob || conflicts.some(c => c.startsWith('Lightning Reflexes')), 'conflicting automation across characters flagged');

// Character filter
const first = await page.$eval('#f-char option:nth-child(2)', o => o.value);
await page.selectOption('#f-char', first);
const filtered = await page.$$eval('#list tbody tr', trs => trs.length);
await page.selectOption('#f-char', '');
const unfiltered = await page.$$eval('#list tbody tr', trs => trs.length);
check(filtered > 0 && filtered < unfiltered, `character filter narrows class features (${filtered} of ${unfiltered})`);

// Health tab
await page.click('[data-tab=health]');
const health = await page.$$eval('#list tbody tr', trs => trs.map(tr => tr.cells[4].textContent));
console.log(`     health issues (${health.length}): ${[...new Set(health)].slice(0, 12).join(' | ')}`);
check(health.length > 0, 'health tab lists issues');

// 3. Edit a feat with no automation.
await page.click('[data-tab=feat]');
await page.fill('#f-search', 'Reach Spell');
await page.click('#list tbody tr');
await page.fill('#e-auto', '[strength +2]');
let iss = await page.$eval('#e-issues', e => e.textContent);
check(/crashes the 21c dispatcher/.test(iss), `ability keyword flagged: ${iss.trim()}`);
await page.fill('#e-auto', '[EFFECT char SKILL: +2 status, perception]');
iss = await page.$eval('#e-issues', e => e.textContent);
check(/Perception reads PERC/.test(iss), `SKILL perception flagged: ${iss.trim()}`);
await page.fill('#e-auto', '[SKILL Arcana mater][EFFECT char skill: +1 status');
iss = await page.$eval('#e-issues', e => e.textContent);
check(/Unbalanced/.test(iss), `unbalanced brackets flagged: ${iss.trim()}`);
await page.fill('#e-auto', '[EFFECT char PERC: +1 status][SPEED +5]');
iss = await page.$eval('#e-issues', e => e.textContent);
check(iss.trim() === '', `clean string has no issues (${iss.trim() || 'none'})`);
check(await page.$eval('#e-include', e => e.checked), 'editing ticks "include in patch"');

// Second patch: a class feature with a conflict pick, if any, else a heritage
await page.fill('#f-search', '');
await page.click('[data-tab=class]');
if (conflicts.length) {
  await page.fill('#f-search', conflicts[0].replace(' ⇄', ''));
  await page.click('#list tbody tr');
  const n = await page.$$eval('[data-use]', b => b.length);
  await page.click('[data-use] >> nth=0');
  check(n > 1 && (await page.$eval('#e-include', e => e.checked)), `conflict "${conflicts[0]}": ${n} versions, picked one`);
  await page.fill('#f-search', '');
}
await page.click('[data-tab=ancestry]');
await page.fill('#f-search', 'Heritage');
await page.click('#list tbody tr');
const herName = await page.$eval('#e-name', e => e.value);
await page.fill('#e-auto', '[SENSES Low-light Vision]');
check(!/^Heritage/i.test(herName), `heritage patch key strips prefix: "${herName}"`);
await page.fill('#f-search', '');

// 4. Export
await page.waitForTimeout(400);
await page.click('[data-tab=export]');
await page.fill('#x-author', 'Test Author');
const btn = await page.textContent('#x-export');
check(/test-campaign-patches\.ext/.test(btn), `default file name: ${btn}`);
const [dl] = await Promise.all([page.waitForEvent('download'), page.click('#x-export')]);
const extPath = path.join(outDir, dl.suggestedFilename());
await dl.saveAs(extPath);
check(fs.existsSync(extPath), `downloaded ${dl.suggestedFilename()}`);

// 5. Save project and reopen it
const [pj] = await Promise.all([page.waitForEvent('download'), page.click('#btn-save')]);
const projPath = path.join(outDir, pj.suggestedFilename());
await pj.saveAs(projPath);
const proj = JSON.parse(fs.readFileSync(projPath, 'utf8'));
check(proj.chars.length === files.length && Object.keys(proj.patches).length >= 2, `project saved: ${proj.chars.length} chars, ${Object.keys(proj.patches).length} patches, ${fs.statSync(projPath).size} bytes`);

// Remove a character
await page.click('.char-pill button >> nth=0');
check((await page.$$('.char-pill')).length === files.length - 1, 'remove character button');

const page2 = await freshPage();
await page2.setInputFiles('#in-project', projPath);
await page2.waitForSelector('.char-pill');
const n2 = await tabCounts(page2);
check(JSON.stringify({ ...n2, export: 0, health: 0 }) === JSON.stringify({ ...all, export: 0, health: 0 }), `reopened project has the same entries: ${JSON.stringify(n2)}`);
check(n2.export === Object.values(proj.patches).filter(p => p.include).length && (await page2.inputValue('#campaign')) === 'Test Campaign',
  `project reopened: ${n2.export} patches, campaign kept`);

// 6. A note alone must not carry automation; ticking "include" takes the sheet's version; emoji stay valid XML
const page3 = await freshPage();
const asked = [];
page3.removeAllListeners('dialog');
let answer = false;
page3.on('dialog', d => { asked.push(d.message()); return answer ? d.accept() : d.dismiss(); });
await page3.setInputFiles('#in-chars', files[0]);
await page3.waitForSelector('.char-pill');
const data = () => page3.evaluate(() => genPatchData(extSettings()).split('local aPatches')[1]);
const withAuto = await page3.evaluate(() => { const r = [...rows.values()].find(r => r.tab === 'feat' && charAuto(r)); return { key: r.key, name: r.name, auto: charAuto(r) }; });
const pickRow = async name => { await page3.click('[data-tab=feat]'); await page3.fill('#f-search', name); await page3.click('#list tbody tr'); };
await pickRow(withAuto.name);
await page3.evaluate(() => { $('e-module').closest('details').open = true; });
await page3.fill('#e-module', 'Some Module');
check(!(await data()).includes('recordtype'), 'changed match settings alone export nothing');
await page3.fill('#e-note', 'Mind the range');
let out = await data();
check(out.includes('note = "Mind the range"') && !/automation =|actions =/.test(out), 'a note alone exports only the note');
check((await page3.inputValue('#e-auto')) === withAuto.auto, 'the editor still shows the automation of the sheet');
await page3.fill('#e-note', '');
await page3.uncheck('#e-include');
await page3.check('#e-include');
check((await data()).includes('automation = '), 'ticking "include" without a note exports the version of the sheet');
const spellName = await page3.evaluate(() => { const r = [...rows.values()].find(r => r.rt === 'spell' && (charActions(r) || []).length); return r && r.recName; });
if (spellName) {
  await page3.click('[data-tab=spell]'); await page3.fill('#f-search', spellName); await page3.click('#list tbody tr');
  await page3.fill('#e-note', 'Spell note');
  out = await data();
  check(out.includes('note = "Spell note"') && !/actions =/.test(out), 'a spell note leaves the actions alone');
}
check(await page3.evaluate(() => xmlEsc('a😀ü') === 'a&#128512;&#252;'), 'emoji in the extension name give valid XML');
// Unsaved work is not thrown away without asking; a damaged file changes nothing
await page3.setInputFiles('#in-project', projPath);
await page3.waitForTimeout(200);
check(asked.length === 1 && (await page3.$$('.char-pill')).length === 1, `opening a project asks first: ${asked[0]}`);
answer = true;
const bad = path.join(outDir, 'bad.json');
fs.writeFileSync(bad, JSON.stringify({ format: 'pf2e-patch-builder', chars: [{ name: 'X' }], patches: {} }));
await page3.setInputFiles('#in-project', bad);
await page3.waitForTimeout(200);
check((await page3.$$('.char-pill')).length === 1 && await page3.evaluate(() => dirty), 'a damaged project file leaves the present project alone');
await page3.setInputFiles('#in-project', projPath);
await page3.waitForFunction(n => document.querySelectorAll('.char-pill').length === n, files.length);
check(true, 'after a yes the project opens');
await page2.click('#btn-theme');

// A whole party in one file; names other extensions gave to spell copies; settings that would break the extension
const partyFile = path.join(outDir, 'party.xml');
const bodies = files.slice(0, 2).map(f => fs.readFileSync(f, 'utf8').match(/<character>[^]*<\/character>/)[0]);
fs.writeFileSync(partyFile, `<?xml version="1.0" encoding="utf-8"?>\n<root version="5.0">${bodies.join('')}</root>`);
const page4 = await freshPage();
await page4.setInputFiles('#in-chars', partyFile);
await page4.waitForSelector('.char-pill');
check((await page4.$$('.char-pill')).length === 2, 'a file with the whole party gives all its characters');
await page4.setInputFiles('#in-chars', partyFile);
await page4.waitForTimeout(300);
check((await page4.$$('.char-pill')).length === 2, '... and loading it again replaces them');
check(await page4.evaluate(() => ['Bolt (AE)', '(S) Bolt (Rank 3)', 'Bolt (Must Match Your Bloodline)', '*(B) Bolt *'].every(n => stripSpellTags(n) === 'Bolt')
  && stripSpellTags('Anima Invocation (Modified)') === 'Anima Invocation (Modified)'), 'names of spell copies lead to the record');
check(await page4.evaluate(() => { const g = [['Анна'], ['Олег'], ['Zoë'], ['Zoe'], ['Alice']], x = extSettings(), s = g.map(([n]) => groupSettings(x, n, g));
  return new Set(s.map(y => y.file)).size === 5 && new Set(s.map(y => y.slash)).size === 5 && s[4].slash === `${x.slash}_alice`; }), 'split files: every name gets its own file and command');
check(await page4.evaluate(() => { project.ext.loadorder = 'abc'; const a = extSettings().loadorder; project.ext.loadorder = '12'; const b = extSettings().loadorder;
  return a === '' && b === '12' && xmlEsc('a\u0001b') === 'ab'; }), 'load order takes numbers only, control characters are dropped');

check(errors.length === 0, `no page errors${errors.length ? ': ' + errors.join(' | ') : ''}`);
await browser.close();
server.kill();
console.log(failures ? `${failures} FAILED` : 'ALL PASSED');
process.exit(failures ? 1 : 0);
