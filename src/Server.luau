--!strict
local Players = game:GetService("Players")

local Net = require(script.Parent.Net)
local Types = require(script.Parent.Types)
local Logger = require(script.Parent.Logger)
local Parser = require(script.Parent.Parser)
local Replica = require(script.Parent.Replica)
local Tables = require(script.Parent.Tables)
local CreateReplicatedTable = require(script.Parent.ReplicatedTable)

local Replicas: { [number]: ServerReplica } = {}
local Newest = 0 -- number of the last replica

-- Players whose game has said that it listens. Whoever is not in here yet gets everything as it is when it does.
local Ready: { [Player]: true } = {}

local Wire: any

local ServerReplica = {}
ServerReplica.__index = ServerReplica
setmetatable(ServerReplica, { __index = Replica })

export type ServerReplica = Replica.Replica & typeof(setmetatable({} :: Types.ServerReplica, ServerReplica))

-- The players a replica is meant for. To = nil is nobody.
local function Audience(To: any): { Player }
	if To == "All" then
		return Players:GetPlayers()
	elseif typeof(To) == "Instance" then
		return { To }
	end
	return To or {}
end

local function Sees(self: any, Player: Player): boolean
	local To = self.To
	return To == "All" or To == Player or (type(To) == "table" and table.find(To, Player) ~= nil)
end

local function Tell(self: any, Kind: number, Content: buffer?, Instance: Instance?)
	for _, Player in Audience(self.To) do
		if Ready[Player] then
			Wire.Send(Player, Kind, self.__Number, Content, Instance)
		end
	end
end

local function Introduction(self: any): buffer
	local Data, Parent = self.Data, self.__Parent
	return Net.pack(
		self.Name,
		self.Tags,
		if Data then Data.__table else nil,
		if Parent then Parent.__Number else nil,
		self.__IsParent
	)
end

local function Introduce(self: any, To: { Player })
	local Content: buffer?
	for _, Player in To do
		if Ready[Player] then
			Content = Content or Introduction(self)
			Wire.Send(Player, Net.CREATE, self.__Number, Content, self.WriteLib)
		end
	end
end

local function ChildrenOf(self: any): { [string]: any }
	local Children = {}
	if self.__IsParent then
		for _, Other in Replicas do
			if Other.__Parent == self then
				Children[Other.Id] = Other
			end
		end
	end
	return Children
end

-- Shows a replica and everything below it to other players: new ones are told of it, the others lose it.
local function Retarget(self: any, To: any)
	local Before = Audience(self.To)
	self.To = To
	local After = Audience(To)

	for _, Player in Before do
		if Ready[Player] and not table.find(After, Player) then
			Wire.Send(Player, Net.DESTROY, self.__Number)
		end
	end
	local Added = {}
	for _, Player in After do
		if not table.find(Before, Player) then
			table.insert(Added, Player)
		end
	end
	Introduce(self, Added)

	for _, Child in ChildrenOf(self) do
		Retarget(Child, To)
	end
end

--[=[
    @method Write
    @within Replica
    @server
    @param Method string
    @param ... any
    @return any

    Uses the WriteLib to write data changes, and then replicates the write call to the client along with any information needed to replicate the call.
]=]
function ServerReplica:Write(Method: string, ...: any)
	local Lib = self.__WriteLib
	if Lib and Lib[Method] then
		local Return = table.pack(Lib[Method](self, ...))
		Tell(self, Net.WRITE, Net.pack(Method, ...))
		return table.unpack(Return, 1, Return.n)
	end
end

--[=[
	@method SetValue
	@within Replica
	@server
	@param Path { string | number } | string | number
	@param Value any

	Updates the specified path to the provided value.
	-- This isn't the recommended use of the API, and should only be used in cases of backwards compatibility.
	-- Credit to @Fuse for the backwards compatibility implementation.
]=]
function ServerReplica:SetValue(path: Types.ValidPath, value: any)
	local ParsedPath = Parser(path)
	local Pointer = self.Data

	for Index = 1, #ParsedPath - 1 do
		Pointer = Pointer[ParsedPath[Index]]
		if not Pointer then
			return
		end
	end

	Pointer[ParsedPath[#ParsedPath]] = value
end

--[=[
	@method GetChildren
	@within Replica
	@return { [string]: Replica }

	Returns all children of the replica, if the replica is not a parent it will return an empty table.
]=]
function ServerReplica:GetChildren()
	if not self.__IsParent then
		Logger("Warn", "Replica is not a parent.")
	end
	return ChildrenOf(self)
end

--[=[
	@method OnServerEvent
	@within Replica
	@server
	@param Callback (Player: Player, ...any) -> nil
	@return { Disconnect: () -> nil }

	Connects a function to the server event, which will be fired when the client sends a request.
]=]
function ServerReplica:OnServerEvent(Callback: (Player: Player, ...any) -> nil): { Disconnect: () -> nil }
	return self.__Fired:Connect(Callback)
end

--[=[
	@method Fire
	@within Replica
	@param ... any
	@return nil

	Sends a request to the client, sending the arguments to the client.
]=]
function ServerReplica:Fire(...)
	Tell(self, Net.FIRE, Net.pack(...))
end

--[=[
	@method SetParent
	@within Replica
	@server
	@param Parent ServerReplica
	@return nil

	Sets the parent of the replica, and then replicates the change to the client.
	From then on the replica is seen by those who see the parent.
]=]
function ServerReplica:SetParent(Parent: Types.ServerReplica)
	if not Parent.__IsParent then
		Logger("Warn", "Attempt to set a parent that is not a parent replica.")
		return
	end

	Replicas[self.__Number] = self -- it is not there if its last parent was destroyed
	self.__Parent = Parent
	Retarget(self, Parent.To)
	Tell(self, Net.PARENT, Net.pack(Parent.__Number))
end

--[=[
	@method ReplicateFor
	@within Replica
	@server
	@param Player Player
	@return nil

	Replicates the replica to the specified player.
	This should only ever be intentionally called from the Server.
	-- Credit to @Fuse for implementation of this function.
]=]
function ServerReplica:ReplicateFor(player: Player)
	if self.To == "All" then
		return warn(`Attempt to update replication when To="All".\n{debug.traceback()}`)
	end
	if Sees(self, player) then
		return
	end
	local To = table.clone(Audience(self.To))
	table.insert(To, player)
	Retarget(self, To)
end

--[=[
    @method Destroy
    @within Replica
    @server
    @return nil

    Destroys the replica and cleans up any tasks that were added to the cleaner.
    [Destroying] will be fired when the replica is destroyed.
    This should only ever be intentionally called from the Server.
]=]
function ServerReplica:Destroy()
	self:finish(function()
		Tell(self, Net.DESTROY)
		Replicas[self.__Number] = nil
		-- those below it are gone for the players too, until they get another parent
		for _, Child in ChildrenOf(self) do
			Retarget(Child, {})
			Child.__Parent = nil
			Replicas[Child.__Number] = nil
		end
	end)
end

--[=[
	@method DestroyFor
	@within Replica
	@server
	@return nil

	Destroys the replica for the specified player.
	This should only ever be intentionally called from the Server.
	-- Credit to @Fuse for implementation of this function.
]=]
function ServerReplica:DestroyFor(Player: Player)
	if self.To == "All" then
		return warn(`Attempt to destroy replication for {Player} when To="All".\n{debug.traceback()}`)
	end
	local To = table.clone(Audience(self.To))
	local Index = table.find(To, Player)
	if Index then
		table.remove(To, Index)
		Retarget(self, To)
	end
end

--[=[ 
    @class ReplicatedTable
    @server

    Mutating this table will cause the changes to be replicated to the client.
    -- Iterating over the table will return the index, value, and a function to set the value.
    ```lua
    local Replica = Replicator.NewReplica({
        Name = "Replica",
        Tags = { "Test" },
        Data = {
            Array = { 1, 2, 3 },
        }
    })
    
    local Array = Replica.Data.Array
    
    for Index, Value, SetValue in Array do
        print(Index, Value)
        SetValue(10)
    end
    ```
]=]

--[=[
    @method Insert
    @within ReplicatedTable
    @param Index number?
    @param Value any
    @return nil

    - If the table is an array, inserts a value into the array at the specified index or at the end of the array.
    - If the table is a dictionary, this function call will not exist and may throw an error.

    ```lua
    local Replica = Replicator.NewReplica({
        Name = "Replica",
        Tags = { "Test" },
        Data = {
            Array = { 1, 2, 3 },
        }
    })
    
    local Array = Replica.Data.Array
    
    Array:Insert(2, 10)
    Array:Insert(15)

    for Index, Value in Array:Get() do
        print(Value)
    end
    ---> 1, 10, 2, 3, 15
    ```
]=]

--[=[
    @method Remove
    @within ReplicatedTable
    @param Index number
    @return nil

    - If the table is an array, removes the value at the specified index.
    - If the table is a dictionary, this function call will not exist and may throw an error.

    ```lua
    local Replica = Replicator.NewReplica({
        Name = "Replica",
        Tags = { "Test" },
        Data = {
            Array = { 1, 2, 3 },
        }
    })
    
    local Array = Replica.Data.Array
    
    Array:Remove(2)

    for Index, Value in Array:Get() do
        print(Value)
    end
    ---> 1, 3
    ```
]=]

--[=[
    @method Get
    @within ReplicatedTable
    @return any

    Returns a deep copy of the table.
]=]

local KINDS = { Set = Net.SET, Insert = Net.INSERT, Remove = Net.REMOVE }

local function Replicate(self: any, Data: { [any]: any }): any
	return CreateReplicatedTable(Data, {
		Before = function()
			return if self:heard() then Tables.copyDeep(Data) else nil
		end,
		Changed = function(Path, Value, Action, Old)
			Tell(self, KINDS[Action], Net.pack(Value, table.unpack(Path)))
			if Old then
				self.__Change:Fire(Path, Tables.copyDeep(Data), Old)
			end
		end,
	})
end

--[=[
    @function NewReplica
    @within Replicator
    @server
    @param Config {Name: string, Tags: { string }?, Data: {[any]: any}?, WriteLib: ModuleScript?, To: Types.ToOptions?, Parent: Replica]?, IsParent: boolean?}
    @return Replica
]=]
local function NewReplica(Config: Types.ServerConfig): ServerReplica
	local Parent: Types.ServerReplica? = Config.Parent
	local WriteLib = Config.WriteLib
	if WriteLib and not (WriteLib:IsA("ModuleScript") and WriteLib:IsDescendantOf(game.ReplicatedStorage)) then
		Logger("Error", "WriteLib must be a ModuleScript and a descendant of ReplicatedStorage.")
	end

	Newest += 1
	local self = setmetatable(Replica.new(Config, Newest) :: any, ServerReplica)
	self.To = if Parent and Parent.To then Parent.To else Config.To or "All"
	self.__Parent = Parent
	self.__Ready = true

	if WriteLib then
		self.WriteLib = WriteLib
		self.__WriteLib = require(WriteLib)
	end
	if Config.Data then
		self.Data = self:AddCleanupMethod(Replicate(self, Config.Data), "Destroy")
	end

	Replicas[self.__Number] = self
	Introduce(self, Audience(self.To))
	return self
end

-- Everything the player may see, parents first.
local function Welcome(Player: Player)
	if Ready[Player] or Player.Parent ~= Players then
		return
	end
	Ready[Player] = true

	local Numbers = {}
	for Number in Replicas do
		table.insert(Numbers, Number)
	end
	table.sort(Numbers)

	local Told = {}
	local function Show(self: any)
		if Told[self] then
			return
		end
		Told[self] = true
		if self.__Parent then
			Show(self.__Parent)
		end
		if Sees(self, Player) then
			Introduce(self, { Player })
		end
	end
	for _, Number in Numbers do
		Show(Replicas[Number])
	end
end

Wire = Net.open(function(Player: Player, Kind: number, Number: number, Content: buffer, From: number, To: number)
	if Kind == Net.HELLO then
		Welcome(Player)
	elseif Kind == Net.FIRE then
		local self = Replicas[Number]
		if self and Sees(self, Player) then
			self.__Fired:Fire(Player, Net.unpack(Content, From, To))
		end
	end
end)

Players.PlayerRemoving:Connect(function(Player)
	Ready[Player] = nil
end)

Wire.Open()

return table.freeze({
	NewReplica = NewReplica,
})
