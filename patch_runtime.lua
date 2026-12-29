-- Patch Builder runtime (static file, copied verbatim into every exported extension).
-- Writes automation strings onto library (module) records at runtime. Host only.
-- The generated scripts/patch_data.lua calls setup(aPatches, tInfo) from its onInit.
-- Patched values persist per campaign in campaigns/<c>/moduledb/<module>.xml;
-- /pf2patch revert undoes them with DB.revert.

-- Where each patch record type lives in module data. Books exported as "client" modules (Battlecry!,
-- Dark Archive, Treasure Vault, War of Immortals, Divine Mysteries, Rival Academies, Monster Core 2)
-- keep feats, items, spells, backgrounds and lookup data at the root, not under reference.
-- A string is a top-level
-- path searched with DB.getChildrenGlobal; a pair { path, child } means the
-- records are children of that list under each top-level record.
local RECORD_SOURCES = {
	feat = { "reference.feats", "feat" },
	classfeature = { { "reference.classes", "classfeatures" }, { "class", "classfeatures" } },
	lookupdata = { "reference.lookupdata", "lookupdata" },
	lookupfeature = { { "reference.lookupdata", "lookupdata_features" }, { "lookupdata", "lookupdata_features" } },
	racialtrait = { { "reference.races", "racialtraits" }, { "reference.ancestries", "racialtraits" }, { "race", "racialtraits" }, { "ancestries", "racialtraits" } },
	background = { "reference.backgrounds", "background" },
	item = { "reference.equipment", "reference.weapon", "reference.armor", "reference.magicitems", "reference.newitems", "item" },
	spell = { "reference.spells", "spell", "spelldesc" },
};

-- Bookkeeping fields left out of the action signature (must match SIG_IGNORE in index.html).
local SIG_IGNORE = { order = true, includeinminlist = true, applyusage = true, dataversion = true };

local _aPatches = {};
local _tInfo = { name = "PF2e Patches", slash = "pf2patch" };
local _bSetup = false;
local _bSuspended = false;

local function trim(s)
	return (string.gsub(tostring(s or ""), "^%s*(.-)%s*$", "%1"));
end

local function norm(s)
	return string.lower(trim(s));
end

local function log(s)
	Debug.console(_tInfo.name .. ": " .. s);
end

local function chat(s)
	if ChatManager and ChatManager.SystemMessage then
		ChatManager.SystemMessage(_tInfo.name .. ": " .. s);
	else
		Debug.chat(_tInfo.name .. ": " .. s);
	end
end

local function call(f, ...)
	local bOk, vResult = pcall(f, ...);
	if bOk then
		return vResult, nil;
	end
	return nil, tostring(vResult);
end

-- ── Ledger: which module records this extension has changed in this campaign ──
-- A later version of the extension may no longer have a patch; without this list revert couldn't find its record.
-- Campaign data, host only: pf2patch_records.<id> = path, owner (the extension's own command).

local LEDGER = "pf2patch_records";

-- bAll: also those of other owners, with their name.
local function ledgerEntries(bAll)
	local aResult = {};
	for _, node in pairs(call(DB.getChildren, LEDGER) or {}) do
		local sOwner = call(DB.getValue, node, "owner", "");
		if bAll or sOwner == _tInfo.slash then
			table.insert(aResult, { node = node, path = call(DB.getValue, node, "path", "") or "", owner = sOwner });
		end
	end
	return aResult;
end

-- The command comes from the campaign's name: after renaming it, or splitting the extension, the old list has another owner.
local function otherOwners()
	local tCount, aText = {}, {};
	for _, rEntry in ipairs(ledgerEntries(true)) do
		if rEntry.owner ~= _tInfo.slash then
			tCount[rEntry.owner] = (tCount[rEntry.owner] or 0) + 1;
		end
	end
	for sOwner, n in pairs(tCount) do
		table.insert(aText, sOwner .. " (" .. n .. ")");
	end
	table.sort(aText);
	return table.concat(aText, ", ");
end

local function ledgerAdd(tPaths)
	for _, rEntry in ipairs(ledgerEntries()) do
		tPaths[rEntry.path] = nil;
	end
	if not next(tPaths) then
		return;
	end
	local nodeList = call(DB.createNode, LEDGER);
	for sPath in pairs(nodeList and tPaths or {}) do
		local node = call(DB.createChild, nodeList);
		if node then
			call(DB.setValue, node, "path", "string", sPath);
			call(DB.setValue, node, "owner", "string", _tInfo.slash);
		end
	end
end

-- Every module record of one record type, as a list of { node, parent name }.
-- The parent name is the class / ancestry / lookup record that holds a nested record.
local function collectNodes(sType, aErrors)
	local aNodes = {};
	for _, vSource in ipairs(RECORD_SOURCES[sType] or {}) do
		local sPath = vSource;
		local sChild = nil;
		if type(vSource) == "table" then
			sPath = vSource[1];
			sChild = vSource[2];
		end
		local tTop, sErr = call(DB.getChildrenGlobal, sPath);
		if sErr then
			table.insert(aErrors, sPath .. ": " .. sErr);
		end
		for _, nodeTop in pairs(tTop or {}) do
			if sChild then
				local sParent = call(DB.getValue, nodeTop, "name", "") or "";
				local tSub = call(DB.getChildren, nodeTop, sChild);
				for _, nodeSub in pairs(tSub or {}) do
					table.insert(aNodes, { node = nodeSub, parent = sParent });
				end
			else
				table.insert(aNodes, { node = nodeTop, parent = "" });
			end
		end
	end
	return aNodes;
end

-- Index: type -> lowercased name -> list of { node, path, module, parent }.
-- Only records that live in a module are indexed; campaign records are left alone.
-- sOnlyModule: just that module's records, after it was opened.
local function buildIndex(aErrors, sOnlyModule)
	local tIndex = {};
	for _, rPatch in ipairs(_aPatches) do
		local sType = rPatch.recordtype;
		if not tIndex[sType] then
			tIndex[sType] = {};
			for _, rFound in ipairs(collectNodes(sType, aErrors)) do
				local node = rFound.node;
				local sModule = call(DB.getModule, node) or "";
				if sModule ~= "" and (not sOnlyModule or norm(sModule) == norm(sOnlyModule)) then
					local sName = norm(call(DB.getValue, node, "name", "") or "");
					if sName ~= "" then
						tIndex[sType][sName] = tIndex[sType][sName] or {};
						table.insert(tIndex[sType][sName], { node = node, path = call(DB.getPath, node) or "", module = sModule, parent = rFound.parent });
					end
				end
			end
		end
	end
	return tIndex;
end

-- Module filter: "|"-separated alternatives, each a module name or a book name. A book name also matches a
-- module whose name or display name ends in "-<book>" or " <book>" ("Player Core" matches "Pathfinder 2 -
-- Player Core" and "PF2-ORC-Player Core", not "Player Core 2"). Empty: any module.
local function endsWithWord(s, sTail)
	local n = #s - #sTail;
	if n < 0 or string.sub(s, n + 1) ~= sTail then
		return false;
	end
	local c = string.sub(s, n, n);
	return n == 0 or c == "-" or c == " ";
end

local function moduleMatches(sModule, sWant)
	if sWant == "" then
		return true;
	end
	local aNames = { norm(sModule) };
	local tInfo = Module and Module.getModuleInfo and call(Module.getModuleInfo, sModule);
	if type(tInfo) == "table" and type(tInfo.displayname) == "string" then
		table.insert(aNames, norm(tInfo.displayname));
	end
	for sPart in string.gmatch(sWant, "[^|]+") do
		local sAlt = trim(sPart);
		for _, sName in ipairs(aNames) do
			if sAlt ~= "" and endsWithWord(sName, sAlt) then
				return true;
			end
		end
	end
	return false;
end

local function findMatches(tIndex, rPatch, sOnlyModule)
	local aResult = {};
	local sWantModule = norm(rPatch.module);
	local sWantParent = norm(rPatch.parent);
	for _, rRec in ipairs((tIndex[rPatch.recordtype] or {})[norm(rPatch.name)] or {}) do
		local sModule = norm(rRec.module);
		if moduleMatches(rRec.module, sWantModule)
				and (sWantParent == "" or norm(rRec.parent) == sWantParent)
				and (not sOnlyModule or sModule == norm(sOnlyModule)) then
			table.insert(aResult, rRec);
		end
	end
	return aResult;
end

-- ── Spell actions ──
-- A spell patch carries its action list as { f = { { name, type, value } }, l = { list = { ... } } }
-- and the Patch Builder's signature of it (sig). nodeSig must produce the same signature
-- from the database as treeSig in index.html does from an export.

local function canonNumber(n)
	n = tonumber(n) or 0;
	if n == math.floor(n) then
		return string.format("%d", n);
	end
	return string.format("%.14g", n);
end

local function canonDice(aDice)
	local tCount = {};
	local aTypes = {};
	for _, v in ipairs(type(aDice) == "table" and aDice or {}) do
		local sDie = v;
		if type(v) == "table" then
			sDie = v.type;
		end
		if type(sDie) == "string" and sDie ~= "" then
			if not tCount[sDie] then
				table.insert(aTypes, sDie);
			end
			tCount[sDie] = (tCount[sDie] or 0) + 1;
		end
	end
	table.sort(aTypes);
	local aParts = {};
	for _, sDie in ipairs(aTypes) do
		table.insert(aParts, tCount[sDie] .. sDie);
	end
	return table.concat(aParts, "+");
end

local function sortedChildren(node)
	local aNames = {};
	local tByName = {};
	for sName, nodeChild in pairs(call(DB.getChildren, node) or {}) do
		table.insert(aNames, sName);
		tByName[sName] = nodeChild;
	end
	table.sort(aNames);
	local aResult = {};
	for _, sName in ipairs(aNames) do
		table.insert(aResult, tByName[sName]);
	end
	return aResult;
end

local function nodeSig(node)
	local aParts = {};
	for _, nodeChild in ipairs(sortedChildren(node)) do
		local sName = call(DB.getName, nodeChild) or "";
		local sType = call(DB.getType, nodeChild) or "";
		if sType == "node" then
			local aItems = {};
			for _, nodeItem in ipairs(sortedChildren(nodeChild)) do
				table.insert(aItems, nodeSig(nodeItem));
			end
			if #aItems > 0 then
				table.insert(aParts, sName .. "[" .. table.concat(aItems, "|") .. "]");
			end
		elseif not SIG_IGNORE[sName] then
			local vValue = call(DB.getValue, nodeChild);
			local s;
			if sType == "dice" then
				s = canonDice(vValue);
			elseif sType == "number" then
				s = canonNumber(vValue);
			else
				s = trim(vValue);
			end
			if s ~= "" and s ~= "0" then
				table.insert(aParts, sName .. "=" .. s);
			end
		end
	end
	table.sort(aParts);
	return "{" .. table.concat(aParts, ";") .. "}";
end

local function actionsSig(nodeRecord)
	local aSigs = {};
	local nodeActions = call(DB.getChild, nodeRecord, "actions");
	if nodeActions then
		for _, nodeAction in ipairs(sortedChildren(nodeActions)) do
			table.insert(aSigs, nodeSig(nodeAction));
		end
	end
	return table.concat(aSigs, "|");
end

-- Public for tests and other tools: the canonical signature of a record's actions.
function getActionsSig(nodeRecord)
	return actionsSig(nodeRecord);
end

-- Action fields that are numbers in every paid module. Exports made before the generators knew this carry
-- them as strings; a string effectdcmod "0" puts "DC: 0" on every effect.
local NUMBER_ACTION_FIELDS = { dmaxstat = true, durdicestatmax = true, durmult = true, effectdcmod = true,
	gmonly = true, skilldcmod = true, showresulttext = true };

local function writeTree(node, tTree)
	for _, tField in ipairs(tTree.f or {}) do
		local sType, vValue = tField[2], tField[3];
		if sType == "string" and NUMBER_ACTION_FIELDS[tField[1]] and tonumber(vValue) then
			sType, vValue = "number", tonumber(vValue);
		end
		DB.setValue(node, tField[1], sType, vValue);
	end
	local aLists = {};
	for sList in pairs(tTree.l or {}) do
		table.insert(aLists, sList);
	end
	table.sort(aLists);
	for _, sList in ipairs(aLists) do
		local nodeList = DB.createChild(node, sList);
		for _, tItem in ipairs(tTree.l[sList]) do
			writeTree(DB.createChild(nodeList), tItem);
		end
	end
end

local function writeActions(nodeRecord, aActions)
	DB.deleteChildren(nodeRecord, "actions");
	local nodeActions = DB.createChild(nodeRecord, "actions");
	for _, tAction in ipairs(aActions) do
		writeTree(DB.createChild(nodeActions), tAction);
	end
end

-- Players tag spell copies, e.g. "*(S) (B) Force Barrage *"; other extensions and bloodlines add "(AE)", "(Rank 3)" or a
-- remark in brackets at the end. Must match stripSpellTags in index.html.
local function stripSpellTags(s)
	s = string.gsub(s or "", "^[%s%*]*", "");
	local n;
	repeat
		s, n = string.gsub(s, "^%([^()][^()]?[^()]?%)%s*", "");
	until n == 0;
	s = string.gsub(s, "%s*%*+%s*$", "");
	while string.find(s, "%([^()]*%)%s*$") and not string.find(string.lower(s), "%(modified%)%s*$") do -- "Anima Invocation (Modified)" is a real name
		s = string.gsub(s, "%s*%([^()]*%)%s*$", "");
	end
	return trim(s);
end

-- ── The patched value: an automation string, or the signature of a spell's actions ──

local function isActionPatch(rPatch)
	return type(rPatch.actions) == "table";
end

-- Field patches: { { name, type, value }, ... } set on the record (e.g. damagetype, traits).
local function isFieldPatch(rPatch)
	return type(rPatch.fields) == "table" and not isActionPatch(rPatch) and type(rPatch.automation) ~= "string";
end

local function fieldText(sType, v)
	if sType == "number" then
		return canonNumber(v);
	end
	return trim(tostring(v or ""));
end

local function fieldsSig(rPatch, node)
	local aParts = {};
	for _, tField in ipairs(rPatch.fields) do
		local v = tField[3];
		if node then
			v = call(DB.getValue, node, tField[1], nil);
		end
		table.insert(aParts, tField[1] .. "=" .. fieldText(tField[2], v));
	end
	return table.concat(aParts, ";");
end

local function wantedValue(rPatch)
	if isActionPatch(rPatch) then
		return rPatch.sig;
	end
	if isFieldPatch(rPatch) then
		return fieldsSig(rPatch);
	end
	return rPatch.automation;
end

local function nodeValue(node, rPatch)
	if isActionPatch(rPatch) then
		return actionsSig(node);
	end
	if isFieldPatch(rPatch) then
		return fieldsSig(rPatch, node);
	end
	return call(DB.getValue, node, "automation", "") or "";
end

local function writeFields(node, rPatch)
	for _, tField in ipairs(rPatch.fields) do
		DB.setValue(node, tField[1], tField[2], tField[3]);
	end
end

local function writeValue(node, rPatch)
	if isActionPatch(rPatch) then
		return call(writeActions, node, rPatch.actions);
	end
	if isFieldPatch(rPatch) then
		return call(writeFields, node, rPatch);
	end
	return call(DB.setValue, node, "automation", "string", rPatch.automation);
end

-- ── Notes: our own warning paragraph appended to the record's description (no rules text shipped) ──

local NOTE_MARK = "[Table note]";

local function xmlEscape(s)
	return (string.gsub(s, "[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }));
end

local function noteParagraph(rPatch)
	return "<p><b>" .. NOTE_MARK .. "</b> " .. xmlEscape(rPatch.note) .. "</p>";
end

-- Plain text of a formattedtext fragment: tags removed, entities decoded, whitespace collapsed.
local function plainText(s)
	s = string.gsub(s or "", "<[^>]*>", " ");
	s = string.gsub(s, "&lt;", "<");
	s = string.gsub(s, "&gt;", ">");
	s = string.gsub(s, "&#160;", " ");
	s = string.gsub(s, "&amp;", "&");
	return trim(string.gsub(s, "%s+", " "));
end

-- Our note paragraphs in a description, however FG reformatted them on save (it moves spaces into
-- the <b>, adds line breaks and indentation). Returns the description without them and their texts.
local function splitNotes(sDesc)
	local aNotes = {};
	local nFrom = 1;
	while true do
		local nMark = string.find(sDesc, NOTE_MARK, nFrom, true);
		if not nMark then
			break;
		end
		local nStart = nil;
		local nSearch = 1;
		while true do
			local n = string.find(sDesc, "<p", nSearch, true);
			if not n or n > nMark then
				break;
			end
			nStart = n;
			nSearch = n + 1;
		end
		local _, nEnd = string.find(sDesc, "</p>", nMark, true);
		if not nStart or not nEnd then
			break;
		end
		table.insert(aNotes, plainText(string.sub(sDesc, nStart, nEnd)));
		sDesc = string.sub(sDesc, 1, nStart - 1) .. string.sub(sDesc, nEnd + 1);
		nFrom = nStart;
	end
	return sDesc, aNotes;
end

-- The text field the record window shows, per record type (checked against the paid data and the
-- ruleset's record windows): spells show "effects", feats "effectsbenefits", class features, lookup
-- records, ancestry traits and backgrounds "text", items "description". If that field is empty but
-- "description" holds the text, the note goes to "description".
local NOTE_FIELDS = { "description", "effects", "effectsbenefits", "text" };
local NOTE_FIELD_BY_TYPE = {
	spell = "effects", feat = "effectsbenefits", classfeature = "text", lookupdata = "text",
	lookupfeature = "text", racialtrait = "text", background = "text", item = "description",
};

local function noteField(node, rPatch)
	local sField = NOTE_FIELD_BY_TYPE[rPatch.recordtype] or "description";
	if sField ~= "description" and trim(call(DB.getValue, node, sField, "") or "") == ""
			and trim(call(DB.getValue, node, "description", "") or "") ~= "" then
		return "description";
	end
	return sField;
end

local function noteIsSet(sDesc, rPatch)
	local _, aNotes = splitNotes(sDesc or "");
	return #aNotes == 1 and aNotes[1] == plainText(noteParagraph(rPatch));
end

-- Appends the patch's note once; replaces older or duplicated notes of ours. Returns true when it wrote.
local function ensureNote(node, rPatch)
	if type(rPatch.note) ~= "string" or trim(rPatch.note) == "" then
		return false;
	end
	local sField = noteField(node, rPatch);
	local bWrote = false;
	-- Remove notes an older runtime put into the other text field.
	for _, sOther in ipairs(NOTE_FIELDS) do
		local sText = call(DB.getValue, node, sOther, "") or "";
		if sOther ~= sField and string.find(sText, NOTE_MARK, 1, true) then
			local sRest = string.gsub(splitNotes(sText), "%s+$", "");
			call(DB.setValue, node, sOther, "formattedtext", sRest);
			bWrote = true;
		end
	end
	local sDesc = call(DB.getValue, node, sField, "") or "";
	if noteIsSet(sDesc, rPatch) then
		return bWrote;
	end
	local sRest = splitNotes(sDesc);
	sRest = string.gsub(sRest, "%s+$", "");
	local _, sErr = call(DB.setValue, node, sField, "formattedtext", sRest .. noteParagraph(rPatch));
	return not sErr, sErr;
end

local function hasValue(rPatch)
	return type(rPatch.automation) == "string" or (isActionPatch(rPatch) and type(rPatch.sig) == "string")
		or (isFieldPatch(rPatch) and #rPatch.fields > 0);
end

local function currentAutomation(rRec, rPatch)
	return nodeValue(rRec.node, rPatch);
end

-- Library values seen before this session overwrote them, per patch. Together with
-- rPatch.original (the values the Patch Builder saw on the exported characters)
-- these are the "pre-patch" values that /pf2patch chars apply may replace.
local _tLibraryOld = {};

local function rememberLibraryValue(rPatch, sValue)
	_tLibraryOld[rPatch] = _tLibraryOld[rPatch] or {};
	_tLibraryOld[rPatch][trim(sValue)] = true;
end

-- Write every patch whose record differs. Returns counts and the errors.
local function applyAll(sOnlyModule)
	local aErrors = {};
	local tIndex = buildIndex(aErrors, sOnlyModule);
	local tCount = { written = 0, same = 0, missing = 0 };
	local aMissing = {};
	local tPatched = {};
	-- Two patches can hit the same record, one for any module and one for this module: the specific one counts.
	local aOrder, tTaken = {}, {};
	for _, bSpecific in ipairs({ true, false }) do
		for _, rPatch in ipairs(_aPatches) do
			if (norm(rPatch.module) ~= "") == bSpecific then
				table.insert(aOrder, rPatch);
			end
		end
	end
	local function takes(rPatch, rRec)
		local sKind = isActionPatch(rPatch) and "actions" or isFieldPatch(rPatch) and "fields" or hasValue(rPatch) and "automation" or "note";
		local sKey = sKind .. "|" .. rRec.path;
		if tTaken[sKey] and tTaken[sKey] ~= rPatch then
			log(string.format("'%s' in %s: the patch with the module filter is used, the other one skipped", rPatch.name, rRec.module));
			return false;
		end
		tTaken[sKey] = rPatch;
		return true;
	end
	for _, rPatch in ipairs(aOrder) do
		local aMatches = findMatches(tIndex, rPatch, sOnlyModule);
		if #aMatches == 0 then
			if not sOnlyModule then
				tCount.missing = tCount.missing + 1;
				table.insert(aMissing, rPatch.name);
			end
		end
		local aMine = {};
		for _, rRec in ipairs(aMatches) do
			if takes(rPatch, rRec) then
				table.insert(aMine, rRec);
			end
		end
		for _, rRec in ipairs(aMine) do
			local bNote, sNoteErr = ensureNote(rRec.node, rPatch);
			if sNoteErr then
				table.insert(aErrors, rRec.path .. " (note): " .. sNoteErr);
			end
			tPatched[rRec.path] = true;
			local sCurrent = hasValue(rPatch) and currentAutomation(rRec, rPatch) or nil;
			if not hasValue(rPatch) then
				if bNote then
					tCount.written = tCount.written + 1;
				else
					tCount.same = tCount.same + 1;
				end
			elseif sCurrent == wantedValue(rPatch) then
				tCount.same = tCount.same + 1;
			else
				rememberLibraryValue(rPatch, sCurrent);
				local _, sErr = writeValue(rRec.node, rPatch);
				if sErr then
					table.insert(aErrors, rRec.path .. ": " .. sErr);
				else
					tCount.written = tCount.written + 1;
				end
			end
		end
	end
	ledgerAdd(tPatched);
	return tCount, aErrors, aMissing;
end

local function summary(tCount, aErrors, aMissing, sOnlyModule)
	local s = string.format("%d patches; %d written, %d already set, %d not found, %d errors",
		#_aPatches, tCount.written, tCount.same, tCount.missing, #aErrors);
	if sOnlyModule then
		s = s .. " (module " .. sOnlyModule .. ")";
	end
	if #aMissing > 0 then
		s = s .. ". Not found: " .. table.concat(aMissing, ", ", 1, math.min(#aMissing, 8));
		if #aMissing > 8 then
			s = s .. ", ...";
		end
	end
	return s;
end

local function run(sOnlyModule, bToChat)
	local tCount, aErrors, aMissing = applyAll(sOnlyModule);
	if sOnlyModule and tCount.written == 0 and #aErrors == 0 then
		return;
	end
	local s = summary(tCount, aErrors, aMissing, sOnlyModule);
	log(s);
	if bToChat then
		chat(s);
	end
	for _, sErr in ipairs(aErrors) do
		Debug.chat(_tInfo.name .. " error: " .. sErr);
	end
end

-- bOthers: also what other patch extensions, or this one under a former name, have changed.
local function revertAll(bOthers)
	local aErrors = {};
	local tIndex = buildIndex(aErrors);
	local nReverted = 0;
	local nClosed = 0;
	local tDone = {};
	local tKnown = {};
	for _, rPatch in ipairs(_aPatches) do
		for _, rRec in ipairs(findMatches(tIndex, rPatch)) do
			tKnown[rRec.path] = true;
			-- Applied: its value is set, or (note-only patch) its note is.
			local bApplied = hasValue(rPatch) and currentAutomation(rRec, rPatch) == wantedValue(rPatch);
			if not bApplied and type(rPatch.note) == "string" and trim(rPatch.note) ~= "" then
				bApplied = noteIsSet(call(DB.getValue, rRec.node, noteField(rRec.node, rPatch), "") or "", rPatch);
			end
			if bApplied and not tDone[rRec.path] then
				tDone[rRec.path] = true;
				local _, sErr = call(DB.revert, rRec.path);
				if sErr then
					table.insert(aErrors, rRec.path .. ": " .. sErr);
				else
					nReverted = nReverted + 1;
				end
			end
		end
	end
	-- Records patched by an earlier version, whose patch this one no longer has.
	for _, rEntry in ipairs(ledgerEntries(bOthers)) do
		if tKnown[rEntry.path] then
			call(DB.deleteNode, rEntry.node);
		elseif call(DB.findNode, rEntry.path) then
			local _, sErr = call(DB.revert, rEntry.path);
			if sErr then
				table.insert(aErrors, rEntry.path .. ": " .. sErr);
			else
				nReverted = nReverted + 1;
				call(DB.deleteNode, rEntry.node);
			end
		else
			nClosed = nClosed + 1; -- its module isn't open: stays in the ledger
		end
	end
	return nReverted, aErrors, nClosed;
end

local function listAll()
	local aErrors = {};
	local tIndex = buildIndex(aErrors);
	chat(string.format("%d patches%s", #_aPatches, _bSuspended and " (auto-apply paused by revert)" or ""));
	for _, rPatch in ipairs(_aPatches) do
		local aMatches = findMatches(tIndex, rPatch);
		local sState = "not found";
		if #aMatches > 0 then
			local nSet = 0;
			local aModules = {};
			for _, rRec in ipairs(aMatches) do
				local bSet;
				if hasValue(rPatch) then
					bSet = currentAutomation(rRec, rPatch) == wantedValue(rPatch);
				else
					bSet = noteIsSet(call(DB.getValue, rRec.node, noteField(rRec.node, rPatch), "") or "", rPatch);
				end
				if bSet then
					nSet = nSet + 1;
				end
				table.insert(aModules, rRec.module);
			end
			sState = string.format("%d/%d set [%s]", nSet, #aMatches, table.concat(aModules, ", "));
		end
		local sParent = "";
		if trim(rPatch.parent) ~= "" then
			sParent = " (" .. rPatch.parent .. ")";
		end
		if isActionPatch(rPatch) then
			sParent = sParent .. " (actions)";
		end
		if isFieldPatch(rPatch) then
			sParent = sParent .. " (fields)";
		end
		if type(rPatch.note) == "string" and trim(rPatch.note) ~= "" then
			sParent = sParent .. " (note)";
		end
		chat(string.format("%s '%s'%s: %s", rPatch.recordtype, rPatch.name, sParent, sState));
	end
	for _, sErr in ipairs(aErrors) do
		Debug.chat(_tInfo.name .. " error: " .. sErr);
	end
end

-- ── Character copies (opt-in: /pf2patch chars [preview|apply]) ──
-- Adding a library record to a PC copies it into a charsheet list, without a link
-- back, so library patches only reach entries added afterwards. This updates the actions, fields and notes of
-- existing copies. Automation strings are only counted: writing the text without running it would leave the
-- effect out, and make the copy look finished.

local CHAR_LISTS = {
	feat = { "featlist" },
	classfeature = { "specialabilitylist" },
	lookupdata = { "specialabilitylist", "traitlist" },
	lookupfeature = { "traitlist", "specialabilitylist" },
	racialtrait = { "traitlist" },
	item = { "inventorylist" },
	background = {},
	spell = {},
};

-- Spell copies sit in charsheet.<id>.spellset.<id>.levels.<levelN>.spells.<id>.
local function charSpellNodes(nodeChar)
	local aNodes = {};
	for _, nodeSet in pairs(call(DB.getChildren, nodeChar, "spellset") or {}) do
		for _, nodeLevel in pairs(call(DB.getChildren, nodeSet, "levels") or {}) do
			for _, nodeSpell in pairs(call(DB.getChildren, nodeLevel, "spells") or {}) do
				table.insert(aNodes, nodeSpell);
			end
		end
	end
	return aNodes;
end

-- A feat or item with an action cost is copied into an activity (CharManager.createFeatActivity /
-- createItemActivity) at charsheet.<id>.activityset.<id>.sections.<id>.activities.<id>, carrying the
-- library record's actions; the featlist / inventorylist copy keeps none.
local function charActivityNodes(nodeChar, sRecordType)
	local aNodes = {};
	for _, nodeSet in pairs(call(DB.getChildren, nodeChar, "activityset") or {}) do
		for _, nodeSection in pairs(call(DB.getChildren, nodeSet, "sections") or {}) do
			for _, nodeActivity in pairs(call(DB.getChildren, nodeSection, "activities") or {}) do
				if (call(DB.getValue, nodeActivity, "recordtype", "") or "") == sRecordType then
					table.insert(aNodes, nodeActivity);
				end
			end
		end
	end
	return aNodes;
end

local function charEntries(nodeChar, rPatch)
	if rPatch.recordtype == "spell" then
		return { { list = "spells", nodes = charSpellNodes(nodeChar) } };
	end
	if isActionPatch(rPatch) then
		return { { list = "activities", nodes = charActivityNodes(nodeChar, rPatch.recordtype) } };
	end
	local aResult = {};
	for _, sList in ipairs(CHAR_LISTS[rPatch.recordtype] or {}) do
		local aNodes = {};
		for _, nodeEntry in pairs(call(DB.getChildren, nodeChar, sList) or {}) do
			table.insert(aNodes, nodeEntry);
		end
		table.insert(aResult, { list = sList, nodes = aNodes });
	end
	return aResult;
end

local function charEntryMatches(rPatch, sList, nodeEntry)
	local sName = norm(call(DB.getValue, nodeEntry, "name", "") or "");
	if rPatch.recordtype == "lookupdata" and sList == "traitlist" then
		-- Heritages are copied as "Heritage - <name>".
		sName = string.gsub(sName, "^heritage%s*%-%s*", "");
	elseif rPatch.recordtype == "spell" then
		sName = norm(stripSpellTags(call(DB.getValue, nodeEntry, "name", "") or ""));
	end
	if sName ~= norm(rPatch.name) then
		return false;
	end
	local sSource = norm(call(DB.getValue, nodeEntry, "source", "") or "");
	if norm(rPatch.source) ~= "" and sSource ~= norm(rPatch.source) then
		return false;
	end
	if norm(rPatch.parent) ~= "" and (rPatch.recordtype == "classfeature" or rPatch.recordtype == "racialtrait") then
		local sParent = norm(call(DB.getValue, nodeEntry, "classname", "") or "");
		if sParent == "" then
			sParent = sSource;
		end
		if sParent ~= norm(rPatch.parent) then
			return false;
		end
	end
	return true;
end

-- May this copy's automation be replaced? Only empty or a known pre-patch value.
local function isReplaceable(rPatch, sOld)
	if sOld == "" then
		return true;
	end
	for _, s in ipairs(rPatch.original or {}) do
		if trim(s) == sOld then
			return true;
		end
	end
	return (_tLibraryOld[rPatch] or {})[sOld] == true;
end

local function charsCommand(bApply)
	local tTotal = { change = 0, same = 0, custom = 0, auto = 0 };
	local aErrors = {};
	local tChars = call(DB.getChildren, "charsheet") or {};
	for _, nodeChar in pairs(tChars) do
		local sChar = call(DB.getValue, nodeChar, "name", "") or "?";
		local tCount = { change = 0, same = 0, custom = 0, auto = 0 };
		for _, rPatch in ipairs(_aPatches) do
			for _, rList in ipairs(charEntries(nodeChar, rPatch)) do
				local sList = rList.list;
				for _, nodeEntry in ipairs(rList.nodes) do
					if charEntryMatches(rPatch, sList, nodeEntry) and bApply then
						ensureNote(nodeEntry, rPatch);
					end
					if charEntryMatches(rPatch, sList, nodeEntry) and hasValue(rPatch) then
						local sOld = trim(nodeValue(nodeEntry, rPatch));
						local sEntry = call(DB.getValue, nodeEntry, "name", "") or "";
						if sOld == trim(wantedValue(rPatch)) then
							tCount.same = tCount.same + 1;
						elseif not isActionPatch(rPatch) and not isFieldPatch(rPatch) then
							tCount.auto = tCount.auto + 1;
							log(string.format('chars: %s / %s has other automation than the patch: "%s"', sChar, sEntry, sOld));
						elseif not isReplaceable(rPatch, sOld) then
							tCount.custom = tCount.custom + 1;
							log(string.format('chars: %s / %s skipped, custom automation "%s"', sChar, sEntry, sOld));
						elseif bApply then
							local _, sErr = writeValue(nodeEntry, rPatch);
							if sErr then
								table.insert(aErrors, sChar .. " / " .. sEntry .. ": " .. sErr);
							else
								tCount.change = tCount.change + 1;
								log(string.format('chars: %s / %s "%s" -> "%s"', sChar, sEntry, sOld, wantedValue(rPatch)));
							end
						else
							tCount.change = tCount.change + 1;
							log(string.format('chars preview: %s / %s "%s" -> "%s"', sChar, sEntry, sOld, wantedValue(rPatch)));
						end
					end
				end
			end
		end
		if tCount.change + tCount.custom + tCount.auto > 0 then
			chat(string.format("%s: %d %s, %d skipped (custom values), %d already set, %d with other automation",
				sChar, tCount.change, bApply and "updated" or "would change", tCount.custom, tCount.same, tCount.auto));
		end
		for k, v in pairs(tCount) do
			tTotal[k] = tTotal[k] + v;
		end
	end
	local s = string.format("chars %s: %d %s, %d skipped (custom values), %d already set, %d errors",
		bApply and "apply" or "preview", tTotal.change, bApply and "updated" or "would change", tTotal.custom, tTotal.same, #aErrors);
	if not bApply and tTotal.change > 0 then
		s = s .. ". Details in the console; /" .. _tInfo.slash .. " chars apply to write.";
	end
	if tTotal.auto > 0 then
		s = s .. string.format((string.sub(s, -1) == "." and "" or ".") .. " %d entries have other automation than the patch. That isn't changed here: use /fix (PF2e Character Fixes), or remove the entry and add it again.", tTotal.auto);
	end
	log(s);
	chat(s);
	for _, sErr in ipairs(aErrors) do
		Debug.chat(_tInfo.name .. " error: " .. sErr);
	end
end

function onSlashCommand(_, sParams)
	local sCmd = norm(sParams);
	if sCmd == "" or sCmd == "list" then
		listAll();
	elseif sCmd == "apply" then
		_bSuspended = false;
		run(nil, true);
	elseif sCmd == "chars" or sCmd == "chars preview" then
		charsCommand(false);
	elseif sCmd == "chars apply" then
		charsCommand(true);
	elseif sCmd == "revert" or sCmd == "revert all" then
		local nReverted, aErrors, nClosed = revertAll(sCmd == "revert all");
		_bSuspended = true;
		local s = string.format("reverted %d records, %d errors. Auto-apply paused until /%s apply or reload.",
			nReverted, #aErrors, _tInfo.slash);
		if nClosed > 0 then
			s = s .. string.format(" %d more are in modules that aren't open: open those and revert again.", nClosed);
		end
		local sOthers = sCmd == "revert" and otherOwners() or "";
		if sOthers ~= "" then
			s = s .. " Not reverted, because patched by another extension or under a former campaign name: " .. sOthers
				.. ". /" .. _tInfo.slash .. " revert all undoes those too.";
		end
		log(s);
		chat(s);
		for _, sErr in ipairs(aErrors) do
			Debug.chat(_tInfo.name .. " error: " .. sErr);
		end
	else
		chat("usage: /" .. _tInfo.slash .. " [list|apply|revert|revert all|chars preview|chars apply]");
	end
end

function onModuleLoaded(sModule)
	if _bSetup and not _bSuspended then
		run(sModule, false);
	end
end

local function hookModuleLoad()
	if Module.addEventHandler then
		Module.addEventHandler("onModuleLoad", onModuleLoaded);
	else
		local fOriginal = Module.onModuleLoad;
		Module.onModuleLoad = function(sModule, ...)
			if fOriginal then
				fOriginal(sModule, ...);
			end
			onModuleLoaded(sModule);
		end;
	end
end

-- Called once by the generated patch_data.lua.
function setup(aPatches, tInfo)
	if not Session.IsHost or _bSetup then
		return;
	end
	_aPatches = {};
	for _, rPatch in ipairs(aPatches or {}) do
		local bValue = hasValue(rPatch) or (type(rPatch.note) == "string" and trim(rPatch.note) ~= "");
		if RECORD_SOURCES[rPatch.recordtype] and trim(rPatch.name) ~= "" and bValue then
			table.insert(_aPatches, rPatch);
		else
			log("skipped invalid patch: " .. tostring(rPatch.recordtype) .. " '" .. tostring(rPatch.name) .. "'");
		end
	end
	for k, v in pairs(tInfo or {}) do
		_tInfo[k] = v;
	end
	_bSetup = true;
	Comm.registerSlashHandler(_tInfo.slash, onSlashCommand, "[list|apply|revert [all]|chars [preview|apply]]");
	if _tInfo.slash ~= "pf2patch" then
		Comm.registerSlashHandler("pf2patch", onSlashCommand, "[list|apply|revert [all]|chars [preview|apply]]");
	end
	hookModuleLoad();
	run(nil, false);
end

-- Modules opened with the campaign may finish loading after onInit; a second
-- pass is cheap and writes nothing when the values already match.
function onTabletopInit()
	if _bSetup and not _bSuspended then
		run(nil, false);
	end
end
