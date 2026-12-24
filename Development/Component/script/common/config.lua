require 'version'

local file = fs.ydwe_path() / "bin" / "EverConfig.cfg"

local tbl_index = {
	MapSave = {
		Option = "0"
	},
	HostTest = {
		Option = "0"
	},
	War3Patch = {
		Option = "0"
	},
	MapTest = {
        EnableHost = "0",
        EnableMapSlk = "0",
		LaunchRenderingEngine = "Direct3D 8",
		LaunchWindowed = "1",
		LaunchFullWindowed = "0",
		LaunchWideScreenSupport = "1",
		LaunchLockingMouse = "0",
		LaunchFixedRatioWindowed = "0",
		LaunchDisableSecurityAccess = "0",
	},
	ScriptCompiler = {
		EnableJassHelper = "1",
		EnableJassHelperDebug = "0",
		EnableJassHelperOptimization = "1",
	},
	PJass = {
		Option = "0"
	},
	ScriptInjection = {
		Option = "0"
	},
	ThirdPartyPlugin = {
		EnableDotNetSupport = "0",
		EnableTesh = "1",
	},
	FeatureToggle = {
		EnableManualNewId = "0",
	},
	Font = {
		FontEnable = "0",
		FontName = "",
		FontSize = "12",
	},
}

function global_config_war3_version()
    local patchRoot = fs.ydwe_path() / 'share' / 'patch'
    local patchDir = fs.path()
    if global_config["War3Patch"]["Option"] == "1" then
        if global_config["MapSave"]["Option"] == "1" then
            local searchVer = sys.war3_version {
				major    = 1,
				minor    = 20,
				revision = 4,
				build    = 6074,
			}
            for dir in patchRoot:list_directory() do	
                if fs.is_directory(dir) and searchVer == sys.war3_version { file = dir / 'Game.dll' } then
                    patchDir = dir
                    break
                end
            end
		elseif global_config["MapSave"]["Option"] == "2" then
			local searchVer = sys.war3_version {
				major    = 1,
				minor    = 24,
				revision = 4,
				build    = 6387,
			}
            for dir in patchRoot:list_directory() do	
                if fs.is_directory(dir) and searchVer == sys.war3_version { file = dir / 'Game.dll' } then
                    patchDir = dir
                    break
                end
            end
		end
	elseif global_config["War3Patch"]["Option"] == "2" then
		patchDir = patchRoot / global_config["War3Patch"]["DirName"]
    end
    if fs.exists(patchDir / 'Game.dll') then
        return sys.war3_version { file = patchDir / 'Game.dll' }, patchDir
    end
	return sys.war3_version { file = fs.war3_path() / 'Game.dll' }
end

function global_config_reload()
	local tbl = sys.ini_load(file)
	if not tbl then
		tbl = {}
	end
	tbl = setmetatable(tbl, {__index = tbl_index})
	global_config = tbl

	-- 根据ydweworldedit.exe的路径计算（Linux下优先读取YDWE_WAR3_PATH或EverConfig [Linux] Warcraft3Path）
	if package.config:sub(1, 1) == '\\' then
		fs.__war3_path = fs.exe_path():parent_path()
	else
		local yn_ok, yn = pcall(require, 'ydwe_native')
		local w3p = os.getenv('YDWE_WAR3_PATH')
		if (not w3p or w3p == '') and tbl.Linux and tbl.Linux.Warcraft3Path and tbl.Linux.Warcraft3Path ~= '' then
			w3p = tbl.Linux.Warcraft3Path
		end
		if w3p and w3p ~= '' then
			if yn_ok and yn.resolve_ci then w3p = yn.resolve_ci(w3p) end
			if fs.exists(fs.path(w3p)) then
				fs.__war3_path = fs.path(w3p)
				fs.__has_real_war3 = true
				local st_ok, st = pcall(require, 'ffi.storm')
				if st_ok and st and st.mount_war3_mpqs then st.mount_war3_mpqs(fs.__war3_path) end
			end
		end
	end
	log.debug('war3 path ' .. fs.__war3_path:string())
end
global_config_reload()
