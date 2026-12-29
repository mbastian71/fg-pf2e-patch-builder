-- Loads an exported patch_data.lua into the runtime with an empty stub DB and fails if the runtime
-- skips any patch as invalid. Usage: lua tests/accept_data.lua <patch_runtime.lua> <patch_data.lua>
local aLog = {};
DB = { getChildrenGlobal = function() return {}; end, getChildren = function() return {}; end };
Session = { IsHost = true };
Debug = { console = function(s) aLog[#aLog + 1] = s; end, chat = function(s) aLog[#aLog + 1] = s; end };
ChatManager = { SystemMessage = function(s) aLog[#aLog + 1] = s; end };
Comm = { registerSlashHandler = function() end };
Module = { addEventHandler = function() end };
local env = setmetatable({}, { __index = _G });
local f = assert(loadfile(arg[1], "t", env));
if setfenv then
	setfenv(f, env);
end
f();
local sData = assert(io.open(arg[2])):read("*a");
_G[string.match(sData, "\t([%w_]+)%.setup%(")] = env;
local denv = setmetatable({}, { __index = _G });
local g = assert(loadfile(arg[2], "t", denv));
if setfenv then
	setfenv(g, denv);
end
g();
denv.onInit();
local _, nPatches = string.gsub(sData, "recordtype = ", "");
local nSkipped = 0;
for _, s in ipairs(aLog) do
	if string.find(s, "skipped invalid patch", 1, true) then
		nSkipped = nSkipped + 1;
		print("FAIL " .. s);
	end
end
print(string.format("%s %d patches loaded, %d skipped as invalid", nSkipped == 0 and "ok  " or "FAIL", nPatches, nSkipped));
os.exit(nSkipped == 0 and 0 or 1);
