-- localize
local math_floor = math.floor
local b_create = buffer.create
local b_writef32 = buffer.writef32
local b_readf32 = buffer.readf32

local signed_int_max = 2 ^ 31 - 1
local signed_int_min = -2 ^ 31
local unsigned_int_max = 2 ^ 32 - 1
local signed_short_max = 2 ^ 15 - 1
local signed_short_min = -2 ^ 15

-- scratch space for checking whether a number survives a round trip through float32
local float32_scratch = b_create(4)

return function(Element: any): string
	local elemType = typeof(Element)

	if elemType == "number" then
		-- whole numbers get the smallest integer type that holds them
		if math_floor(Element) == Element then
			if Element >= signed_int_min and Element <= signed_int_max then
				if Element >= signed_short_min and Element <= signed_short_max then
					return "INT16"
				end
				return "INT32"
			elseif Element > signed_int_max and Element <= unsigned_int_max then
				-- e.g. newer Roblox UserIds, which float32 would round
				return "UINT32"
			end
		end

		-- everything else (fractions, huge or NaN values) is a float: 4 bytes when float32 holds
		-- the value exactly, 8 bytes when it would round it (e.g. 0.1, timestamps)
		b_writef32(float32_scratch, 0, Element)
		if b_readf32(float32_scratch, 0) == Element then
			return "FLOAT32"
		end
		return "FLOAT64"
	elseif elemType == "boolean" then
		return "BOOL"
	elseif elemType == "string" then
		return "STRING"
	elseif elemType == "Vector3" then
		return "VECTOR3"
	elseif elemType == "Vector2" then
		return "VECTOR2"
	elseif elemType == "CFrame" then
		return "CFRAME"
	elseif elemType == "Color3" then
		return "COLOR3"
	elseif elemType == "Vector3int16" then
		return "VECTOR3_INT16"
	elseif elemType == "Vector2int16" then
		return "VECTOR2_INT16"
	elseif elemType == "vector" then
		return "VECTOR"
	elseif elemType == "EnumItem" then
		return "ENUM"
	elseif elemType == "Instance" then
		return "INSTANCE"
	elseif elemType == "table" then
		local is_empty = next(Element) == nil
		if is_empty then
			return "VOID"
		end

		if #Element == 0 then
			return "MAP"
		end
		return (#Element > 255 and "ARRAY" or "ARRAY_TINY")
	elseif Element == nil then
		return "NIL"
	else
		return "UNKNOWN"
	end
end
