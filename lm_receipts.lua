-- Passive local evidence only. No packet is sent, modified or suppressed.
local Receipts = {}
Receipts.__index = Receipts

local zones = {Temenos=37, Apollyon=38}
-- Exact English zone-dialog template, including the item placeholder.
local template = '\31yObtained temporary item: \1\5#\130\128\128\128.\1271\0\7'

local function resolve(zone)
    local dialog = require('dialog')
    local file = assert(dialog.open_dat_by_zone_id(zone, 'english'))
    local ok, data = pcall(file.read, file, '*a')
    file:close()
    if not ok or not data then return end
    local entry = dialog.encode_string(template)
    local ids = dialog.get_ids_matching_entry(data, entry)
    if #ids == 1 and ids[1] > 0 and ids[1] < 0x4000
        and dialog.get_entry(data, ids[1]) == entry then
        return ids[1]
    end
end

function Receipts.new()
    return setmetatable({messages={}}, Receipts)
end

-- Resolve once per area per load. A missing/unrecognized table disables the
-- dialog shortcut, leaving inventory assignments, add-item and chat intact.
function Receipts:prepare(area)
    if zones[area] and self.messages[area] == nil then
        local ok, id = pcall(resolve, zones[area])
        self.messages[area] = ok and id or false
    end
    return self.messages[area]
end

local sizes = {[0x01F]=0x10, [0x020]=0x2C, [0x02A]=0x20}

-- Only an original, positive local assignment or an exact local zone
-- receipt can vote.
function Receipts:inspect(kind, raw, area, zone, active, api, get_player)
    local size = sizes[kind]
    if not size or type(raw) ~= 'string' or #raw < size or not zone or not zone.index[active] then return end
    local inventory = kind == 0x01F or kind == 0x020
    if inventory and raw:byte(kind == 0x01F and 11 or 15) ~= 3 then return end
    local ok, packet = pcall(api.parse, 'incoming', raw)
    if not ok or not packet or packet._id ~= kind or not packet._size
        or packet._size < size or packet._size > #raw then return end
    if inventory then
        local slot = packet.Index
        if packet.Bag ~= 3 or packet.Item ~= active or packet.Count ~= 1
            or not slot or slot < 1 or slot > 80 then return end
        return active
    end

    local msg = tonumber(packet['Message ID'])
    if not msg or msg % 0x4000 ~= self.messages[area] or packet['Param 1'] ~= active then return end
    for i=2,4 do
        if packet['Param '..i] == active then return end
    end
    local me = get_player()
    local target = tonumber(packet.Player)
    if not me or not target or target == 0 or target ~= me.id then return end
    if me.index and packet['Player Index'] ~= me.index then return end
    return active
end

return Receipts
