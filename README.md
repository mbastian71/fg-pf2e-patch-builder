# PF2e Patch Builder for Fantasy Grounds

For GMs: correct wrong or missing automation in the library of the Pathfinder Second Edition ruleset (`PFRPG2`), so that **every** character gets the right
version from now on. A web page finds the problems in your group's character exports, you correct them, and it makes an extension (`.ext`) for your campaign.
Your module files stay unchanged, and it can be undone.

Only want to correct the characters you already have? Then [Character Fixes](https://github.com/mbastian71/fg-pf2e-character-fixes) is enough.

## Make a patch

1. Download `index.html` from the [latest release](https://github.com/mbastian71/fg-pf2e-patch-builder/releases/latest) and open it in a browser. Nothing to
   install, and nothing is uploaded.
2. Enter the campaign name.
3. **Add characters…**: the `.xml` files you get from `/exportchar` in Fantasy Grounds.
4. Go through the tabs. **Data health** shows what looks wrong. Click an entry, correct it, and it is ticked for the patch.
5. **Save project**, so you can continue later with **Open project…**
6. **Patch & export › Export** gives you `<campaign>-patches.ext`.

## Use it in Fantasy Grounds (GM)

1. Put the `.ext` into the `extensions` folder of your data folder (Launcher › Settings › *Data Folder*), restart, and tick it when you load the campaign.
   The patches apply by themselves.
2. **Characters keep their old copies.** To bring the corrections to existing sheets, use `/fix` from
   [Character Fixes](https://github.com/mbastian71/fg-pf2e-character-fixes) 0.4.1 or newer, or remove the entry and add it again.
3. **Before you remove or replace the extension, type `/pf2patch revert`.** Otherwise the changed values stay in the campaign. It also drops your own edits on
   those records.

| Command | Does |
|---|---|
| `/pf2patch list` | Shows each patch and whether it is set |
| `/pf2patch revert` | Undoes all patches in the library until `apply` or the next load |
| `/pf2patch apply` | Applies them again |

**Early version:** in use in one group. Try a new patch in a test campaign first.

## More

[Details](docs/DETAILS.md): match settings, all commands, limits, developer notes. **Optional:** with an AI assistant, the
[pf2e-mcp](https://github.com/mbastian71/pf2e-mcp) server can suggest automation strings. Check them against the rules text.

## License

MIT, see `LICENSE`. Unofficial fan project, not affiliated with or endorsed by Paizo or SmiteWorks. It contains no ruleset code
and no rules text from their products. Keep extensions you export to your own table if they contain text from paid modules.
