--!native
--!optimize 2
--!strict
--[[
	Sends messages between the server and the players' games, all of one frame together in one remote event.

	A message is a kind (0 to 127), a number (0 to 2^32 - 1), content in a buffer if there is any, and an Instance if there
	is one. What they mean is up to whoever uses the wire. In a frame each one is

	  1 byte   the kind, and 128 more if an Instance comes with it
	  4 bytes  the number
	  2 bytes  the length of the content, or 65535 and then the length in 4 bytes
	  the content

	so that every message can be found without understanding the others: one that raises an error where it arrives does
	nothing to the rest of its frame.

	`Send` is reliable and in order. `Hurry` is quick, but a message may get lost or overtake another one: for what is soon
	replaced by something newer, such as where someone aims.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local b_len = buffer.len
local b_create = buffer.create
local b_copy = buffer.copy
local writeu8, writeu16, writeu32 = buffer.writeu8, buffer.writeu16, buffer.writeu32
local readu8, readu16, readu32 = buffer.readu8, buffer.readu16, buffer.readu32

local HEAD = 7 -- bytes before the content
local LONG = 65535 -- from this length on it is told in 4 bytes more
local FIRST = 256 -- bytes of room a frame begins with
local KEPT = 16384 -- bytes of room at most that stay for the next frame
local HURRIED = 900 -- bytes of a quick frame. Roblox drops those over 1,000

-- `player` is who sent it, or nil in a player's game. The content is what lies between `from` and `to` in the buffer.
export type Receiver = (
	player: Player?,
	kind: number,
	number: number,
	content: buffer,
	from: number,
	to: number,
	instance: Instance?
) -> ()

export type Wire = {
	Send: (to: Player?, kind: number, number: number, content: buffer?, instance: Instance?) -> (),
	Hurry: (to: Player?, kind: number, number: number, content: buffer?) -> (),
	Open: () -> (),
}

-- In is the list of those with news that the owner of the frame is on.
type Frame = { Buffer: buffer, Cursor: number, Instances: { Instance }?, In: { any }? }
type Channel = { Event: any, Frames: { [any]: Frame }, Waiting: { any } }

local function add(frame: Frame, kind: number, number: number, content: buffer?, instance: Instance?)
	local length = if content then b_len(content) else 0
	local at = frame.Cursor
	local finish = at + HEAD + length + (if length >= LONG then 4 else 0)
	local b = frame.Buffer
	local room = b_len(b)
	if finish > room then
		repeat
			room *= 2
		until room >= finish
		local wider = b_create(room)
		b_copy(wider, 0, b, 0, at)
		frame.Buffer, b = wider, wider
	end
	if instance then
		local list = frame.Instances or {}
		frame.Instances = list
		table.insert(list, instance)
		kind += 128
	end
	writeu8(b, at, kind)
	writeu32(b, at + 1, number)
	if length >= LONG then
		writeu16(b, at + 5, LONG)
		writeu32(b, at + 7, length)
	else
		writeu16(b, at + 5, length)
	end
	if content then
		b_copy(b, finish - length, content)
	end
	frame.Cursor = finish
end

-- Takes what a frame holds, and leaves it empty.
local function empty(frame: Frame): (buffer, { Instance }?)
	local b = b_create(frame.Cursor)
	b_copy(b, 0, frame.Buffer, 0, frame.Cursor)
	local instances = frame.Instances
	frame.Cursor, frame.Instances = 0, nil
	if b_len(frame.Buffer) > KEPT then
		frame.Buffer = b_create(FIRST)
	end
	return b, instances
end

local function read(receive: Receiver, player: Player?, b: any, instances: any)
	if type(b) ~= "buffer" then
		return
	end
	local at, finish, taken = 0, b_len(b), 0
	while at + HEAD <= finish do
		local kind, number, length = readu8(b, at), readu32(b, at + 1), readu16(b, at + 5)
		at += HEAD
		if length == LONG then
			if at + 4 > finish then
				return
			end
			length = readu32(b, at)
			at += 4
		end
		if length > finish - at then
			return
		end
		local instance: any
		if kind >= 128 then
			kind -= 128
			taken += 1
			instance = if type(instances) == "table" then instances[taken] else nil -- it may be gone, or not be there yet
		end
		task.spawn(receive, player, kind, number, b, at, at + length, instance)
		at += length
	end
end

local function remote(class: string, name: string): any
	if not RunService:IsServer() then
		return ReplicatedStorage:WaitForChild(name)
	end
	local found = ReplicatedStorage:FindFirstChild(name)
	if not found then
		found = Instance.new(class :: any) :: Instance
		found.Name = name
		found.Parent = ReplicatedStorage
	end
	return found
end

-- Makes the end of a wire that this side has. `receive` gets every message, each in a thread of its own, and none before
-- the wire is opened: those that come earlier wait. In Studio outside of a running game nothing is sent.
return function(name: string, receive: Receiver): Wire
	if not RunService:IsRunning() then
		local function nothing() end
		return { Send = nothing, Hurry = nothing, Open = nothing }
	end

	local isServer = RunService:IsServer()
	local steady, quick = remote("RemoteEvent", name), remote("UnreliableRemoteEvent", `{name}_QUICK`)

	local early: { () -> () }? = {}
	local function hear(player: Player?, b: any, instances: any)
		if early then
			table.insert(early, function()
				read(receive, player, b, instances)
			end)
		else
			read(receive, player, b, instances)
		end
	end
	if isServer then
		steady.OnServerEvent:Connect(hear)
		quick.OnServerEvent:Connect(hear)
	else
		steady.OnClientEvent:Connect(function(b, instances)
			hear(nil, b, instances)
		end)
		quick.OnClientEvent:Connect(function(b)
			hear(nil, b, nil)
		end)
	end

	-- One frame for each player, or for the server the one with this key.
	local SERVER = "Server"
	local sure: Channel = { Event = steady, Frames = {}, Waiting = {} }
	local loose: Channel = { Event = quick, Frames = {}, Waiting = {} }

	local function frameOf(channel: Channel, to: any): Frame
		local frame = channel.Frames[to]
		if not frame then
			frame = { Buffer = b_create(FIRST), Cursor = 0 }
			channel.Frames[to] = frame
		end
		if frame.In ~= channel.Waiting then
			frame.In = channel.Waiting
			table.insert(channel.Waiting, to)
		end
		return frame
	end

	local function post(channel: Channel, to: any, frame: Frame)
		local b, instances = empty(frame)
		if isServer then
			channel.Event:FireClient(to, b, instances)
		else
			channel.Event:FireServer(b, instances)
		end
	end

	local function flush(channel: Channel)
		local waiting = channel.Waiting
		if #waiting == 0 then
			return
		end
		channel.Waiting = {}
		for _, to in waiting do
			local frame = channel.Frames[to]
			if not frame then
				continue
			elseif isServer and to.Parent ~= Players then
				channel.Frames[to] = nil -- they have left
			elseif frame.Cursor > 0 then
				post(channel, to, frame)
			end
		end
	end

	local function flushAll()
		flush(sure)
		flush(loose)
	end
	-- At the end of Heartbeat, so that what is sent during it does not wait for the next frame.
	RunService.Heartbeat:Connect(function()
		task.defer(flushAll)
	end)
	if isServer then
		Players.PlayerRemoving:Connect(function(player)
			sure.Frames[player], loose.Frames[player] = nil, nil
		end)
	end

	local wire = {}

	function wire.Send(to: Player?, kind: number, number: number, content: buffer?, instance: Instance?)
		add(frameOf(sure, to or SERVER), kind, number, content, instance)
	end

	function wire.Hurry(to: Player?, kind: number, number: number, content: buffer?)
		local length = HEAD + if content then b_len(content) else 0
		if length > HURRIED then
			wire.Send(to, kind, number, content) -- it would be dropped
			return
		end
		local frame = frameOf(loose, to or SERVER)
		if frame.Cursor + length > HURRIED then
			post(loose, to or SERVER, frame)
		end
		add(frame, kind, number, content)
	end

	function wire.Open()
		local list = early
		early = nil
		for _, call in list or {} do
			call()
		end
	end

	return wire
end
