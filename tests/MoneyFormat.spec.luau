--!strict
-- Run from the repo root:  luau tests/MoneyFormat.spec.luau
-- Exits non-zero on any failure.

local MoneyFormat = require("../src/shared/Util/MoneyFormat")

local passed, failed = 0, 0

local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("  ok    " .. name)
	else
		failed += 1
		print("  FAIL  " .. name .. "\n        " .. tostring(err))
	end
end

local function eq(actual: any, expected: any)
	if actual ~= expected then
		error(string.format("expected %q, got %q", tostring(expected), tostring(actual)), 2)
	end
end

print("MoneyFormat")

test("whole numbers below 1000, floored", function()
	eq(MoneyFormat.abbreviate(0), "0")
	eq(MoneyFormat.abbreviate(950), "950")
	eq(MoneyFormat.abbreviate(999.9), "999")
end)

test("three significant figures from 1000 up", function()
	eq(MoneyFormat.abbreviate(1000), "1.00K")
	eq(MoneyFormat.abbreviate(12345), "12.3K")
	eq(MoneyFormat.abbreviate(4.56e6), "4.56M")
	eq(MoneyFormat.abbreviate(789e9), "789B")
end)

test("every unit, and the last one keeps growing", function()
	for i, unit in { "K", "M", "B", "T", "Qa", "Qi" } do
		eq(MoneyFormat.abbreviate(1000 ^ i), "1.00" .. unit)
	end
	eq(MoneyFormat.abbreviate(5e21), "5000Qi")
end)

test("rounding up carries to the next unit", function()
	eq(MoneyFormat.abbreviate(999499), "999K")
	eq(MoneyFormat.abbreviate(999500), "1.00M")
	eq(MoneyFormat.abbreviate(999949), "1.00M")
	eq(MoneyFormat.abbreviate(999999), "1.00M")
	eq(MoneyFormat.abbreviate(999999999), "1.00B")
	eq(MoneyFormat.abbreviate(-999999), "-1.00M")
end)

test("negative numbers and NaN", function()
	eq(MoneyFormat.abbreviate(-1500), "-1.50K")
	eq(MoneyFormat.abbreviate(0 / 0), "0")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
