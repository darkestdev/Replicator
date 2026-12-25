--!strict
--!optimize 2
-- The few things done with whole tables.

local Tables = {}

function Tables.copyDeep(value: any): any
	local new = table.clone(value)
	for key, item in value do
		if type(item) == "table" then
			new[key] = Tables.copyDeep(item)
		end
	end
	return new
end

function Tables.equalsDeep(a: any, b: any): boolean
	if a == b then
		return true
	elseif type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for key, value in a do
		if not Tables.equalsDeep(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

-- Whether a table has entries, and only from 1 on without holes.
function Tables.isArray(value: any): boolean
	local n = #value
	return n > 0 and next(value, n) == nil
end

return Tables
