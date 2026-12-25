--!strict
local Logger = require(script.Parent.Logger)
local Net = require(script.Parent.Net)
local Types = require(script.Parent.Types)
local Replica = require(script.Parent.Replica)

-- The replicas of one name in the order they came, and who wants to hear of new ones.
type Shelf = { Replicas: { any }, Listeners: { (any) -> () } }

local Replicas: { [number]: any } = {}
local Shelves: { [string]: Shelf } = {}

local Wire: any

local ClientReplica = {}
ClientReplica.__index = ClientReplica
setmetatable(ClientReplica, { __index = Replica })

export type ClientReplica = Replica.Replica & typeof(setmetatable({} :: Types.ClientReplica, ClientReplica))

local function ShelfOf(Name: string): Shelf
	local Shelf = Shelves[Name]
	if not Shelf then
		Shelf = { Replicas = {}, Listeners = {} }
		Shelves[Name] = Shelf
	end
	return Shelf
end

-- Returns all children of the replica, by their Id.
function ClientReplica:GetChildren()
	local Children = {}
	if not self.__IsParent then
		Logger("Warn", "Replica is not a parent.")
		return Children
	end
	for _, Other in Replicas do
		if Other.Parent == self then
			Children[Other.Id] = Other
		end
	end
	return Children
end

--[=[
	@method OnClientEvent
	@within Replica
	@client
	@param Callback (...any) -> nil
	@return { Disconnect: () -> nil }

	Listens for a client event, and fires the callback with the arguments passed.
]=]
function ClientReplica:OnClientEvent(Callback: (...any) -> nil): { Disconnect: () -> nil }
	return self.__Fired:Connect(Callback)
end

function ClientReplica:Fire(...)
	Wire.Send(nil, Net.FIRE, self.__Number, Net.pack(...))
end

function ClientReplica:Destroy()
	self:finish(function()
		Replicas[self.__Number] = nil
		local List = ShelfOf(self.Name).Replicas
		local Index = table.find(List, self)
		if Index then
			table.remove(List, Index)
		end
	end)
end

local function Create(
	Number: number,
	WriteLib: Instance?,
	Name: string,
	Tags: any,
	Data: any,
	Parent: number?,
	IsParent: boolean?
)
	if Replicas[Number] then
		Logger("Warn", "Replica already exists")
		return
	end
	local self = setmetatable(
		Replica.new({ Name = Name, Tags = Tags, Data = Data, IsParent = IsParent }, Number) :: any,
		ClientReplica
	)
	self.WriteLib = WriteLib
	self.Parent = if Parent then Replicas[Parent] else nil
	Replicas[Number] = self

	local Shelf = ShelfOf(Name)
	table.insert(Shelf.Replicas, self)
	for _, Listener in table.clone(Shelf.Listeners) do
		task.spawn(Listener, self)
	end
end

-- Applies a change to the data. Whoever listens gets the old data too: the tables on the way to what has changed are
-- copies, all others are those that are still in use.
local function Change(self: any, Kind: number, Value: any, ...: any)
	local Data = self.Data
	if not Data then
		return
	end
	local Path = { ... }
	local Old: any = if self:heard() then table.clone(Data) else nil

	local Container, OldContainer = Data, Old
	for I = 1, #Path - 1 do
		local Key = Path[I]
		Container = Container[Key]
		if type(Container) ~= "table" then
			return
		end
		if OldContainer then
			OldContainer[Key] = table.clone(Container)
			OldContainer = OldContainer[Key]
		end
	end

	local Last = Path[#Path]
	if Kind == Net.SET then
		Container[Last] = Value
	elseif Kind == Net.INSERT then
		table.insert(Container, Last, Value)
	else
		table.remove(Container, Last)
	end

	if Old then
		self.__Change:Fire(Path, Data, Old)
	end
end

-- Every message has a thread of its own, but they are read one after the other: nothing here may wait before it is done.
Wire = Net.open(
	function(_: any, Kind: number, Number: number, Content: buffer, From: number, To: number, WriteLib: Instance?)
		if Kind == Net.CREATE then
			Create(Number, WriteLib, Net.unpack(Content, From, To))
			return
		end
		local self = Replicas[Number]
		if not self then
			return
		elseif Kind == Net.SET or Kind == Net.INSERT or Kind == Net.REMOVE then
			Change(self, Kind, Net.unpack(Content, From, To))
		elseif Kind == Net.WRITE then
			self.__Write:Fire(Net.unpack(Content, From, To))
		elseif Kind == Net.FIRE then
			self.__Fired:Fire(Net.unpack(Content, From, To))
		elseif Kind == Net.PARENT then
			self.Parent = Replicas[Net.unpack(Content, From, To)]
		elseif Kind == Net.DESTROY then
			self:Destroy()
		end
	end
)
Wire.Open()
Wire.Send(nil, Net.HELLO, 0)

--[=[
    @function ListenToNewReplica
    @within Replicator
    @client
    @param Name string
    @param Callback (Replica: Replica) -> nil
    @return () -> nil

    Listens to new replicas being created, and fires the callback with the new replica.
    returns a function that when called, disconnects the listener.
]=]
local function ListenToNewReplica(Name: string, Callback: (...any) -> nil): () -> ()
	local Shelf = ShelfOf(Name)
	table.insert(Shelf.Listeners, Callback)

	for _, Known in table.clone(Shelf.Replicas) do
		task.spawn(Callback, Known)
	end

	return function()
		local Index = table.find(Shelf.Listeners, Callback)
		if Index then
			table.remove(Shelf.Listeners, Index)
		end
	end
end

return table.freeze({
	ListenToNewReplica = ListenToNewReplica,
})
