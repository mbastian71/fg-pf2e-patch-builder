-- Note and field patches in patch_runtime.lua, with records under root-level containers ("client" modules):
-- a note is our warning paragraph appended to a record's description; fields are set on the record.
-- Usage: lua tests/note_runtime_test.lua <patch_runtime.lua>

local nFail = 0;
local function check(b, s)
	print((b and "ok   " or "FAIL ") .. s);
	if not b then
		nFail = nFail + 1;
	end
end

-- Flat stub: a node is { name, module, fields = { [name] = value }, kids = { [name] = node } }.
local function node(sName, sModule, tFields)
	return { name = sName, module = sModule or "", fields = tFields or {}, kids = {} };
end
local lib = node("reference.spells.massacre@PC", "PC", { name = "Massacre", description = "", effects = "<p>Stock text.</p>" });
local other = node("reference.spells.fireball@PC", "PC", { name = "Fireball", description = "<p>Boom.</p>" });
local toughness = node("reference.feats.toughness@PC", "PC", { name = "Toughness", effectsbenefits = "<p>Feat text.</p>" });
local junk = node("reference.backgrounds.junkcollector@PC2", "PC2", { name = "Junk Collector", text = "<p>Background text.</p>" });
local katana = node("item.katana@TX", "TX", { name = "Katana", damagetype = "S", traits = "Deadly d8" });
local katanaPC = node("reference.weapon.katana@PC", "PC", { name = "Katana", damagetype = "slashing" });
local sticky = node("spell.stickyfire@BC", "BC", { name = "Sticky Fire", effects = "<p>Fire.</p>",
	description = "<p><b>[Table note]</b> Left by an older runtime.</p>" });
local invKatana = node("charsheet.id-00001.inventorylist.id-00001", "", { name = "Katana", damagetype = "S" });
local copy = node("charsheet.id-00001.spellset.id-00001.levels.level9.spells.id-00001", "", { name = "*(S) Massacre", effects = "<p>Stock text.</p>" });
local char = node("charsheet.id-00001", "", { name = "Alice" });
local set = node("id-00001");
local lv = node("level9");
lv.kids.spells = node("spells");
lv.kids.spells.kids["id-00001"] = copy;
set.kids.levels = node("levels");
set.kids.levels.kids.level9 = lv;
char.kids.spellset = node("spellset");
char.kids.inventorylist = node("inventorylist");
char.kids.inventorylist.kids["id-00001"] = invKatana;
char.kids.spellset.kids["id-00001"] = set;

local aChat, aConsole, tSlash, aReverted = {}, {}, {}, {};
local function walk(n, sPath)
	for sPart in string.gmatch(sPath or "", "[^%.]+") do
		n = n and n.kids[sPart];
	end
	return n;
end
DB = {
	getChildrenGlobal = function(sPath)
		if sPath == "reference.spells" then
			return { a = lib, b = other };
		elseif sPath == "spell" then
			return { c = sticky };
		elseif sPath == "reference.feats" then
			return { g = toughness };
		elseif sPath == "reference.backgrounds" then
			return { h = junk };
		elseif sPath == "item" then
			return { d = katana };
		elseif sPath == "reference.weapon" then
			return { e = katanaPC };
		end
		return {};
	end,
	getChildren = function(n, sPath)
		if n == "charsheet" then
			return { ["id-00001"] = char };
		end
		n = sPath and walk(n, sPath) or n;
		return n and n.kids or {};
	end,
	getChild = function(n, sPath) return walk(n, sPath); end,
	getValue = function(n, sField, vDefault)
		local v = n.fields[sField];
		if v == nil then
			return vDefault;
		end
		return v;
	end,
	setValue = function(n, sField, _, vValue) n.fields[sField] = vValue; end,
	getModule = function(n) return n.module; end,
	getPath = function(n) return n.name; end,
	getName = function(n) return n.name; end,
	getType = function() return "node"; end,
	revert = function(sPath) aReverted[#aReverted + 1] = sPath; end,
};
Session = { IsHost = true };
Debug = { console = function(s) aConsole[#aConsole + 1] = s; end, chat = function(s) aChat[#aChat + 1] = s; end };
ChatManager = { SystemMessage = function(s) aChat[#aChat + 1] = s; end };
Comm = { registerSlashHandler = function(s, f) tSlash[s] = f; end };
Module = { addEventHandler = function() end };

local tEnv = setmetatable({}, { __index = _G });
local f = assert(loadfile(arg[1], "t", tEnv));
if setfenv then
	setfenv(f, tEnv);
end
f();

local sNote = "FG rolls rank 9 only; at 10th use 10d6 / 115 <by hand> & check.";
tEnv.setup({
	{ recordtype = "spell", name = "Massacre", parent = "", module = "", source = "", note = sNote },
	{ recordtype = "spell", name = "Sticky Fire", parent = "", module = "", source = "", note = "Root-level spell." },
	{ recordtype = "item", name = "Katana", parent = "", module = "", source = "", fields = { { "damagetype", "string", "slashing" } }, original = { "damagetype=S" } },
}, { name = "Test", slash = "pf2patch" });
check(sticky.fields.effects == "<p>Fire.</p><p><b>[Table note]</b> Root-level spell.</p>", "spell under the root 'spell' container is found; note goes into effects");
check(sticky.fields.description == "", "a note left in description by an older runtime is removed");
check(katana.fields.damagetype == "slashing" and katana.fields.traits == "Deadly d8", "field patch sets damagetype on the root 'item' record, other fields kept");
check(katanaPC.fields.damagetype == "slashing", "already-correct copy untouched");
local sWant = "<p><b>[Table note]</b> FG rolls rank 9 only; at 10th use 10d6 / 115 &lt;by hand&gt; &amp; check.</p>";
check(lib.fields.effects == "<p>Stock text.</p>" .. sWant, "note appended, escaped (" .. lib.fields.effects .. ")");
check(other.fields.description == "<p>Boom.</p>" and other.fields.effects == nil, "other spell untouched");
check(string.find(aConsole[#aConsole] or "", "3 written, 1 already set", 1, true) ~= nil, "counted (" .. tostring(aConsole[#aConsole]) .. ")");

tSlash.pf2patch(nil, "apply");
check(lib.fields.effects == "<p>Stock text.</p>" .. sWant, "second apply leaves one note");
check(string.find(aChat[#aChat] or "", "0 written, 4 already set", 1, true) ~= nil, "second apply writes nothing (" .. tostring(aChat[#aChat]) .. ")");

tSlash.pf2patch(nil, "list");
local sList = table.concat(aChat, "\n");
check(string.find(sList, "(note): 1/1 set", 1, true) ~= nil, "list shows the note as set");
check(string.find(sList, "(fields): 2/2 set", 1, true) ~= nil, "list shows the field patch as set");

tSlash.pf2patch(nil, "chars preview");
check(copy.fields.effects == "<p>Stock text.</p>", "chars preview writes nothing");
tSlash.pf2patch(nil, "chars apply");
check(copy.fields.effects == "<p>Stock text.</p>" .. sWant, "chars apply appends the note to the sheet copy");
check(invKatana.fields.damagetype == "slashing", "chars apply fixes the inventory copy's damagetype");
tSlash.pf2patch(nil, "chars apply");
check(copy.fields.effects == "<p>Stock text.</p>" .. sWant, "chars apply is idempotent");

-- A changed note replaces ours instead of stacking (fresh runtime instance).
local tEnv2 = setmetatable({}, { __index = _G });
local f2 = assert(loadfile(arg[1], "t", tEnv2));
if setfenv then
	setfenv(f2, tEnv2);
end
f2();
tEnv2.setup({ { recordtype = "spell", name = "Massacre", parent = "", module = "", source = "", note = "New note." } }, { name = "Test", slash = "pf2patch" });
check(lib.fields.effects == "<p>Stock text.</p><p><b>[Table note]</b> New note.</p>", "changed note replaces the old one (" .. lib.fields.effects .. ")");

-- FG reformats formattedtext on save: "<p>\n\t<b>[Table note] </b>text</p>". The note must still be
-- recognised, and duplicates left by an older runtime must collapse to one.
local function fgSaved(sText)
	return "\n\t\t\t\t\t<p>\n\t\t\t\t\t\t<b>[Table note] </b>" .. sText .. "</p>";
end
lib.fields.effects = "<p>Stock text.</p>" .. fgSaved("New note.") .. "\n\t\t\t\t";
local tEnv3 = setmetatable({}, { __index = _G });
local f3 = assert(loadfile(arg[1], "t", tEnv3));
if setfenv then
	setfenv(f3, tEnv3);
end
f3();
aConsole = {};
tEnv3.setup({ { recordtype = "spell", name = "Massacre", parent = "", module = "", source = "", note = "New note." } }, { name = "Test", slash = "pf2patch" });
check(string.find(aConsole[#aConsole] or "", "0 written, 1 already set", 1, true) ~= nil, "FG-reformatted note recognised (" .. tostring(aConsole[#aConsole]) .. ")");
lib.fields.effects = "<p>Stock text.</p>" .. fgSaved("New note.") .. fgSaved("New note.") .. "\n\t\t\t\t";
tSlash.pf2patch(nil, "apply");
local _, nNotes = string.gsub(lib.fields.effects, "%[Table note%]", "");
check(nNotes == 1 and string.find(lib.fields.effects, "<p>Stock text.</p>", 1, true) == 1, "duplicated notes collapse to one, stock text kept (" .. lib.fields.effects .. ")");
tSlash.pf2patch(nil, "apply");
check(string.find(aChat[#aChat] or "", "0 written", 1, true) ~= nil, "then idempotent (" .. tostring(aChat[#aChat]) .. ")");

local tEnv4 = setmetatable({}, { __index = _G });
local f4 = assert(loadfile(arg[1], "t", tEnv4));
if setfenv then
	setfenv(f4, tEnv4);
end
f4();
tEnv4.setup({
	{ recordtype = "feat", name = "Toughness", parent = "", module = "", source = "", note = "Feat note." },
	{ recordtype = "background", name = "Junk Collector", parent = "", module = "", source = "", note = "Background note." },
}, { name = "Test", slash = "pf2patch" });
check(toughness.fields.effectsbenefits == "<p>Feat text.</p><p><b>[Table note]</b> Feat note.</p>" and toughness.fields.description == nil,
	"feat note goes into effectsbenefits");
check(junk.fields.text == "<p>Background text.</p><p><b>[Table note]</b> Background note.</p>", "background note goes into text");

-- Revert also undoes note-only patches, once per record.
aReverted = {};
tSlash.pf2patch(nil, "revert");
local sRev = table.concat(aReverted, " ");
check(string.find(sRev, "reference.feats.toughness@PC", 1, true) ~= nil and string.find(sRev, "reference.backgrounds.junkcollector@PC2", 1, true) ~= nil,
	"revert includes note-only records (" .. sRev .. ")");

-- Module filter: alternatives separated by "|", a book name matches "<prefix>-<book>" or "<prefix> <book>".
local legacy = node("reference.spells.massacre@CRB", "Pathfinder Second Edition Core Rules", { name = "Massacre", effects = "<p>Old.</p>" });
local orc = node("reference.spells.massacre@ORC", "PF2-ORC-Player Core", { name = "Massacre", effects = "<p>ORC.</p>" });
local pc2 = node("reference.spells.massacre@PC2", "Pathfinder 2 - Player Core 2", { name = "Massacre", effects = "<p>PC2.</p>" });
local fGet = DB.getChildrenGlobal;
DB.getChildrenGlobal = function(sPath)
	if sPath == "reference.spells" then
		return { a = legacy, b = orc, c = pc2 };
	end
	return {};
end
local tEnv5 = setmetatable({}, { __index = _G });
local f5 = assert(loadfile(arg[1], "t", tEnv5));
if setfenv then
	setfenv(f5, tEnv5);
end
f5();
tEnv5.setup({ { recordtype = "spell", name = "Massacre", parent = "", module = "PZOSMWPZO12001FG|Pathfinder 2 - Player Core|Player Core", source = "", note = "Filtered." } },
	{ name = "Test", slash = "pf2patch" });
check(string.find(orc.fields.effects, "Filtered.", 1, true) ~= nil, "book name matches the ORC module");
check(legacy.fields.effects == "<p>Old.</p>", "legacy module with the same name untouched");
check(pc2.fields.effects == "<p>PC2.</p>", "'Player Core' does not match 'Player Core 2'");
DB.getChildrenGlobal = fGet;

-- String-typed number fields from older exports are written as numbers.
local tTyped = {};
local fSet, fCreate, fDel = DB.setValue, DB.createChild, DB.deleteChildren;
DB.setValue = function(n, sField, sType, v) tTyped[sField] = { sType, v }; end
DB.createChild = function() return node("x"); end
DB.deleteChildren = function() end
local wall = node("reference.spells.wallofice@PC", "PC", { name = "Wall of Ice" });
DB.getChildrenGlobal = function(sPath) return sPath == "reference.spells" and { a = wall } or {}; end
local tEnv6 = setmetatable({}, { __index = _G });
local f6 = assert(loadfile(arg[1], "t", tEnv6));
if setfenv then
	setfenv(f6, tEnv6);
end
f6();
tEnv6.setup({ { recordtype = "spell", name = "Wall of Ice", parent = "", module = "", source = "", sig = "x",
	actions = { { f = { { "type", "string", "effect" }, { "effectdcmod", "string", "0" }, { "durmult", "string", "1" } } } } } },
	{ name = "Test", slash = "pf2patch" });
check(tTyped.effectdcmod and tTyped.effectdcmod[1] == "number" and tTyped.effectdcmod[2] == 0, "effectdcmod written as number 0");
check(tTyped.durmult and tTyped.durmult[1] == "number" and tTyped.durmult[2] == 1, "durmult written as number 1");
check(tTyped.type and tTyped.type[1] == "string", "other string fields stay strings");
DB.setValue, DB.createChild, DB.deleteChildren, DB.getChildrenGlobal = fSet, fCreate, fDel, fGet;

if nFail > 0 then
	print(nFail .. " FAILED");
	os.exit(1);
end
print("note runtime: all passed");
