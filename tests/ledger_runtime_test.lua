-- Revert must also find records that an earlier version of the extension patched and this one no longer knows.
-- Usage: lua tests/ledger_runtime_test.lua <patch_runtime.lua>
local nFail = 0;
local function check(b, s) if b then print("ok   " .. s) else nFail = nFail + 1; print("FAIL " .. s) end end
local tFeats, tLedger, nId, tOpen, aSystem = {}, {}, 0, {}, {};
for _, s in ipairs({ "One", "Two", "Far" }) do
	local sPath = "reference.feats." .. s .. "@M" .. s;
	tFeats[s] = { path = sPath, module = "M" .. s, automation = "", name = s }; tOpen["M" .. s] = true;
end
DB = {
	getChildrenGlobal = function(p) local t = {}; if p == "reference.feats" then for k, n in pairs(tFeats) do if tOpen[n.module] then t[k] = n end end end return t end,
	getChildren = function(p) return p == "pf2patch_records" and tLedger or {} end,
	createNode = function(p) return p == "pf2patch_records" and tLedger or nil end,
	createChild = function(n) nId = nId + 1; local c = { id = "id-" .. nId }; n[c.id] = c; return c end,
	deleteNode = function(n) tLedger[n.id] = nil end,
	findNode = function(p) for _, n in pairs(tFeats) do if n.path == p and tOpen[n.module] then return n end end end,
	getValue = function(n, k, d) if n[k] == nil then return d end return n[k] end,
	setValue = function(n, k, _, v) n[k] = v end,
	getModule = function(n) return n.module end, getPath = function(n) return n.path end,
	revert = function(p) for _, n in pairs(tFeats) do if n.path == p then n.automation = "" end end end,
};
Session = { IsHost = true };
Debug = { console = function() end, chat = function(s) error(s) end };
ChatManager = { SystemMessage = function(s) table.insert(aSystem, s) end };
Module = { addEventHandler = function() end };
local function count() local n = 0; for _ in pairs(tLedger) do n = n + 1 end return n end
local function load(sSlash, ...)
	local tSlash = {};
	Comm = { registerSlashHandler = function(s, f) tSlash[s] = f end };
	dofile(arg[1]);
	local a = {};
	for _, s in ipairs({ ... }) do table.insert(a, { recordtype = "feat", name = s, automation = "[X]" }) end
	setup(a, { slash = sSlash });
	return function(s) tSlash[sSlash](nil, s) end;
end

load("pf2patch_a", "One", "Two", "Far")("apply");
check(count() == 3, "each patched record is listed once");
load("pf2patch_other", "Two");
check(count() == 4, "another patch extension keeps its own list");
tOpen.MFar = false;
local fCmd = load("pf2patch_a", "One");
check(tFeats.Two.automation == "[X]", "a removed patch is still in the library");
tFeats.Two.automation = "[X]"; fCmd("revert");
check(tFeats.One.automation == "" and tFeats.Two.automation == "", "revert undoes the present and the removed patch");
check(string.find(aSystem[#aSystem], "pf2patch_other (1)", 1, true) and string.find(aSystem[#aSystem], "revert all", 1, true), "records of another owner are named");
check(string.find(aSystem[#aSystem], "reverted 2 records", 1, true) and string.find(aSystem[#aSystem], "1 more are in modules", 1, true), "closed module reported: " .. aSystem[#aSystem]);
tOpen.MFar = true; fCmd("revert");
check(tFeats.Far.automation == "" and count() == 1, "opened again: reverted, only the other extension's entry is left");
-- The campaign was renamed: the old list has another owner
tFeats.Two.automation = "[X]"; load("pf2patch_new", "One")("revert"); check(tFeats.Two.automation == "[X]", "revert leaves another owner's records alone");
load("pf2patch_new", "One")("revert all"); check(tFeats.Two.automation == "" and count() == 0, "revert all undoes them too");
print(nFail == 0 and "ALL OK" or "FAILED"); os.exit(nFail == 0 and 0 or 1);
