local wtg
local ui
local index
local wtg_ver
local read_eca
local _, a, b, c

local ipairs = ipairs
local string_unpack = string.unpack

local type_map = {
    [0] = 'event',
    [1] = 'condition',
    [2] = 'action',
    [3] = 'call',
}

local arg_count
local function get_ui_arg_count(type, name)
    local count = arg_count[name]
    if not count then
        local ui_def = ui[type][name]
        count = 0
        if ui_def.args then
            for _, arg in ipairs(ui_def.args) do
                if arg.type ~= 'nothing' then
                    count = count + 1
                end
            end
        end
        arg_count[name] = count
    end
    return count
end

local function read_head()
    a, b, index = string_unpack('c4l', wtg, index)
    if a == 'WTG!' and (b == 4 or b == 7) then
        wtg_ver = b
        return true
    else
        return false
    end
end

local function read_category()
    if wtg_ver == 4 then
        _, _, index = string_unpack('lz', wtg, index)
    else
        _, _, _, index = string_unpack('lzl', wtg, index)
    end
end

local function read_categories()
    a, index = string_unpack('l', wtg, index)
    for i = 1, a do
        read_category()
    end
end

local function read_var()
    if wtg_ver == 4 then
        _, _, _, _, _, _, index = string_unpack('zzlllz', wtg, index)
    else
        _, _, _, _, _, _, _, index = string_unpack('zzllllz', wtg, index)
    end
end

local function read_vars()
    _, a, index = string_unpack('ll', wtg, index)
    for i = 1, a do
        read_var()
    end
end

local function read_arg()
    _, a, b, index = string_unpack('zll', wtg, index + 4)

    if a == 1 then
        read_eca(false, b)
        b, index = string_unpack('l', wtg, (wtg_ver == 7) and (index + 4) or index)
    end

    if b == 1 then
        read_arg()
    end
end

function read_eca(is_child, forced_type)
    if forced_type then
        a = forced_type
        b, _, index = string_unpack('zl', wtg, index)
    else
        if wtg_ver == 7 and is_child then
            a, _, b, _, index = string_unpack('llzl', wtg, index)
        else
            a, b, _, index = string_unpack('lzl', wtg, index)
        end
    end

    local count = get_ui_arg_count(type_map[a], b)
    for i = 1, count do
        read_arg()
    end
end

local function read_ecas(is_child)
    local cnt
    cnt, index = string_unpack('l', wtg, index)
    for i = 1, cnt do
        read_eca(is_child)
        if wtg_ver == 7 then
            read_ecas(true)
        end
    end
end

local function read_trigger()
    _, _, index = string_unpack('zz', wtg, index)
    index = index + ((wtg_ver == 4) and 20 or 24)
    read_ecas(false)
end

local function read_triggers()
    local cnt
    cnt, index = string_unpack('l', wtg, index)
    for i = 1, cnt do
        read_trigger()
    end
end

local function check()
    local suc = read_head()
    if not suc then
        error('Unsupported WTG header')
    end
    read_categories()
    read_vars()
    read_triggers()
    assert(index == #wtg + 1, 'Trailing bytes in WTG')
end

return function (wtg_, state_)
    wtg = wtg_
    ui = state_.ui
    arg_count = {}
    index = 1
    wtg_ver = 7

    return pcall(check)
end
