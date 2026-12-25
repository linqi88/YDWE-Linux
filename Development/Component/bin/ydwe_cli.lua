-- Unified YDWE Linux x86_64 Command-Line & Runtime Driver
require 'linux_preload'

local yn = require 'ydwe_native'
local fs = require 'bee.filesystem'
local subprocess = require 'bee.subprocess'
local stormlib = require 'ffi.stormlib'

local ydwe_root = fs.path(os.getenv('YDWE_ROOT') or '.')

local function setup_ydwe_runtime()
    package.path = table.concat({
        (ydwe_root / 'script' / 'common' / '?.lua'):string(),
        (ydwe_root / 'script' / 'ydwe' / '?.lua'):string(),
        (ydwe_root / 'script' / 'ydwe' / '?' / 'init.lua'):string(),
        (ydwe_root / 'compiler' / 'script' / '?.lua'):string(),
        (ydwe_root / 'compiler' / 'script' / '?' / 'init.lua'):string(),
        (ydwe_root / 'plugin' / 'w3x2lni' / 'script' / '?.lua'):string(),
        (ydwe_root / 'plugin' / 'w3x2lni' / 'script' / '?' / 'init.lua'):string(),
        package.path,
    }, ';')
    require 'utiliy'
    local function compiler_searcher(name)
        local filename
        if name == 'slk' then
            filename = fs.ydwe_devpath() / 'compiler' / 'script' / 'slk.lua'
        elseif name == 'compiler' then
            filename = fs.ydwe_devpath() / 'compiler' / 'script' / 'init.lua'
        elseif name:sub(1, 9) == 'compiler.' then
            filename = fs.ydwe_devpath() / 'compiler' / 'script' / (name:sub(10):gsub('%.', '/') .. '.lua')
        else
            return ("\n\tno file '%s'"):format(name)
        end
        local f, err = io.open(filename, 'r')
        if f then
            local str = f:read 'a'
            f:close()
            f, err = load(str, '@' .. filename:string())
        end
        if not f then
            error(("error loading module '%s' from file '%s':\n\t%s"):format(name, filename:string(), tostring(err)))
        end
        return f, filename:string()
    end
    table.insert(package.searchers, compiler_searcher)
    require 'event'
    require 'wehelper'
    require 'virtual_mpq'
    require 'version'
    require 'localization'
    require 'config'
    require 'ffi.loadlibrary'
    require 'ffi.gui'
    _G.ydwe_version = sys.version {}
    _G.war3_version = sys.war3_version { file = fs.war3_path() / 'Game.dll' }
end

-- Resolve LNI marker .w3x (magic 'W2L\x01' at byte offset 8, matching script/ydwe/lniloader.lua)
local function is_lni_marker_w3x(p)
    if fs.is_directory(p) or not fs.exists(p) then return false end
    local f = io.open(p, 'rb')
    if not f then return false end
    local hdr = f:read(16)
    f:close()
    return hdr ~= nil and #hdr >= 12 and hdr:sub(9, 12) == 'W2L\x01'
end

local function resolve_map_input(p)
    if is_lni_marker_w3x(p) then
        local abs_p = fs.absolute(p)
        return abs_p:parent_path(), true
    end
    return p, false
end

local function collect_files_recursive(root_dir)
    local results = {}
    local function walk(cur, prefix)
        for entry in cur:list_directory() do
            local name = entry:filename():string()
            local rel = (prefix == '') and name or (prefix .. '/' .. name)
            if fs.is_directory(entry) then
                walk(entry, rel)
            else
                results[#results + 1] = { abs = entry, rel = rel }
            end
        end
    end
    if fs.exists(root_dir) and fs.is_directory(root_dir) then
        walk(root_dir, '')
    end
    return results
end

local function copy_dir_recursive(src_dir, dst_dir)
    fs.remove_all(dst_dir)
    fs.create_directories(dst_dir)
    for _, item in ipairs(collect_files_recursive(src_dir)) do
        local dst = dst_dir / item.rel
        fs.create_directories(dst:parent_path())
        fs.copy_file(item.abs, dst, true)
    end
end

-- Heuristic detection for War3 1.20e Return Bug scripts when EverConfig MapSave.Option == 0 (auto)
local function detect_war3_120_script(jcode)
    if not jcode or jcode == '' then return false end
    if jcode:find('InitHashtable', 1, true)
        or jcode:find('GetHandleId', 1, true)
        or jcode:find('StringHash', 1, true)
        or jcode:find('SaveInteger', 1, true)
        or jcode:find('YDUserData', 1, true)
        or jcode:find('YDLocal', 1, true)
        or jcode:find('YDHash', 1, true)
        or jcode:find('YDTriggerSet', 1, true)
    then
        return false
    end
    local stripped = jcode:gsub('//[^\r\n]*', '')
    for body in stripped:gmatch('function%s+[%w_]+%s+takes%s+[^\r\n]-%s+returns%s+[%w_]+(.-)endfunction') do
        if body:find('return%s+[^\r\n]+%s*[\r\n]+%s*return%s+') then
            return true
        end
    end
    return false
end

local function sh_quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function has_executable_in_path(bin_name)
    local path_env = os.getenv('PATH') or '/usr/local/bin:/usr/bin:/bin'
    for dir in path_env:gmatch('[^:]+') do
        local cand = dir .. '/' .. bin_name
        if fs.exists(fs.path(cand)) then return true, cand end
    end
    return false, nil
end

local function run_test_map(map_p, opts)
    opts = opts or {}
    setup_ydwe_runtime()
    global_config_reload()
    local ini = sys.ini_load(ydwe_root / 'bin' / 'EverConfig.cfg') or {}

    local runner = os.getenv('WAR3_RUNNER')
    if not runner or runner == '' then
        runner = ini.Linux and ini.Linux.WineRunner or ''
    end
    local wine_pfx = os.getenv('WINEPREFIX')
    if (not wine_pfx or wine_pfx == '') and ini.Linux and ini.Linux.WinePrefix and ini.Linux.WinePrefix ~= '' then
        wine_pfx = ini.Linux.WinePrefix
    end
    local w3dir = os.getenv('YDWE_WAR3_PATH')
    if not w3dir or w3dir == '' then
        w3dir = ini.Linux and ini.Linux.Warcraft3Path or ''
    end
    if not w3dir or w3dir == '' then
        w3dir = os.getenv('WAR3_DIR') or os.getenv('WARCRAFT3_DIR') or ''
    end
    if w3dir and w3dir ~= '' then
        if fs.__unwrap_war3_dir then
            w3dir = fs.__unwrap_war3_dir(w3dir)
        elseif yn.resolve_ci then
            w3dir = yn.resolve_ci(w3dir)
        end
    elseif fs.__resolve_war3_dir then
        local resolved_w3, has_real = fs.__resolve_war3_dir()
        if has_real then w3dir = resolved_w3 end
    end
    local war3_exe = (w3dir and w3dir ~= '') and (yn.resolve_ci and yn.resolve_ci(w3dir .. '/War3.exe') or (w3dir .. '/War3.exe')) or ''
    local has_war3_exe = (war3_exe ~= '' and fs.exists(fs.path(war3_exe)))

    local render_eng = (ini.MapTest and ini.MapTest.LaunchRenderingEngine) or 'Direct3D 8'
    local use_opengl = (not opts.d3d) and (opts.opengl or (render_eng:lower() == 'opengl'))
    local use_window = opts.window or (not opts.fullscreen and ((not ini.MapTest) or ini.MapTest.LaunchWindowed ~= '0'))

    -- Auto-wrap with xvfb-run when running headless (no $DISPLAY) if xvfb-run is installed
    local disp = os.getenv('DISPLAY') or ''
    local has_xvfb = has_executable_in_path('xvfb-run')
    local use_xvfb = opts.xvfb or (disp == '' and has_xvfb)

    local function build_war3_flags(rel_loadfile)
        local fl = {}
        if use_window then fl[#fl + 1] = '-window' end
        if opts.d3d then
            fl[#fl + 1] = '-d3d'
        elseif use_opengl or use_xvfb then
            fl[#fl + 1] = '-opengl'
        end
        if rel_loadfile and rel_loadfile ~= '' then
            fl[#fl + 1] = '-loadfile'
            fl[#fl + 1] = sh_quote(rel_loadfile)
        end
        return table.concat(fl, ' ')
    end

    local function wrap_launch_command(rel_loadfile)
        local exe_base = fs.path(war3_exe):filename():string()
        local env_parts = {}
        local eff_pfx = wine_pfx
        local clean_runner = runner:gsub('^%s+', ''):gsub('%s+$', '')
        -- Extract any leading inline KEY=VAL tokens (e.g. WINEPREFIX=/path /path/to/wine)
        while true do
            local k, v, rest = clean_runner:match('^([A-Za-z_][A-Za-z0-9_]*)=([^%s]+)%s+(.+)$')
            if not k then break end
            if k == 'WINEPREFIX' and (not eff_pfx or eff_pfx == '') then
                eff_pfx = v
            else
                env_parts[#env_parts + 1] = k .. '=' .. sh_quote(v)
            end
            clean_runner = rest
        end
        if eff_pfx and eff_pfx ~= '' then
            env_parts[#env_parts + 1] = 'WINEPREFIX=' .. sh_quote(eff_pfx)
        end
        local runner_cmd = clean_runner
        local ws_bin = 'wineserver'
        if clean_runner:find('/', 1, true) and fs.exists(fs.path(clean_runner)) then
            local sib_ws = fs.path(clean_runner):parent_path() / 'wineserver'
            if fs.exists(sib_ws) then
                ws_bin = sib_ws:string()
                env_parts[#env_parts + 1] = 'WINESERVER=' .. sh_quote(ws_bin)
            end
            runner_cmd = sh_quote(clean_runner)
        end
        env_parts[#env_parts + 1] = 'LANG=${YDWE_WINE_LANG:-zh_CN.UTF-8}'
        env_parts[#env_parts + 1] = 'LC_ALL=${YDWE_WINE_LANG:-zh_CN.UTF-8}'
        env_parts[#env_parts + 1] = 'WINEDLLOVERRIDES=${WINEDLLOVERRIDES:-mscoree,mshtml=}'
        env_parts[#env_parts + 1] = 'WINEDEBUG=${WINEDEBUG:--all}'
        local core = string.format("cd %s && %s %s %s %s",
            sh_quote(w3dir), table.concat(env_parts, ' '), runner_cmd, sh_quote(exe_base), build_war3_flags(rel_loadfile))
        if use_xvfb then
            core = string.format("xvfb-run -a -s '-screen 0 1280x960x24 -ac +extension GLX +render -noreset' bash -c %s",
                sh_quote(core))
        end
        if opts.timeout and tonumber(opts.timeout) and tonumber(opts.timeout) > 0 then
            local ws_cleanup = (eff_pfx and eff_pfx ~= '')
                and string.format("WINEPREFIX=%s %s -k >/dev/null 2>&1 || true", sh_quote(eff_pfx), sh_quote(ws_bin))
                or string.format("%s -k >/dev/null 2>&1 || true", sh_quote(ws_bin))
            core = string.format("timeout -k 2s %ds bash -c %s </dev/null; __ydwe_rc=$?; %s; exit $__ydwe_rc",
                tonumber(opts.timeout), sh_quote(core), ws_cleanup)
        end
        return core
    end

    if not map_p or map_p == '' then
        if runner ~= '' and has_war3_exe then
            local launch_cmd = wrap_launch_command(nil)
            print('[war3] Command: ' .. launch_cmd)
            if opts.dry_run then os.exit(0) end
            local ok, _, code = os.execute(launch_cmd)
            os.exit(ok and 0 or (code or 1))
        else
            print('[war3] Headless Linux Notice: Warcraft III (War3.exe) is a Win32 executable.')
            print('       Configure Linux.Warcraft3Path and Linux.WineRunner via `./ydwe config set` to launch under Wine.')
            os.exit(0)
        end
    end

    local resolved_p, is_marker = resolve_map_input(fs.path(map_p))
    local mappath = fs.absolute(resolved_p)
    if not fs.exists(mappath) then
        io.stderr:write('[test-map] File not found: ' .. mappath:string() .. '\n')
        os.exit(1)
    end
    local temp_packed = nil
    local map_slk = (ini.MapTest and ini.MapTest.EnableMapSlk == '1')
    if fs.is_directory(mappath) then
        temp_packed = ydwe_root / 'logs' / '_test_map_lni.w3x'
        local w2l_bin = (ydwe_root / 'bin' / 'w2l'):string()
        local mode = map_slk and 'slk' or 'obj'
        local p = subprocess.spawn { w2l_bin, mode, mappath:string(), temp_packed:string(), stdout = true, stderr = true }
        if p:wait() ~= 0 or not fs.exists(temp_packed) then
            io.stderr:write('[test-map] Failed to pack LNI directory map for test-map.\n')
            os.exit(1)
        end
        mappath = fs.absolute(temp_packed)
    end

    -- Generate ydhost map.cfg & ydhost.cfg matching ydwe_on_test.lua
    local host_dir = ydwe_root / 'plugin' / 'ydhost'
    fs.create_directories(host_dir)
    local mapdump = require 'mapdump'
    local cfg_lines = {}
    local ver_minor = (_G.war3_version and tonumber(_G.war3_version.minor)) or 24
    local jass_ver = (ver_minor >= 24) and '24' or '20'
    pcall(mapdump, mappath, ydwe_root / 'compiler' / 'jass' / jass_ver, function(s) cfg_lines[#cfg_lines + 1] = s end)
    if #cfg_lines > 0 then
        io.save(host_dir / 'map.cfg', table.concat(cfg_lines, '\n') .. '\n')
        io.save(host_dir / 'ydhost.cfg', table.concat({
            'lan_war3version = ' .. tostring(ver_minor),
            'bot_defaultgamename = ' .. mappath:filename():string(),
            'bot_autostart = 1',
            'bot_mappath = ' .. mappath:string(),
            'bot_mapcfgpath = map.cfg',
        }, '\n') .. '\n')
    end

    -- Match LaunchWarcraft3.cpp: copy map to <Warcraft3Path>/Maps/Test/WorldEditTestMap.w3x (<54-char War3 -loadfile limit!)
    local rel_win_map = 'Maps\\Test\\WorldEditTestMap' .. mappath:extension():string()
    if has_war3_exe then
        local staged_map = fs.path(w3dir) / 'Maps' / 'Test' / ('WorldEditTestMap' .. mappath:extension():string())
        fs.create_directories(staged_map:parent_path())
        fs.copy_file(mappath, staged_map, true)
        print('[test-map] Staged test map -> ' .. staged_map:string() .. ' (-loadfile ' .. rel_win_map .. ', ' .. tostring(#rel_win_map) .. ' chars < 54 limit)')
    end
    if temp_packed then fs.remove(temp_packed) end

    if runner ~= '' and has_war3_exe then
        local launch_cmd = wrap_launch_command(rel_win_map)
        print('[test-map] Prepared ydhost LAN config at plugin/ydhost/{map.cfg, ydhost.cfg} (lan_war3version=' .. tostring(ver_minor) .. ').')
        print('[test-map] Launching Warcraft III (' .. tostring(_G.war3_version) .. '): ' .. launch_cmd)
        if opts.dry_run then
            print('[test-map] (--dry-run specified; skipping process execution)')
            os.exit(0)
        end
        local ok, _, code = os.execute(launch_cmd)
        os.exit(ok and 0 or (code or 1))
    else
        print('[test-map] Prepared ydhost LAN config at plugin/ydhost/{map.cfg, ydhost.cfg}' .. (is_marker and ' (from LNI marker .w3x).' or '.'))
        print('[test-map] Headless Linux Notice: Warcraft III (War3.exe) is a Win32 DirectX8/OpenGL executable and has no native Linux build.')
        print('           To launch maps directly from Linux via Wine, set:')
        print('             ./ydwe config set Linux.Warcraft3Path=/path/to/Warcraft3')
        print('             ./ydwe config set Linux.WineRunner=wine')
        os.exit(0)
    end
end

local function print_usage()
    print([[
YDWE for Linux (x86_64 Complete GitHub Edition)
Usage:
  ydwe <command> [options]
  ydwe -war3 [-loadfile <map.w3x>]         Windows YDWE.exe CLI flag compatibility mode

Commands:
  version                                  Show YDWE & native toolchain versions
  compile <in.w3x|dir> -o <out> [...]      Full 5-stage YDWE map compiler (Inject -> Wave -> Lua/SLK/Import -> vJass/Zinc -> PJass -> MPQ/SLK/LNI)
      Options: --slk | --format obj|slk|lni | --version 20|24 | --debug | --no-optimize | --no-inject | --no-jasshelper | --lax-pjass | --no-pjass | --extra-jass <file.j>
  w2l <lni|obj|slk|template|test> [...]    Embedded w3x2lni v2.7.3 converter & 22-test suite
  ui-build [-o <dir>] [--lang zh-CN|en-US] Compile ui/{ydwe,ydtrigger,japi} into TriggerData.txt, TriggerStrings.txt, WorldEditStrings.txt, WorldEditData.txt & unit strings
  wtg-check <map.w3x|lni_dir|war3map.wtg>  Validate binary war3map.wtg triggers against YDWE UI definitions & extract unknown UI (--fix-out <dir>)
  tesh <keyword> [--exact] [--json]        Query TESH funclist.db (2,088 JASS/BJ/YDWE/JAPI functions & 730 constants)
  trigname <name> [--pinyin]               Convert Chinese/raw trigger name to YDTrigger JASS identifier (gg_trg_* / Trig_*Actions) & Pinyin
  mpq-read <vpath> [-o <out>] [--mounts]   Read or extract files from YDWE virtual_mpq + bound War3 4-MPQ cascade
  blpconv <in> <out> [--quality 85]        Native C++ BLP1 <-> PNG / BMP / JPEG texture converter
  maphash <map.w3x> [--version 20|24]      Compute Warcraft III room CRC32, ROLC, and SHA-1 hashes
  mapdump <map.w3x> [-o map.cfg]           Generate ydhost / GHost++ LAN bot map.cfg descriptor
  config [show|get|set|war3-plugin|reset]  Read or modify bin/EverConfig.cfg & plugin/warcraft3/config.cfg (Linux equivalent of YDWEConfig.exe)
  plugins                                  Inspect all YDWE WE/Lua/Warcraft3 plugins & display Native vs Preserved Win32/Wine status
  startup-check                            Execute full YDWE Lua runtime initialization (script/ydwe/main.lua + EVENT_WE_START)
  test-map <map.w3x|lni_dir>               Prepare ydhost config & launch map via $WAR3_RUNNER / Wine (or report headless status)
]])
end

local cmd = arg[1]
if not cmd or cmd == '-h' or cmd == '--help' or cmd == 'help' then
    print_usage()
    os.exit(0)
end

local function parse_test_opts(start_idx)
    local opts = {}
    local target = nil
    local i = start_idx
    while i <= #arg do
        local a = arg[i]
        if a == '-loadfile' and arg[i + 1] then
            target = arg[i + 1]
            i = i + 2
        elseif a == '--dry-run' then
            opts.dry_run = true
            i = i + 1
        elseif a == '--opengl' or a == '-opengl' then
            opts.opengl = true
            i = i + 1
        elseif a == '--d3d' or a == '-d3d' then
            opts.d3d = true
            i = i + 1
        elseif a == '--fullscreen' or a == '-fullscreen' then
            opts.fullscreen = true
            i = i + 1
        elseif a == '--window' or a == '-window' then
            opts.window = true
            i = i + 1
        elseif a == '--xvfb' then
            opts.xvfb = true
            i = i + 1
        elseif a == '--timeout' and arg[i + 1] then
            opts.timeout = tonumber(arg[i + 1])
            i = i + 2
        elseif a:sub(1, 1) ~= '-' and not target then
            target = a
            i = i + 1
        else
            i = i + 1
        end
    end
    return target, opts
end

-- Windows YDWE.exe flag compatibility (-war3, -loadfile <map>, -auto, or direct map.w3x path)
if cmd == '-war3' or cmd == '-loadfile' or cmd == '-auto'
    or cmd:lower():match('%.w3[xmn]$')
then
    local load_target, opts = parse_test_opts(1)
    run_test_map(load_target, opts)
end

if cmd == 'version' then
    setup_ydwe_runtime()
    print(string.format('YDWE %s (Linux x86_64 Complete Edition)', tostring(ydwe_version)))
    local p = subprocess.spawn { (ydwe_root / 'compiler' / 'pjass' / 'pjass'):string(), '-v', stdout = true, stderr = true }
    local pv = (p.stdout:read('a') .. p.stderr:read('a')):gsub('%s+$', '')
    print('  PJass      : ' .. pv)
    print('  Wave       : Boost.Wave C99/YDWE Preprocessor (' .. (ydwe_root / 'compiler' / 'wave' / 'ydwe-wave'):string() .. ')')
    print('  JassHelper : Vexorian JassHelper 0.A.9.1 64-bit FreePascal (' .. (ydwe_root / 'compiler' / 'jasshelper' / 'clijasshelper'):string() .. ')')
    print('  w3x2lni    : Embedded YDWE w3x2lni (zhCN-1.24.4 + enUS-1.27.1)')
    print('  Lua CLI    : Native ELF64 bin/lua (' .. _VERSION .. ' + linux_preload)')
    print('  TESH DB    : plugin/tesh/funclist.db (2,088 functions + 730 constants)')
    print('  BlpConv    : Native libblpconv.so (BLP1 <-> PNG/BMP/JPEG)')
    print('  SlkLib     : Native libslklib.so (C++17 SLK/OBJ/INI engine)')
    print('  StormLib   : Native libstorm.so.9 (HM3W + MPQ v1)')
    local storm = require 'ffi.storm'
    local mounts = storm.list_mounts and storm.list_mounts() or {}
    if fs.__has_real_war3 then
        print(string.format('  Warcraft3  : %s (Bound: %s, %d MPQ archives mounted)',
            tostring(_G.war3_version), fs.war3_path():string(), #mounts))
    else
        print('  Warcraft3  : Unbound (virtual headless fallback; set via `./ydwe config set Linux.Warcraft3Path=...`)')
    end
    os.exit(0)

elseif cmd == 'mpq-read' then
    setup_ydwe_runtime()
    local cur_lang = (require 'i18n').get_language()
    local vpath = nil
    local out_file = nil
    local show_mounts = false
    local war3_only = false
    local i = 2
    while i <= #arg do
        local a = arg[i]
        if (a == '-o' or a == '--output') and arg[i + 1] then
            out_file = arg[i + 1]
            i = i + 2
        elseif a == '--mounts' or a == '--list-mounts' then
            show_mounts = true
            i = i + 1
        elseif a == '--war3-only' or a == '--no-vmpq' then
            war3_only = true
            i = i + 1
        elseif a:sub(1, 1) ~= '-' and not vpath then
            vpath = a
            i = i + 1
        else
            i = i + 1
        end
    end
    if not war3_only then
        if cur_lang ~= 'zh-CN' then
            virtual_mpq.open_path(ydwe_root / 'share' / cur_lang / 'mpq', 15)
        end
        virtual_mpq.open_path(ydwe_root / 'share' / 'zh-CN' / 'mpq', 15)
        virtual_mpq.open_path(ydwe_root / 'share' / 'mpq', 14)
    end
    local storm = require 'ffi.storm'

    if show_mounts then
        print(string.format('[mpq-read] Bound Warcraft III Path: %s (real=%s, version=%s)',
            fs.war3_path():string(), tostring(fs.__has_real_war3), tostring(_G.war3_version)))
        print('  [Priority 15] virtual_mpq : share/' .. cur_lang .. '/mpq + share/mpq')
        for _, m in ipairs(storm.list_mounts()) do
            print(string.format('  [Priority %2d] %-16s : %s', m.priority, m.name, m.path))
        end
        if not vpath then os.exit(0) end
    end

    if not vpath then
        io.stderr:write('Usage: ydwe mpq-read <virtual_path> [-o <output_file>] [--mounts]\n')
        os.exit(1)
    end

    local buf, layer, layer_path = storm.load_file(vpath)
    if buf == nil then
        io.stderr:write('[mpq-read] Resource not found in virtual_mpq or mounted War3 MPQs: ' .. vpath .. '\n')
        os.exit(1)
    end
    if out_file then
        local out_p = fs.path(out_file)
        if not out_p:parent_path():empty() then
            fs.create_directories(out_p:parent_path())
        end
        assert(io.save(out_p, buf))
        print(string.format('[mpq-read] Extracted %s -> %s (%d bytes, source=%s)',
            vpath, out_file, #buf, tostring(layer)))
    else
        print(string.format('[mpq-read] Found %s (%d bytes, source=%s, hash=0x%08X)',
            vpath, #buf, tostring(layer), storm.string_hash(vpath) & 0xFFFFFFFF))
        local preview = buf:sub(1, 240):gsub('[^%g%s]', '.')
        print('  Preview: ' .. preview:gsub('[\r\n]+', ' | '))
    end
    os.exit(0)

elseif cmd == 'startup-check' then
    package.path = table.concat({
        (ydwe_root / 'script' / 'common' / '?.lua'):string(),
        (ydwe_root / 'script' / 'ydwe' / '?.lua'):string(),
        (ydwe_root / 'script' / 'ydwe' / '?' / 'init.lua'):string(),
        (ydwe_root / 'compiler' / 'script' / '?.lua'):string(),
        (ydwe_root / 'compiler' / 'script' / '?' / 'init.lua'):string(),
        package.path,
    }, ';')
    dofile((ydwe_root / 'script' / 'ydwe' / 'main.lua'):string())
    local rc1 = event.emit('EVENT_WE_START', {})
    local rc2 = event.emit('EVENT_INIT_MENU', { main_window_handle = 1, main_menu_handle = 1 })
    local rc3 = event.emit('EVENT_WE_EXIT', {})
    print(string.format('[startup-check] script/ydwe/main.lua initialized cleanly! (WE_START=%s, INIT_MENU=%s, WE_EXIT=%s)',
        tostring(rc1), tostring(rc2), tostring(rc3)))
    os.exit(0)

elseif cmd == 'ui-build' then
    local out_dir = ydwe_root / 'logs' / 'ui-built'
    local lang = nil
    local i = 2
    while i <= #arg do
        if (arg[i] == '-o' or arg[i] == '--output') and arg[i + 1] then
            out_dir = fs.path(arg[i + 1])
            i = i + 2
        elseif arg[i] == '--lang' and arg[i + 1] then
            lang = arg[i + 1]
            i = i + 2
        else
            i = i + 1
        end
    end
    if lang then
        package.loaded['i18n'] = nil
        local raw_preload = package.preload['i18n']
        package.preload['i18n'] = function()
            local m = raw_preload()
            m.get_language = function() return lang end
            return m
        end
    end
    setup_ydwe_runtime()
    local cur_lang = lang or (require 'i18n').get_language()
    _G.current_language = cur_lang
    if cur_lang ~= 'zh-CN' then
        virtual_mpq.open_path(ydwe_root / 'share' / cur_lang / 'mpq', 15)
    end
    virtual_mpq.open_path(ydwe_root / 'share' / 'zh-CN' / 'mpq', 14)

    local uiloader = require 'uiloader'
    uiloader()

    fs.create_directories(out_dir / 'UI')
    fs.create_directories(out_dir / 'Units')

    local td = assert(virtual_mpq.load('UI\\TriggerData.txt'), 'Failed to build UI\\TriggerData.txt')
    local ts = assert(virtual_mpq.load('UI\\TriggerStrings.txt'), 'Failed to build UI\\TriggerStrings.txt')
    local wes = assert(virtual_mpq.load('UI\\WorldEditStrings.txt'), 'Failed to build UI\\WorldEditStrings.txt')
    local wed = assert(virtual_mpq.load('UI\\WorldEditData.txt'), 'Failed to build UI\\WorldEditData.txt')
    local ustr = virtual_mpq.load('Units\\CampaignUnitStrings.txt') or ''

    assert(io.save(out_dir / 'UI' / 'TriggerData.txt', td))
    assert(io.save(out_dir / 'UI' / 'TriggerStrings.txt', ts))
    assert(io.save(out_dir / 'UI' / 'WorldEditStrings.txt', wes))
    assert(io.save(out_dir / 'UI' / 'WorldEditData.txt', wed))
    if #ustr > 0 then
        assert(io.save(out_dir / 'Units' / 'CampaignUnitStrings.txt', ustr))
    end
    print(string.format('[ui-build] Compiled YDWE UI definitions (%s) -> %s', cur_lang, out_dir:string()))
    print(string.format('  UI/TriggerData.txt        : %d bytes', #td))
    print(string.format('  UI/TriggerStrings.txt     : %d bytes', #ts))
    print(string.format('  UI/WorldEditStrings.txt   : %d bytes', #wes))
    print(string.format('  UI/WorldEditData.txt      : %d bytes', #wed))
    print(string.format('  Units/CampaignUnitStrings : %d bytes', #ustr))
    os.exit(0)

elseif cmd == 'tesh' then
    local query = nil
    local exact = false
    local as_json = false
    local limit = 25
    local i = 2
    while i <= #arg do
        local a = arg[i]
        if a == '--exact' then
            exact = true
            i = i + 1
        elseif a == '--json' then
            as_json = true
            i = i + 1
        elseif a == '--limit' and arg[i + 1] then
            limit = tonumber(arg[i + 1]) or 25
            i = i + 2
        elseif a:sub(1, 1) ~= '-' and not query then
            query = a
            i = i + 1
        else
            i = i + 1
        end
    end
    if not query then
        io.stderr:write('Usage: ydwe tesh <keyword> [--exact] [--limit 25] [--json]\n')
        os.exit(1)
    end
    local db_path = (ydwe_root / 'plugin' / 'tesh' / 'funclist.db'):string()
    local ui_dir = (ydwe_root / 'ui'):string()
    local py_code = [[
import glob, json, os, re, sqlite3, sys
db_path, ui_dir, query, exact, limit, as_json = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1", int(sys.argv[5]), sys.argv[6] == "1"
ql = query.lower()
conn = sqlite3.connect(db_path)
cur = conn.cursor()
if exact:
    cur.execute("SELECT Name, code, isNative, isConstant FROM Function WHERE Name = ? COLLATE NOCASE LIMIT ?", (query, limit))
else:
    cur.execute("SELECT Name, code, isNative, isConstant FROM Function WHERE Name LIKE ? COLLATE NOCASE ORDER BY LENGTH(Name), Name LIMIT ?", (f"%{query}%", limit))
funcs = [{"name": r[0], "code": (r[1] or "").strip(), "is_native": bool(r[2]), "is_constant": bool(r[3]), "source": "funclist.db"} for r in cur.fetchall()]
seen_f = {f["name"].lower() for f in funcs}

if exact:
    cur.execute("SELECT Name, Data FROM Constant WHERE Name = ? COLLATE NOCASE LIMIT ?", (query, limit))
else:
    cur.execute("SELECT Name, Data FROM Constant WHERE Name LIKE ? COLLATE NOCASE ORDER BY LENGTH(Name), Name LIMIT ?", (f"%{query}%", limit))
consts = [{"name": r[0], "data": (r[1] or "").strip(), "source": "funclist.db"} for r in cur.fetchall()]
seen_c = {c["name"].lower() for c in consts}
conn.close()

fn_re = re.compile(r"^\s*(?:(constant)\s+)?(native|function)\s+([A-Za-z0-9_]+)\s+takes\s+(.+?)\s+returns\s+([A-Za-z0-9_]+)")
ct_re = re.compile(r"^\s*constant\s+[A-Za-z0-9_]+\s+([A-Za-z0-9_]+)\s*=\s*(.+?)\s*$")
comp_root = os.path.dirname(os.path.abspath(ui_dir))
jass_dirs = [ui_dir, os.path.join(comp_root, "compiler", "include"), os.path.join(comp_root, "share", "mpq")]
for jf in sorted({p for d in jass_dirs if os.path.isdir(d) for p in glob.glob(os.path.join(d, "**", "*.j"), recursive=True)}):
    rel_src = os.path.relpath(jf, os.path.dirname(ui_dir)).replace("\\", "/")
    try:
        txt = open(jf, "r", encoding="utf-8", errors="ignore").read()
    except OSError:
        continue
    for line in txt.splitlines():
        m = fn_re.match(line)
        if m:
            is_const, kind, name = bool(m.group(1)), m.group(2), m.group(3)
            nl = name.lower()
            if nl not in seen_f and ((nl == ql) if exact else (ql in nl)):
                seen_f.add(nl)
                funcs.append({"name": name, "code": line.strip(), "is_native": kind == "native", "is_constant": is_const, "source": rel_src})
            continue
        mc = ct_re.match(line)
        if mc:
            cname, cval = mc.group(1), mc.group(2)
            cl = cname.lower()
            if cl not in seen_c and ((cl == ql) if exact else (ql in cl)):
                seen_c.add(cl)
                consts.append({"name": cname, "data": cval, "source": rel_src})

funcs.sort(key=lambda x: (len(x["name"]), x["name"].lower()))
consts.sort(key=lambda x: (len(x["name"]), x["name"].lower()))
funcs = funcs[:limit]
consts = consts[:limit]

if as_json:
    print(json.dumps({"query": query, "functions": funcs, "constants": consts}, ensure_ascii=False, indent=2))
else:
    print(f"[tesh] Query='{query}' -> {len(funcs)} function(s), {len(consts)} constant(s)")
    for fn in funcs:
        kind = "native" if fn["is_native"] else "function"
        sig = fn["code"].splitlines()[0] if fn["code"] else fn["name"]
        print(f"  [{kind}] {sig}  ({fn['source']})")
    for ct in consts:
        val = ct["data"].splitlines()[0] if ct["data"] else ""
        print(f"  [const]  {ct['name']} = {val}  ({ct['source']})")
]]
    local p = subprocess.spawn {
        'python3', '-c', py_code,
        db_path, ui_dir, query, exact and '1' or '0', tostring(limit), as_json and '1' or '0',
        stdout = true, stderr = true,
    }
    local out_s, err_s, code = p.stdout:read('a'), p.stderr:read('a'), p:wait()
    if code ~= 0 then
        io.stderr:write('[tesh] Lookup failed:\n' .. err_s .. '\n')
        os.exit(1)
    end
    io.stdout:write(out_s)
    os.exit(0)

elseif cmd == 'trigname' then
    local raw_name = nil
    local use_pinyin = false
    for i = 2, #arg do
        if arg[i] == '--pinyin' then
            use_pinyin = true
        elseif not raw_name then
            raw_name = arg[i]
        end
    end
    if not raw_name then
        io.stderr:write('Usage: ydwe trigname <trigger_name> [--pinyin]\n')
        os.exit(1)
    end
    local is_u8 = yn.is_utf8(raw_name)
    local py = yn.pinyin(raw_name)
    local ident = yn.convert_trigger_name(raw_name, use_pinyin)
    if ident:match('^%d') then ident = '_' .. ident end
    print(string.format('Input       : %s (UTF-8=%s)', raw_name, tostring(is_u8)))
    print(string.format('Pinyin      : %s', py))
    print(string.format('Identifier  : %s', ident))
    print(string.format('Global Var  : gg_trg_%s', ident))
    print(string.format('Action Func : Trig_%sActions', ident))
    os.exit(0)

elseif cmd == 'wtg-check' then
    local target = nil
    local fix_dir = nil
    local i = 2
    while i <= #arg do
        if arg[i] == '--fix-out' and arg[i + 1] then
            fix_dir = fs.path(arg[i + 1])
            i = i + 2
        elseif arg[i]:sub(1, 1) ~= '-' and not target then
            target = arg[i]
            i = i + 1
        else
            i = i + 1
        end
    end
    if not target then
        io.stderr:write('Usage: ydwe wtg-check <map.w3x|lni_dir|war3map.wtg> [--fix-out <dir>]\n')
        os.exit(1)
    end
    setup_ydwe_runtime()
    local p = resolve_map_input(fs.path(target))
    local wtg_buf
    if p:extension():string():lower() == '.wtg' then
        wtg_buf = io.load(p)
    elseif fs.is_directory(p) then
        wtg_buf = io.load(p / 'war3map.wtg') or io.load(p / 'map' / 'war3map.wtg')
    else
        local ar = stormlib.open(p, true)
        if not ar then
            io.stderr:write('[wtg-check] Cannot open MPQ archive: ' .. p:string() .. '\n')
            os.exit(1)
        end
        wtg_buf = ar:load_file('war3map.wtg')
        ar:close()
    end
    if not wtg_buf then
        print('[wtg-check] No war3map.wtg present in ' .. p:string() .. ' (pure JASS/SLK/LNI map without binary .wtg).')
        os.exit(0)
    end
    local ui_list = require 'ui'
    local load_triggerdata = require 'triggerdata'
    local wtg_checker = require 'w3x2lni.wtg_checker'
    local wtg_reader = require 'w3x2lni.wtg_reader'
    local ui_builder = require 'ui-builder.init'

    local _, _, state = load_triggerdata(ui_list, true)
    local valid = wtg_checker(wtg_buf, state)
    local parsed, fix = wtg_reader(wtg_buf, state)
    local cat_cnt = parsed and parsed.categories and #parsed.categories or 0
    local var_cnt = parsed and parsed.vars and #parsed.vars or 0
    local trg_cnt = parsed and parsed.triggers and #parsed.triggers or 0
    print(string.format('[wtg-check] %s -> known_ui_match=%s | categories=%d, variables=%d, triggers=%d',
        p:string(), tostring(valid), cat_cnt, var_cnt, trg_cnt))
    if not valid and fix and fix_dir then
        fs.create_directories(fix_dir)
        local bufs = { ui_builder.new_writer(fix) }
        io.save(fix_dir / 'define.txt',    bufs[1] or '')
        io.save(fix_dir / 'event.txt',     bufs[2] or '')
        io.save(fix_dir / 'condition.txt', bufs[3] or '')
        io.save(fix_dir / 'action.txt',    bufs[4] or '')
        io.save(fix_dir / 'call.txt',      bufs[5] or '')
        print('[wtg-check] Exported inferred unknown UI definitions to ' .. fix_dir:string())
    end
    os.exit(0)

elseif cmd == 'maphash' then
    local map_p = nil
    local ver = '24'
    local i = 2
    while i <= #arg do
        if arg[i] == '--version' and arg[i + 1] then
            ver = arg[i + 1]
            i = i + 2
        elseif arg[i]:sub(1, 1) ~= '-' and not map_p then
            map_p = arg[i]
            i = i + 1
        else
            i = i + 1
        end
    end
    if not map_p or (ver ~= '20' and ver ~= '24') then
        io.stderr:write('Usage: ydwe maphash <map.w3x> [--version 20|24]\n')
        os.exit(1)
    end
    local maphash = require 'maphash'
    local jass_dir = ydwe_root / 'compiler' / 'jass' / ver
    local sz, crc, rolc, s0, s1, s2, s3, s4 = maphash(fs.path(map_p), jass_dir)
    print(string.format('File     : %s', map_p))
    print(string.format('Size     : %d bytes', sz))
    print(string.format('CRC32    : 0x%08X', crc & 0xFFFFFFFF))
    print(string.format('ROLC     : 0x%08X', rolc & 0xFFFFFFFF))
    print(string.format('SHA1     : %08X %08X %08X %08X %08X',
        s0 & 0xFFFFFFFF, s1 & 0xFFFFFFFF, s2 & 0xFFFFFFFF, s3 & 0xFFFFFFFF, s4 & 0xFFFFFFFF))
    os.exit(0)

elseif cmd == 'mapdump' then
    local map_p = nil
    local out_cfg = nil
    local ver = '24'
    local i = 2
    while i <= #arg do
        if (arg[i] == '-o' or arg[i] == '--output') and arg[i + 1] then
            out_cfg = arg[i + 1]
            i = i + 2
        elseif arg[i] == '--version' and arg[i + 1] then
            ver = arg[i + 1]
            i = i + 2
        elseif arg[i]:sub(1, 1) ~= '-' and not map_p then
            map_p = arg[i]
            i = i + 1
        else
            i = i + 1
        end
    end
    if not map_p or (ver ~= '20' and ver ~= '24') then
        io.stderr:write('Usage: ydwe mapdump <map.w3x> [-o map.cfg] [--version 20|24]\n')
        os.exit(1)
    end
    setup_ydwe_runtime()
    local mapdump = require 'mapdump'
    local lines = {}
    mapdump(fs.path(map_p), ydwe_root / 'compiler' / 'jass' / ver, function(s)
        lines[#lines + 1] = s
    end)
    local result = table.concat(lines, '\n') .. '\n'
    if out_cfg then
        assert(io.save(fs.path(out_cfg), result))
        print('[mapdump] Saved room host descriptor -> ' .. out_cfg)
    else
        io.stdout:write(result)
    end
    os.exit(0)

elseif cmd == 'config' then
    setup_ydwe_runtime()
    local cfg_path = ydwe_root / 'bin' / 'EverConfig.cfg'
    local w3p_cfg_path = ydwe_root / 'plugin' / 'warcraft3' / 'config.cfg'
    local sub = arg[2] or 'show'

    local function save_ini(path, tbl)
        local secs = {}
        for sec in pairs(tbl) do secs[#secs + 1] = sec end
        table.sort(secs)
        local out = {}
        for _, sec in ipairs(secs) do
            out[#out + 1] = '[' .. sec .. ']'
            local keys = {}
            for k in pairs(tbl[sec]) do keys[#keys + 1] = k end
            table.sort(keys)
            for _, k in ipairs(keys) do
                out[#out + 1] = k .. ' = ' .. tostring(tbl[sec][k])
            end
        end
        assert(io.save(path, table.concat(out, '\n') .. '\n'))
    end

    if sub == 'show' then
        print('=== bin/EverConfig.cfg ===')
        io.stdout:write(io.load(cfg_path) or '')
        print('=== plugin/warcraft3/config.cfg ===')
        io.stdout:write(io.load(w3p_cfg_path) or '')
    elseif sub == 'get' and arg[3] then
        local sec, key = arg[3]:match('^([^%.]+)%.(.+)$')
        local tbl = sys.ini_load(cfg_path) or global_config
        print(tbl and tbl[sec] and tbl[sec][key] or '')
    elseif sub == 'set' and arg[3] then
        local sec, key, val = arg[3]:match('^([^%.]+)%.([^=]+)=(.*)$')
        if not sec then
            io.stderr:write('Usage: ydwe config set Section.Key=Value\n')
            os.exit(1)
        end
        local tbl = sys.ini_load(cfg_path) or {}
        tbl[sec] = tbl[sec] or {}
        tbl[sec][key] = val
        save_ini(cfg_path, tbl)
        print(string.format('[config] Updated EverConfig.cfg: [%s] %s = %s', sec, key, val))
    elseif sub == 'war3-plugin' and arg[3] then
        local key, val = arg[3]:match('^([^=]+)=(.*)$')
        if not key then
            io.stderr:write('Usage: ydwe config war3-plugin yd_jass_api.dll=1\n')
            os.exit(1)
        end
        local tbl = sys.ini_load(w3p_cfg_path) or { Enable = {} }
        tbl.Enable = tbl.Enable or {}
        tbl.Enable[key] = val
        save_ini(w3p_cfg_path, tbl)
        print(string.format('[config] Updated warcraft3/config.cfg: [Enable] %s = %s', key, val))
    elseif sub == 'reset' then
        if fs.exists(cfg_path) then fs.remove(cfg_path) end
        global_config_reload()
        save_ini(cfg_path, global_config)
        print('[config] Reset EverConfig.cfg to defaults.')
    else
        io.stderr:write('Usage: ydwe config [show | get Sec.Key | set Sec.Key=Val | war3-plugin Name=0|1 | reset]\n')
        os.exit(1)
    end
    os.exit(0)

elseif cmd == 'plugins' then
    setup_ydwe_runtime()
    print('================================================================================')
    print(' YDWE Complete Linux Edition — Full Module & Plugin Status Matrix')
    print('================================================================================')
    print('[A] Native Linux x86_64 Active Compilers & Core Libraries (ELF64 / .so / Lua):')
    local native_items = {
        { 'ydwe-wave',      'compiler/wave/ydwe-wave',            'Boost.Wave C/JASS Preprocessor (Active)' },
        { 'clijasshelper',  'compiler/jasshelper/clijasshelper',  'Vexorian JassHelper 0.A.9.1 vJass/Zinc (Active)' },
        { 'pjass',          'compiler/pjass/pjass',               'PJass JASS2 Syntax & Type Checker (Active)' },
        { 'w3x2lni',        'plugin/w3x2lni/script/main.lua',     'SLK/LNI/OBJ/Template Optimizer v2.7.3 (Active)' },
        { 'bin/lua',        'bin/lua',                            'Native ELF64 YDWE Lua 5.4 Interpreter (Active)' },
        { 'ydwe_native.so', 'bin/ydwe_native.so',                 'bee.filesystem + StormLib + Pinyin/GBK/TrigName (Active)' },
        { 'maphash.so',     'bin/maphash.so',                     'War3 Room CRC32 + ROLC + SHA-1 Hasher (Active)' },
        { 'blpconv',        'bin/blpconv',                        'BLP1 <-> PNG/BMP/JPEG Converter + blpconv.so (Active)' },
        { 'libslklib.so',   'bin/libslklib.so',                   'Core C++17 SLK/OBJ/INI Table Engine (Active)' },
        { 'minizip',        'bin/minizip',                        'ZIP Pack/Unpack CLI + libminizip.so (Active)' },
        { 'lpeglabel.so',   'bin/lpeglabel.so',                   'PEG Parser Engine for w3x2lni (Active)' },
        { 'lml.so / lni.so','bin/lni.so',                         'LML & LNI Format Parsers (Active)' },
        { 'w3xparser.so',   'bin/w3xparser.so',                   'SLK/TXT/INI/MDX Binary Parser (Active)' },
        { 'tesh/funclist',  'plugin/tesh/funclist.db',            'TESH SQLite Index: 2,088 Funcs & 730 Constants (Active)' },
        { 'ui-builder',     'script/ydwe/ui-builder/init.lua',    'YDWE + YDTrigger + JAPI UI Compiler (Active)' },
        { 'wtg_checker',    'script/ydwe/w3x2lni/wtg_checker.lua','Binary war3map.wtg Validator & Reader (Active)' },
        { 'i18n/log/event', 'bin/linux_preload.lua',              'Localization (.lng), Logger & Event Bus (Active)' },
    }
    for _, it in ipairs(native_items) do
        local ok = fs.exists(ydwe_root / it[2])
        print(string.format('  [%-6s] %-16s | %s', ok and 'ACTIVE' or 'MISS', it[1], it[3]))
    end

    print('\n[B] WorldEdit (.plcfg) Plugins (Preserved Source/Assets + Graceful Linux Headless Stubs):')
    for dir_or_file in (ydwe_root / 'plugin'):list_directory() do
        local plcfgs = {}
        if fs.is_directory(dir_or_file) then
            for sub in dir_or_file:list_directory() do
                if sub:extension():string() == '.plcfg' then plcfgs[#plcfgs + 1] = sub end
            end
        elseif dir_or_file:extension():string() == '.plcfg' then
            plcfgs[#plcfgs + 1] = dir_or_file
        end
        for _, cfg_p in ipairs(plcfgs) do
            local ini = sys.ini_load(cfg_p)
            if ini and ini.Info and ini.Load then
                local pname = ini.Info.PluginName
                local dll_p = cfg_p:parent_path() / ini.Load.Dll
                local has_bin = fs.exists(dll_p)
                print(string.format('  [WIN32-STUB] %-18s | Enable=%s | Loader=%-24s | Win32PE=%s',
                    pname, tostring(ini.Load.Enable), tostring(ini.Load.Loader),
                    has_bin and 'Preserved (.dll)' or 'Source in Development/Plugin/WE'))
            end
        end
    end

    print('\n[C] Warcraft III In-Game Runtime Plugins (plugin/warcraft3/config.cfg — Preserved for Wine/War3):')
    local w3cfg = sys.ini_load(ydwe_root / 'plugin' / 'warcraft3' / 'config.cfg') or { Enable = {} }
    local names = {}
    for k in pairs(w3cfg.Enable or {}) do names[#names + 1] = k end
    table.sort(names)
    for _, k in ipairs(names) do
        print(string.format('  [WAR3-RUNTIME] %-24s | ConfigEnable=%s | Compile-Time UI/JAPI Headers=ACTIVE',
            k, tostring(w3cfg.Enable[k])))
    end
    os.exit(0)

elseif cmd == 'compile' then
    local input_arg = nil
    local output_arg = nil
    local out_format = 'obj'
    local ver_override = nil
    local debug_mode = false
    local no_opt = false
    local no_inject = false
    local no_jasshelper = false
    local lax_pjass = false
    local no_pjass = false
    local extra_jass = {}

    local i = 2
    while i <= #arg do
        local a = arg[i]
        if (a == '-o' or a == '--output') and arg[i + 1] then
            output_arg = arg[i + 1]
            i = i + 2
        elseif a == '--slk' then
            out_format = 'slk'
            i = i + 1
        elseif a == '--format' and arg[i + 1] then
            out_format = arg[i + 1]:lower()
            i = i + 2
        elseif a == '--version' and arg[i + 1] then
            ver_override = tonumber(arg[i + 1])
            i = i + 2
        elseif a == '--debug' then
            debug_mode = true
            i = i + 1
        elseif a == '--no-optimize' then
            no_opt = true
            i = i + 1
        elseif a == '--no-inject' then
            no_inject = true
            i = i + 1
        elseif a == '--no-jasshelper' then
            no_jasshelper = true
            i = i + 1
        elseif a == '--lax-pjass' then
            lax_pjass = true
            i = i + 1
        elseif a == '--no-pjass' then
            no_pjass = true
            i = i + 1
        elseif a == '--extra-jass' and arg[i + 1] then
            extra_jass[#extra_jass + 1] = arg[i + 1]
            i = i + 2
        elseif a:sub(1, 1) ~= '-' and not input_arg then
            input_arg = a
            i = i + 1
        else
            i = i + 1
        end
    end

    if not input_arg or not output_arg or (out_format ~= 'obj' and out_format ~= 'slk' and out_format ~= 'lni') then
        io.stderr:write('Usage: ydwe compile <input.w3x|lni_dir> -o <output> [--slk | --format obj|slk|lni] [--version 20|24] [--debug] [--no-optimize] [--no-inject] [--no-jasshelper] [--lax-pjass] [--no-pjass] [--extra-jass file.j]\n')
        os.exit(1)
    end

    setup_ydwe_runtime()
    global_config_reload()
    if debug_mode then global_config.ScriptCompiler.EnableJassHelperDebug = '1' end
    if no_opt then global_config.ScriptCompiler.EnableJassHelperOptimization = '0' end
    if no_inject then global_config.ScriptInjection.Option = '1' end
    if no_jasshelper then global_config.ScriptCompiler.EnableJassHelper = '0' end
    if lax_pjass then
        global_config.PJass = global_config.PJass or {}
        global_config.PJass.SemanticError = '0'
    end
    if no_pjass then
        global_config.PJass = global_config.PJass or {}
        global_config.PJass.Disabled = '1'
    end

    local in_path = resolve_map_input(fs.path(input_arg))
    if not fs.exists(in_path) then
        io.stderr:write('[compile] Input path does not exist: ' .. tostring(input_arg) .. '\n')
        os.exit(1)
    end
    local out_path = fs.path(output_arg)
    local my_pid = 0
    do
        local pf = (io.__open or io.open)('/proc/self/stat', 'rb')
        if pf then
            local ps = pf:read(64) or ''
            pf:close()
            my_pid = tonumber(ps:match('^(%d+)')) or 0
        end
    end
    local work_dir = ydwe_root / 'logs' / string.format('compile_work_%d_%d_%d', my_pid, os.time(), math.random(10000, 99999))
    fs.remove_all(work_dir)
    fs.create_directories(work_dir)

    local is_dir = fs.is_directory(in_path)
    local staging_w3x = work_dir / '_staging.w3x'

    if is_dir then
        local w2l_bin = (ydwe_root / 'bin' / 'w2l'):string()
        local p = subprocess.spawn { w2l_bin, 'obj', fs.absolute(in_path):string(), staging_w3x:string(), stdout = true, stderr = true }
        local out_s, err_s, code = p.stdout:read('a'), p.stderr:read('a'), p:wait()
        if code ~= 0 or not fs.exists(staging_w3x) then
            io.stderr:write('[compile] w2l obj failed:\n' .. out_s .. '\n' .. err_s .. '\n')
            fs.remove_all(work_dir)
            os.exit(1)
        end
    else
        fs.copy_file(in_path, staging_w3x, true)
    end

    -- Capture optional 512-byte HM3W map header so fresh MPQ repack preserves it bit-for-bit
    local hm3w_header = nil
    do
        local hf = io.open(staging_w3x, 'rb')
        if hf then
            local hdr = hf:read(512)
            hf:close()
            if hdr and #hdr == 512 and hdr:sub(1, 4) == 'HM3W' then
                hm3w_header = hdr
            end
        end
    end

    -- Extract ALL files from staging_w3x into work_dir/map using SFileFindFirstFile + standard fallbacks
    local map_dir = work_dir / 'map'
    fs.create_directories(map_dir)
    local ar = stormlib.open(staging_w3x, true)
    if not ar then
        io.stderr:write('[compile] Failed to open MPQ archive: ' .. staging_w3x:string() .. '\n')
        fs.remove_all(work_dir)
        os.exit(1)
    end

    local seen_names = {}
    local all_names = {}
    local function add_candidate(fn)
        if not fn or fn == '' then return end
        local key = fn:gsub('/', '\\'):lower()
        if key == '(listfile)' or key == '(attributes)' or key == '(signature)' then return end
        if not seen_names[key] then
            seen_names[key] = true
            all_names[#all_names + 1] = fn:gsub('/', '\\')
        end
    end

    if ar.list_files then
        for _, fn in ipairs(ar:list_files()) do
            add_candidate(fn)
        end
    end
    local listfile = ar:load_file('(listfile)')
    if listfile then
        for lf in listfile:gsub('^\xEF\xBB\xBF', ''):gmatch('[^\r\n]+') do
            add_candidate(lf)
        end
    end
    for _, std_fn in ipairs({
        'war3map.j', 'scripts\\war3map.j',
        'war3map.w3e', 'war3map.w3i', 'war3map.wtg', 'war3map.wct', 'war3map.wts',
        'war3map.w3r', 'war3map.w3c', 'war3map.w3s', 'war3map.wpm', 'war3map.shd',
        'war3map.mmp', 'war3mapMap.blp', 'war3mapMap.tga', 'war3mapMisc.txt',
        'war3mapExtra.txt', 'war3mapSkin.txt', 'war3mapUnits.doo', 'war3map.doo',
        'war3map.imp', 'war3map.w3u', 'war3map.w3t', 'war3map.w3b', 'war3map.w3d',
        'war3map.w3a', 'war3map.w3h', 'war3map.w3q',
    }) do
        add_candidate(std_fn)
    end

    local had_root_j = ar:has_file('war3map.j')
    local had_scripts_j = ar:has_file('scripts\\war3map.j')
    local j_only_in_scripts = (not had_root_j) and had_scripts_j
    local orig_rel_set = {}

    for _, name in ipairs(all_names) do
        if ar:has_file(name) then
            local content = ar:load_file(name)
            if content ~= nil then
                local norm_rel = name:gsub('\\', '/')
                orig_rel_set[norm_rel:lower()] = true
                local dst = map_dir / norm_rel
                fs.create_directories(dst:parent_path())
                io.save(dst, content)
            end
        end
    end
    ar:close()

    if not fs.exists(map_dir / 'war3map.j') and fs.exists(map_dir / 'scripts' / 'war3map.j') then
        fs.copy_file(map_dir / 'scripts' / 'war3map.j', map_dir / 'war3map.j', true)
    end
    if not fs.exists(map_dir / 'war3map.j') then
        io.stderr:write('[compile] Error: No war3map.j found in input map.\n')
        fs.remove_all(work_dir)
        os.exit(1)
    end

    if #extra_jass > 0 then
        local base_j = io.load(map_dir / 'war3map.j') or ''
        local extras = {}
        for _, ej in ipairs(extra_jass) do
            local content = assert(io.load(fs.path(ej)), 'Cannot read --extra-jass: ' .. ej)
            extras[#extras + 1] = content
        end
        io.save(map_dir / 'war3map.j', table.concat(extras, '\r\n') .. '\r\n' .. base_j)
    end

    local obj_files = { 'war3map.w3u', 'war3map.w3t', 'war3map.w3b', 'war3map.w3d', 'war3map.w3a', 'war3map.w3h', 'war3map.w3q' }
    local before_objs = {}
    for _, ofn in ipairs(obj_files) do
        before_objs[ofn] = io.load(map_dir / ofn)
    end

    -- Determine target runtime version (20 vs 24), honoring --version, EverConfig MapSave.Option, and 1.20 Return Bug auto-detection
    local save_opt = tonumber(global_config.MapSave.Option) or 0
    local target_ver = 24
    local allow_120_fallback = false
    if ver_override then
        target_ver = ver_override
        global_config.MapSave.Option = (ver_override == 20) and '1' or '2'
    elseif save_opt == 1 then
        target_ver = 20
    elseif save_opt == 2 then
        target_ver = 24
    else
        local raw_j = io.load(map_dir / 'war3map.j') or ''
        if detect_war3_120_script(raw_j) then
            target_ver = 20
        else
            target_ver = 24
            allow_120_fallback = true
        end
    end

    local map_backup_dir = nil
    if allow_120_fallback then
        map_backup_dir = work_dir / 'map_backup'
        copy_dir_recursive(map_dir, map_backup_dir)
    end

    local compiler = require 'compiler'
    local ok = compiler:compile(map_dir, global_config, target_ver, work_dir / 'steps')
    if not ok and allow_120_fallback and map_backup_dir then
        -- Macro/include-expanded War3 1.20e map fallback
        copy_dir_recursive(map_backup_dir, map_dir)
        target_ver = 20
        ok = compiler:compile(map_dir, global_config, target_ver, work_dir / 'steps_20')
    end
    if not ok then
        io.stderr:write('[compile] YDWE 5-stage script compilation failed (check Development/Component/logs/ydwe.log).\n')
        fs.remove_all(work_dir)
        os.exit(1)
    end

    -- Final PJass verification against target common.j + blizzard.j (honoring +rb on War3 1.20 maps)
    local common_j = fs.exists(map_dir / 'common.j') and (map_dir / 'common.j')
        or (fs.exists(map_dir / 'scripts' / 'common.j') and (map_dir / 'scripts' / 'common.j'))
        or (ydwe_root / 'compiler' / 'jass' / tostring(target_ver) / 'common.j')
    local blizzard_j = fs.exists(map_dir / 'blizzard.j') and (map_dir / 'blizzard.j')
        or (fs.exists(map_dir / 'scripts' / 'blizzard.j') and (map_dir / 'scripts' / 'blizzard.j'))
        or (ydwe_root / 'compiler' / 'jass' / tostring(target_ver) / 'blizzard.j')

    local pj_out = 'PJass skipped (--no-pjass)'
    if not no_pjass then
        local pj_cmd = { (ydwe_root / 'compiler' / 'pjass' / 'pjass'):string() }
        if global_config.PJass.Option ~= '1' and target_ver ~= 24 then
            pj_cmd[#pj_cmd + 1] = '+rb'
        end
        if lax_pjass then
            pj_cmd[#pj_cmd + 1] = '+nosemanticerror'
        end
        pj_cmd[#pj_cmd + 1] = common_j:string()
        pj_cmd[#pj_cmd + 1] = blizzard_j:string()
        pj_cmd[#pj_cmd + 1] = (map_dir / 'war3map.j'):string()
        pj_cmd.stdout = true
        pj_cmd.stderr = true

        local pj = subprocess.spawn(pj_cmd)
        local pj_err, pj_code
        pj_out, pj_err, pj_code = pj.stdout:read('a'), pj.stderr:read('a'), pj:wait()
        if pj_code ~= 0 then
            io.stderr:write('[compile] PJass validation failed:\n' .. pj_out .. '\n' .. pj_err .. '\n')
            fs.remove_all(work_dir)
            os.exit(1)
        end
    end

    local compiled_j = assert(io.load(map_dir / 'war3map.j'))
    local updated_objs = 0
    for _, ofn in ipairs(obj_files) do
        local after_buf = io.load(map_dir / ofn)
        if after_buf and after_buf ~= before_objs[ofn] then
            updated_objs = updated_objs + 1
        end
    end

    if j_only_in_scripts then
        fs.create_directories(map_dir / 'scripts')
        fs.copy_file(map_dir / 'war3map.j', map_dir / 'scripts' / 'war3map.j', true)
        fs.remove(map_dir / 'war3map.j')
    elseif had_scripts_j and had_root_j then
        fs.copy_file(map_dir / 'war3map.j', map_dir / 'scripts' / 'war3map.j', true)
    end

    -- Build clean repacked .w3x via stormlib.create so ALL files (including <? import('...')(...) ?> & 64KB-sector maps) pack cleanly
    local repacked_w3x = work_dir / '_repacked.w3x'
    if hm3w_header then
        io.save(repacked_w3x, hm3w_header)
    end
    local final_entries = collect_files_recursive(map_dir)
    local imported_files = 0
    local war = stormlib.create(repacked_w3x, #final_entries + 64)
    if not war then
        io.stderr:write('[compile] Cannot create output MPQ archive.\n')
        fs.remove_all(work_dir)
        os.exit(1)
    end
    for _, item in ipairs(final_entries) do
        local rel_low = item.rel:lower()
        if not orig_rel_set[rel_low] and rel_low ~= 'war3map.j' and rel_low ~= 'scripts/war3map.j'
            and not rel_low:match('^war3map%.w3[utbdaqh]$')
        then
            imported_files = imported_files + 1
        end
        local mpq_name = item.rel:gsub('/', '\\')
        local buf = io.load(item.abs)
        if buf ~= nil then
            war:save_file(mpq_name, buf)
        end
    end
    war:close()

    if out_format == 'lni' then
        local w2l_bin = (ydwe_root / 'bin' / 'w2l'):string()
        local p = subprocess.spawn { w2l_bin, 'lni', repacked_w3x:string(), fs.absolute(out_path):string(), stdout = true, stderr = true }
        local out_s, err_s, code = p.stdout:read('a'), p.stderr:read('a'), p:wait()
        if code ~= 0 or not fs.exists(out_path) then
            io.stderr:write('[compile] w2l lni export failed:\n' .. out_s .. '\n' .. err_s .. '\n')
            fs.remove_all(work_dir)
            os.exit(1)
        end
    elseif out_format == 'slk' then
        if not out_path:parent_path():empty() then
            fs.create_directories(out_path:parent_path())
        end
        local w2l_bin = (ydwe_root / 'bin' / 'w2l'):string()
        local p = subprocess.spawn { w2l_bin, 'slk', repacked_w3x:string(), fs.absolute(out_path):string(), stdout = true, stderr = true }
        local out_s, err_s, code = p.stdout:read('a'), p.stderr:read('a'), p:wait()
        if code ~= 0 or not fs.exists(out_path) then
            io.stderr:write('[compile] w2l slk optimization failed:\n' .. out_s .. '\n' .. err_s .. '\n')
            fs.remove_all(work_dir)
            os.exit(1)
        end
    else
        if not out_path:parent_path():empty() then
            fs.create_directories(out_path:parent_path())
        end
        fs.copy_file(repacked_w3x, out_path, true)
    end

    fs.remove_all(work_dir)
    print(string.format('[compile] SUCCESS -> %s (version=1.%d, format=%s, war3map.j=%d bytes, slk_obj_updates=%d, imported_files=%d)',
        out_path:string(), target_ver, out_format, #compiled_j, updated_objs, imported_files))
    print('  ' .. pj_out:gsub('%s+$', ''))
    os.exit(0)

elseif cmd == 'test-map' then
    local map_p, opts = parse_test_opts(2)
    if not map_p then
        io.stderr:write('Usage: ydwe test-map <map.w3x|lni_dir> [--dry-run] [--opengl] [--xvfb] [--timeout <sec>]\n')
        os.exit(1)
    end
    run_test_map(map_p, opts)
else
    io.stderr:write('Unknown command: ' .. tostring(cmd) .. '\n')
    print_usage()
    os.exit(1)
end
