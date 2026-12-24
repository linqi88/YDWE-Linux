local inject_code = require "compiler.inject_code"
local wave = require "compiler.wave"
local template = require "compiler.template"
local jasshelper = require "compiler.jasshelper"
local ev = require 'ev'

local _job_seq = 0
local function get_linux_pid()
    local f = (io.__open or io.open)('/proc/self/stat', 'rb')
    if f then
        local s = f:read(64) or ''
        f:close()
        local pid = s:match('^(%d+)')
        if pid then return tonumber(pid) end
    end
    return math.random(10000, 99999)
end

local function update_script(map_path, input, process_function)
    fs.copy_file(map_path / 'war3map.j', input, true)
    local output = process_function(input)
    if not output then
        log.error("Compile failed.")
        return false
    end
    fs.copy_file(output, map_path / 'war3map.j', true)
    return true
end

local function make_option(config, war3ver)
	local option = {}
	option.enable_jasshelper = config.ScriptCompiler.EnableJassHelper ~= "0"
	option.enable_jasshelper_debug = config.ScriptCompiler.EnableJassHelperDebug == "1"
	option.enable_jasshelper_optimization = config.ScriptCompiler.EnableJassHelperOptimization ~= "0"
	option.pjass = config.PJass.Option
	option.lax_pjass = (config.PJass.SemanticError == '0')
	option.no_pjass = (config.PJass.Disabled == '1')
	option.script_injection = tonumber(config.ScriptInjection.Option)
	local save_type = tonumber(config.MapSave.Option)
	if save_type == 1 then
		option.runtime_version = 20
	elseif save_type == 2 then
		option.runtime_version = 24
	else
		option.runtime_version = war3ver
	end
	return option
end

local compiler = {}

function compiler:compile(map_path, config, war3ver, work_log_dir)
    inject_code:initialize()
    
    local option = make_option(config, war3ver)
    log.trace("Compile to version " .. tostring(option.runtime_version))

    local owns_job_dir = false
    local job_log = work_log_dir
    if not job_log then
        _job_seq = _job_seq + 1
        job_log = fs.ydwe_path() / "logs" / string.format("job_%d_%d_%d", get_linux_pid(), os.time(), _job_seq)
        owns_job_dir = true
    end
    fs.create_directories(job_log)

    local compile_t = {
        option = option,
        map_path = map_path,
        log = job_log,
    }

    local ok = update_script(map_path, compile_t.log / "1_war3map.j",
        function (input)
            compile_t.input = input
            compile_t.output = nil
            if option.enable_jasshelper then
                if option.script_injection == 0 then
                    compile_t.output = compile_t.log / "2_inject.j"
                    if not inject_code:compile(compile_t) then
                        return
                    end
                    compile_t.input = compile_t.output
                end

                -- Per-job isolated YDTrigger/Import.h (concurrency-safe across parallel ydwe compile runs!)
                do
                    local jcode = io.load(compile_t.input) or ''
                    local uses_saveload = jcode:find('YDLocal', 1, true)
                        or jcode:find('YDUserData', 1, true)
                        or jcode:find('YDHash', 1, true)
                        or jcode:find('YDHASH_HANDLE', 1, true)
                        or jcode:find('YDLOC', 1, true)
                        or jcode:find('YDTriggerSet', 1, true)
                        or jcode:find('YDTriggerGet', 1, true)
                        or jcode:find('YDTriggerH2I', 1, true)
                        or jcode:find('YDTriggerAny2I', 1, true)
                        or jcode:find('YDTriggerClear', 1, true)
                        or jcode:find('YDTriggerHas', 1, true)
                        or jcode:find('YDTimerBindHash', 1, true)
                    local job_inc_dir = compile_t.log / 'include' / 'YDTrigger'
                    fs.create_directories(job_inc_dir)
                    local import_h_path = job_inc_dir / 'Import.h'
                    local lines = { '#ifndef INCLUDE_IMPORT_H', '#define INCLUDE_IMPORT_H' }
                    if not uses_saveload then
                        lines[#lines + 1] = '#  ifndef DISABLE_SAVE_LOAD_SYSTEM'
                        lines[#lines + 1] = '#    define DISABLE_SAVE_LOAD_SYSTEM'
                        lines[#lines + 1] = '#  endif'
                    end
                    lines[#lines + 1] = '#endif'
                    lines[#lines + 1] = ''
                    io.save(import_h_path, table.concat(lines, '\n'))
                end

                -- Wave预处理
                compile_t.output = compile_t.log / "3_wave.j"
                if not wave:compile(compile_t) then
                    return
                end
                compile_t.input = compile_t.output

                compile_t.output = compile_t.log / "4_template.j"
                if not template:compile(compile_t) then
                    ev.emit('编译地图', false)
                    collectgarbage 'collect'
                    return
                end
                ev.emit('编译地图', true)
                collectgarbage 'collect'
            end

            compile_t.input = compile_t.output or compile_t.input
            compile_t.output = compile_t.log / "6_vjass.j"
            if not jasshelper:compile(compile_t) then
                return
            end
            return compile_t.output
        end
    )

    if owns_job_dir and os.getenv('YDWE_KEEP_STEP_LOGS') ~= '1' then
        pcall(fs.remove_all, job_log)
    end
    return ok
end

return compiler
