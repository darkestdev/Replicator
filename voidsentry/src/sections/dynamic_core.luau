--!native
--!optimize 2
--!strict
--[[
	Packs one value of any supported type behind its type sign (shared/TypeSigns), and reads it back.

	Both directions work on the value directly. Nothing is made per value except the table that is read: no type nodes,
	no closures and no name lookups. Only Instances go through their type module.
]]

local TypeSigns = require("./shared/TypeSigns")
local buffer_writer = require("./buffer_writer")
local instance = require("./types/instance") :: any

local b_len = buffer.len
local b_create = buffer.create
local b_copy = buffer.copy
local writeu8, writeu16, writeu32 = buffer.writeu8, buffer.writeu16, buffer.writeu32
local writei16, writei32 = buffer.writei16, buffer.writei32
local writef32, writef64 = buffer.writef32, buffer.writef64
local writestring = buffer.writestring
local readu8, readu16, readu32 = buffer.readu8, buffer.readu16, buffer.readu32
local readi16, readi32 = buffer.readi16, buffer.readi32
local readf32, readf64 = buffer.readf32, buffer.readf64
local readstring = buffer.readstring
local floor, round = math.floor, math.round

local LONGEST = 65535 -- entries of a table, and bytes of a string

local INT32, FLOAT32, BOOL, STRING = TypeSigns.INT32, TypeSigns.FLOAT32, TypeSigns.BOOL, TypeSigns.STRING
local ARRAY, MAP, NIL, VOID = TypeSigns.ARRAY, TypeSigns.MAP, TypeSigns.NIL, TypeSigns.VOID
local STRING_TINY, ARRAY_TINY, INT16 = TypeSigns.STRING_TINY, TypeSigns.ARRAY_TINY, TypeSigns.INT16
local VECTOR3, VECTOR2, CFRAME, COLOR3 = TypeSigns.VECTOR3, TypeSigns.VECTOR2, TypeSigns.CFRAME, TypeSigns.COLOR3
local VECTOR3_INT16, VECTOR2_INT16 = TypeSigns.VECTOR3_INT16, TypeSigns.VECTOR2_INT16
local VECTOR, ENUM, INSTANCE = TypeSigns.VECTOR, TypeSigns.ENUM, TypeSigns.INSTANCE
local UINT32, FLOAT64, UINT8, BUFFER = TypeSigns.UINT32, TypeSigns.FLOAT64, TypeSigns.UINT8, TypeSigns.BUFFER

local buf: buffer = b_create(1024)
local size = 1024
local cursor = 0

local core = {}

-- Makes room for some more bytes, and answers where they begin.
local function take(bytes: number): number
	local at = cursor
	local need = at + bytes
	if need > size then
		repeat
			size *= 2
		until size >= need
		local wider = b_create(size)
		b_copy(wider, 0, buf, 0, at)
		buf = wider
	end
	cursor = need
	return at
end

-- Whether a table has only the keys 1 to `n` (there may be holes), so that nothing of it is lost as an array.
local function isArray(value: any, n: number): boolean
	local expected = 0
	for key in value do
		expected += 1
		if key ~= expected then
			for other in value do
				if type(other) ~= "number" or other < 1 or other > n or floor(other) ~= other then
					return false
				end
			end
			return true
		end
	end
	return true
end

local put: (value: any) -> ()

local function putNumber(value: number)
	if floor(value) == value and value >= -2147483648 and value <= 4294967295 then
		if value >= 0 and value <= 255 then
			local at = take(2)
			writeu8(buf, at, UINT8)
			writeu8(buf, at + 1, value)
		elseif value >= -32768 and value <= 32767 then
			local at = take(3)
			writeu8(buf, at, INT16)
			writei16(buf, at + 1, value)
		elseif value <= 2147483647 then
			local at = take(5)
			writeu8(buf, at, INT32)
			writei32(buf, at + 1, value)
		else
			local at = take(5)
			writeu8(buf, at, UINT32)
			writeu32(buf, at + 1, value)
		end
		return
	end
	-- a fraction, or a huge number: 4 bytes when a float32 holds it exactly, 8 bytes when it would round it
	local at = take(9)
	writef32(buf, at + 1, value)
	if readf32(buf, at + 1) == value then
		writeu8(buf, at, FLOAT32)
		cursor = at + 5
	else
		writeu8(buf, at, FLOAT64)
		writef64(buf, at + 1, value)
	end
end

local function putString(value: string)
	local length = #value
	if length <= 255 then
		local at = take(2 + length)
		writeu8(buf, at, STRING_TINY)
		writeu8(buf, at + 1, length)
		writestring(buf, at + 2, value)
	elseif length <= LONGEST then
		local at = take(3 + length)
		writeu8(buf, at, STRING)
		writeu16(buf, at + 1, length)
		writestring(buf, at + 3, value)
	else
		error(`string.write: String length ({length}) exceeds max length ({LONGEST}).`)
	end
end

local function putTable(value: any)
	if next(value) == nil then
		writeu8(buf, take(1), VOID)
		return
	end
	local n = #value
	if n > 0 and isArray(value, n) then
		if n <= 255 then
			local at = take(2)
			writeu8(buf, at, ARRAY_TINY)
			writeu8(buf, at + 1, n)
		elseif n <= LONGEST then
			local at = take(3)
			writeu8(buf, at, ARRAY)
			writeu16(buf, at + 1, n)
		else
			error(`array.write: Array length ({n}) exceeds max length ({LONGEST}).`)
		end
		for i = 1, n do
			put(value[i])
		end
		return
	end
	local at = take(3)
	writeu8(buf, at, MAP)
	local count = 0
	for key, item in value do
		count += 1
		put(key)
		put(item)
	end
	if count > LONGEST then
		error(`map.write: Map length ({count}) exceeds max length ({LONGEST}).`)
	end
	writeu16(buf, at + 1, count)
end

local function putVector(sign: number, x: number, y: number, z: number)
	local at = take(13)
	writeu8(buf, at, sign)
	writef32(buf, at + 1, x)
	writef32(buf, at + 5, y)
	writef32(buf, at + 9, z)
end

-- The types that only typeof tells apart.
local function putOther(value: any)
	local kind = typeof(value)
	if kind == "Vector3" then
		putVector(VECTOR3, value.X, value.Y, value.Z)
	elseif kind == "vector" then
		putVector(VECTOR, value.x, value.y, value.z)
	elseif kind == "Vector2" then
		local at = take(9)
		writeu8(buf, at, VECTOR2)
		writef32(buf, at + 1, value.X)
		writef32(buf, at + 5, value.Y)
	elseif kind == "CFrame" then
		local x, y, z, a, b, c, d, e, f, g, h, i = value:GetComponents()
		local at = take(49)
		writeu8(buf, at, CFRAME)
		writef32(buf, at + 1, x)
		writef32(buf, at + 5, y)
		writef32(buf, at + 9, z)
		writef32(buf, at + 13, a)
		writef32(buf, at + 17, b)
		writef32(buf, at + 21, c)
		writef32(buf, at + 25, d)
		writef32(buf, at + 29, e)
		writef32(buf, at + 33, f)
		writef32(buf, at + 37, g)
		writef32(buf, at + 41, h)
		writef32(buf, at + 45, i)
	elseif kind == "Color3" then
		local at = take(4)
		writeu8(buf, at, COLOR3)
		writeu8(buf, at + 1, round(math.clamp(value.R, 0, 1) * 255))
		writeu8(buf, at + 2, round(math.clamp(value.G, 0, 1) * 255))
		writeu8(buf, at + 3, round(math.clamp(value.B, 0, 1) * 255))
	elseif kind == "EnumItem" then
		local name = tostring(value.EnumType) -- an Enum has no Name, but this answers it
		local length = #name
		local at = take(5 + length)
		writeu8(buf, at, ENUM)
		writeu16(buf, at + 1, length)
		writestring(buf, at + 3, name)
		writeu16(buf, at + 3 + length, value.Value)
	elseif kind == "Vector3int16" then
		local at = take(7)
		writeu8(buf, at, VECTOR3_INT16)
		writei16(buf, at + 1, value.X)
		writei16(buf, at + 3, value.Y)
		writei16(buf, at + 5, value.Z)
	elseif kind == "Vector2int16" then
		local at = take(5)
		writeu8(buf, at, VECTOR2_INT16)
		writei16(buf, at + 1, value.X)
		writei16(buf, at + 3, value.Y)
	elseif kind == "Instance" then
		local class = value.ClassName
		local node = instance(class) -- raises an error for a class it does not know
		local length = #class
		local at = take(2 + length)
		writeu8(buf, at, INSTANCE)
		writeu8(buf, at + 1, length)
		writestring(buf, at + 2, class)
		buffer_writer.resume(buf, cursor)
		node.write(value)
		buf, cursor = buffer_writer.get_buffer(), buffer_writer.get_cursor()
		size = b_len(buf)
	else
		error(`Unknown type detected(unsupported serialization type: {kind})`)
	end
end

function put(value: any)
	local kind = type(value)
	if kind == "number" then
		putNumber(value)
	elseif kind == "string" then
		putString(value)
	elseif kind == "boolean" then
		local at = take(2)
		writeu8(buf, at, BOOL)
		writeu8(buf, at + 1, if value then 1 else 0)
	elseif kind == "table" then
		putTable(value)
	elseif kind == "nil" then
		writeu8(buf, take(1), NIL)
	elseif kind == "buffer" then
		local length = b_len(value)
		local at = take(5 + length)
		writeu8(buf, at, BUFFER)
		writeu32(buf, at + 1, length)
		b_copy(buf, at + 5, value, 0, length)
	else
		putOther(value)
	end
end

local readers: { [number]: (b: buffer, at: number) -> (any, number) } = {}

local function get(b: buffer, at: number): (any, number)
	local sign = readu8(b, at)
	local reader = readers[sign]
	if not reader then
		error(`Invalid type sign {sign} at cursor {at}. Buffer length: {b_len(b)}`)
	end
	return reader(b, at + 1)
end

-- Every entry takes a byte at least. A length that cannot be true makes no huge table, whoever sent it.
local function getArray(b: buffer, at: number, n: number): (any, number)
	local result = table.create(math.min(n, b_len(b) - at))
	for i = 1, n do
		result[i], at = get(b, at)
	end
	return result, at
end

local function getVector(b: buffer, at: number): (any, number)
	return Vector3.new(readf32(b, at), readf32(b, at + 4), readf32(b, at + 8)), at + 12
end

readers[UINT8] = function(b, at)
	return readu8(b, at), at + 1
end
readers[INT16] = function(b, at)
	return readi16(b, at), at + 2
end
readers[INT32] = function(b, at)
	return readi32(b, at), at + 4
end
readers[UINT32] = function(b, at)
	return readu32(b, at), at + 4
end
readers[FLOAT32] = function(b, at)
	return readf32(b, at), at + 4
end
readers[FLOAT64] = function(b, at)
	return readf64(b, at), at + 8
end
readers[BOOL] = function(b, at)
	return readu8(b, at) == 1, at + 1
end
readers[NIL] = function(_, at)
	return nil, at
end
readers[VOID] = function(_, at)
	return {}, at
end
readers[STRING_TINY] = function(b, at)
	local length = readu8(b, at)
	return readstring(b, at + 1, length), at + 1 + length
end
readers[STRING] = function(b, at)
	local length = readu16(b, at)
	return readstring(b, at + 2, length), at + 2 + length
end
readers[BUFFER] = function(b, at)
	local length = readu32(b, at)
	at += 4
	if length > b_len(b) - at then
		error("buffer.read: The buffer ends before its content does")
	end
	local value = b_create(length)
	b_copy(value, 0, b, at, length)
	return value, at + length
end
readers[ARRAY_TINY] = function(b, at)
	return getArray(b, at + 1, readu8(b, at))
end
readers[ARRAY] = function(b, at)
	return getArray(b, at + 2, readu16(b, at))
end
readers[MAP] = function(b, at)
	local count = readu16(b, at)
	at += 2
	local result = {}
	for _ = 1, count do
		local key: any
		key, at = get(b, at)
		result[key], at = get(b, at)
	end
	return result, at
end
readers[VECTOR3] = getVector
readers[VECTOR] = function(b, at)
	return vector.create(readf32(b, at), readf32(b, at + 4), readf32(b, at + 8)), at + 12
end
readers[VECTOR2] = function(b, at)
	return Vector2.new(readf32(b, at), readf32(b, at + 4)), at + 8
end
readers[CFRAME] = function(b, at)
	return CFrame.new(
		readf32(b, at),
		readf32(b, at + 4),
		readf32(b, at + 8),
		readf32(b, at + 12),
		readf32(b, at + 16),
		readf32(b, at + 20),
		readf32(b, at + 24),
		readf32(b, at + 28),
		readf32(b, at + 32),
		readf32(b, at + 36),
		readf32(b, at + 40),
		readf32(b, at + 44)
	),
		at + 48
end
readers[COLOR3] = function(b, at)
	return Color3.fromRGB(readu8(b, at), readu8(b, at + 1), readu8(b, at + 2)), at + 3
end
readers[VECTOR3_INT16] = function(b, at)
	return Vector3int16.new(readi16(b, at), readi16(b, at + 2), readi16(b, at + 4)), at + 6
end
readers[VECTOR2_INT16] = function(b, at)
	return Vector2int16.new(readi16(b, at), readi16(b, at + 2)), at + 4
end
readers[ENUM] = function(b, at)
	local length = readu16(b, at)
	at += 2
	local kind = (Enum :: any)[readstring(b, at, length)]
	at += length
	return kind:FromValue(readu16(b, at)), at + 2
end
readers[INSTANCE] = function(b, at)
	local length = readu8(b, at)
	return instance(readstring(b, at + 1, length)).read(b, at + 1 + length)
end

local KEPT = 65536 -- bytes of room that stay for the next time

-- Packs `n` values one after the other behind `offset` free bytes, into a buffer of its own of exactly that size.
function core.pack(offset: number, n: number, ...: any): buffer
	if size > KEPT then -- one huge message long ago, or one that failed half way
		size = 1024
		buf = b_create(size)
	end
	cursor = 0
	take(offset)
	if n == 1 then
		put((...))
	else
		local values = { ... }
		for i = 1, n do
			put(values[i])
		end
	end
	local result = b_create(cursor)
	b_copy(result, offset, buf, offset, cursor - offset)
	return result
end

-- Writes one value at the place where buffer_writer is, for a schema that has a value of any type in it.
function core.write(value: any)
	local ownBuffer, ownSize, ownCursor = buf, size, cursor
	buf, cursor = buffer_writer.get_buffer(), buffer_writer.get_cursor()
	size = b_len(buf)
	local ok, problem = pcall(put, value)
	buffer_writer.resume(buf, cursor)
	buf, size, cursor = ownBuffer, ownSize, ownCursor
	if not ok then
		error(problem, 0)
	end
end

core.read = get

return core
