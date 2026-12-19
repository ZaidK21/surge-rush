"""Bundle local Luau modules into one script for Open Cloud Luau execution.

The place on Roblox may run older code than this checkout. This inlines the named modules
(by file path) so a test script runs the local versions: `require(x)` of an instance whose
Name matches an inlined module returns the local copy; `script.Parent.X` inside an inlined
module finds inlined siblings first, then the place's real instances.

usage: python3 tools/bundle_luau.py OUT.luau TAIL.luau MODULE.lua [MODULE.lua ...]
The tail script can call require(game.ServerScriptService.Services.MapBuilder) as usual.
"""
import os
import sys

HEAD = r'''
local __src, __cache = {}, {}
local __realRequire = require
local __parents = {}
local function __proxy(name)
	return setmetatable({}, { __index = function(_, k)
		if k == "Parent" then
			local real = __parents[name]
			return setmetatable({ __real = real }, { __index = function(_, child)
				if __src[child] then return { __inl = child } end
				if child == "Parent" then return real and real.Parent end -- script.Parent.Parent
				return real and real:FindFirstChild(child)
			end })
		elseif k == "Name" then
			return name
		end
		return nil
	end })
end
local function require(x)
	local name = if type(x) == "table" then x.__inl elseif typeof(x) == "Instance" and __src[x.Name] then x.Name else nil
	if name then
		if __cache[name] == nil then
			__cache[name] = __src[name](__proxy(name), require)
		end
		return __cache[name]
	end
	return __realRequire(x)
end
'''


def main():
    out, tail, mods = sys.argv[1], sys.argv[2], sys.argv[3:]
    parts = [HEAD]
    for path in mods:
        name = os.path.splitext(os.path.basename(path))[0]
        src = open(path).read()
        # where the real instance lives, so non-inlined siblings still resolve
        rel = path.split("src/", 1)[1]
        top, *rest = rel.split("/")
        root = {"ServerScriptService": 'game:GetService("ServerScriptService")',
                "ReplicatedStorage": 'game:GetService("ReplicatedStorage")'}[top]
        folder = root + "".join(f':FindFirstChild("{p}")' for p in rest[:-1])
        parts.append(f'__parents["{name}"] = {folder}\n')
        parts.append(f'__src["{name}"] = function(script, require)\n{src}\nend\n')
    parts.append(open(tail).read())
    open(out, "w").write("\n".join(parts))
    print(out, sum(len(p) for p in parts), "bytes")


if __name__ == "__main__":
    main()
