--[[
	Offline tests for the number handling of the dynamic serializer. Run from this folder with
	`lune run tests/run`.

	Lune has no Roblox API, so the harness copies `src` into `tests/.build` and swaps the Roblox-only
	bits (EncodingService, and the Roblox datatype modules such as Vector3, CFrame, Enum, Instance) for stubs.
	The number types, buffer writer and dynamic serializer under test run unchanged.
]]

local fs = require("@lune/fs")

local BUILD = "tests/.build"

local function copyTree(from: string, to: string)
	fs.writeDir(to)
	for _, name in fs.readDir(from) do
		local src, dst = `{from}/{name}`, `{to}/{name}`
		if fs.isDir(src) then
			copyTree(src, dst)
		else
			local text = fs.readFile(src)
			text = text:gsub('game:GetService%("EncodingService"%)', "{}")
			fs.writeFile(dst, text)
		end
	end
end

if fs.isDir(BUILD) then
	fs.removeDir(BUILD)
end
copyTree("src", BUILD)
fs.removeDir(`{BUILD}/sections/types/instance`)
local function stub(name: string, isFunction: boolean)
	local node = '{ name = "' .. name .. '", write = function() end, read = function() return nil, 0 end }'
	fs.writeFile(
		`{BUILD}/sections/types/{name}.luau`,
		if isFunction then "return function() return " .. node .. " end" else "return " .. node
	)
end
for _, name in { "instance", "enum" } do
	stub(name, true)
end
for _, name in
	{
		"vector3",
		"vector3_f24",
		"vector3_int16",
		"vector2",
		"vector2_f24",
		"vector2_int16",
		"vector",
		"vector_f24",
		"vector_int16",
		"cframe",
		"cframe_q",
		"color3",
	}
do
	stub(name, false)
end

local Dynamic = require("./.build/sections/dynamic_serializer")
local GetElementType = require("./.build/sections/shared/GetElementType")

local failed = 0
local passed = 0

local function check(name: string, ok: boolean, detail: any?)
	if ok then
		passed += 1
	else
		failed += 1
		print(`FAIL {name}: {detail}`)
	end
end

local function roundTrip(...: any): (buffer, { any })
	local b = Dynamic.serialize(nil, 0, ...)
	return b, { Dynamic.deserialize(nil, 0, b) }
end

-- every one of these must come back exactly
local exact: { { any } } = {
	{ "UserId (newer account)", 2251380932 },
	{ "UserId at int32 max", 2147483647 },
	{ "UserId just above int32 max", 2147483648 },
	{ "uint32 max", 4294967295 },
	{ "just above uint32 max", 4294967296 },
	{ "UserId above uint32", 5000000001 },
	{ "2^53", 2 ^ 53 },
	{ "-2^31", -2147483648 },
	{ "below int32 min", -2147483649 },
	{ "negative large", -9007199254740991 },
	{ "server timestamp", 1797403261.901234 },
	{ "unix seconds", 1797403261 },
	{ "tenth", 0.1 },
	{ "third", 1 / 3 },
	{ "pi", math.pi },
	{ "small fraction", 1e-30 },
	{ "huge", 1e300 },
	{ "negative fraction", -123456.789 },
	{ "infinity", math.huge },
	{ "negative infinity", -math.huge },
	{ "half", 0.5 },
	{ "one and a half", 1.5 },
	{ "small ints", 0 },
	{ "small ints", 1 },
	{ "small ints", -1 },
	{ "int16 edges", 32767 },
	{ "int16 edges", -32768 },
	{ "int32 edges", 32768 },
	{ "int32 edges", -32769 },
}
for _, case in exact do
	local name, value = case[1], case[2]
	local _, out = roundTrip(value)
	check(`exact {name} ({value})`, out[1] == value, out[1])
end

-- NaN stays NaN
do
	local _, out = roundTrip(0 / 0)
	check("NaN stays NaN", out[1] ~= out[1], out[1])
end

-- nested inside tables, the way replicas and remote arguments carry them
do
	local value = {
		Owner = 2251380932,
		Since = 1797403261.901234,
		List = { 1, 2251380932, 0.1, -5000000000 },
		Deep = { A = { B = { C = 4294967295 } } },
	}
	local _, out = roundTrip(value)
	local got = out[1]
	check("table field UserId", got.Owner == 2251380932, got.Owner)
	check("table field timestamp", got.Since == 1797403261.901234, got.Since)
	check("array", got.List[2] == 2251380932 and got.List[3] == 0.1 and got.List[4] == -5000000000, got.List[2])
	check("deep", got.Deep.A.B.C == 4294967295, got.Deep.A.B.C)
end

-- several arguments in one packet
do
	local _, out = roundTrip(2251380932, "gift", 0.1, 7)
	check("multi arg", out[1] == 2251380932 and out[2] == "gift" and out[3] == 0.1 and out[4] == 7, out[1])
end

-- sizes: type sign byte + payload. Small values must cost exactly what they did before the fix.
local function size(value: any): number
	return buffer.len((Dynamic.serialize(nil, 0, value)))
end
check("int16 stays 3 bytes", size(5) == 3 and size(-32768) == 3, size(5))
check("int32 stays 5 bytes", size(100000) == 5 and size(-2147483648) == 5, size(100000))
check("float32-exact stays 5 bytes", size(1.5) == 5 and size(0.5) == 5 and size(-0.25) == 5, size(1.5))
check("uint32 is 5 bytes, not 9", size(2251380932) == 5, size(2251380932))
check("inexact float is 9 bytes", size(0.1) == 9 and size(1797403261.901234) == 9, size(0.1))
check("big integer float32 can hold stays 5 bytes", size(2 ^ 40) == 5, size(2 ^ 40))
check("big integer float32 cannot hold is 9 bytes", size(2 ^ 40 + 1) == 9, size(2 ^ 40 + 1))

-- classification
check("classify int16", GetElementType(12) == "INT16")
check("classify int32", GetElementType(70000) == "INT32")
check("classify uint32", GetElementType(2251380932) == "UINT32")
check("classify float32", GetElementType(2.5) == "FLOAT32")
check("classify float64", GetElementType(0.1) == "FLOAT64")
check("classify float64 large int", GetElementType(2 ^ 53 - 1) == "FLOAT64")

-- old payloads still read: signs 1..25 are unchanged
do
	local b = buffer.create(5)
	buffer.writeu8(b, 0, 2) -- FLOAT32
	buffer.writef32(b, 1, 1.5)
	local out = Dynamic.deserialize(nil, 0, b)
	check("old float32 payload still reads", out == 1.5, out)
end

print(`{passed} passed, {failed} failed`)
if failed > 0 then
	error("voidsentry number tests failed")
end
