-- Spell action patching in patch_runtime.lua under plain Lua, with a generic node-tree stub DB.
-- Fixtures come from tests/spell_ui_test.mjs (the Force Barrage copies of a made-up character).
-- Usage: lua tests/spell_runtime_test.lua <patch_runtime.lua> <spell_fixture.lua> <spell_patch_data.lua>

local sRuntime, sFixture, sData = arg[1], arg[2], arg[3];
local nFail = 0;
local function check(b, s)
	if b then
		print("ok   " .. s);
	else
		nFail = nFail + 1;
		print("FAIL " .. s);
	end
end

-- ── Stub database: nodes are { name, type, value, kids, parent, module } ──
local nIds = 0;
local function newNode(sName, sType, parent, sModule)
	return { name = sName, type = sType or "node", kids = {}, parent = parent, module = sModule or (parent and parent.module) or "" };
end
local function pathOf(node)
	if not node.parent then
		return node.name;
	end
	return pathOf(node.parent) .. "." .. node.name;
end
local function child(node, sName, bCreate, sType)
	if not node.kids[sName] and bCreate then
		node.kids[sName] = newNode(sName, sType, node);
	end
	return node.kids[sName];
end
local function resolve(node, sPath, bCreate)
	for sPart in string.gmatch(sPath, "[^%.]+") do
		node = child(node, sPart, bCreate);
		if not node then
			return nil;
		end
	end
	return node;
end
local function deepCopy(node, parent)
	local c = { name = node.name, type = node.type, value = node.value, parent = parent, module = node.module, kids = {} };
	for k, v in pairs(node.kids) do
		c.kids[k] = deepCopy(v, c);
	end
	return c;
end

-- Builds nodes from a fixture tree, independently of the runtime's writer.
local function build(node, tTree)
	for _, f in ipairs(tTree.f) do
		local n = child(node, f[1], true, f[2]);
		n.value = f[3];
	end
	for sList, aItems in pairs(tTree.l) do
		local nodeList = child(node, sList, true);
		for i, tItem in ipairs(aItems) do
			build(child(nodeList, string.format("id-%05d", i), true), tItem);
		end
	end
end
local function buildSpell(sName, aActions, sModule)
	local node = newNode("spell-" .. sName, "node", nil, sModule);
	child(node, "name", true, "string").value = sName;
	local nodeActions = child(node, "actions", true);
	for i, tAction in ipairs(aActions) do
		build(child(nodeActions, string.format("id-%05d", i), true), tAction);
	end
	return node;
end

local tFixture = dofile(sFixture);
local function variantWithRank(n)
	for _, v in ipairs(tFixture.variants) do
		for _, r in ipairs(v.ranks) do
			if r == n then
				return v;
			end
		end
	end
end
local vStock = variantWithRank(1);
local vHand = variantWithRank(5);

local tRoots = {};
local tOriginals = {};
local function addLibrary(sName, aActions, sModule)
	local node = buildSpell(sName, aActions, sModule);
	node.name = "reference.spells." .. sName:gsub("%W", ""):lower() .. "@" .. sModule;
	table.insert(tRoots, node);
	tOriginals[pathOf(node)] = deepCopy(node);
	return node;
end
local nodeLib = addLibrary("Force Barrage", vStock.actions, "PC");
local nodeOther = addLibrary("Fireball", vHand.actions, "PC");

-- Bon Mot: a library feat whose actions become the character's activity.
local tFeatRoots = {};
local nodeBonMot = buildSpell("Bon Mot", tFixture.bonmot[1].actions, "PC2");
nodeBonMot.name = "reference.feats.bonmot@PC2";
table.insert(tFeatRoots, nodeBonMot);
tOriginals[pathOf(nodeBonMot)] = deepCopy(nodeBonMot);

-- Character copies, tagged the way players tag them.
local function charSpell(sName, aActions)
	local node = buildSpell(sName, aActions, "");
	child(node, "source", true, "string").value = "Player Core";
	return node;
end
local nodeChar = newNode("id-00001");
child(nodeChar, "name", true, "string").value = "Alice";
local nodeLevels = resolve(nodeChar, "spellset.id-00001.levels", true);
local tCopies = {
	stock = charSpell("*(S) (B) Force Barrage *", vStock.actions),
	hand = charSpell("(S) Force Barrage", vHand.actions),
	custom = charSpell("(S) Force Barrage", { { f = { { "type", "string", "damage" } }, l = { damagelist = { { f = { { "dice", "dice", { "d12" } } }, l = {} } } } } }),
	other = charSpell("Fireball", vHand.actions),
};
-- The sheet's activity built from Bon Mot (recordtype feat), and an item activity of the same name.
local nodeActivities = resolve(nodeChar, "activityset.id-00001.sections.id-00001.activities", true);
local nodeBonMotActivity = buildSpell("Bon Mot", tFixture.bonmot[1].actions, "");
child(nodeBonMotActivity, "recordtype", true, "string").value = "feat";
child(nodeBonMotActivity, "source", true, "string").value = "Player Core 2";
nodeBonMotActivity.name = "id-00001";
nodeBonMotActivity.parent = nodeActivities;
nodeActivities.kids["id-00001"] = nodeBonMotActivity;
local nodeItemActivity = buildSpell("Bon Mot", tFixture.bonmot[1].actions, "");
child(nodeItemActivity, "recordtype", true, "string").value = "item";
nodeItemActivity.name = "id-00002";
nodeItemActivity.parent = nodeActivities;
nodeActivities.kids["id-00002"] = nodeItemActivity;

local i = 0;
for _, node in pairs(tCopies) do
	i = i + 1;
	local nodeSpells = resolve(nodeLevels, "level" .. i .. ".spells", true);
	node.name = "id-00001";
	node.parent = nodeSpells;
	nodeSpells.kids["id-00001"] = node;
end

local aConsole, aChat, tSlash = {}, {}, {};
DB = {
	getChildrenGlobal = function(sPath)
		local t = {};
		if sPath == "reference.spells" then
			for n, node in ipairs(tRoots) do
				t["id-" .. n] = node;
			end
		elseif sPath == "reference.feats" then
			for n, node in ipairs(tFeatRoots) do
				t["id-" .. n] = node;
			end
		end
		return t;
	end,
	getChildren = function(node, sPath)
		if node == "charsheet" then
			return { ["id-00001"] = nodeChar };
		end
		if sPath then
			node = resolve(node, sPath);
		end
		local t = {};
		for k, v in pairs(node and node.kids or {}) do
			t[k] = v;
		end
		return t;
	end,
	getChild = function(node, sPath)
		return resolve(node, sPath);
	end,
	getName = function(node)
		return node.name;
	end,
	getType = function(node)
		return node.type;
	end,
	getValue = function(node, sPath, vDefault)
		if sPath then
			node = resolve(node, sPath);
		end
		if not node or node.value == nil then
			return vDefault;
		end
		return node.value;
	end,
	setValue = function(node, sPath, sType, vValue)
		local n = resolve(node, sPath, true);
		n.type = sType;
		n.value = vValue;
	end,
	createChild = function(node, sName)
		if not sName then
			nIds = nIds + 1;
			sName = string.format("id-%05d", nIds);
		end
		return child(node, sName, true);
	end,
	deleteChildren = function(node, sPath)
		local n = resolve(node, sPath);
		if n then
			n.kids = {};
		end
	end,
	getModule = function(node)
		return node.module;
	end,
	getPath = function(node)
		return pathOf(node);
	end,
	revert = function(sPath)
		for _, tList in ipairs({ tRoots, tFeatRoots }) do
			for n, node in ipairs(tList) do
				if pathOf(node) == sPath then
					tList[n] = deepCopy(tOriginals[sPath]);
				end
			end
		end
	end,
};
Session = { IsHost = true };
Debug = {
	console = function(s) table.insert(aConsole, s); end,
	chat = function(s) table.insert(aChat, s); end,
};
ChatManager = { SystemMessage = function(s) table.insert(aChat, s); end };
Comm = { registerSlashHandler = function(s, f) tSlash[s] = f; end };
Module = { addEventHandler = function() end };

-- Load the runtime as a script package, the way FG does.
local tEnv = setmetatable({}, { __index = _G });
local fRuntime = assert(loadfile(sRuntime, "t", tEnv));
if setfenv then
	setfenv(fRuntime, tEnv);
end
fRuntime();
_G.PF2Patch_Test = tEnv;

-- The data file calls <runtime>.setup; point whatever name it uses at the runtime.
local sDataText = assert(io.open(sData)):read("*a");
local sRuntimeName = string.match(sDataText, "\t([%w_]+)%.setup%(");
_G[sRuntimeName] = tEnv;
local tDataEnv = setmetatable({}, { __index = _G });
local fData = assert(loadfile(sData, "t", tDataEnv));
if setfenv then
	setfenv(fData, tDataEnv);
end
fData();

for _, v in ipairs(tFixture.variants) do
	local node = buildSpell("Force Barrage", v.actions, "PC");
	local sLua = tEnv.getActionsSig(node);
	check(sLua == v.sig, "runtime signature == page signature for the copy at rank " .. table.concat(v.ranks, ","));
	if sLua ~= v.sig then
		print("     page:    " .. v.sig);
		print("     runtime: " .. sLua);
	end
end

tDataEnv.onInit();
local sFirst = aConsole[#aConsole] or "";
check(string.find(sFirst, "2 written", 1, true) ~= nil, "setup writes the patch onto the library record (" .. sFirst .. ")");

local nodeActs = resolve(tRoots[1], "actions");
local aActionNames = {};
for k in pairs(nodeActs.kids) do
	table.insert(aActionNames, k);
end
table.sort(aActionNames);
check(#aActionNames == 3, "library Force Barrage now has 3 actions");
local nodeLine = resolve(nodeActs.kids[aActionNames[3]], "damagelist");
local _, nodeFirstLine = next(nodeLine.kids);
check(nodeFirstLine and resolve(nodeFirstLine, "dicestat").value == "oddsl", "lines use dice × Odd SLs");
local tDice = resolve(nodeFirstLine, "dice").value;
check(type(tDice) == "table" and #tDice == 3 and tDice[1] == "d4", "3-action line dice written as FG's die list { d4, d4, d4 }");
check(resolve(nodeFirstLine, "statmult").value == 3, "3-action line bonus = Odd SLs × 3");

-- Idempotent: the runtime's signature of what it wrote equals the page's signature.
tSlash.pf2patch(nil, "apply");
check(string.find(aChat[#aChat], "0 written, 2 already set", 1, true) ~= nil,
	"second apply writes nothing: runtime signature == page signature (" .. aChat[#aChat] .. ")");
check(resolve(tRoots[2], "name").value == "Fireball" and next(resolve(tRoots[2], "actions").kids) ~= nil, "unrelated spell untouched");

-- Character copies.
aChat = {};
tSlash.pf2patch(nil, "chars preview");
local sPreview = aChat[#aChat] or "";
check(string.find(sPreview, "3 would change, 1 skipped", 1, true) ~= nil,
	"chars preview: stock + hand-scaled copies replaceable, custom one skipped (" .. sPreview .. ")");
check(next(resolve(tCopies.stock, "actions").kids) and resolve(tCopies.stock, "actions.id-00002") == nil, "preview writes nothing");
tSlash.pf2patch(nil, "chars apply");
local sApply = aChat[#aChat] or "";
check(string.find(sApply, "3 updated, 1 skipped", 1, true) ~= nil, "chars apply updates 2 copies (" .. sApply .. ")");
local nActs = 0;
for _ in pairs(resolve(tCopies.stock, "actions").kids) do
	nActs = nActs + 1;
end
check(nActs == 3, "tagged copy \"*(S) (B) Force Barrage *\" now has the 3 scaled actions");
check(resolve(tCopies.custom, "actions.id-00001.damagelist.id-00001.dice").value[1] == "d12", "custom copy left alone");
local function labels(node)
	local a = {};
	for _, act in ipairs((function() local t = {}; for k, v in pairs(resolve(node, "actions").kids) do t[#t + 1] = { k, v }; end; table.sort(t, function(x, y) return x[1] < y[1]; end); return t; end)()) do
		local l = resolve(act[2], "label");
		if l then
			a[#a + 1] = l.value;
		end
	end
	return table.concat(a, " | ");
end
check(tEnv.getActionsSig(tFeatRoots[1]) == tFixture.bonmotSig and string.find(labels(tFeatRoots[1]), "PERC: -2 status", 1, true) ~= nil,
	"library feat Bon Mot now carries the PERC: labels (" .. labels(tFeatRoots[1]) .. ")");
check(string.find(labels(nodeBonMotActivity), "PERC: -3 status", 1, true) ~= nil, "the sheet's Bon Mot activity is updated");
check(string.find(labels(nodeItemActivity), "SKILL: -2 perception", 1, true) ~= nil, "an item activity with the same name is left alone");
tSlash.pf2patch(nil, "chars apply");
check(string.find(aChat[#aChat], "0 updated, 1 skipped (custom automation), 3 already set", 1, true) ~= nil,
	"chars apply is idempotent (" .. aChat[#aChat] .. ")");

-- Revert restores the stock record.
tSlash.pf2patch(nil, "revert");
local nAfter = 0;
for _ in pairs(resolve(tRoots[1], "actions").kids) do
	nAfter = nAfter + 1;
end
check(nAfter == #vStock.actions, "revert restores the stock action list");


if nFail > 0 then
	print(nFail .. " FAILED");
	os.exit(1);
end
print("spell runtime: all passed");
