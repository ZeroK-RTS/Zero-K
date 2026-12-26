-- Mutators can keep their own file, e.g. gamedata/unitdefs_mod/20_mymod.lua.
-- The original unitdefs_mod.lua runs first. VFS.DirList returns sorted paths.
-- Use distinct names across mods: the VFS only exposes one file per path.
return function(path, include)
	local legacy = path .. '.lua'
	if VFS.FileExists(legacy, VFS.GAME) then
		include(legacy, nil, VFS.GAME)
	end
	if not VFS.DirList then -- unitdef exporter
		return
	end
	local files = VFS.DirList(path, '*.lua', VFS.GAME)
	for i = 1, #files do
		include(files[i], nil, VFS.GAME)
	end
end
