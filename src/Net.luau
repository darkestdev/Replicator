--!strict
--[[
	The messages of Replicator, on a wire of VoidSentry. The number of a message is that of the replica it is about.

	A player's game says HELLO once and gets a CREATE for everything it may see. Until then it is sent nothing, so what it
	hears first is always how things are now, and every change after that arrives in order.
]]

local VoidSentry = require(script.Parent.Parent.VoidSentry) :: any

return {
	HELLO = 1, -- from the player's game, without content
	CREATE = 2, -- name, tags, data, the number of the parent, whether it is a parent; the instance is its WriteLib
	SET = 3, -- value, and the keys that lead to it
	INSERT = 4, -- the same, for an array
	REMOVE = 5, -- nil, and the keys that lead to it, for an array
	WRITE = 6, -- method, arguments
	FIRE = 7, -- arguments, in both directions
	PARENT = 8, -- the number of the new parent, or nothing
	DESTROY = 9, -- without content

	open = function(receive: (...any) -> ())
		return VoidSentry.Wire("Replicator", receive)
	end,
	pack = function(...: any): buffer
		return VoidSentry.Dynamic.serialize(nil, nil, ...)
	end,
	unpack = function(content: buffer, from: number, to: number): ...any
		return VoidSentry.Dynamic.deserialize(nil, from, content, to)
	end,
}
