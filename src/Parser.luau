--!strict
local Types = require(script.Parent.Types)

-- The keys of a path. A string is split at its dots.
return function(Path: Types.ValidPath): { string | number }
	if type(Path) == "string" then
		return Path:split(".") :: { any }
	elseif type(Path) == "number" then
		return { Path } :: { any }
	end
	return Path :: { string | number }
end
