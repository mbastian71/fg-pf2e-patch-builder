// Writes the made-up characters the browser tests load: Alice.xml (sorcerer) and Bob.xml (rogue).
// Same structure as a Fantasy Grounds character export, reduced to what Patch Builder reads.
// Usage: node tests/fixtures.mjs <out-dir>
import fs from 'node:fs';
import path from 'node:path';

const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const el = (tag, v) => Array.isArray(v) ? `<${tag}>${v.map((x, i) => node(`id-${String(i + 1).padStart(5, '0')}`, x)).join('')}</${tag}>`
  : v && typeof v === 'object' ? (v.dice ? `<${tag} type="dice">${v.dice}</${tag}>` : node(tag, v))
  : `<${tag} type="${typeof v === 'number' ? 'number' : 'string'}">${esc(v)}</${tag}>`;
const node = (tag, o) => `<${tag}>${Object.entries(o).map(([k, v]) => el(k, v)).join('')}</${tag}>`;

const link = (type, id, module) => ({ class: type, recordname: `reference.${id}@${module}` });
const feat = (name, traits, level, automation = '') => ({ name, traits, level, automation, source: 'Player Core' });
const feature = (name, classname, level, automation = '') => ({ name, classname, source: classname, level, automation });
const trait = (name, source, automation = '') => ({ name, source, automation });
const items = names => names.map((name, i) => ({ name, type: 'Adventuring Gear', cost: '1 gp', level: i % 5, source: 'Player Core', automation: '' }));
const SKILLS = ['Acrobatics', 'Arcana', 'Athletics', 'Crafting', 'Deception', 'Diplomacy', 'Intimidation', 'Medicine',
  'Nature', 'Occultism', 'Performance', 'Religion', 'Society', 'Stealth', 'Survival', 'Thievery'];
const skills = SKILLS.map((label, i) => ({ label, proflevel: i % 3 ? 'trained' : 'untrained', total: i }));

const GEAR = ['Backpack', 'Bedroll', 'Chalk', 'Flint and Steel', 'Rope', 'Rations', 'Torch', 'Waterskin', 'Grappling Hook', 'Mirror', 'Lantern', 'Crowbar'];
const shards = (dice, bonus) => [{ type: 'damage', damagelist: [{ dice: { dice }, bonus, type: 'force' }] }];
const barrage = (name, dice, bonus) => ({ name, level: 1, source: 'Player Core', heightened: '(+2) one additional shard for each action spent', actions: shards(dice, bonus) });
const bonMot = {
  name: 'Bon Mot', recordtype: 'feat', category: 'Feat', source: 'Player Core 2',
  actions: [{ type: 'effect', label: 'Bon Mot; SKILL: -2 perception, status; SAVE: -2 status, will' },
    { type: 'effect', label: 'Bon Mot (crit); SKILL: -3 perception, status; SAVE: -3 status, will' }],
};

const alice = {
  name: 'Alice', level: 9, race: 'Elf', racelink: link('reference_race', 'races.elf', 'Test Module A'),
  classes: [{ name: 'Sorcerer', level: 9, shortcut: link('reference_class', 'classes.sorcerer', 'Test Module A') }],
  background: 'Scholar', backgroundlink: link('reference_background', 'backgrounds.scholar', 'Test Module A'),
  featlist: [feat('Reach Spell', 'Concentrate, Sorcerer, Spellshape', 1), { ...feat('Bon Mot', 'Auditory, General, Skill', 2), source: 'Player Core 2' },
    feat('Toughness', 'General', 3, '[HP miscperlevel 1]'), feat('Fleet', 'General', 7, '[SPEED +5]'),
    feat('Nimble Elf', 'Elf', 1, '[SPEED +5]'), feat('Wizard Dedication', 'Archetype, Dedication', 4), feat('Battle Medicine', 'General, Skill', 2)],
  specialabilitylist: [{ name: 'Imperial', category: 'Bloodline', source: 'Player Core 2', automation: '' }, feature('Sorcerer Spellcasting', 'Sorcerer', 1, '[SPELLCLASS add spontaneous|Sorcerer|arcane|charisma]'),
    feature('Signature Spells', 'Sorcerer', 3), feature('Magical Fortitude', 'Sorcerer', 5, '[fortitude expert]'),
    feature('Expert Spellcaster', 'Sorcerer', 7, '[SPELLCLASSPROF sdc|all|expert]')],
  traitlist: [trait('Heritage - Woodland Elf', 'Elf'), trait('Low-Light Vision', 'Elf', '[SENSES Low-light Vision]'), trait('Speed', 'Elf', '[SPEED =30]')],
  inventorylist: items([...GEAR, 'Staff']),
  skilllist: skills,
  spellset: [{ label: 'Sorcerer', levels: {
    level1: { spells: [barrage('*(S) (B) Force Barrage *', 'd4', 1)] },
    level3: { spells: [barrage('(S) Force Barrage', '2d4', 2)] },
    level5: { spells: [barrage('(S) Force Barrage', '3d4', 3)] },
  } }],
  activityset: [{ label: 'Actions', sections: [{ activities: [bonMot] }] }],
};
const bob = {
  name: 'Bob', level: 8, race: 'Human', racelink: link('reference_race', 'races.human', 'Test Module A'),
  classes: [{ name: 'Rogue', level: 8, shortcut: link('reference_class', 'classes.rogue', 'Test Module A') }],
  background: 'Criminal', backgroundlink: link('reference_background', 'backgrounds.criminal', 'Test Module A'),
  featlist: [feat('Nimble Dodge', 'Reaction, Rogue', 1), feat('Mobility', 'Rogue', 2), feat('Toughness', 'General', 3, '[HP miscperlevel 1]'),
    feat('Battle Medicine', 'General, Skill', 2), feat('Natural Ambition', 'Human', 1), feat('Gang Up', 'Rogue', 6), feat('Pickpocket', 'General, Skill', 1)],
  specialabilitylist: [feature('Sneak Attack', 'Rogue', 1), feature('Surprise Attack', 'Rogue', 1), feature('Deny Advantage', 'Rogue', 3),
    feature('Weapon Tricks', 'Rogue', 5, '[ATTACK category|simple weapons|expert]'), feature('Lightning Reflexes', 'Rogue', 7, '[reflex expert]')],
  traitlist: [trait('Heritage - Versatile Human', 'Human'), trait('Speed', 'Human', '[SPEED =25]'), trait('Size', 'Human')],
  inventorylist: items([...GEAR, 'Dagger', "Thieves' Tools"]),
  skilllist: skills,
  activityset: [{ label: 'Actions', sections: [{ activities: [{ name: 'Nimble Dodge', recordtype: 'feat', category: 'Feat',
    actions: [{ type: 'effect', label: 'Nimble Dodge; AC: 2 circumstance' }] }] }] }],
};

const out = path.resolve(process.argv[2]);
fs.mkdirSync(out, { recursive: true });
for (const c of [alice, bob]) fs.writeFileSync(path.join(out, `${c.name}.xml`), `<?xml version="1.0" encoding="utf-8"?>\n<root version="5.0">${node('character', c)}</root>\n`);
