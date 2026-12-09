--!nonstrict
-- RunAll (ModuleScript) — ServerScriptService/Tests/RunAll
-- Tiny test runner. Main calls it in Studio only; results print to the Output window:
--   [Tests] 42 passed, 0 failed
-- Each spec module returns function(t) and uses t.eq / t.ok / t.test.

return function()
	local passed, failed = 0, 0
	local current = ""
	local t = {}
	function t.test(name: string, fn: () -> ())
		current = name
		local ok, e = pcall(fn)
		if not ok then
			failed += 1
			warn(`[Tests] FAIL {name}: {e}`)
		end
	end
	function t.ok(cond: any, msg: string?)
		if cond then
			passed += 1
		else
			error((msg or "expected true") .. ` (in {current})`, 2)
		end
	end
	function t.eq(a: any, b: any, msg: string?)
		if a == b then
			passed += 1
		else
			error(`{msg or "values differ"}: got {tostring(a)}, expected {tostring(b)}`, 2)
		end
	end
	for _, spec in script.Parent:GetChildren() do
		if spec:IsA("ModuleScript") and spec ~= script then
			local ok, e = pcall(function()
				require(spec)(t)
			end)
			if not ok then
				failed += 1
				warn(`[Tests] {spec.Name} crashed: {e}`)
			end
		end
	end
	local line = `[Tests] {passed} passed, {failed} failed`
	if failed > 0 then
		warn(line)
	else
		print(line)
	end
end
