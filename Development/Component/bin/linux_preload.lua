-- YDWE Linux x86_64 Native Runtime Preload & Compatibility Layer
if _G.__YDWE_LINUX_PRELOAD_LOADED__ then
    return
end
_G.__YDWE_LINUX_PRELOAD_LOADED__ = true

local yn = require 'ydwe_native'

local raw_io_open = io.open
local raw_io_lines = io.lines
local raw_loadfile = loadfile
local raw_dofile = dofile

local function norm_path(p)
    if type(p) == 'userdata' or type(p) == 'table' then
        if p.string then
            p = p:string()
        else
            p = tostring(p)
        end
    end
    if type(p) == 'string' then
        return (p:gsub('\\', '/'))
    end
    return p
end

local function resolve_read_path(fn, mode)
    local p = norm_path(fn)
    if type(p) == 'string' and (not mode or mode:find('r', 1, true)) and yn.resolve_ci then
        return yn.resolve_ci(p)
    end
    return p
end

io.open = function(fn, mode)
    local f, err = raw_io_open(resolve_read_path(fn, mode), mode)
    if f and (not mode or (not mode:find('b', 1, true) and mode:find('r', 1, true))) then
        local bom = f:read(3)
        if bom ~= '\xEF\xBB\xBF' then
            f:seek('set', 0)
        end
    end
    return f, err
end
io.__open = io.open

io.lines = function(fn, ...)
    if fn == nil then return raw_io_lines() end
    return raw_io_lines(resolve_read_path(fn, 'r'), ...)
end
io.__lines = io.lines

loadfile = function(fn, ...)
    return raw_loadfile(resolve_read_path(fn, 'r'), ...)
end

dofile = function(fn)
    return raw_dofile(resolve_read_path(fn, 'r'))
end

-- Windows LLP64 32-bit long ('l'/'L') compatibility on 64-bit LP64 Linux Lua 5.4
do
    local raw_pack = string.pack
    local raw_unpack = string.unpack
    local raw_packsize = string.packsize
    local function fix_fmt(fmt)
        if type(fmt) ~= 'string' then return fmt end
        return (fmt:gsub('l', 'i4'):gsub('L', 'I4'))
    end
    string.pack = function(fmt, ...)
        return raw_pack(fix_fmt(fmt), ...)
    end
    string.unpack = function(fmt, s, pos)
        return raw_unpack(fix_fmt(fmt), s, pos)
    end
    string.packsize = function(fmt)
        return raw_packsize(fix_fmt(fmt))
    end
end

-- Setup fs.war3_path default on yn.filesystem
local ydwe_root_str = os.getenv('YDWE_ROOT') or '.'
yn.filesystem.__ydwe_path = yn.filesystem.path(ydwe_root_str)
yn.filesystem.__ydwe_devpath = yn.filesystem.path(ydwe_root_str)

do
    local default_cfg = ydwe_root_str .. '/bin/EverConfig.cfg'
    local f_chk = raw_io_open(default_cfg, 'rb')
    if f_chk then
        f_chk:close()
    elseif yn.filesystem.exists(ydwe_root_str .. '/bin') then
        local f_init = raw_io_open(default_cfg, 'wb')
        if f_init then f_init:close() end
    end
end

local function has_classic_war3_mpq(dir_str)
    if not dir_str or dir_str == '' or not yn.filesystem.is_directory(dir_str) then
        return false
    end
    for _, mpq_name in ipairs({ 'war3.mpq', 'War3Patch.mpq' }) do
        local probe = yn.resolve_ci and yn.resolve_ci(dir_str .. '/' .. mpq_name) or (dir_str .. '/' .. mpq_name)
        if yn.filesystem.exists(probe) then
            return true
        end
    end
    return false
end

local function unwrap_war3_dir(raw_dir)
    if not raw_dir or raw_dir == '' then return '' end
    local clean = norm_path(raw_dir):gsub('/+$', '')
    if clean == '' then clean = '/' end
    local rp = yn.resolve_ci and yn.resolve_ci(clean) or clean
    if has_classic_war3_mpq(rp) then return rp end
    if yn.filesystem.is_directory(rp) then
        local ok, iter = pcall(function() return yn.filesystem.path(rp):list_directory() end)
        if ok and iter then
            local matches = {}
            for sub in iter do
                local sub_str = norm_path(sub)
                if has_classic_war3_mpq(sub_str) then
                    matches[#matches + 1] = sub_str
                end
            end
            if #matches > 0 then
                table.sort(matches)
                return matches[1]
            end
        end
    end
    return rp
end

local function read_linqi_json_war3_dir(cfg_file)
    local f = raw_io_open(cfg_file, 'rb')
    if not f then return nil end
    local txt = f:read('a') or ''
    f:close()
    local val = txt:match('"war3Dir"%s*:%s*"([^"]+)"')
    if val then return (val:gsub('\\\\', '\\')) end
    return nil
end

local function read_war3_env_client_dir(env_file)
    local f = raw_io_open(env_file, 'rb')
    if not f then return nil end
    local txt = f:read('a') or ''
    f:close()
    local line = txt:match('[^\r\n]*CLIENT_DIR=([^\r\n]+)')
    if not line then return nil end
    line = line:gsub('^%s+', ''):gsub('%s+$', '')
    if line:sub(1, 1) == '"' and line:sub(-1) == '"' then
        line = line:sub(2, -2)
    elseif line:sub(1, 1) == "'" and line:sub(-1) == "'" then
        line = line:sub(2, -2)
    else
        line = line:gsub('\\(.)', '%1')
    end
    return line ~= '' and line or nil
end

local function resolve_configured_war3_path()
    local candidates = {}
    local function add_cand(p)
        if type(p) == 'string' then
            p = p:gsub('^%s+', ''):gsub('%s+$', '')
            if p ~= '' then candidates[#candidates + 1] = p end
        end
    end

    add_cand(os.getenv('YDWE_WAR3_PATH'))
    local cf = raw_io_open(ydwe_root_str .. '/bin/EverConfig.cfg', 'rb')
    if cf then
        local txt = cf:read('a') or ''
        cf:close()
        add_cand(txt:match('Warcraft3Path%s*=%s*([^\r\n]+)'))
    end
    add_cand(os.getenv('WAR3_DIR'))
    add_cand(os.getenv('WARCRAFT3_DIR'))

    local home = os.getenv('HOME') or ''
    local xdg_cfg = os.getenv('XDG_CONFIG_HOME') or (home ~= '' and (home .. '/.config') or '')
    add_cand(os.getenv('LINQI_WAR3_CONFIG') and read_linqi_json_war3_dir(os.getenv('LINQI_WAR3_CONFIG')))
    if xdg_cfg ~= '' then
        add_cand(read_linqi_json_war3_dir(xdg_cfg .. '/linqi-war3/config.json'))
    end
    local w3l_home = os.getenv('WAR3_LINUX_HOME')
    if w3l_home and w3l_home ~= '' then
        add_cand(read_war3_env_client_dir(w3l_home .. '/config.env'))
    end
    if xdg_cfg ~= '' then
        add_cand(read_war3_env_client_dir(xdg_cfg .. '/warcraft3-linux/config.env'))
        add_cand(read_war3_env_client_dir(xdg_cfg .. '/warcraft3-linux/war3.env'))
    end
    add_cand(read_war3_env_client_dir(ydwe_root_str .. '/../../Warcraft3-Linux/.runtime/config.env'))
    add_cand(read_war3_env_client_dir(ydwe_root_str .. '/../../../Warcraft3-Linux/.runtime/config.env'))

    for _, raw_p in ipairs(candidates) do
        local uw = unwrap_war3_dir(raw_p)
        if has_classic_war3_mpq(uw) or yn.filesystem.exists(uw) then
            return uw, true
        end
    end
    local fallback = ydwe_root_str .. '/logs/_virtual_war3'
    yn.filesystem.create_directories(fallback)
    return fallback, false
end
local _w3p, _has_real_war3 = resolve_configured_war3_path()
yn.filesystem.__war3_path = yn.filesystem.path(_w3p)
yn.filesystem.__has_real_war3 = _has_real_war3
yn.filesystem.__unwrap_war3_dir = unwrap_war3_dir
yn.filesystem.__resolve_war3_dir = resolve_configured_war3_path
if not yn.filesystem.war3_path then
    function yn.filesystem.war3_path()
        return yn.filesystem.__war3_path
    end
end

package.preload['bee.filesystem'] = function() return yn.filesystem end
package.preload['bee.platform'] = function() return { OS = 'Linux', Arch = 'x86_64' } end
package.preload['bee.subprocess'] = function()
    local sp = {}
    function sp.filemode() end
    function sp.spawn(opt)
        local parts = {}
        local function add_arg(a)
            if type(a) == 'table' and not getmetatable(a) then
                for _, v in ipairs(a) do add_arg(v) end
            else
                local s = (type(a) == 'userdata' or type(a) == 'table') and norm_path(a) or tostring(a)
                parts[#parts + 1] = "'" .. tostring(s):gsub("'", "'\\''") .. "'"
            end
        end
        for _, v in ipairs(opt) do add_arg(v) end
        local out_tmp = os.tmpname()
        local err_tmp = os.tmpname()
        local cmd = table.concat(parts, ' ')
        if opt.cwd then
            local cwd = tostring(norm_path(opt.cwd)):gsub("'", "'\\''")
            cmd = "cd '" .. cwd .. "' && " .. cmd
        end
        cmd = cmd .. " > '" .. out_tmp .. "' 2> '" .. err_tmp .. "'"
        local ok, why, code = os.execute(cmd)
        local exit_code = (why == 'exit' and code) or (ok and 0 or 1)
        local out_f = raw_io_open(out_tmp, 'rb')
        local err_f = raw_io_open(err_tmp, 'rb')
        local out_s = out_f and out_f:read('a') or ''
        local err_s = err_f and err_f:read('a') or ''
        if out_f then out_f:close() end
        if err_f then err_f:close() end
        os.remove(out_tmp)
        os.remove(err_tmp)
        local function make_reader(str)
            return {
                read = function() return str end,
                lines = function() return str:gmatch('[^\r\n]+') end,
            }
        end
        return {
            stdout = make_reader(out_s),
            stderr = make_reader(err_s),
            wait = function() return exit_code end,
            kill = function() return true end,
        }
    end
    return sp
end

-- File-backed Linux registry emulator for bee.registry
package.preload['bee.registry'] = function()
    local reg_store = {}
    local reg = {
        REG_DWORD = 4,
        REG_SZ = 1,
    }
    function reg.open(key_path)
        local k = tostring(key_path)
        if not reg_store[k] then reg_store[k] = {} end
        return setmetatable({}, {
            __index = function(_, name) return reg_store[k][name] end,
            __newindex = function(_, name, val) reg_store[k][name] = val end,
        })
    end
    function reg._dump() return reg_store end
    return reg
end

-- Safe Linux FFI shim for scripts calling ffi.cdef / ffi.C on load
package.preload['ffi'] = function()
    local c_stub = setmetatable({}, {
        __index = function(_, fn_name)
            return function(...)
                if fn_name == 'TerminateProcess' then os.exit(0) end
                return 0
            end
        end
    })
    return {
        cdef = function() end,
        C = c_stub,
        new = function(_, init) return { [0] = init or 0 } end,
        cast = function(_, v) return v end,
        sizeof = function() return 64 end,
        string = function(v) return tostring(v or '') end,
        load = function() return c_stub end,
    }
end

-- Virtual MPQ overlay & watch registry (native Linux implementation of Development/Plugin/Lua/virtual_mpq)
local vmpq_state = {
    mounts = {},
    watches = {},
    event_cb = nil,
}
local function norm_mpq_key(name)
    return (tostring(name):gsub('/', '\\'):lower())
end

package.preload['virtual_mpq'] = function()
    local m = {}
    function m.open_path(dir_path, priority)
        local p = norm_path(dir_path)
        table.insert(vmpq_state.mounts, { path = p, priority = tonumber(priority) or 0 })
        table.sort(vmpq_state.mounts, function(a, b) return a.priority > b.priority end)
        if vmpq_state.event_cb then
            pcall(vmpq_state.event_cb, 'virtual_mpq: open path', yn.filesystem.path(p):filename():string())
        end
        return true
    end
    function m.watch(name, cb)
        vmpq_state.watches[norm_mpq_key(name)] = { raw_name = name, cb = cb }
        return true
    end
    m.force_watch = m.watch
    function m.event(cb)
        vmpq_state.event_cb = cb
    end
    function m.has(name)
        local k = norm_mpq_key(name)
        if vmpq_state.watches[k] then return true end
        local rel = tostring(name):gsub('\\', '/')
        for _, mnt in ipairs(vmpq_state.mounts) do
            local candidate = mnt.path .. '/' .. rel
            local f = raw_io_open(yn.resolve_ci and yn.resolve_ci(candidate) or candidate, 'rb')
            if f then f:close() return true end
        end
        return false
    end
    function m.load(name)
        local k = norm_mpq_key(name)
        local w = vmpq_state.watches[k]
        if w and w.cb then
            local ok, res = pcall(w.cb, w.raw_name)
            if ok and type(res) == 'string' then
                return res
            end
        end
        local rel = tostring(name):gsub('\\', '/')
        for _, mnt in ipairs(vmpq_state.mounts) do
            local candidate = mnt.path .. '/' .. rel
            local f = raw_io_open(yn.resolve_ci and yn.resolve_ci(candidate) or candidate, 'rb')
            if f then
                local content = f:read('a')
                f:close()
                return content
            end
        end
        return nil
    end
    function m._state() return vmpq_state end
    _G.virtual_mpq = m
    return m
end

-- Native Linux Storm + Virtual MPQ unified loader
package.preload['ffi.stormlib'] = function()
    local sl = yn.stormlib
    return sl
end

package.preload['ffi.storm'] = function()
    local open_archives = {}
    local mounted_paths = {}
    local next_h = 1
    local st = {}
    function st.string_hash(s)
        return yn.storm.string_hash(s)
    end
    function st.open(path, priority)
        local p_str = norm_path(path)
        local rp = yn.resolve_ci and yn.resolve_ci(p_str) or p_str
        if mounted_paths[rp] then return mounted_paths[rp] end
        local ar = yn.stormlib.open(rp, true)
        if not ar then return nil end
        local h = next_h
        next_h = next_h + 1
        open_archives[h] = {
            handle = h,
            path = rp,
            name = yn.filesystem.path(rp):filename():string(),
            ar = ar,
            priority = tonumber(priority) or 0,
        }
        mounted_paths[rp] = h
        return h
    end
    function st.close(h)
        local entry = open_archives[h]
        if entry then
            if entry.path then mounted_paths[entry.path] = nil end
            entry.ar:close()
            open_archives[h] = nil
            return true
        end
        return false
    end
    function st.mount_war3_mpqs(w3_dir)
        local dir_s = norm_path(w3_dir or yn.filesystem.war3_path())
        local chain = {
            { 'War3Patch.mpq',  13 },
            { 'War3xLocal.mpq', 12 },
            { 'War3x.mpq',      11 },
            { 'war3.mpq',       10 },
        }
        local count = 0
        for _, item in ipairs(chain) do
            local cand = dir_s .. '/' .. item[1]
            local rp = yn.resolve_ci and yn.resolve_ci(cand) or cand
            if yn.filesystem.exists(rp) then
                if st.open(rp, item[2]) then
                    count = count + 1
                end
            end
        end
        return count
    end
    function st.list_mounts()
        local list = {}
        for _, e in pairs(open_archives) do
            list[#list + 1] = {
                handle = e.handle,
                name = e.name,
                path = e.path,
                priority = e.priority,
            }
        end
        table.sort(list, function(a, b)
            if a.priority ~= b.priority then return a.priority > b.priority end
            return a.handle < b.handle
        end)
        return list
    end
    function st.load_file(name)
        local vmpq = require 'virtual_mpq'
        local vres = vmpq.load(name)
        if vres ~= nil then return vres, 'virtual_mpq' end
        local list = {}
        for _, e in pairs(open_archives) do list[#list + 1] = e end
        table.sort(list, function(a, b)
            if a.priority ~= b.priority then return a.priority > b.priority end
            return a.handle < b.handle
        end)
        local mpq_name = tostring(name):gsub('/', '\\')
        for _, e in ipairs(list) do
            local buf = e.ar:load_file(mpq_name)
            if buf ~= nil then return buf, e.name, e.path end
        end
        return nil, nil
    end
    function st.has_file(name)
        local vmpq = require 'virtual_mpq'
        if vmpq.has(name) then return true, 'virtual_mpq' end
        local list = {}
        for _, e in pairs(open_archives) do list[#list + 1] = e end
        table.sort(list, function(a, b) return a.priority > b.priority end)
        local mpq_name = tostring(name):gsub('/', '\\')
        for _, e in ipairs(list) do
            if e.ar:has_file(mpq_name) then return true, e.name end
        end
        return false, nil
    end
    function st.extract_file(path, name)
        local buf = st.load_file(name)
        if not buf then return false end
        local f = io.open(path, 'wb')
        if not f then return false end
        f:write(buf)
        f:close()
        return true
    end
    if yn.filesystem.__has_real_war3 then
        st.mount_war3_mpqs(yn.filesystem.__war3_path)
    end
    return st
end

package.preload['ffi.sleep'] = function() return yn.sleep end
package.preload['ffi.unicode'] = function()
    local function id(s) return s, (type(s) == 'string' and #s or 0) end
    local function a2u(s)
        if type(s) ~= 'string' or s == '' then return s, 0 end
        if yn.is_utf8 and not yn.is_utf8(s) and yn.gbk_to_utf8 then
            local u = yn.gbk_to_utf8(s)
            return u, #u
        end
        return s, #s
    end
    return {
        u2w = id, a2w = a2u, w2u = id, w2a = id, u2a = id, a2u = a2u,
        utf8_to_gbk = yn.utf8_to_gbk or id,
        gbk_to_utf8 = yn.gbk_to_utf8 or id,
        is_utf8 = yn.is_utf8,
    }
end
package.preload['ffi.language'] = function()
    return function()
        local lang = os.getenv('YDWE_LANG') or 'zh-CN'
        if lang:sub(1, 2):lower() == 'en' then return 'enUS' end
        return 'zhCN'
    end
end
package.preload['ffi.messagebox'] = function()
    return function(caption, fmt, ...)
        io.stderr:write(('[%s] %s\n'):format(tostring(caption), fmt:format(...)))
        return 1
    end
end
package.preload['ffi.loaddll'] = function() return function() return 1 end end
package.preload['ffi.getmodule'] = function() return function() return 1 end end
package.preload['ffi.casclib'] = function() return {} end

-- Real Linux i18n module reading share/locale/<lang>/<domain>.lng
package.preload['i18n'] = function()
    local locale_root = ydwe_root_str .. '/share/locale'
    local cur_domain = 'script'
    local cache = {}

    local function get_lang()
        local env_l = os.getenv('YDWE_LANG')
        if env_l and env_l ~= '' then return env_l end
        local f = raw_io_open(ydwe_root_str .. '/bin/EverConfig.cfg', 'rb')
        if f then
            local txt = f:read('a')
            f:close()
            local l = txt:match('Language%s*=%s*([%w%-_]+)')
            if l and l ~= '' then return l end
        end
        return 'zh-CN'
    end

    local function load_lng_file(lang, domain)
        local key = lang .. '/' .. domain
        if cache[key] then return cache[key] end
        local tbl = {}
        local p = locale_root .. '/' .. lang .. '/' .. domain .. '.lng'
        local f = raw_io_open(p, 'rb')
        if not f and lang ~= 'zh-CN' then
            f = raw_io_open(locale_root .. '/zh-CN/' .. domain .. '.lng', 'rb')
        end
        if f then
            local content = f:read('a'):gsub('^\xEF\xBB\xBF', ''):gsub('\r\n', '\n')
            f:close()
            local cur_k = nil
            local cur_lines = {}
            for line in (content .. '\n'):gmatch('([^\n]*)\n') do
                local hdr = line:match('^%[([^%]]+)%]%s*$')
                if hdr then
                    if cur_k then
                        tbl[cur_k] = table.concat(cur_lines, '\n'):gsub('\n+$', '')
                    end
                    cur_k = hdr
                    cur_lines = {}
                elseif cur_k then
                    cur_lines[#cur_lines + 1] = line
                end
            end
            if cur_k then
                tbl[cur_k] = table.concat(cur_lines, '\n'):gsub('\n+$', '')
            end
        end
        cache[key] = tbl
        return tbl
    end

    return {
        initialize = function(dir)
            if dir then locale_root = norm_path(dir) end
        end,
        set_domain = function(dom)
            cur_domain = tostring(dom or 'script')
        end,
        get_language = get_lang,
        get_text = function(id)
            local tbl = load_lng_file(get_lang(), cur_domain)
            return tbl[id] or id
        end,
    }
end

-- Real Linux logger module writing to logs/ydwe.log
package.preload['log'] = function()
    local log_dir = ydwe_root_str .. '/logs'
    yn.filesystem.create_directories(log_dir)
    local log_file_path = log_dir .. '/ydwe.log'
    local echo_stderr = os.getenv('YDWE_LOG_STDERR') == '1'

    local function write_log(level, ...)
        local n = select('#', ...)
        local parts = {}
        for i = 1, n do parts[i] = tostring(select(i, ...)) end
        local line = string.format('[%s] [%-5s] %s\n', os.date('%Y-%m-%d %H:%M:%S'), level, table.concat(parts, '\t'))
        local f = raw_io_open(log_file_path, 'ab')
        if f then f:write(line) f:close() end
        if echo_stderr or level == 'FATAL' then
            io.stderr:write(line)
        end
    end

    local logger = {
        init = function(dir, prefix)
            if dir then
                log_dir = norm_path(dir)
                yn.filesystem.create_directories(log_dir)
                log_file_path = log_dir .. '/' .. tostring(prefix or 'ydwe') .. '.log'
            end
        end,
        trace = function(...) write_log('TRACE', ...) end,
        debug = function(...) write_log('DEBUG', ...) end,
        info  = function(...) write_log('INFO',  ...) end,
        warn  = function(...) write_log('WARN',  ...) end,
        error = function(...) write_log('ERROR', ...) end,
        fatal = function(...) write_log('FATAL', ...) end,
    }
    _G.log = logger
    return logger
end

-- Real Linux YDWE event bus (Development/Plugin/Lua/event equivalent)
package.preload['event'] = function()
    local handlers = {}
    local ev_obj = setmetatable({
        _handlers = handlers,
        emit = function(name, data)
            local fn = handlers[name]
            if fn then return fn(data or {}) end
            return 0
        end
    }, {
        __index = function(_, k) return handlers[k] end,
        __newindex = function(_, k, v) handlers[k] = v end,
    })
    _G.event = ev_obj
    return ev_obj
end

-- Linux file_version reader (reads YDWEVersion.h / YDWEVersionBuild.h for YDWE, and 1.27.1.7085 default for War3)
package.preload['file_version'] = function()
    local function read_pe_fixed_version(raw_p)
        if not raw_p or raw_p == '' then return nil end
        local rp = yn.resolve_ci and yn.resolve_ci(norm_path(raw_p)) or norm_path(raw_p)
        local f = raw_io_open(rp, 'rb')
        if not f then return nil end
        local data = f:read('a')
        f:close()
        if not data then return nil end
        local pos = data:find('\xbd\x04\xef\xfe', 1, true)
        if not pos or pos + 15 > #data then return nil end
        local ms, ls = string.unpack('<I4I4', data, pos + 8)
        return {
            major = (ms >> 16) & 0xFFFF,
            minor = ms & 0xFFFF,
            revision = (ls >> 16) & 0xFFFF,
            build = ls & 0xFFFF,
        }
    end
    return function(filepath)
        local p_norm = norm_path(filepath or '')
        local p = tostring(p_norm):lower()
        if p:find('game%.dll') or p:find('war3%.exe') then
            local pe_v = read_pe_fixed_version(p_norm)
            if not pe_v and yn.filesystem.__has_real_war3 then
                pe_v = read_pe_fixed_version(yn.filesystem.__war3_path:string() .. '/Game.dll')
                    or read_pe_fixed_version(yn.filesystem.__war3_path:string() .. '/War3.exe')
            end
            return pe_v or { major = 1, minor = 27, revision = 1, build = 7085 }
        end
        local major, minor, rev, bld = 1, 32, 12, 261223
        local f = raw_io_open(ydwe_root_str .. '/../Core/YDWEVersion/YDWEVersion.h', 'rb')
        if f then
            local s = f:read('a')
            f:close()
            major = tonumber(s:match('YDWE_VERSION_MAJOR%s+(%d+)')) or major
            minor = tonumber(s:match('YDWE_VERSION_MINOR%s+(%d+)')) or minor
            rev   = tonumber(s:match('YDWE_VERSION_REVISED%s+(%d+)')) or rev
        end
        local fb = raw_io_open(ydwe_root_str .. '/../Build/include/YDWEVersionBuild.h', 'rb')
        if fb then
            local sb = fb:read('a')
            fb:close()
            bld = tonumber(sb:match('YDWE_VERSION_BUILD%s+(%d+)')) or bld
        end
        return { major = major, minor = minor, revision = rev, build = bld }
    end
end

-- Graceful Linux Headless Adapters for Windows-process-bound WorldEdit/War3 modules
package.preload['wehelper'] = function()
    local we_tbl = {
        _linux_stub = true,
        message_show = function(msg)
            if _G.log then _G.log.info('[WE]', tostring(msg)) end
        end,
        set_font = function() return true end,
        import_customdata = function(tp, path)
            if _G.log then _G.log.info('[WE.import_customdata]', tp, tostring(path)) end
            return true
        end,
    }
    _G.we = we_tbl
    return we_tbl
end

package.preload['ffi.gui'] = function()
    local menus = {}
    local g = {
        _linux_stub = true,
        _menus = menus,
        MB_ICONQUESTION = 0x20,
        MB_OK = 0x00,
        MB_YESNO = 0x04,
        IDYES = 6,
        MF_STRING = 0x00,
        MF_POPUP = 0x10,
        WM_COMMAND = 0x0111,
        WM_SETTEXT = 0x000C,
        menu = function(_, name)
            local items = {}
            menus[name] = items
            return {
                handle = 1,
                items = items,
                add = function(_, label, cb)
                    items[#items + 1] = { label = label, callback = cb }
                end
            }
        end,
        error_message = function(_, fmt, ...)
            local msg = select('#', ...) > 0 and string.format(tostring(fmt), ...) or tostring(fmt)
            if _G.log then _G.log.error('[GUI.Error]', msg) end
            io.stderr:write('[YDWE Error] ' .. msg .. '\n')
            return 1
        end,
        message = function(_, fmt, ...)
            local msg = select('#', ...) > 0 and string.format(tostring(fmt), ...) or tostring(fmt)
            if _G.log then _G.log.info('[GUI.Info]', msg) end
            return 1
        end,
        yesno_message = function(_, fmt, ...)
            local msg = select('#', ...) > 0 and string.format(tostring(fmt), ...) or tostring(fmt)
            if _G.log then _G.log.info('[GUI.YesNo -> Default No in headless]', msg) end
            return os.getenv('YDWE_HEADLESS_YES') == '1'
        end,
        prompt_for_input = function() return nil end,
        get_foreground_window = function() return 0 end,
        enable_dialog_item = function() return 0 end,
    }
    _G.gui = g
    return g
end

package.preload['ffi.font'] = function()
    return function() return 0 end
end

package.preload['ffi.loadlibrary'] = function()
    local loaded_stubs = {}
    return {
        _loaded = loaded_stubs,
        load_library = function(path)
            local p = norm_path(path)
            if p:sub(-3) == '.so' then
                local fn = package.loadlib(p, 'luaopen_' .. (p:match('([^/]+)%.so$') or 'init'))
                return fn or { path = p, kind = 'native-elf-so' }
            end
            local entry = { path = p, kind = 'preserved-win32-dll-stub' }
            loaded_stubs[p] = entry
            if _G.log then
                _G.log.info('[PluginStub] Registered preserved Win32 PE plugin (inactive natively on Linux; active under Wine): ' .. p)
            end
            return entry
        end,
        unload_library = function(h)
            if type(h) == 'table' and h.path then loaded_stubs[h.path] = nil end
            return true
        end,
        get_module_handle = function(name) return { path = tostring(name), kind = 'win32-module-stub' } end,
        get_proc_address = function() return function() return 0 end end,
    }
end

package.preload['clr'] = function()
    if _G.log then _G.log.info('[CLR] .NET Framework WinForms host is Windows-only (YDColorizer preserved as Win32/Wine plugin)') end
    return nil
end

package.preload['hook'] = function()
    return {
        _linux_stub = true,
        initialize = function() end,
        iat = function() return function() return 0 end end,
        c2lua = function() return function() return 0 end end,
        lua2c = function(_, f) return f end,
    }
end

package.preload['ffi.hook'] = function()
    return {
        _linux_stub = true,
        iat = function() return function() return 0 end end,
        dyn_iat = function() end,
    }
end

package.preload['war3patch'] = function()
    return function() return 0 end
end
