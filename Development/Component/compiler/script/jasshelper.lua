fs = require 'bee.filesystem'
local stormlib = require 'ffi.stormlib'

local jasshelper = {}

jasshelper.path = fs.ydwe_path() / "compiler" / "jasshelper"

local config = [[
[jasscompiler]
%q
"%s$COMMONJ $BLIZZARDJ $WAR3MAPJ"
]]

function jasshelper:prepare_common_j(map_path, version)
    if fs.exists(map_path / 'common.j') then
        return map_path / 'common.j'
    elseif fs.exists(map_path / 'scripts' / 'common.j') then
        return map_path / 'scripts' / 'common.j'
    else
        return fs.ydwe_devpath() / "compiler" / "jass" / tostring(version) / "common.j"
    end
end

function jasshelper:prepare_blizzard_j(map_path, version)
    if fs.exists(map_path / 'blizzard.j') then
        return map_path / 'blizzard.j'
    elseif fs.exists(map_path / 'scripts' / 'blizzard.j') then
        return map_path / 'scripts' / 'blizzard.j'
    else
        return fs.ydwe_devpath() / "compiler" / "jass" / tostring(version) / "blizzard.j"
    end
end

function jasshelper:createConfig(op, work_cwd)
    local is_linux = (package.config:sub(1, 1) == "/")
    local pjass_bin
    if is_linux then
        pjass_bin = op.option.no_pjass and "/bin/true" or (fs.ydwe_devpath() / "compiler" / "pjass" / "pjass"):string()
    else
        pjass_bin = (op.option.pjass == '1') and '../pjass/pjass-classic.exe' or '../pjass/pjass-latest.exe'
    end
    local flags = (op.option.pjass ~= '1' and op.option.runtime_version ~= 24) and '+rb ' or ''
    if op.option.lax_pjass then
        flags = flags .. '+nosemanticerror '
    end
    local content = config:format(pjass_bin, flags)
    io.save(work_cwd / 'jasshelper.conf', content)
end

function jasshelper:compile(op)
    log.trace("JassHelper compilation start.")
    local is_linux = (package.config:sub(1, 1) == "/")
    local work_cwd = (is_linux and op.log) and op.log or (is_linux and self.path or fs.ydwe_path())
    fs.create_directories(work_cwd)
    self:createConfig(op, work_cwd)
    local common_j_path = self:prepare_common_j(op.map_path, op.option.runtime_version)
    local blizzard_j_path = self:prepare_blizzard_j(op.map_path, op.option.runtime_version)

    local parameter = {}
    if op.option.enable_jasshelper then
        if op.option.enable_jasshelper_debug then
            parameter[#parameter + 1] = "--debug"
        end
        if not op.option.enable_jasshelper_optimization then
            parameter[#parameter + 1] = "--nooptimize"
        end
    else
        parameter[#parameter + 1] = "--nopreprocessor"
    end

    local exe_name = is_linux and "clijasshelper" or "jasshelper.exe"
    local ok = not not sys.spawn_wait {
        (self.path / exe_name):string(),
        parameter,
        "--scriptonly",
        common_j_path:string(),
        blizzard_j_path:string(),
        op.input:string(),
        op.output:string(),
        cwd = work_cwd:string(),
    }
    pcall(fs.remove, work_cwd / 'jasshelper.conf')
    return ok
end

return jasshelper
