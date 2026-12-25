--!strict
local Types = require(script.Parent.Types)
local Trove = require(script.Parent.Parent.Trove) :: any
local Signal = require(script.Parent.Parent.Signal) :: any
local Parser = require(script.Parent.Parser)

local Replica = {}
Replica.__index = Replica

export type Replica = typeof(setmetatable({} :: Types.Replica, Replica)) & {}

-- Every callback below already runs in a thread of its own, which the signal gives it.

local function IsLooseEqual(ChangedPath, Path)
	for I = 1, #Path do
		if ChangedPath[I] ~= Path[I] then
			return false
		end
	end

	return true
end

-- Calls back with the arguments of a Write on the server. A list that is the only argument comes entry by entry.
function Replica:Write(Method: string, Callback: (...any) -> nil)
	return self.__Write:Connect(function(_Method: string, ...: any)
		if _Method ~= Method then
			return
		end
		local First = ...
		if select("#", ...) == 1 and type(First) == "table" and #First > 0 then
			Callback(unpack(First))
		else
			Callback(...)
		end
	end)
end

function Replica:ListenToKeyRemoved(Path: Types.ValidPath, Callback: (...any) -> nil)
	local ParsedPath = Parser(Path)

	return self.__Change:Connect(function(ChangedPath: { string | number }, NewValue, OldValue)
		if not IsLooseEqual(ChangedPath, ParsedPath) then
			return
		end

		if #ChangedPath < #ParsedPath + 1 then
			return
		end

		for Index = 1, #ParsedPath + 1 do
			local Key = ChangedPath[Index]
			if Key then
				NewValue = NewValue[Key]
				OldValue = OldValue[Key]
			end
		end

		if NewValue then
			return
		end

		local Key = ChangedPath[#ParsedPath + 1]
		Callback(Key, OldValue)
	end)
end

function Replica:ListenToNewKey(Path: Types.ValidPath, Callback: (...any) -> nil)
	local ParsedPath = Parser(Path)

	return self.__Change:Connect(function(ChangedPath: { string | number }, NewValue, OldValue)
		if not IsLooseEqual(ChangedPath, ParsedPath) then
			return
		end

		if #ChangedPath < #ParsedPath + 1 then
			return
		end

		for Index = 1, #ParsedPath + 1 do
			local Key = ChangedPath[Index]
			if Key then
				NewValue = NewValue[Key]
				OldValue = OldValue[Key]
			end
		end

		if OldValue then
			return
		end

		Callback(ChangedPath[#ParsedPath + 1], NewValue)
	end)
end

function Replica:ListenToChange(Path: Types.ValidPath, Callback: (...any) -> nil, SuppressOld: boolean?)
	local ParsedPath = Parser(Path)

	return self.__Change:Connect(function(ChangedPath: { string | number }, NewValue, OldValue)
		if not IsLooseEqual(ChangedPath, ParsedPath) then
			return
		end

		local Previous = if not SuppressOld then OldValue else nil

		for Index = 1, #ParsedPath do
			local Key = ParsedPath[Index]
			if Key then
				NewValue = NewValue[Key]

				Previous = if type(Previous) == "table" then Previous[Key] else nil
			end
		end

		Callback(NewValue, Previous)
	end)
end

function Replica:ListenToRaw(Callback: (...any) -> nil)
	return self.__Change:Connect(function(ChangedPath: { string | number }, NewValue, OldValue)
		for Index = 1, #ChangedPath do
			local Key = ChangedPath[Index]
			if Key then
				NewValue = NewValue[Key]
				if OldValue then
					OldValue = OldValue[Key]
				end
			end
		end

		Callback(ChangedPath, NewValue, OldValue)
	end)
end

function Replica:ObserveChange(Path: Types.ValidPath, Callback: (...any) -> nil)
	local ParsedPath = Parser(Path)

	local _Data = self.Data
	if type(_Data) == "table" and rawget(_Data, "__type") == "ReplicatedTable" then
		_Data = _Data:Get()
	end

	for Index = 1, #ParsedPath do
		local Key = ParsedPath[Index]
		if Key then
			_Data = _Data[Key]
		end
	end

	task.spawn(Callback, _Data, _Data)

	return self:ListenToChange(Path, Callback, false)
end

function Replica:AddCleanupMethod(Cleanup: any, CleanupMethod: (string | boolean)?)
	return self.__Cleaner:Add(Cleanup, CleanupMethod)
end

-- Fires Destroying while everything is still there, then lets `Leave` take the replica off, cleans up and leaves an empty
-- table. Does nothing the second time.
function Replica.finish(self: any, Leave: () -> ())
	if not self.Destroying or self.__Ending then
		return
	end
	self.__Ending = true
	self.Destroying:Fire()
	Leave()
	self.__Cleaner:Destroy()
	table.clear(self)
end

-- `Number` stands for the replica in every message, and is the same on both sides.
function Replica.new(Config: Types.Config, Number: number): Replica
	local Cleaner = Trove.new()

	return setmetatable({
		Id = `{Config.Name}:{Number}`,
		Name = Config.Name,
		Tags = Config.Tags,
		Data = Config.Data,
		__Number = Number,
		__IsParent = Config.IsParent,

		__Write = Cleaner:Construct(Signal),
		__Fired = Cleaner:Construct(Signal),
		__Change = Cleaner:Construct(Signal),
		Destroying = Cleaner:Construct(Signal),

		__Cleaner = Cleaner,
	}, Replica) :: any
end

-- Whether somebody listens to changes: the old values are kept for nobody else.
function Replica.heard(self: any): boolean
	return self.__Change._head ~= false
end

return Replica
