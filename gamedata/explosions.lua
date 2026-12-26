local VFS = VFS
local vfsInclude = VFS.Include
local vfsDirList = VFS.DirList

local system = vfsInclude('gamedata/system.lua')
local lowerkeys = system.lowerkeys

vfsInclude("LuaRules/Utilities/tablefunctions.lua")
local suCopyTable = Spring.Utilities.CopyTable

local explosionDefs = {}
ExplosionDefs = explosionDefs

local shared = {} -- shared amongst the lua explosiondef enviroments
Shared = shared

-- engine compat
math.tau = math.tau or (2 * math.pi)

local files = vfsDirList("effects", "*.lua")
suCopyTable(vfsDirList("gamedata/explosions", "*.lua", VFS.MAP), false, files)

for i = 1, #files do
	suCopyTable(lowerkeys(vfsInclude(files[i])), false, explosionDefs)
end

local IncludeModPosts = vfsInclude('gamedata/modposts.lua', nil, VFS.GAME)
IncludeModPosts('gamedata/explosions_mod', vfsInclude)

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

for edName, eDef in pairs(explosionDefs) do
	for fxName, fxDef in pairs(eDef) do
		if(type(fxDef) == 'table') then
			if fxDef.ground and fxDef.voidground == nil then
				fxDef.voidground = true
			end
		end
	end
end

return explosionDefs
