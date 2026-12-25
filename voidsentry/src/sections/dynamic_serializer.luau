--!native
--!optimize 2
--!strict

local EncodingService = game:GetService("EncodingService")

local Config = require("./shared/Config")
local TypeSigns = require("./shared/TypeSigns")
local core = require("./dynamic_core")

local pack, read = core.pack, core.read
local b_len = buffer.len

local serializer = {}

local function check(compressLevel: number?, cursor: number?)
	if Config.VALIDATION_LEVEL >= 1 then
		if compressLevel and (compressLevel < -7 or compressLevel > 22) then
			error(`Invalid compression level: {compressLevel}. Must be between -7 and 22`)
		elseif cursor and cursor < 0 then
			error(`Invalid cursor: {cursor}. Must be >= 0`)
		end
	end
end

-- Packs any values into a buffer. It begins with `offset` bytes that are free for whatever the caller puts there.
function serializer.serialize(compressLevel: number?, offset: number?, ...: any): buffer
	check(compressLevel, offset)
	local b = pack(offset or 0, select("#", ...), ...)
	if compressLevel then
		b = EncodingService:CompressBuffer(b, Enum.CompressionAlgorithm.Zstd, compressLevel)
	end
	return b
end

-- Reads the values back, from `cursor` to the end of the buffer or to `finish`, where other content may begin.
function serializer.deserialize(compressLevel: number?, cursor: number?, b: buffer, finish: number?): ...any
	check(compressLevel, cursor)
	if compressLevel then
		b = EncodingService:DecompressBuffer(b, Enum.CompressionAlgorithm.Zstd)
	end
	local at, stop = cursor or 0, finish or b_len(b)
	if at >= stop then
		return
	end
	local first
	first, at = read(b, at)
	if at == stop then
		return first
	end
	local values, count = { first }, 1
	while at < stop do
		count += 1
		values[count], at = read(b, at)
	end
	if at > stop then
		error(`The values end at {at}, behind their end at {stop}`)
	end
	return table.unpack(values, 1, count)
end

-- The name of the type sign a value gets (shared/TypeSigns).
function serializer.GetElementType(value: any): string
	return TypeSigns.Reverse[buffer.readu8(pack(0, 1, value), 0)]
end

return serializer
