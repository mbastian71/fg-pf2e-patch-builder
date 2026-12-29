# PF2e Patch Builder for Fantasy Grounds

A web page that repairs wrong or missing automation in the Pathfinder Second Edition ruleset (`PFRPG2`) of Fantasy Grounds
Unity. It reads your character exports, shows the `automation` strings and spell actions on them, lets you correct them, and
saves the corrections as an extension (`.ext`). On the GM's machine, the extension writes them onto the matching library records
while the campaign runs. Your module files stay unchanged, and `/pf2patch revert` undoes the changes to the library.

One project = one campaign = one extension, built from several characters.

**Early version:** in use in one group. Try a new patch in a test campaign first.

## Run

Download `index.html` from the
[latest release](https://github.com/mbastian71/fg-pf2e-patch-builder/releases/latest) and open it in a browser. That one file is everything: nothing to install, and nothing is uploaded.

## Workflow

1. Enter the campaign name. It sets the default extension name
   (`PF2e Patches: <Campaign>`), the file name (`<campaign-slug>-patches.ext`) and
   the script names (`PF2Patch_<Campaign>`), which are unique per campaign so two
   campaign extensions can coexist.
2. **Add characters…** (or drag in) the XML exports. Add more later, or remove one
   with ×. Entries are merged across characters. Chips show who has an entry, and
   you can filter by character.
3. Review the tabs. **Data health** flags:
   - missing automation
   - unbalanced or nested brackets
   - unknown keywords
   - `[strength …]`-style keywords, which crash the 21c dispatcher
   - `SKILL: … perception` effects (Perception only reads `PERC:`)
   - case-mistyped effect tags and bad ranks (e.g. `mater`)
   - characters that disagree on an entry's automation (⇄): pick the version in the
     editor
4. Click an entry and edit its automation. A cheat-sheet is in the editor, and the
   string is checked as you type. Editing ticks **Include in patch**. Match settings:
   - record type and name (case-insensitive)
   - parent: the class for class features, the ancestry for ancestry traits. This
     matters because "Weapon Specialization" exists in every class.
   - module filter: optional, default any module
   - source filter: optional, used only for character copies, see below
5. **Save project** writes `<slug>-patches.json`. It holds the settings, the patches,
   and a slim copy of the extracted entries, so it reopens without the XMLs.
   **Open project…** resumes.
6. **Patch & export → Export** downloads the `.ext`. Copy it to the
   `extensions` folder of your Fantasy Grounds data folder (Launcher › Settings › *Data
   Folder*) and tick it when you load the campaign.

A note alone, or changed match settings, never touch the record's automation. Ticking **Include in patch** without an edit exports the
version from the sheet.

**Optional:** if you use Claude or another AI assistant that supports MCP, the
[pf2e-mcp](https://github.com/mbastian71/pf2e-mcp) server can suggest automation strings and compare spell damage by rank.
Treat its answers as leads and check them against the rules text. Patch Builder doesn't need it.

## In Fantasy Grounds (host only)

- On load and whenever a module is opened, every patch is written where the record's
  current value differs. This is idempotent, and a one-line summary goes to the
  console (`/console`). Errors also go to chat.
- `/pf2patch list` shows each patch and whether it is set, with its modules.
- `/pf2patch apply` re-applies now.
- `/pf2patch revert` runs `DB.revert` on patched records and pauses auto-apply until
  `apply` or a reload. **Revert before disabling the extension**: FG keeps the
  patched values in `campaigns/<c>/moduledb/<module>.xml`. Revert drops *all* local
  edits on those records, not just automation. It also covers records from an earlier version of the extension whose patch you have
  removed since: revert, then `apply`. Their modules must be open. (Extensions exported with version 0.1.0 didn't keep that list yet: run their
  `revert` before you replace them.)
- If you renamed the campaign here or switched between one file and split files, `revert` names the records patched under the former name;
  `/pf2patch revert all` undoes those too.
- `/pf2patch_<campaign> …` is the same command under a per-campaign name. If two
  patch extensions are enabled, the last one loaded owns `/pf2patch`.

### Existing characters

Adding a library record to a PC copies it onto the sheet (`featlist`,
`specialabilitylist`, `traitlist`, `inventorylist`). The copy does not link back to
the module record, so a library patch only affects entries added afterwards. For
existing characters, one of these:

- **`/fix` from [PF2e Character Fixes](https://github.com/mbastian71/fg-pf2e-character-fixes)** (recommended, from version 0.4.1) compares each sheet
  with the patched library. It updates actions, rules text and permanent effects, and can undo it.
- Remove the entry and add it again.
- `/pf2patch chars` (preview) lists, per character, the copies a patch would change; details go to the console. `/pf2patch chars apply` writes
  **actions, single fields and table notes** onto those copies, but only where the copy holds a known value from before the patch: the
  library value, or one seen in the exports. Anything else is reported as "custom values". Notes are added to all matching copies.
  It never runs by itself, and `revert` doesn't cover character sheets.
  Automation strings are only counted, not written: without running them, their effects would be missing and nobody would notice.

## Limits

- Character exports don't say which module a feat, item or class feature came from.
  They only carry the book in `source`. Class, ancestry, background and deity links
  do name a module, and the editor shows that as "linked module". The default is
  therefore "any module": every loaded copy of a record with that name is patched.
- Library records name their source differently from the copies on sheets (e.g.
  "Player Core 2 - Pathfinder 2 ORC" vs "Player Core 2"), so the source filter only
  applies to `/pf2patch chars`.
- Spells are patched as a whole action list (`<actions>`), not an automation
  string. Damage and heal lines are editable (dice × rank stat, + dice, bonus + stat
  × multiplier, damage type); cast/effect actions are kept as they are. Copies are
  matched by name with player tags like `*(S) (B)` stripped. "Scale with rank" fills
  in the stat and offsets from the heighten text; review it, since it can't tell
  which line the text means (e.g. Slither's persistent damage).
- Feats and items with an action cost keep their mechanics in an activity: FG builds
  it from the library record's `<actions>` when the feat/item is added
  (`CharManager.createFeatActivity`), and the featlist/inventorylist copy keeps
  none. Patch Builder reads those actions from the sheet's activity and shows them
  under the feat/item ("Activity actions"), with editable effect labels (e.g. Bon
  Mot's `SKILL: -2 perception` → `PERC: -2 status`). The patch rewrites the library
  record's actions; `/pf2patch chars apply` updates existing activities
  (`recordtype` feat/item, same name). Editing only the actions leaves the
  automation string alone.
- Data health flags spells whose heighten text adds dice (or "additional" shards,
  rays…) while no damage/heal line scales with rank, and proposes the setting.
- Skills and activities are display only. Background automation is not in exports,
  so it shows as "(not in export)", but it can still be patched.
- Spell patches assume an extension can rebuild a module record's `actions` list
  (`DB.deleteChildren` + `DB.createChild`). Writing a single field was proven in
  FG; rebuilding a list was not yet.
- Heritage-feature (lookup feature) patches have no parent filter, so they match by
  name.
- The keyword list is hand-copied from PF2 Release 21c. Keywords registered by other
  extensions show as "unknown".
- The Lua code sticks to 5.1-compatible syntax, but is only tested under newer versions.

## For developers

- `patch_runtime.lua` is the source of the extension's runtime. After editing it, run `./embed_runtime.py` to update the copy
  in `index.html`; the tests fail if the two differ.
- **Tests:** `npm install`, then `tests/run.sh`. They use made-up characters and need Chromium, Python 3, `unzip`, `lua` and
  `luac`. Set `CHROMIUM` if it isn't `/usr/bin/chromium`.
- **Open project…** also takes a file of proposed patches made by another program; they appear unticked, for review.
  `tests/proposals.json` is an example.

## License

MIT, see `LICENSE`. Unofficial fan project, not affiliated with or endorsed by Paizo or SmiteWorks. It contains no ruleset code
and no rules text from their products. Keep extensions you export to your own table if they contain text from paid modules.
