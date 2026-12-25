--!strict
--!optimize 2
--[[
	A table of the server that tells of its changes: what is written into it, or into a table inside of it, goes into the
	plain table behind it and then to `Changed` with the keys that lead there.

	The tables inside get their own ReplicatedTable when they are first asked for, and again when another table has taken
	their place. Nothing is copied to change something.
]]

local Logger = require(script.Parent.Logger)
local Tables = require(script.Parent.Tables)

local KIND = "ReplicatedTable"

type Key = string | number

-- Whoever owns the outermost table. Before answers what Changed gets back as Old.
export type Owner = {
	Before: () -> any,
	Changed: (Path: { Key }, Value: any, Action: "Set" | "Insert" | "Remove", Old: any) -> (),
}

export type ReplicatedTable = typeof(setmetatable(
	{} :: {
		__type: "ReplicatedTable",
		__table: { [any]: any },
		__value: { [any]: any }, -- the ReplicatedTables of the tables inside, as far as somebody asked
		__path: { Key },
		__owner: Owner,
		get: (self: ReplicatedTable) -> { [any]: any },
		Get: (self: ReplicatedTable) -> { [any]: any },
		insert: (self: ReplicatedTable, ...any) -> (),
		Insert: (self: ReplicatedTable, ...any) -> (),
		remove: (self: ReplicatedTable, Index: number) -> (),
		Remove: (self: ReplicatedTable, Index: number) -> (),
		destroy: (self: ReplicatedTable) -> (),
		Destroy: (self: ReplicatedTable) -> (),
	},
	{}
))

local Meta = {}

local function isReplicated(value: any): boolean
	return type(value) == "table" and rawget(value, "__type") == KIND
end

local function plain(value: any): any
	return if isReplicated(value) then Tables.copyDeep(value.__table) else value
end

local function pathTo(self: any, key: Key): { Key }
	local path = table.clone(self.__path)
	table.insert(path, key)
	return path
end

local function Get(self: any)
	return Tables.copyDeep(self.__table)
end

local function Destroy(self: any)
	table.clear(self)
end

local function new(raw: { [any]: any }, path: { Key }, owner: Owner): any
	return setmetatable({
		__type = KIND,
		__table = raw,
		__value = {},
		__path = path,
		__owner = owner,
		Get = Get,
		get = Get,
		Destroy = Destroy,
		destroy = Destroy,
	}, Meta)
end

local function Insert(self: any, ...: any)
	local raw = self.__table
	local index, value
	if select("#", ...) > 1 then
		index, value = ...
	else
		index, value = #raw + 1, (...)
	end
	value = plain(value)
	if value == nil then
		return
	end
	local old = self.__owner.Before()
	table.insert(raw, index, value)
	table.clear(self.__value) -- those behind it have moved
	self.__owner.Changed(pathTo(self, index), value, "Insert", old)
end

local function Remove(self: any, index: number?)
	local raw = self.__table
	local at = index or #raw
	if raw[at] == nil then
		return
	end
	local old = self.__owner.Before()
	table.remove(raw, at)
	table.clear(self.__value)
	self.__owner.Changed(pathTo(self, at), nil, "Remove", old)
end

-- Only arrays have these, and tables that are still empty.
local ofArrays: { [any]: any } = { Insert = Insert, insert = Insert, Remove = Remove, remove = Remove }

local function read(self: any, key: any): any
	local raw = rawget(self, "__table")
	if not raw then
		return nil -- it is destroyed
	end
	local value = raw[key]
	if type(value) == "table" then
		local inside = self.__value[key]
		if not inside or rawget(inside, "__table") ~= value then
			inside = new(value, pathTo(self, key), self.__owner)
			self.__value[key] = inside
		end
		return inside
	elseif value == nil and ofArrays[key] and (next(raw) == nil or Tables.isArray(raw)) then
		return ofArrays[key]
	end
	return value
end

local function write(self: any, key: any, value: any)
	if type(key) ~= "string" and type(key) ~= "number" then
		warn(`Attempt to assign a value to a key that is not a string or number. {type(key)} was given.`)
		return
	end
	local raw = rawget(self, "__table")
	if not raw then
		return
	end
	value = plain(value)
	if Tables.equalsDeep(raw[key], value) then
		return
	end
	if value == nil and Tables.isArray(raw) then
		Logger("Warn", "Use :Remove() to remove an element from an array.")
		return
	end
	local old = self.__owner.Before()
	raw[key] = value
	self.__value[key] = nil
	self.__owner.Changed(pathTo(self, key), value, "Set", old)
end

Meta.__index = read
Meta.__newindex = write

function Meta.__len(self: any): number
	return #self.__table
end

function Meta.__tostring(self: any): string
	return `[[ReplicatedTable:{table.concat(rawget(self, "__path") or {}, ".")}]]`
end

-- Goes over the keys that are there now. Each comes with its value and a function to set it.
function Meta.__iter(self: any)
	local raw = self.__table
	local keys = {}
	for key in raw do
		table.insert(keys, key)
	end
	local i = 0
	return function(): (any, any, any)
		i += 1
		while keys[i] ~= nil and raw[keys[i]] == nil do
			i += 1 -- removed in the meantime
		end
		local key = keys[i]
		if key == nil then
			return nil, nil, nil
		end
		return key, read(self, key), function(value: any)
			write(self, key, value)
		end
	end
end

return function(raw: { [any]: any }, owner: Owner): ReplicatedTable
	return new(raw, {}, owner)
end
