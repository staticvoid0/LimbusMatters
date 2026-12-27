--[[ 
Copyright © 2026, Staticvoid
All rights reserved.
Redistribution and use in source and binary forms, without
modification, is permitted provided that the following conditions are met:
    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above copyright
      notice, this list of conditions and the following disclaimer in the
      documentation and/or other materials provided with the distribution.
    * Neither the name of LimbusMatters.
      names of its author may be used to endorse or promote products
      derived from this software without specific prior written permission.
THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL Staticvoid BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
]]

--[[
    Display data progress in the two Limbii. Completed climb tracking and Code status that resets weekly. Chest open order tracking. Tracks 5k chests and keeps an accessible history of Alabaster / Murky Matter drops each week.
]]

_addon.name = 'LimbusMatters'
_addon.author = 'Staticvoid'
_addon.version = '1.2'
_addon.commands = {'LimbusMatters','lm'}


local _Animationator = require('splash')
local config = require('config')
local texts = require('texts')
local images = require('images')
local packets = require('packets')
require('logger')
local check_settings = windower.get_windower_settings()
local check_icon = images.new({
    texture = {
        path = windower.addon_path .. 'data/checkmark.png',
    },
    pos = {
        x = check_settings.ui_x_res / 150,
        y = check_settings.ui_y_res / 18,
    },
    size = {height = 25, width = 25},
    draggable = false,
    visible = true,
})
check_icon:pos(check_settings.ui_x_res / 150, check_settings.ui_y_res / 18)
check_icon:size(17, 17)
check_icon:fit(false)

local defaults = {
    toggle_sound = true,
    full_alert = true,
    gauge_trial = true,
    temenos_climbs = 0,
    apollyon_climbs = 0,
    climb_week = 0,
    temenos_message_id = 7281,
    apollyon_message_id = 7289,
    temenos_code_obtained = false,
    apollyon_code_obtained = false,
    temenos_last_5k = '',
    apollyon_last_5k = '',
    matter_history = {},
    limbus_chest_order = {
        temenos = {
            N4 = 4,
            W4 = 3,
            E4 = 2,
            C3 = 1,
        },
        apollyon = {
            NW5 = 4,
            SW4 = 3,
            NE5 = 2,
            SE4 = 1,
        },
    },
}
local settings
local loaded_character = nil

local climbs = {}
local function load_character_settings()

    local player = windower.ffxi.get_player()

    if not player or not player.name or player.name == '' then
        return false
    end

    -- Already loaded settings for this character.
    if loaded_character == player.name then
        return true
    end

    settings = config.load(
        ('data/settings_%s.xml'):format(player.name),
        defaults
    )

    if not settings then
        return false
    end

    if not settings.temenos_last_5k or settings.temenos_last_5k == '' then
        settings.temenos_last_5k = 'C'
    end

    if not settings.apollyon_last_5k or settings.apollyon_last_5k == '' then
        settings.apollyon_last_5k = 'SE'
    end

    loaded_character = player.name

    config.save(settings)

    climbs.Temenos = tonumber(settings.temenos_climbs) or 0
    climbs.Apollyon = tonumber(settings.apollyon_climbs) or 0
    windower.add_to_chat(207,
        'LimbusMatters: Loaded settings for ' .. loaded_character
    )

    return true
end
-- Attempt immediately if character information is available.
load_character_settings()

local function get_climb_message_id(area)
    if area == 'Temenos' then
        return tonumber(settings.temenos_message_id) or 7281
    elseif area == 'Apollyon' then
        return tonumber(settings.apollyon_message_id) or 7289
    end
    return nil
end
--Chest detection window to dynamically update Message ID after an update.
local chest_check_until = 0
local MESSAGE_ID_RANGE = 5

local chest_npcs = {
    Temenos = {
        [16929362] = 'N4',
        [16929363] = 'W4',
        [16929364] = 'E4',
        [16929365] = 'C3',
    },
    Apollyon = {
        [16933563] = 'NW5',
        [16933564] = 'SW4',
        [16933565] = 'NE5',
        [16933566] = 'SE4',
    },
}
local RACE_SHARDS = {
    [1] = 10006, [2] = 10006,  -- Hume M&F:     Hope
    [3] = 10007, [4] = 10007,  -- Elvaan M&F:   Trust
    [5] = 10008, [6] = 10008,  -- Tarutaru M&F: Bravery
    [7] = 10009,               -- Mithra F:     Justice
    [8] = 10010                -- Galka M:      Mercy
}
local floor_lookup = {
    Temenos = {
        [11]=9956, [12]=9957, [13]=9958, [14]=9959,
        [21]=9963, [22]=9964, [23]=9965, [24]=9966,
        [31]=9970, [32]=9971, [33]=9972, [34]=9973,
        [41]=9977, [42]=9978, [43]=9979,
    },

    Apollyon = {
        [11]=9981, [12]=9982, [13]=9983, [14]=9984, [15]=9985,
        [21]=9986, [22]=9987, [23]=9988, [24]=9989,
        [31]=9990, [32]=9991, [33]=9992, [34]=9993, [35]=9994,
        [41]=9995, [42]=9996, [43]=9997, [44]=9998,
    },
}
local limbus_data = {
    Temenos = {
        {name = 'N-1', id = 9956},
        {name = 'N-2', id = 9957},
        {name = 'N-3', id = 9958},
        {name = 'N-4', id = 9959},

        {name = 'W-1', id = 9963},
        {name = 'W-2', id = 9964},
        {name = 'W-3', id = 9965},
        {name = 'W-4', id = 9966},

        {name = 'E-1', id = 9970},
        {name = 'E-2', id = 9971},
        {name = 'E-3', id = 9972},
        {name = 'E-4', id = 9973},

        {name = 'C-1', id = 9977},
        {name = 'C-2', id = 9978},
        {name = 'C-3', id = 9979},
        {name = 'Code', id = 10044},
    },

    Apollyon = {
        {name = 'NW1', id = 9981},
        {name = 'NW2', id = 9982},
        {name = 'NW3', id = 9983},
        {name = 'NW4', id = 9984},
        {name = 'NW5', id = 9985},

        {name = 'SW1', id = 9986},
        {name = 'SW2', id = 9987},
        {name = 'SW3', id = 9988},
        {name = 'SW4', id = 9989},

        {name = 'NE1', id = 9990},
        {name = 'NE2', id = 9991},
        {name = 'NE3', id = 9992},
        {name = 'NE4', id = 9993},
        {name = 'NE5', id = 9994},

        {name = 'SE1', id = 9995},
        {name = 'SE2', id = 9996},
        {name = 'SE3', id = 9997},
        {name = 'SE4', id = 9998},
        {name = 'Code', id = 10045},
    },
}


local check_sound = windower.addon_path .. 'data/check.wav'
local full_sound = windower.addon_path .. 'data/full.wav'
local it_dont_matter = windower.addon_path .. 'data/faa.wav'
local reset_check = false
local current_area = nil
local current_floor = nil
local last_interacted_chest = nil
local last_interacted_area = nil
local floor_flicker = true
local floors = require('lm_floors').new(limbus_data)
local receipts = require('lm_receipts').new()
local group_enabled = true
local Gauges = require('lm_gauges')
local gauges = Gauges.new()

local function bars_enabled()
    return settings and settings.gauge_trial ~= false
end

local function add_table_entry(zone, entry)
    local t = settings.limbus_chest_order[zone]
    if not t or not t[entry] then
        return false
    end
    -- Already the most recently opened chest
    if t[entry] == 1 then
        return false
    end
    local chests = {}
    for name, rank in pairs(t) do
        chests[#chests + 1] = {
            name = name,
            rank = rank,
        }
    end
    table.sort(chests, function(a, b)

        if a.name == entry then
            return true
        elseif b.name == entry then
            return false
        elseif a.rank ~= b.rank then
            return a.rank < b.rank
        else
            return a.name < b.name
        end
    end)
    for i, chest in ipairs(chests) do
        t[chest.name] = i
    end
    config.save(settings)
    return true
end

local function sync_chest_data(chestdata)
    settings.limbus_chest_order = chestdata
    config.save(settings)
    log('Chest tracking updated.')
end

local display_settings = {
    pos = {
        x = 500,
        y = 350,
    },
    text = {
        font = 'Consolas',
        size = 10,
        alpha = 255,
        red = 200,
        green = 200,
        blue = 200,
        stroke = {
            alpha = 255,
            red = 0,
            green = 0,
            blue = 0,
            width = 2,
            padding = 1
        }
    },
    bg = {
        visible = true,
        alpha = 80,
        red = 235,
        green = 0,
        blue = 200,
    },
    flags = {
        draggable = true,
    },
    padding = 3,
}

local display = texts.new('', display_settings)
display:hide()

local GREEN = '\\cs(15,235,15)'
local GRAY  = '\\cs(110,110,110)'
local AZURE = '\\cs(40,75,235)'
local SILVER = '\\cs(192,192,192)'
local MINT = '\\cs(0,223,255)'
local RESET = '\\cr'
local logo = ''
local logo_position = -5
local logo_width = 6
local logo_interval = 0.05
local last_logo_update = 0
local logo_letters = {
    'L','i','m','b','u','s',
    'M','a','t','t','e','r','s','™'
}
local logo_colors = {
    {112, 191, 255},
    {101, 255, 223},
    {181, 250, 255},
    {255, 255, 255},
    {255, 194, 232},
    {196, 181, 255},
    {112, 191, 255},
}
local function get_player_shard_id()
    local player = windower.ffxi.get_mob_by_target('me')
    if player.name == 'Targaryan' then return 10006 end
    return player and RACE_SHARDS[player.race]
end

-- Present in one of the Limbii
local function get_area(zone)
    if zone == 37 then
        return 'Temenos'
    elseif zone == 38 then
        return 'Apollyon'
    end

    return nil
end

-- Rank 1 records the last opening, including openings made with a Code.
-- Older ranks may come from the defaults if tracking started mid-rotation.
local next_after = {
    Temenos = {N4='W4', W4='E4', E4='C3', C3='N4'},
    Apollyon = {NW5='SW4', SW4='NE5', NE5='SE4', SE4='NW5'},
}
local function get_next_chest(area)
    local order = area and settings.limbus_chest_order[area:lower()]
    if not order or not next_after[area] then return end
    for chest, rank in pairs(order) do
        if tonumber(rank) == 1 then return next_after[area][chest] end
    end
end

local function get_temp_items()
    local owned = {}
    local items = windower.ffxi.get_items(3)

    if not items then
        return nil
    end

    for _, item in pairs(items) do
        if type(item) == 'table' and item.id then
            owned[item.id] = true
        end
    end

    if group_enabled and next(floors.events) then
        floors:apply_events(owned)
    end
    return owned
end

-- Throttle idle checks. Process item events and the confirmation exchange
-- immediately, even on clients with a low background frame rate.
local function poll_floors()
    if not group_enabled or not current_area then return end
    local now = os.time()
    if floors.area ~= current_area then floors:reset(current_area) end
    if now < floors.next_tick then return end
    local player = windower.ffxi.get_player()
    if not player or not player.name or player.name == '' or not settings then return end
    local was_ready = floors.status and floors.status.ready
    floors.next_tick = now + 1
    local alerts = settings.full_alert ~= false
    local finished = floors:tick(now, player, windower.ffxi.get_party(),
        current_floor, get_temp_items(), windower.send_ipc_message, alerts and settings.toggle_sound)
    local provisional, reason
    if bars_enabled() then
        provisional, reason = gauges:update(floors, now)
        if gauges.floor and not gauges.ko and not gauges.done and player.vitals and player.vitals.hp == 0 then
            gauges:sample(255, false, now)
        end
    end
    floors:advisory(provisional, reason)
    if floors.grouped then
        if not (floors.status and floors.status.ready) then
            check_icon:hide()
        elseif not was_ready then
            check_icon:show()
        end
    end
    local full = floors.full
    if full and full.notify and alerts then
        local chest = get_next_chest(current_area)
        local hint = chest and (' Recommended chest: ' .. chest .. '.') or ''
        windower.add_to_chat(207, ('[LimbusMatters] ALL DATA COMPLETE! (%d/%d)%s Go get your loot!'):format(
            full.count, full.total, hint))
        if full.chime and settings.toggle_sound then windower.play_sound(full_sound) end
    end
    if finished then
        if floors.coordinator then
            windower.add_to_chat(207, ('[LimbusMatters] %s Data %d/%d - ALL READY!'):format(
                finished.floor, finished.count, finished.total))
        end
        if settings.toggle_sound then
            if finished.chime_delay then
                local announced, id = floors.announced, finished.id
                coroutine.schedule(function()
                    if group_enabled and settings.toggle_sound and floors.announced == announced and announced[id] then
                        windower.play_sound(check_sound)
                    end
                end, finished.chime_delay)
            else
                windower.play_sound(check_sound)
            end
        end
    end
end

local function floor_item_changed(id, present)
    if not group_enabled then return end
    if floors.area ~= current_area then floors:reset(current_area) end
    if not present and id == floors.floor then gauges = Gauges.new() end
    floors:item_event(id, present)
    poll_floors()
end

local GOLD = '\\cs(255,215,0)'
local CORAL = '\\cs(255,125,110)'
local function add_floor_status(lines)
    local s = floors.status
    if not group_enabled or not s then return end
    local color = s.ready and GREEN or (#s.unknown > 0 and CORAL or GOLD)
    lines[#lines+1] = color .. ('%s Data %d/%d'):format(s.floor, s.count, s.total) .. RESET
    if s.ready then
        lines[#lines+1] = GREEN .. '  ALL READY!' .. RESET
    elseif s.provisional then
        lines[#lines+1] = GOLD .. 'Bars complete' .. RESET
        lines[#lines+1] = GOLD .. 'Data pending' .. RESET
    elseif s.count == s.total then
        lines[#lines+1] = SILVER .. 'Confirming...' .. RESET
    else
        -- Keep the small-client HUD compact. //lm status lists everyone.
        local limit = (#s.missing > 0 and #s.unknown > 0) and 1 or 3
        local function add_names(label, names, tint)
            if #names == 0 then return end
            if #names > limit then
                lines[#lines+1] = tint .. label .. ': ' .. #names .. RESET
            else
                lines[#lines+1] = tint .. label .. ':' .. RESET
                for _, name in ipairs(names) do
                    lines[#lines+1] = tint .. ' ' .. name .. RESET
                end
            end
        end
        add_names('Missing', s.missing, GOLD)
        add_names('Unknown', s.unknown, CORAL)
    end
end

local function full_count(s)
    return ('Full Data: %d/%d'):format(s.count, s.total)
end

local function add_full_status(lines, chest)
    local s = floors.full
    if not group_enabled or not s then return end
    local color = s.ready and GREEN or (#s.unknown > 0 and CORAL or GOLD)
    lines[#lines+1] = color .. full_count(s) .. RESET
    if s.ready then
        if chest then lines[#lines+1] = GREEN .. '  Chest: ' .. chest .. RESET end
    elseif s.count == s.total then
        lines[#lines+1] = SILVER .. 'Confirming...' .. RESET
    elseif #s.unknown > 0 then
        local who = #s.unknown == 1 and s.unknown[1] or tostring(#s.unknown)
        lines[#lines+1] = CORAL .. 'Unknown: ' .. who .. RESET
    elseif #s.missing == 1 then
        local entry = s.missing[1]
        local labels = floors:missing_labels(entry)
        local detail = labels[1] .. (#labels > 1 and (' +' .. (#labels-1)) or '')
        lines[#lines+1] = GOLD .. 'Missing:' .. RESET
        lines[#lines+1] = GOLD .. entry.name .. ' (' .. detail .. ')' .. RESET
    end
end

local function log_collection(details)
    local s = floors.full
    if not s then return end
    local chest = s.ready and get_next_chest(current_area)
    local hint = chest and (' - Recommended chest: ' .. chest) or ''
    if not s.ready and s.count == s.total then hint = ' - Confirming...' end
    log(full_count(s) .. hint)
    if #s.unknown > 0 then log('Full Data unknown: ' .. table.concat(s.unknown, ', ')) end
    if details or #s.missing <= 2 then
        for _, entry in ipairs(s.missing) do
            log(entry.name .. ' missing: ' .. table.concat(floors:missing_labels(entry), ', '))
        end
    else
        log('Use //lm full to list all missing floors by character.')
    end
end

local function update_logo()

    local parts = {}

    for i, letter in ipairs(logo_letters) do

        local position = (logo_position - i) / logo_width
        local r, g, b = unpack(logo_colors[1])

        if position >= -1 and position <= 1 then

            local gradient = (position + 1) / 2
            local index = gradient * (#logo_colors - 1) + 1

            local lower = math.floor(index)
            local upper = math.min(lower + 1, #logo_colors)
            local blend = index - lower

            local c1 = logo_colors[lower]
            local c2 = logo_colors[upper]

            r = math.floor(c1[1] + (c2[1] - c1[1]) * blend)
            g = math.floor(c1[2] + (c2[2] - c1[2]) * blend)
            b = math.floor(c1[3] + (c2[3] - c1[3]) * blend)
        end

        parts[#parts + 1] = string.format(
            '\\cs(%d,%d,%d)%s', r, g, b, letter
        )
    end

    logo = table.concat(parts) .. RESET

    logo_position = logo_position + 0.4

    if logo_position > #logo_letters + logo_width then
        logo_position = -logo_width
    end
end

local function build_display(area)

    if not area or not limbus_data[area] then
        return ''
    end

    local lines = {
        '  ' .. logo,
        ' ' .. area:upper() .. ' DATA',
        '  Climbs: ' .. (climbs[area] or 0) .. '/5'
    }
    local column_names = area == 'Temenos' and {'N', 'W', 'E', 'C'} or {'NW', 'SW', 'NE', 'SE'}
    local COLUMN_WIDTH, COLUMN_GAP = 3, ' '
    local owned = get_temp_items() or {}
    local code_id = area == 'Temenos' and 10044 or 10045
    local columns = {}

    for _, name in ipairs(column_names) do
        columns[name] = {}
    end

    for _, floor in ipairs(limbus_data[area]) do

        local column = area == 'Temenos' and floor.name:match('^([NWEC])') or floor.name:match('^(%a%a)')

        if column and columns[column] then
            table.insert(columns[column], floor)
        end
    end

    local max_rows = 0

    for _, name in ipairs(column_names) do
        max_rows = math.max(max_rows, #columns[name])
    end

    local last_5k_column = settings[area:lower() .. '_last_5k']
    local gold_indicators = {}

    for _, name in ipairs(column_names) do
        gold_indicators[#gold_indicators + 1] = name == last_5k_column and ' ▼ ' or '   '
    end

    lines[#lines + 1] = '\\cs(255,215,0)' .. table.concat(gold_indicators, COLUMN_GAP) .. RESET

    for row = 1, max_rows do

        local parts = {}

        for _, name in ipairs(column_names) do

            local floor = columns[name][row]
            local is_code_slot = (area == 'Temenos' and name == 'C' and row == 4) or (area == 'Apollyon' and name == 'SE' and row == 5)

            if is_code_slot then

                local code_obtained = (area == 'Temenos' and settings.temenos_code_obtained == true) or (area == 'Apollyon' and settings.apollyon_code_obtained == true)
                local code_text = ''

                if owned[code_id] then
                    code_text = GREEN .. 'Code' .. RESET
                elseif not code_obtained then
                    code_text = GRAY .. 'Code' .. RESET
                end

                if code_text == '' then
                    code_text = string.rep(' ', math.max(COLUMN_WIDTH, 4))
                end

                parts[#parts + 1] = code_text

            elseif floor then

                local color = GRAY
                if group_enabled and (floors.grouped or not floors.me) then
                    local state = floors.grid[floor.id]
                    if state == 'ready' and owned[floor.id] then color = GREEN
                    elseif state == 'pending' then color = GOLD end
                elseif owned[floor.id] then
                    color = GREEN
                end

                if (floors.override or current_floor) == floor.id and not floor_flicker then
                    color = SILVER
                end

                local padded_name = string.format('%-' .. COLUMN_WIDTH .. 's', floor.name)

                parts[#parts + 1] = color .. padded_name .. RESET

            else
                parts[#parts + 1] = string.rep(' ', COLUMN_WIDTH)
            end
        end

        lines[#lines + 1] = table.concat(parts, COLUMN_GAP)
    end

    local next_chest = get_next_chest(area)
    local next_column = next_chest and (area == 'Temenos' and next_chest:match('^([NWEC])') or next_chest:match('^(%a%a)'))
    local silver_indicators = {}

    for _, name in ipairs(column_names) do
        silver_indicators[#silver_indicators + 1] = name == next_column and ' ▲ ' or '   '
    end

    lines[#lines + 1] = '\\cs(192,192,192)' .. table.concat(silver_indicators, COLUMN_GAP) .. RESET

    add_floor_status(lines)
    add_full_status(lines, next_chest)
    return table.concat(lines, '\n  ')
end

local function update_display()
    if not current_area then
        display:hide()
        return
    end

    display:text(build_display(current_area))
    display:show()
end

local flicker_running = false

local function start_floor_flicker()

    if flicker_running then return end
    flicker_running = true

    local function tick()
        if not flicker_running then return end

        if current_area and (floors.override or current_floor) then
            floor_flicker = not floor_flicker
            update_display()
        end

        coroutine.schedule(tick, 0.5)
    end

    coroutine.schedule(tick, 0.5)
end

local has_socket, socket = pcall(require, 'socket')
local sample_time = has_socket and socket.gettime or os.time
local function alive()
    local p = windower.ffxi.get_player()
    return p and p.name == floors.me and p.vitals and (p.vitals.hp or 0) > 0
end

local function watch_bar(active, raw, injected, blocked)
    if not bars_enabled() or not group_enabled or not floors.grouped or injected or blocked then return end
    local tracker = gauges
    if not active or active ~= floors.floor or not tracker:matches(floors) then return end
    if type(raw) ~= 'string' or #raw < 121 then return end
    local kind = raw:byte(37)
    local value = (kind == 2 or kind == 3) and raw:byte(61) or 255
    local token = tracker:sample(value, alive(), sample_time())
    if not token then return end
    coroutine.schedule(function()
        if not bars_enabled() or not group_enabled or gauges ~= tracker or not tracker:matches(floors) then
            return
        end
        local now = os.time()
        if not tracker:finish(token, alive(), now) then return end
        local msg = tracker:message(floors)
        if not msg then return end
        tracker:receive(floors, msg, now)
        windower.send_ipc_message(msg)
        floors.next_tick = 0
        poll_floors()
        coroutine.schedule(function()
            if bars_enabled() and group_enabled and gauges == tracker and tracker:matches(floors)
                and tracker:message(floors) == msg then
                windower.send_ipc_message(msg)
            end
        end, 1)
    end, 0.5)
end

-- Observe the original event before any chat formatting. Keep the
-- existing receipt, inventory and group confirmation paths independent.
windower.register_event('incoming chunk', function(kind, raw, _, injected, blocked)
    if not current_area then return end
    local active = floors.override or current_floor or (floors.can_infer and floors.floor)
    if kind == 0x075 then
        watch_bar(active, raw, injected, blocked)
        return
    end
    if not group_enabled or injected or not floors.grouped or floors.area ~= current_area or not active then return end
    if blocked or (kind ~= 0x02A and kind ~= 0x01F and kind ~= 0x020) then return end
    local id = receipts:inspect(kind, raw, current_area, floors.zone, active,
        packets, windower.ffxi.get_player)
    if not id or floors.retired[id] or floors.early[id] or floors.received[id] or floors.acquired[id] then return end
    floors:item_event(id, true, 'assignment')
    poll_floors()
    update_display()
end)

-- Read only the original local receipt. Never match a modified chat line,
-- another floor, a Code or another character's report. With no match the
-- normal item events and temporary inventory remain authoritative.
windower.register_event('incoming text', function(original, _, mode, _, blocked)
    if not current_area then return end
    if not group_enabled or not floors.grouped or blocked or type(original) ~= 'string'
        or not original:find('Obtained temporary item:', 1, true) then return end
    local channel = type(mode) == 'number' and mode % 256
    if not channel or channel <= 15 or (channel >= 211 and channel <= 222) then return end
    local id = floors.override or current_floor or (floors.can_infer and floors.floor)
    if not id or floors.area ~= current_area or floors.retired[id] or floors.received[id] then return end
    local line = original:strip_colors():match('^%s*(.-)%s*$')
    if line ~= floors.zone.receipts[id] then return end
    floors:item_event(id, true, 'receipt')
    poll_floors()
    update_display()
end)

local function record_last_5k(area, chest)
    if not area or not chest then return end

    local column = area == 'Temenos' and chest:match('^([NWEC])') or chest:match('^(%a%a)')
    if not column then return end

    settings[area:lower() .. '_last_5k'] = column
    config.save(settings)
    update_display()
end

local info = windower.ffxi.get_info()
if info then
    current_area = get_area(info.zone)
end

local JST_OFFSET = 9 * 60 * 60
local WEEK_SECONDS = 7 * 24 * 60 * 60

local function get_climb_week()
    local now = os.time()
    local jst_now = now + JST_OFFSET
    local monday_offset = 4 * 24 * 60 * 60
    local week_start = math.floor((jst_now - monday_offset) / WEEK_SECONDS) * WEEK_SECONDS + monday_offset
    return week_start - JST_OFFSET
end

local MATTER_IDS = {
    Temenos = 9999,
    Apollyon = 10000,
}

local function get_item_count(area, shard)
    local item_id
    if shard then item_id = shard else item_id = MATTER_IDS[area] end -- if we have a second argument we want to count shards otherwise count matters

        if not item_id then
            return 0
        end

        local total = 0

        for bag = 0, 16 do

            if bag ~= 3 then

                local items = windower.ffxi.get_items(bag)

                if items then
                    for index, item in pairs(items) do

                        if type(item) == 'table'
                            and item.id == item_id then

                            total = total + (tonumber(item.count) or 0)
                        end
                    end
                end
            end
        end

    return total
end

local function record_matter(area, count)
    if not MATTER_IDS[area] then
        return
    end
    count = tonumber(count) or 0

    if count <= 0 then
        return
    end

    local week = os.date('!%Y-%m-%d', get_climb_week() + 9 * 3600)

    settings.matter_history = settings.matter_history or {}

    local history = settings.matter_history

    if not history[week] then
        history[week] = {
            temenos = 0,
            apollyon = 0,
            temenos_climbs = 0,
            apollyon_climbs = 0,
        }
    end

    local key = area:lower()

    history[week][key] =
        (tonumber(history[week][key]) or 0) + count
    history[week][key .. '_climbs'] = climbs[area] or 0
    config.save(settings)

    windower.add_to_chat(207,
        (area == 'Temenos' and 'Alabaster' or 'Murky') ..
        ' Matter weekly total: ' ..
        history[week][key] .. '/' .. history[week][key .. '_climbs'] ..
        ' \nTotal held: ' .. get_item_count(area)
    )
end

local function show_matter_history()

    local history = settings.matter_history or {}
    local weeks = {}

    for week in pairs(history) do
        weeks[#weeks + 1] = week
    end

    if #weeks == 0 then
        windower.add_to_chat(207, 'No Matter history recorded yet.')
        return
    end

    table.sort(weeks)

    windower.add_to_chat(207, ' \n            Matters\n------------------------------------')
    windower.add_to_chat(207, 'Week            Temenos   Apollyon')
    windower.add_to_chat(207, '------------------------------------')

    for _, week in ipairs(weeks) do

        local entry = history[week]

        local temenos = (tonumber(entry.temenos) or 0) .. '/' ..
            (tonumber(entry.temenos_climbs) or '5')

        local apollyon = (tonumber(entry.apollyon) or 0) .. '/' ..
            (tonumber(entry.apollyon_climbs) or '5')

        windower.add_to_chat(207,
            string.format(
                '%-14s  %-11s %s',
                tostring(week),
                temenos,
                apollyon
            )
        )
    end
    local alabaster = get_item_count('Temenos')
    local murky = get_item_count('Apollyon')

    windower.add_to_chat(207,
        string.format(
            ' \nTotal:\n-----------\n Alabaster: %d \n Murky: %d',
            alabaster,
            murky
        )
    )
end

local function show_matter_count()

    local alabaster = get_item_count('Temenos')
    local murky = get_item_count('Apollyon')

    windower.add_to_chat(207,
        string.format(
            '  Matters\n-----------\n Alabaster: %d \n Murky: %d',
            alabaster,
            murky
        )
    )
end


local function check_weekly_reset()

    local current_week = get_climb_week()

    if tonumber(settings.climb_week) ~= current_week then

        -- Reset weekly climb counts
        climbs.Temenos = 0
        climbs.Apollyon = 0

        settings.temenos_climbs = 0
        settings.apollyon_climbs = 0

        -- Reset weekly Code acquisition
        settings.temenos_code_obtained = false
        settings.apollyon_code_obtained = false

        settings.climb_week = current_week

        config.save(settings)

        return true
    end

    return false
end

local function begin_chest_check()

    chest_check_until = os.time() + 5

    local area, chest = current_area, last_interacted_chest

    if not area then return end
    local shard_id = get_player_shard_id()
    local matter_before, shards_before = get_item_count(area), get_item_count(nil,shard_id)

    coroutine.schedule(function()

        if current_area ~= area then return end

        local matter_after, shards_after = get_item_count(area), get_item_count(nil,shard_id)

        if matter_before and matter_after then
            if matter_after > matter_before then
                record_matter(area, matter_after - matter_before)
            else
                log('No matter...')
                if settings.toggle_sound then
                    windower.play_sound(it_dont_matter)
                end
            end
        end

        if shards_before and shards_after and shards_after - shards_before >= 2 and chest then
            record_last_5k(area, chest)
        end

    end, 6)
end

windower.register_event('add item', function(bag, index, id, count)

    if not current_area or bag ~= 3 then -- If not in one of the Limbii AND dealing with Temp. Item skip processing
        return
    end
    
    local is_floor_data = id >= 9956 and id <= 9998
    local is_code = id == 10044 or id == 10045

    if not is_floor_data and not is_code then
        return
    end

    -- Record Code acquisition for this week
    if is_code then
        if id == 10044 then
            settings.temenos_code_obtained = true

        elseif id == 10045 then
            settings.apollyon_code_obtained = true
        end

        config.save(settings)

        update_display()
        return
    end

    floor_item_changed(id, true)
    update_display()
    if group_enabled and (floors.grouped or not floors.me) then return end
    if reset_check and current_floor then
        reset_check = false

        if settings.toggle_sound then
            windower.play_sound(check_sound)
        end

        check_icon:show()

        windower.add_to_chat(207, 'Data received.')
    end
end)

windower.register_event('remove item', function(bag, index, id, count)

    if not current_area or bag ~= 3 then -- If not in one of the Limbii AND dealing with Temp. Item skip processing
        return
    end

    if (id >= 9956 and id <= 9998) or id == 10044 or id == 10045 then
        floor_item_changed(id, false)
        update_display()
    end
end)

windower.register_event('outgoing chunk', function(id, data, modified, injected, blocked)
    if not current_area or blocked then
        return
    end

    if id == 0x05C then
        local packet = packets.parse('outgoing', modified or data)
        local floor_code = packet and packet["_unknown1"]
        if floor_code then
            gauges = Gauges.new()
            floors:warp()
            if floor_code == 1 then
                current_floor = nil
            else
                current_floor = floor_lookup[current_area][floor_code]
            end
            update_display()
        end
        reset_check = true
        check_icon:hide()
    end
end)

windower.register_event('outgoing chunk', function(id, data, modified, injected, blocked)
    if id ~= 0x01A or not current_area or blocked then
        return
    end
    local p = packets.parse('outgoing', modified or data)
    if not p then
        return
    end
    local target = tonumber(p['Target'])
    if target then
        local chest = chest_npcs[current_area] and chest_npcs[current_area][target]
        if chest then
            last_interacted_chest = chest
            last_interacted_area = current_area
            reset_check = true
            check_icon:hide()
            begin_chest_check()
        end
    end
end)

windower.register_event('outgoing chunk', function(id, data, modified, injected, blocked)
    if id ~= 0x05B or not current_area or blocked then
        return
    end
    local p = packets.parse('outgoing', modified or data)
    if not p or p['Automated Message'] ~= true then
        return
    end
    local target = tonumber(p['Target'])
    local tower = chest_npcs[current_area] and chest_npcs[current_area][target]
    if not tower then
        return
    end
    local zone = current_area:lower()
    if add_table_entry(zone, tower) then
        update_display()
        windower.add_to_chat(207, 'Limbus chest order updated: ' .. tower)
    end
end)

windower.register_event('incoming chunk', function(id, data, modified, injected, blocked)

    if id ~= 0x02A or not current_area or blocked then
        return
    end

    local packet = packets.parse('incoming', modified or data)

    if not packet then
        return
    end

    local msg_id = tonumber(packet['Message ID'])
    local remaining = tonumber(packet['Param 1'])
    local window_active = os.time() <= chest_check_until

    if not msg_id or not remaining then return end

    if remaining == 5000 and window_active and last_interacted_chest and last_interacted_area == current_area then
        record_last_5k(current_area, last_interacted_chest)
        return
    end

    -- Server reports 0-4 remaining climbs
    if remaining < 0 or remaining > 4 or remaining ~= math.floor(remaining) then
        return
    end

    local expected_id = get_climb_message_id(current_area)

    if not expected_id then
        return
    end

    local setting_key = current_area == 'Temenos' and 'temenos_message_id' or 'apollyon_message_id'
    local new_climbs = 5 - remaining
    -- If its our known MSG ID process them shitz.
    if msg_id == expected_id then
        check_weekly_reset()
        if new_climbs > (climbs[current_area] or 0) then floors:climb_confirmed() end
        climbs[current_area] = new_climbs
        settings[current_area == 'Temenos' and 'temenos_climbs' or 'apollyon_climbs'] = new_climbs
        settings.climb_week = get_climb_week()

        -- Preserve weekly climb count for Matter history.
        local week = os.date('!%Y-%m-%d', settings.climb_week + 9 * 3600)

        settings.matter_history = settings.matter_history or {}
        settings.matter_history[week] = settings.matter_history[week] or {
            temenos = 0,
            apollyon = 0,
        }

        settings.matter_history[week][current_area:lower() .. '_climbs'] = new_climbs

        config.save(settings)
        update_display()
        windower.add_to_chat(207,current_area .. ' climbs: ' ..new_climbs .. '/5')
        return
    end

    -- If the MSG ID has been changed after monthly update.
    if not window_active then
        return
    end

    if math.abs(msg_id - expected_id) > MESSAGE_ID_RANGE then
        return
    end

    check_weekly_reset()

    -- If it passes our checks and we have the new MSG ID update the MSG ID and save it to xml.
    windower.add_to_chat(207,'LimbusMatters: ' .. current_area ..' Message ID changed: ' ..expected_id .. ' -> ' .. msg_id)

    settings[setting_key] = msg_id
    if new_climbs > (climbs[current_area] or 0) then floors:climb_confirmed() end
    climbs[current_area] = new_climbs
    settings[current_area == 'Temenos' and 'temenos_climbs' or 'apollyon_climbs'] = new_climbs
    settings.climb_week = get_climb_week()

    config.save(settings)
    update_display()

    windower.add_to_chat(207,current_area .. ' climbs: ' ..new_climbs .. '/5')
end)

-- Sleep outside of Limbii.
local time_change_event = nil
local status_change_event = nil
local logo_event = nil

local function register_limbus_events()
    receipts:prepare(current_area)

    if not time_change_event then
        time_change_event = windower.register_event('time change', function()
            if check_weekly_reset() then
                update_display()
            end
        end)
    end

    if not status_change_event then
        status_change_event = windower.register_event('status change', function(new, old)
            if new == 1 then
                check_icon:pos(
                    check_settings.ui_x_res / 150,
                    check_settings.ui_y_res / 10.35
                )
            else
                check_icon:pos(
                    check_settings.ui_x_res / 150,
                    check_settings.ui_y_res / 18
                )
            end
        end)
    end

    if not logo_event then

        logo_position = -logo_width
        last_logo_update = os.clock()
        update_logo()

        logo_event = windower.register_event('prerender', function()

            local now = os.clock()

            poll_floors()
            if now - last_logo_update >= logo_interval then
                last_logo_update = now
                update_logo()
                update_display()
            end
        end)
    end
end

local function unregister_limbus_events()

    if time_change_event then
        windower.unregister_event(time_change_event)
        time_change_event = nil
    end

    if status_change_event then
        windower.unregister_event(status_change_event)
        status_change_event = nil
    end

    if logo_event then
        windower.unregister_event(logo_event)
        logo_event = nil
    end
end

windower.register_event('time change', function()

    if loaded_character then return end

    if load_character_settings() then

        local info = windower.ffxi.get_info()
        current_area = info and get_area(info.zone) or nil

        if current_area then
            register_limbus_events()
        else
            unregister_limbus_events()
        end
    end
end)

windower.register_event('time change', function()

    if loaded_character then return end

    if load_character_settings() then

        local info = windower.ffxi.get_info()
        current_area = info and get_area(info.zone) or nil

        if current_area then
            register_limbus_events()
        else
            unregister_limbus_events()
        end
    end
end)

windower.register_event('zone change', function(new_id, old_id)
    current_area = get_area(new_id)
    floors:reset(current_area)
    current_floor = nil
    if current_area then
        register_limbus_events()
        reset_check = true
        check_icon:hide()
        update_display()
        start_floor_flicker()
    else
        unregister_limbus_events()
        reset_check = false
        check_icon:hide()
        display:hide()
    end
end)

local function reseed_random()
    local player = windower.ffxi.get_player()
    math.randomseed(os.time() + (player and player.id or 0))
end

reseed_random()
math.random()
math.random()
math.random()

windower.register_event('login', function()

    if not load_character_settings() then
        return
    end

    local info = windower.ffxi.get_info()

    current_area = info and get_area(info.zone) or nil
    floors:reset(current_area)
    current_floor = nil

    if current_area then
        register_limbus_events()
    else
        unregister_limbus_events()
    end
    reseed_random()
    math.random()
    math.random()
    math.random()
end)

local function random_message()
    local numero = math.random(1,100)
    if numero < 20 then
        log('Did you know ?')
        windower.add_to_chat(207,'You can open the same chest you last opened if you got 5K from it without upsettings your chest order tracking since repeat opens are ignored by tracking.')
    elseif numero < 40 then
        log('Did you know ?')
        windower.add_to_chat(207,'The silver indicator points to the next chest to open as per tracking; The gold indicator points to the last chest to yield 5k.')
    elseif numero < 60 then
        log('Did you know ?')
        windower.add_to_chat(207,'You can display your Matter history and count any time with "//lm matter" ')
    elseif numero <= 80 then
        log('Did you know ?')
        windower.add_to_chat(207,'If you can see "Code" on your Data display it indicates you have not opened a chest with the Code that was picked up that week; 2 codes may be used in a single week if one was carried over from a previous week.')
    elseif numero <= 100 then
        log('Did you know ?')
        windower.add_to_chat(207,'You can synchronize all characters\' chest tracking with a single //lm sync command from the character you want all others to copy.')
    end
end
windower.register_event('load', function()
    _Animationator.start_splash()
    local info = windower.ffxi.get_info()
    current_area = info and get_area(info.zone) or nil
    if current_area then
        register_limbus_events()
        check_weekly_reset()
        update_display()
        start_floor_flicker()
    else
        unregister_limbus_events()
    end
    if load_character_settings() then
        coroutine.schedule(function()
            show_matter_history()
        end,7)
        coroutine.schedule(function()
            random_message()
        end,10)
    end
end)

windower.register_event('ipc message', function(msg)
    local handled, urgent
    if bars_enabled() then
        handled, urgent = gauges:receive(floors, msg, os.time())
    end
    if handled then
        if urgent then floors.next_tick = 0 end
        return
    end
    handled, urgent = floors:receive(msg, os.time())
    if handled then
        if urgent then poll_floors() end
        return
    end
    local args = msg:split(' ')
    local cmd = args[1]
    args:remove(1)
    if cmd == 'sync_limbus_chests' then
        local chestdata = args[1]
        if chestdata then
            local success, chest_table = pcall(function()
                return loadstring('return '..chestdata)()
            end)
            if success and type(chest_table) == 'table' then
                sync_chest_data(chest_table)
                coroutine.schedule(update_display, 1)
            end
        end
    end
end)

windower.register_event('addon command', function(...)
    local args = {...}
    local cmd = (args[1] or 'status'):lower()
    if cmd == 'bars' or cmd == 'trial' then
        if not settings then return log('Please log in first.') end
        if args[2] then
            if args[2] ~= 'on' and args[2] ~= 'off' then return log('Use //lm bars on or //lm bars off.') end
            local enable = args[2] == 'on'
            if enable ~= bars_enabled() then
                settings.gauge_trial = enable
                config.save(settings)
                gauges = Gauges.new()
                floors:clear_advisories()
                floors.next_tick = 0
                if current_area then update_display() end
            end
        end
        log('Bar advisory: ' .. (bars_enabled() and 'ON' or 'OFF') .. '.')
    elseif cmd == 'full' and args[2] then
        if args[2] ~= 'on' and args[2] ~= 'off' then return log('Use //lm full on or //lm full off.') end
        if not settings then return log('Please log in first.') end
        settings.full_alert = args[2] == 'on'
        config.save(settings)
        log('Full Data chat and sound: ' .. args[2]:upper() .. '. HUD unchanged.')
    elseif cmd == 'status' or cmd == 'full' then
        if not group_enabled then return log('Group floor tracking is OFF. Use //lm group on to enable it.') end
        if not current_area then return log('Group floor tracking is active in Temenos and Apollyon.') end
        poll_floors()
        log_collection(cmd == 'full')
        if cmd == 'full' then
            if not floors.full then log('No group collection active.') end
            return
        end
        local s = floors.status
        if not s then
            log('No group floor active. Use //lm floor SE2 (or the current floor) after a mid-floor reload.')
            return
        end
        log(('%s Data %d/%d%s'):format(s.floor, s.count, s.total,
            s.ready and ' - ALL READY!' or (s.count == s.total and ' - Confirming...' or '')))
        if s.provisional then log('Bars complete. Waiting for individual Data confirmations.') end
        for _, row in ipairs({{'Missing', s.missing}, {'Unknown', s.unknown}}) do
            if #row[2] > 0 then log(row[1] .. ': ' .. table.concat(row[2], ', ')) end
        end
    elseif cmd == 'floor' then
        if not group_enabled then return log('Use //lm group on to enable group floor tracking.') end
        poll_floors()
        if floors:select_floor(args[2] or '') then
            gauges = Gauges.new()
            poll_floors()
            update_display()
        else
            log('Use a floor in your current area, e.g. //lm floor SE2')
        end
    elseif cmd == 'regroup' then
        gauges = Gauges.new()
        floors:regroup()
        if group_enabled and current_area then
            check_icon:hide()
            poll_floors()
            update_display()
        end
        log('Rechecking the current party/alliance.')
    elseif cmd == 'group' then
        if (args[2] == 'on' or args[2] == 'off') and group_enabled ~= (args[2] == 'on') then
            group_enabled = args[2] == 'on'
            floors:reset(current_area)
            check_icon:hide()
            update_display()
        end
        log('Group floor tracking: ' .. (group_enabled and 'ON' or 'OFF'))
    elseif cmd:contains('sync') then
        local chestdata = T(settings.limbus_chest_order):tovstring()
        chestdata = chestdata:gsub('%s+', '')
        windower.send_ipc_message('sync_limbus_chests '..chestdata)
        log('Chest tracking replicated across all other characters to match this character for both Limbii.')
    elseif cmd == 'r' then 
        windower.send_command('lua r LimbusMatters')
    elseif cmd:contains('matter') or cmd == 'history' then
        show_matter_history()
    elseif cmd:contains('sound') or cmd == 'ts' then
        settings.toggle_sound = not settings.toggle_sound
        config.save(settings)
        if settings.toggle_sound then log('Sound ON.') else log('Sound OFF.') end
    end
end)