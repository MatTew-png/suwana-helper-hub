-- Suwana Helper Hub — Auto-Latest Loader (Never needs SHA updates!)
-- Usage:
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/MatTew-png/suwana-helper-hub/main/dist/loader.lua"))()

local REPO = "MatTew-png/suwana-helper-hub"
local FILE = "dist/SuwanaHelperHub.lua"

local function fetchLatestSha()
	local ok, body = pcall(function()
		return game:HttpGet("https://api.github.com/repos/" .. REPO .. "/commits/main")
	end)
	if ok and type(body) == "string" then
		local sha = string.match(body, '"sha"%s*:%s*"([0-9a-fA-F]+)"')
		if sha and #sha == 40 then
			return sha
		end
	end
	return nil
end

local sha = fetchLatestSha()
local url = sha
	and ("https://raw.githubusercontent.com/" .. REPO .. "/" .. sha .. "/" .. FILE)
	or ("https://raw.githubusercontent.com/" .. REPO .. "/main/" .. FILE .. "?t=" .. tostring(os.time()))

local okGet, src = pcall(function()
	return game:HttpGet(url)
end)
assert(okGet and type(src) == "string" and #src > 100, "[SuwanaHub] Failed to download script from " .. url)

local fn, err = loadstring(src)
assert(type(fn) == "function", "[SuwanaHub] Compile error: " .. tostring(err))

print("[SuwanaHub] Loaded @ " .. (sha and string.sub(sha, 1, 7) or "main"))
return fn()
