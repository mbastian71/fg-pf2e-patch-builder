-- Exercises patch_runtime.lua under plain Lua with stub FG globals.
-- Usage: lua tests/runtime_test.lua <patch_runtime.lua> [generated patch_data.lua]

local sRuntime, sData = arg[1], arg[2];
local nFail = 0;
local function check(b, s)
	if b then
		print("ok   " .. s);
	else
		nFail = nFail + 1;
		print("FAIL " .. s);
	end
end

-- ── Stub database ──
local function rec(path, module, fields, kids)
	return { path = path, module = module, fields = fields, orig = {}, kids = kids or {} };
end
local tModuleRoots, aConsole, aChat, aSystem, tSlash, tEvents = {}, {}, {}, {}, {}, {};
local nSetCalls = 0;
local tFailPath = {};

local function snapshot(node)
	for k, v in pairs(node.fields) do
		node.orig[k] = v;
	end
end

local function setupDb()
	tModuleRoots = {
		["reference.feats"] = {
			rec("reference.feats.bonmot@ModA", "ModA", { name = "Bon Mot", automation = "" }),
			rec("reference.feats.bonmot@ModB", "ModB", { name = "bon mot ", automation = "" }),
			rec("reference.feats.toughness@ModA", "ModA", { name = "Toughness", automation = "[HP miscperlevel 1]" }),
			rec("feat.id-00001", "", { name = "Bon Mot", automation = "" }),
		},
		["reference.classes"] = {
			rec("reference.classes.sorc@ModB", "ModB", { name = "Sorcerer" }, { classfeatures = {
				rec("reference.classes.sorc.classfeatures.ws@ModB", "ModB", { name = "Weapon Specialization", automation = "[EFFECT char DMG: 2 expert]" }) } }),
			rec("reference.classes.monk@ModB", "ModB", { name = "Monk" }, { classfeatures = {
				rec("reference.classes.monk.classfeatures.ws@ModB", "ModB", { name = "Weapon Specialization", automation = "[EFFECT char DMG: 2 expert]" }) } }),
		},
		["reference.lookupdata"] = {
			rec("reference.lookupdata.umbral@ModA", "ModA", { name = "Umbral Gnome", automation = "" }),
			rec("reference.lookupdata.broken@ModA", "ModA", { name = "Broken Record", automation = "" }),
		},
	};
	for _, list in pairs(tModuleRoots) do
		for _, node in ipairs(list) do
			snapshot(node);
			for _, sub in pairs(node.kids) do
				for _, child in ipairs(sub) do
					snapshot(child);
				end
			end
		end
	end
	tFailPath["reference.lookupdata.broken@ModA"] = true;
end

local function charEntry(fields)
	return rec("charsheet.x", "", fields);
end
local tCharsheet = {
	{ fields = { name = "Alice" }, kids = {
		featlist = { charEntry({ name = "Bon Mot", source = "Player Core 2", automation = "" }) },
		specialabilitylist = { charEntry({ name = "Weapon Specialization", classname = "Sorcerer", source = "Sorcerer", automation = "[EFFECT char DMG: 2 expert]" }) },
		traitlist = { charEntry({ name = "Heritage - Umbral Gnome", source = "Gnome", automation = "" }) },
	} },
	{ fields = { name = "Bob" }, kids = {
		featlist = {
			charEntry({ name = "Bon Mot", source = "Player Core 2", automation = "[EFFECT char My own thing]" }),
			charEntry({ name = "Bon Mot", source = "Other Book", automation = "" }),
		},
		specialabilitylist = { charEntry({ name = "Weapon Specialization", source = "Monk", automation = "[EFFECT char DMG: 2 expert]" }) },
	} },
};

local function nodeValue(node, field, default)
	local v = node.fields[field];
	if v == nil then
		return default;
	end
	return v;
end

DB = {
	getChildrenGlobal = function(path)
		local t = {};
		for i, node in ipairs(tModuleRoots[path] or {}) do
			t["id-" .. i] = node;
		end
		return t;
	end,
	getChildren = function(node, child)
		if node == "charsheet" then
			local t = {};
			for i, c in ipairs(tCharsheet) do
				t["id-" .. i] = c;
			end
			return t;
		end
		local t = {};
		for i, c in ipairs(node.kids[child] or {}) do
			t["id-" .. i] = c;
		end
		return t;
	end,
	getValue = function(node, field, default)
		return nodeValue(node, field, default);
	end,
	setValue = function(node, field, sType, v)
		assert(sType == "string");
		if node.path and tFailPath[node.path] then
			error("write refused");
		end
		nSetCalls = nSetCalls + 1;
		node.fields[field] = v;
	end,
	getModule = function(node)
		return node.module;
	end,
	getPath = function(node)
		return node.path;
	end,
	revert = function(path)
		for _, list in pairs(tModuleRoots) do
			for _, node in ipairs(list) do
				local aAll = { node };
				for _, sub in pairs(node.kids) do
					for _, child in ipairs(sub) do
						table.insert(aAll, child);
					end
				end
				for _, n in ipairs(aAll) do
					if n.path == path then
						for k, v in pairs(n.orig) do
							n.fields[k] = v;
						end
					end
				end
			end
		end
	end,
};
Session = { IsHost = true };
Comm = { registerSlashHandler = function(s, f) tSlash[s] = f; end };
Module = { addEventHandler = function(s, f) tEvents[s] = f; end };
Debug = {
	console = function(s) table.insert(aConsole, s); end,
	chat = function(s) table.insert(aChat, s); end,
};
ChatManager = { SystemMessage = function(s) table.insert(aSystem, s); end };
StringManager = { trim = function(s) return (string.gsub(s, "^%s*(.-)%s*$", "%1")); end };

-- Load a file as an FG package: its own global table, falling back to _G.
local function loadPackage(sPath, tExtra)
	local env = setmetatable(tExtra or {}, { __index = _G });
	local f = assert(loadfile(sPath, "t", env));
	f();
	return env;
end

local function find(list, pat)
	for _, s in ipairs(list) do
		if string.find(s, pat) then
			return s;
		end
	end
	return nil;
end

-- ── Non-host does nothing ──
setupDb();
Session.IsHost = false;
local Runtime = loadPackage(sRuntime);
Runtime.setup({ { recordtype = "feat", name = "Bon Mot", automation = "[X]" } }, { name = "T", slash = "t" });
check(nSetCalls == 0 and next(tSlash) == nil, "client: no writes, no slash command");
Session.IsHost = true;

-- ── Apply on setup ──
Runtime = loadPackage(sRuntime);
local aPatches = {
	{ recordtype = "feat", name = "Bon Mot", module = "moda", automation = "[EFFECT char PERC: -2 status]", original = { "[OLD bon mot]" } },
	{ recordtype = "classfeature", name = "weapon specialization", parent = "Sorcerer", automation = "[EFFECT char DMG: 2 expert; DMG: 3 master]" },
	{ recordtype = "lookupdata", name = "Umbral Gnome", automation = "[SENSES Darkvision]" },
	{ recordtype = "lookupdata", name = "Broken Record", automation = "[NONE]" },
	{ recordtype = "feat", name = "Toughness", automation = "[HP miscperlevel 1]" },
	{ recordtype = "feat", name = "Not There", automation = "[NONE]" },
	{ recordtype = "bogus", name = "X", automation = "[NONE]" },
};
Runtime.setup(aPatches, { name = "Test Patches", slash = "pf2patch_test" });
local feats = tModuleRoots["reference.feats"];
local classes = tModuleRoots["reference.classes"];
check(feats[1].fields.automation == "[EFFECT char PERC: -2 status]", "module filter: ModA Bon Mot written");
check(feats[2].fields.automation == "", "module filter: ModB Bon Mot untouched");
check(feats[4].fields.automation == "", "campaign record untouched");
check(classes[1].kids.classfeatures[1].fields.automation == "[EFFECT char DMG: 2 expert; DMG: 3 master]", "parent filter: Sorcerer feature written");
check(classes[2].kids.classfeatures[1].fields.automation == "[EFFECT char DMG: 2 expert]", "parent filter: Monk feature untouched");
check(tModuleRoots["reference.lookupdata"][1].fields.automation == "[SENSES Darkvision]", "lookupdata written");
check(find(aConsole, "skipped invalid patch: bogus") ~= nil, "invalid record type skipped");
local sSummary = find(aConsole, "patches;");
print("     summary: " .. tostring(sSummary));
check(sSummary and string.find(sSummary, "6 patches; 3 written, 1 already set, 1 not found, 1 errors", 1, true) ~= nil, "summary counts");
check(find(aChat, "error: reference.lookupdata.broken@ModA") ~= nil, "write error reported via Debug.chat");
check(tSlash["pf2patch"] ~= nil and tSlash["pf2patch_test"] ~= nil, "slash commands registered");
check(tEvents["onModuleLoad"] ~= nil, "module load handler registered");

-- ── Idempotent ──
local nBefore = nSetCalls;
Runtime.onTabletopInit();
check(nSetCalls == nBefore, "second pass writes nothing (only the refused record is retried)");

-- ── Module load: only that module ──
feats[1].fields.automation = "";       -- pretend ModA was reloaded fresh
classes[1].kids.classfeatures[1].fields.automation = "[EFFECT char DMG: 2 expert]";
nBefore = nSetCalls;
tEvents["onModuleLoad"]("ModB");
check(nSetCalls == nBefore + 1 and feats[1].fields.automation == "", "onModuleLoad(ModB) patches only ModB records");
tEvents["onModuleLoad"]("ModA");
check(feats[1].fields.automation == "[EFFECT char PERC: -2 status]", "onModuleLoad(ModA) patches ModA");

-- ── list ──
aSystem = {};
tSlash["pf2patch"](nil, "list");
check(find(aSystem, "feat 'Bon Mot': 1/1 set %[ModA%]") ~= nil, "list shows set state");
check(find(aSystem, "feat 'Not There': not found") ~= nil, "list shows missing");

-- ── revert, suspend, apply ──
aSystem = {};
tSlash["pf2patch"](nil, "revert");
check(feats[1].fields.automation == "" and classes[1].kids.classfeatures[1].fields.automation == "[EFFECT char DMG: 2 expert]", "revert restores module values");
check(feats[3].fields.automation == "[HP miscperlevel 1]", "revert of unchanged-value record harmless");
check(find(aSystem, "reverted 4 records") ~= nil, "revert count");
tEvents["onModuleLoad"]("ModA");
check(feats[1].fields.automation == "", "after revert, module load does not re-apply");
tSlash["pf2patch"](nil, "apply");
check(feats[1].fields.automation == "[EFFECT char PERC: -2 status]", "/pf2patch apply re-applies");

-- ── chars preview / apply ──
local tev, sen = tCharsheet[1].kids, tCharsheet[2].kids;
aSystem, aConsole = {}, {};
nBefore = nSetCalls;
tSlash["pf2patch"](nil, "chars");
check(nSetCalls == nBefore, "chars preview writes nothing");
local sPrev = find(aSystem, "chars preview:");
print("     " .. tostring(sPrev));
-- Alice: Bon Mot (empty), Weapon Spec (Sorcerer, library pre-patch value), Umbral heritage = 3 change.
-- Bob: custom Bon Mot skipped, Bon Mot from "Other Book" ignored? no source filter on patch -> empty -> change;
--        Monk Weapon Specialization does not match parent Sorcerer.
check(sPrev and string.find(sPrev, "4 would change, 1 skipped (custom automation)", 1, true) ~= nil, "preview counts");
check(find(aConsole, "Bob / Bon Mot skipped, custom automation") ~= nil, "custom automation reported");
tSlash["pf2patch"](nil, "chars apply");
check(tev.featlist[1].fields.automation == "[EFFECT char PERC: -2 status]", "char feat copy updated");
check(tev.specialabilitylist[1].fields.automation == "[EFFECT char DMG: 2 expert; DMG: 3 master]", "char class feature (pre-patch library value) updated");
check(tev.traitlist[1].fields.automation == "[SENSES Darkvision]", "heritage copy ('Heritage - ' prefix) updated");
check(sen.featlist[1].fields.automation == "[EFFECT char My own thing]", "custom automation not overwritten");
check(sen.specialabilitylist[1].fields.automation == "[EFFECT char DMG: 2 expert]", "parent filter on char copies");
check(find(aConsole, 'chars: Alice / Bon Mot "" %-> "%[EFFECT char PERC: %-2 status%]"') ~= nil, "change logged old -> new");
-- original values from the export are replaceable, and a source filter narrows matches
sen.featlist[2].fields.automation = "[OLD bon mot]";
aPatches[1].source = "player core 2";
local rt2 = loadPackage(sRuntime);
rt2.setup(aPatches, { name = "Second", slash = "second" });
tSlash["second"](nil, "chars apply");
check(sen.featlist[2].fields.automation == "[OLD bon mot]", "source filter excludes 'Other Book' copy");
aPatches[1].source = nil;
local rt3 = loadPackage(sRuntime);
rt3.setup(aPatches, { name = "Third", slash = "third" });
tSlash["third"](nil, "chars apply");
check(sen.featlist[2].fields.automation == "[EFFECT char PERC: -2 status]", "export 'original' value is replaceable");
aSystem = {};
tSlash["third"](nil, "chars apply");
check(find(aSystem, "0 updated") ~= nil, "chars apply is idempotent");

-- ── Generated patch_data.lua ──
if sData then
	local tGot = {};
	local tRuntimeStub = { setup = function(a, t) tGot.patches = a; tGot.info = t; end };
	local sSrc = io.open(sData):read("a");
	local sName = string.match(sSrc, "\t(PF2Patch_[%w_]+)%.setup");
	check(sName ~= nil, "data file calls <runtime>.setup: " .. tostring(sName));
	local Data = loadPackage(sData, { [sName or "x"] = tRuntimeStub });
	Data.onInit();
	check(tGot.patches and #tGot.patches > 0, "data file passes " .. tostring(tGot.patches and #tGot.patches) .. " patches");
	for _, p in ipairs(tGot.patches or {}) do
		print(string.format("     %s | %s | parent=%s module=%s source=%s | %s", p.recordtype, p.name, tostring(p.parent), tostring(p.module), tostring(p.source), p.automation));
	end
	-- And the real runtime accepts it.
	setupDb();
	local rt4 = loadPackage(sRuntime);
	rt4.setup(tGot.patches, tGot.info);
	check(find(aConsole, "patches;") ~= nil, "real runtime accepts generated data");
end

print(nFail == 0 and "ALL PASSED" or (nFail .. " FAILED"));
os.exit(nFail == 0 and 0 or 1);
