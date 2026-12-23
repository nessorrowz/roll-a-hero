--!strict
-- Abbreviated money text, shared by the client UI (Components.money) and the server (leaderstats).
-- Pure and require-free so the plain `luau` CLI can test it (tests/MoneyFormat.spec.luau).

local MoneyFormat = {}

local UNITS = { "", "K", "M", "B", "T", "Qa", "Qi" }

-- 950, 12.3K, 4.56M, 789B ... (3 significant figures above 1000; whole numbers below).
function MoneyFormat.abbreviate(n: number): string
	if n ~= n then
		return "0"
	end
	local i = 1
	while math.abs(n) >= 1000 and i < #UNITS do
		n /= 1000
		i += 1
	end
	if i == 1 then
		return tostring(math.floor(n))
	end
	local a = math.abs(n)
	-- Rounding to 3 significant figures can reach 1000 (999,999 would read "1000K"): carry to the next unit.
	if a >= 100 and math.floor(a + 0.5) >= 1000 and i < #UNITS then
		n /= 1000
		i += 1
		a /= 1000
	end
	return string.format(if a >= 100 then "%.0f%s" elseif a >= 10 then "%.1f%s" else "%.2f%s", n, UNITS[i])
end

return MoneyFormat
