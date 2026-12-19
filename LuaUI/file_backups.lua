-- Utility function for ZK

-- Will try to read LUA content from target file and create BACKUP if have a successful read (in user's Spring folder) OR DELETE them if have a failure read
-- This prevent corrupted file from being used.
-- Note: currently only a "table" is considered a valid file

local function ReadAndValidateLuaTable(path)
	local file, openErr = io.open(path, "rb")
	if not file then
		return nil, nil, openErr
	end
	local content = file:read("*a")
	file:close()
	if not content then
		return nil, nil, "failed to read file"
	end

	-- Strip optional UTF-8 BOM (loadfile ignores it, loadstring does not)
	local source = content
	if source:sub(1, 3) == "\239\187\191" then
		source = source:sub(4)
	end

	local chunk, loadErr = loadstring(source, "@" .. path)
	if not chunk then
		return nil, nil, loadErr
	end
	setfenv(chunk, {})
	local ok, tab = pcall(chunk)
	if not ok then
		return nil, nil, tab
	end
	if type(tab) ~= "table" then
		return nil, nil, "file did not return a table"
	end
	return tab, content
end

local function WriteRawFile(path, content)
	local file = io.open(path, "wb")
	if not file then
		return false
	end
	file:write(content)
	file:close()
	return true
end

local function CheckLUAFileAndBackup(filePath)
	Spring.Log("CheckLUAFileAndBackup", LOG.INFO, "Creating backup for file", filePath)
	
	local backupPath = filePath .. ".bak"
	local tab, content, err = ReadAndValidateLuaTable(filePath)
	if tab then
		WriteRawFile(backupPath, content)
		return tab
	end
	Spring.Log("CheckLUAFileAndBackup", LOG.WARNING, tostring(err), "Trying to load backup instead", backupPath)
	
	local backupTab, backupContent, backupErr = ReadAndValidateLuaTable(backupPath)
	if backupTab then
		WriteRawFile(filePath, backupContent)
		return backupTab
	end
	Spring.Log("CheckLUAFileAndBackup", LOG.ERROR, tostring(backupErr), "Backup also failed, removing both")
	
	os.remove (filePath)
	os.remove (backupPath)
	return nil
end

return CheckLUAFileAndBackup
