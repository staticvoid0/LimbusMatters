-- Local Windower clients only. Every client counts the same party/alliance,
-- including members without a heartbeat. The leader coordinates the check.
local Floors = {}
Floors.__index = Floors

local HEARTBEAT, TIMEOUT = 2, 6
local PREFIX = 'lm_floor_v2 '
-- A shared pattern keeps independently scheduled clients in order, with
-- enough room between attacks to hear each short chime.
local chime_gaps = {0.41, 0.28, 0.64, 0.34, 0.51, 0.29, 0.38, 0.59, 0.27, 0.45, 0.32, 0.56}
local towers = {N='north', W='west', E='east', C='central'}
local function receipt(area, label)
    local wing, level = label:match('^(%u+)(%d+)$')
    if area == 'Temenos' and towers[wing] then
        return ('Obtained temporary item: Temenos %s tower F%s data.'):format(towers[wing], level)
    elseif area == 'Apollyon' and wing then
        return ('Obtained temporary item: Apollyon %s #%s data.'):format(wing, level)
    end
end

local function sorted(map)
    local names = {}
    for name in pairs(map) do names[#names+1] = name end
    table.sort(names)
    return names
end

function Floors.new(data)
    local self = setmetatable({zones = {}, serial = 0}, Floors)
    for area, entries in pairs(data) do
        local zone = {ids = {}, index = {}, label = {}, receipts = {}}
        for _, entry in ipairs(entries) do
            if entry.name ~= 'Code' then
                zone.ids[#zone.ids+1] = entry.id
                zone.index[entry.id] = #zone.ids
                zone.label[entry.id] = entry.name:gsub('%-', '')
                zone.receipts[entry.id] = receipt(area, zone.label[entry.id])
            end
        end
        self.zones[area] = zone
    end
    self:reset()
    return self
end

function Floors:cancel_check()
    self.round, self.reply, self.voted, self.bell, self.release = nil, nil, nil, nil, nil
end

function Floors:reset(area)
    self.area, self.zone = area, self.zones[area]
    self.me, self.floor, self.override = nil, nil, nil
    self.team, self.can_infer = nil, true
    self.members, self.peers, self.announced = {}, {}, {}
    self.grid, self.pending = {}, {}
    self.last, self.status, self.events = nil, nil, {}
    self.retired = {}
    self.acquired, self.received, self.early = {}, {}, {}
    self.full, self.full_check, self.full_armed, self.full_played = nil, {}, false, false
    self:cancel_check()
    self.next_send, self.next_tick, self.grouped = 0, 0, false
end

-- Keep departed members until an explicit regroup or zone change. A dropped
-- client should never turn a 12/13 run into a successful 12/12.
function Floors:regroup()
    self.members, self.peers = {}, {}
    self.grid, self.pending = {}, {}
    self.last, self.status = nil, nil
    self.full, self.full_check = nil, {}
    self:cancel_check()
    self.next_tick = 0
end

function Floors:select_floor(label)
    if not self.zone then return false end
    for id, name in pairs(self.zone.label) do
        if name == label:upper():gsub('%-', '') then
            self:cancel_check()
            self.override, self.next_tick = id, 0
            return true
        end
    end
    return false
end

function Floors:warp()
    -- Keep a partially confirmed floor even without a bar hint. A floor
    -- merely passed through with no Data must not arm an old-item alert.
    -- 'watch' stays gray until every report is positive.
    local s = self.status
    if s and s.count > 0 and not s.ready and not self.pending[s.id] and not self.announced[s.id]
        and not self.retired[s.id] then
        self.pending[s.id] = 'watch'
    end
    -- A known warp to the lobby must not inherit a peer's old floor.
    self.can_infer = false
    self.retired = {}
    -- Invalidate an old query token. Keep votes, releases and pending floors.
    self.round = nil
    self.override, self.status, self.next_tick = nil, nil, 0
end

-- Local evidence survives a slow inventory and same-zone warps. Retire
-- each pending change on agreement, an opposite event or a confirmed climb.
function Floors:item_event(id, present, source)
    if not self.zone or not self.zone.index[id] then return end
    if source == 'assignment' then
        self.early[id] = true
    elseif source == 'receipt' then
        self.received[id] = true
    else
        -- Ignore a trailing receipt after removal until an actual gain or warp.
        self.retired[id] = not present or nil
        self.acquired[id] = present or nil
    end
    self.events[id] = {present=present}
    self.next_tick = 0
    if not present then
        self.full_check = {}
        self.received[id], self.early[id] = nil, nil
        self.announced[id], self.grid[id], self.pending[id] = nil, nil, nil
        if self.round and self.round.id == id then self.round = nil end
        for _, key in ipairs({'reply','voted','bell','release'}) do
            if self[key] and self[key].id == id then self[key] = nil end
        end
    end
end

function Floors:climb_confirmed()
    self.pending, self.grid = {}, {}
    -- Do not erase real inventory. Only discard overlays for rewards
    -- not yet seen in the bag. A removal still beats a stale positive read.
    for id, event in pairs(self.events) do
        if event.present then
            self.retired[id] = true
            self.events[id], self.received[id], self.early[id] = nil, nil, nil
            self.acquired[id], self.announced[id] = nil, nil
        end
    end
    self:cancel_check()
    self.full_check, self.next_tick = {}, 0
end

function Floors:apply_events(owned)
    for id, event in pairs(self.events) do
        if (owned[id] == true) == event.present then
            self.events[id] = nil
        else
            owned[id] = event.present
        end
    end
    return owned
end

local function roster(party, me)
    local present = {[me] = true}
    local complete = party.p0 and party.p0.name == me
    local expected, count = 0, 0
    for i, prefix in ipairs({'p', 'a1', 'a2'}) do
        expected = expected + (tonumber(party['party' .. i .. '_count']) or 0)
        for slot = 0, 5 do
            local member = party[prefix .. slot]
            if member and member.name and member.name ~= '' then
                count = count + 1
                local mob = member.mob
                if not (mob and mob.is_npc) then
                    if present[member.name] and not (prefix == 'p' and slot == 0) then complete = false end
                    present[member.name] = true
                end
            end
        end
    end
    if count < expected then complete = false end
    -- The leader's mob can be unavailable to distant party members.
    -- Compare the leader ID with the local player ID on each client.
    local leader = tonumber(party.alliance_leader) or 0
    if leader == 0 and not party.a10 and not party.a20 then
        leader = tonumber(party.party1_leader) or 0
    end
    if leader == 0 then leader = nil end
    -- Trusts contribute to the bar but never owe an inventory report.
    return present, leader, complete, count
end

-- Compact cohort fingerprint, identical even when p/a1/a2 are permuted.
local function cohort(names, leader)
    local key, n = table.concat(names, ',') .. '/' .. leader, 0
    for i = 1, #key do n = (n * 31 + key:byte(i)) % 2147483647 end
    return tostring(n)
end

-- One character per floor: 0 missing, 1 owned, 2 owned and announced.
-- D = ordinary data, Q = leader query, A = fresh answer, R = release.
-- Full set: F = query, V/S/P = vote (silent/audible/already played), C = confirmation
-- with a two-digit sound slot, U = request a new check after a missed C.
-- A Code has no slot. No IPC field is executed as Lua.
function Floors:receive(msg, now)
    if msg:sub(1, #PREFIX) ~= PREFIX then return false end
    if not self.zone or #msg > 128 then return true end
    local area, name, team, sent, floor, bits, kind, token = msg:match(
        '^lm_floor_v2 (%a+) (%a+) (%d+) (%d+) (%d+) ([012]+) ([DQARFVSPCU])(%d+)$')
    if area ~= self.area or not self.members[name] or name == self.me
        or team ~= self.team or #bits ~= #self.zone.ids then return true end
    sent, floor = tonumber(sent), tonumber(floor)
    local prev = self.peers[name]
    if not sent or not floor or (floor ~= 0 and not self.zone.index[floor])
        or sent > now or now - sent >= TIMEOUT then return true end
    local id = tonumber(token:sub(1,4))
    local full_message = kind:match('[FVSPCU]')
    if full_message and bits:find('0', 1, true) then return true end
    if kind == 'D' or kind == 'U' then
        if token ~= '0' then return true end
    elseif full_message then
        if #token < (kind == 'C' and 4 or 2) or #token > 24 then return true end
    elseif not self.zone.index[id] or #token <= 4 then
        return true
    end

    if prev and sent < prev.sent then
        -- A heartbeat may overtake an answer in transit. Keep the newer
        -- inventory. Accept only the live vote if both snapshots agree.
        local r, index = self.round, self.zone.index[id]
        if kind == 'A' and r and r.token == token and sent >= r.started
            and now - r.started < TIMEOUT and prev.team == team
            and bits:sub(index, index) ~= '0' and prev.bits:sub(index, index) ~= '0' then
            r.answers[name] = true
            self.next_tick = 0
            return true, true
        end
        return true
    end

    if prev and prev.team == team and bits ~= prev.bits then
        for key in pairs(self.pending) do
            local i = self.zone.index[key]
            if prev.bits:sub(i,i) ~= '0' and bits:sub(i,i) == '0' then
                self.pending[key], self.grid[key] = nil, nil
            end
        end
    end
    self.peers[name] = {sent = sent, floor = floor, bits = bits, team = team}
    if not prev or prev.bits ~= bits or prev.floor ~= floor or prev.team ~= team
        or now - prev.sent >= TIMEOUT then
        self.next_tick = 0
    end

    local check = self.full_check
    if bits:find('0', 1, true) then
        -- A real gap arms the next celebration. Timeouts, warps and leader
        -- changes invalidate checks without turning into new collections.
        self.full_check, self.full_armed, self.full_played = {}, true, false
    elseif kind == 'F' and not self.coordinator then
        check.query = {token=token, name=name, sent=sent}
        self.next_tick = 0
        return true, true
    elseif kind:match('[VSP]') and check.round and check.round.token == token then
        check.round.answers[name] = kind
        self.next_tick = 0
        return true, true
    elseif kind == 'C' and check.vote and check.vote.name == name
        and check.vote.token == token:sub(1,-3) and now - check.vote.sent < TIMEOUT then
        check.vote, check.confirmed, check.slot = nil, true, tonumber(token:sub(-2))
        self.next_tick = 0
        return true, true
    elseif kind == 'U' and self.coordinator and check.confirmed then
        check.confirmed = false
        self.next_tick = 0
        return true, true
    end

    -- Only a reply to this particular query counts, even if a cached
    -- heartbeat said the character had the item a fraction of a second ago.
    if kind == 'Q' and not self.coordinator and not self.announced[id] then
        self.reply = {token=token, name=name, id=id}
        self.next_tick = 0
        return true, true
    elseif kind == 'A' and self.round and self.round.token == token then
        local index = self.zone.index[id]
        self.round.answers[name] = bits:sub(index, index) ~= '0'
        self.next_tick = 0
    elseif kind == 'R' and self.voted and self.voted.token == token and self.voted.name == name then
        self.voted = nil
        self.bell = {id=id, sent=sent, leader=name}
        self.next_tick = 0
        return true, true
    end
    -- A background leader may render very slowly. Process changes and
    -- answers on receipt until the floor completes, even between frames.
    if self.coordinator and self.next_tick == 0 and
        (next(self.pending) or (self.floor and not self.announced[self.floor]) or not bits:find('0', 1, true)) then
        return true, true
    end
    return true
end

function Floors:snapshot(owned)
    local flags = {}
    for i, id in ipairs(self.zone.ids) do
        if not owned[id] then
            flags[i] = '0'
        else
            flags[i] = self.announced[id] and '2' or '1'
        end
    end
    return table.concat(flags)
end

-- If one client reloaded mid-floor it may have missed the warp. Use only
-- direct observations from peers, and only if they agree on the floor.
local function infer_floor(peers, team, now)
    local id
    for _, p in pairs(peers) do
        if p.team == team and now - p.sent < TIMEOUT and p.floor ~= 0 then
            if id and id ~= p.floor then return nil end
            id = p.floor
        end
    end
    return id
end

-- Check the entire area even in the lobby or after a mid-floor reload.
-- The floor and collection exchanges can finish in either order.
function Floors:check_collection(now, names, present, complete, publish, audible)
    self.full = nil
    if #names < 2 then return end
    local s = {count=0, total=#names, missing={}, unknown={}}
    self.full = s
    local all_present = complete
    for _, name in ipairs(names) do
        local p = self.peers[name]
        if not present[name] then all_present = false end
        if not complete or not present[name] or not p or p.team ~= self.team or now - p.sent >= TIMEOUT then
            s.unknown[#s.unknown+1] = name
        elseif p.bits:find('0', 1, true) then
            s.missing[#s.missing+1] = {name=name, bits=p.bits}
        else
            s.count = s.count + 1
        end
    end

    local me, check = self.peers[self.me], self.full_check
    if #s.missing > 0 then self.full_armed, self.full_played = true, false end
    if not all_present or not me or me.bits:find('0', 1, true) then
        self.full_check = {}
        return
    end
    local vote = self.full_played and 'P' or (self.full_armed and audible and 'S' or 'V')
    if check.query then
        -- Each client attests only to its own current inventory.
        check.vote, check.query, check.retry = check.query, nil, now + HEARTBEAT
        publish(me.bits, vote .. check.vote.token)
    end
    if s.count ~= s.total then
        check.round, check.confirmed, check.retry = nil, nil, nil
        return
    end

    if self.coordinator and not check.confirmed then
        local r = check.round
        if not r or now - r.started >= TIMEOUT then
            self.serial = self.serial + 1
            r = {token=tostring(now) .. tostring(self.serial), started=now, answers={[self.me]=vote}}
            check.round = r
        end
        -- Pick one sound-enabled instance, independent of leader and local
        -- party order. Every instance receives the same confirmation.
        local slot, played = 0, false
        for i, name in ipairs(names) do
            if not r.answers[name] then
                if not r.retry or now >= r.retry then
                    r.retry = now + HEARTBEAT
                    publish(me.bits, 'F' .. r.token)
                end
                return
            end
            if slot == 0 and r.answers[name] == 'S' then slot = i end
            if r.answers[name] == 'P' then played = true end
        end
        if played then slot = 0 end
        check.round, check.confirmed, check.slot = nil, true, slot
        publish(me.bits, 'C' .. r.token .. ('%02d'):format(slot))
    elseif not check.confirmed then
        -- Recover after packet loss or a single-client reload. A fresh
        -- check restores the HUD without replaying any delivered alerts.
        if check.retry and now >= check.retry then publish(me.bits, 'U0') end
        if not check.retry or now >= check.retry then check.retry = now + HEARTBEAT end
        return
    end
    s.ready, s.notify = true, self.full_armed
    s.chime = s.notify and names[check.slot] == self.me
    if s.chime then self.full_played = true end
    self.full_armed = false
end

function Floors:missing_labels(entry)
    local labels = {}
    for i, id in ipairs(self.zone.ids) do
        if entry.bits:sub(i,i) == '0' then labels[#labels+1] = self.zone.label[id] end
    end
    return labels
end

-- Yellow is an advisory, never inventory. Only a validated local hint or
-- a complete set of current reports can start a pending floor check.
function Floors:advisory(show, reason)
    local id, s = self.floor, self.status
    if not id or not s then return end
    s.provisional = show
    if show then
        self.pending[id], self.grid[id] = 'bars', 'pending'
    elseif self.pending[id] == 'bars' and reason ~= 'other-floor' then
        self.pending[id], self.grid[id] = nil, nil
    end
end

function Floors:clear_advisories()
    for id, phase in pairs(self.pending) do
        if phase == 'bars' then
            -- Hide the hint without discarding the underlying item check.
            self.pending[id], self.grid[id] = 'watch', nil
        end
    end
    if self.status then self.status.provisional = nil end
end

-- The collection check has already verified roster membership and freshness.
-- Rebuild the grid from those same reports, including floors behind us. Only
-- a floor being tracked live needs a query. Restore saved bags silently.
function Floors:update_grid(names)
    self.grid = {}
    if not self.full or #self.full.unknown > 0 then return end
    local next_id
    for index, id in ipairs(self.zone.ids) do
        local all, released = true, self.announced[id]
        for _, name in ipairs(names) do
            local flag = self.peers[name].bits:sub(index,index)
            if flag == '0' then all = false break end
            if flag == '2' then released = true end
        end
        if all then
            if released then
                self.announced[id], self.pending[id] = true, nil
                self.grid[id] = 'ready'
            elseif id == self.floor or self.pending[id] then
                self.pending[id], self.grid[id] = 'check', 'pending'
                -- One query at a time. Finish an existing round first.
                if not next_id or (self.round and self.round.id == id) then next_id = id end
            else
                self.grid[id] = 'ready'
            end
        elseif self.pending[id] == 'bars' then
            self.grid[id] = 'pending'
        elseif self.pending[id] ~= 'watch' then
            self.pending[id] = nil
        end
    end
    return next_id
end

function Floors:tick(now, player, party, floor, owned, send, audible)
    if not self.zone then return end
    local me = player.name
    if self.me and me ~= self.me then self:reset(self.area) end
    self.me = me
    local present, leader, complete, participants = roster(party or {}, me)
    for name in pairs(present) do self.members[name] = true end
    local names = sorted(self.members)
    self.grouped = #names > 1 or not complete
    self.coordinator = leader and player.id == leader or (not leader and me == names[1])
    local team = complete and cohort(names, leader or names[1]) or '0'
    local observed = self.override or floor or 0
    if self.team ~= team then
        self:clear_advisories()
        self.team = team
        self.full_check = {}
        self:cancel_check()
    end
    local function publish(bits, tag)
        send(PREFIX .. self.area .. ' ' .. me .. ' ' .. team .. ' ' .. now .. ' ' ..
            observed .. ' ' .. bits .. ' ' .. (tag or 'D0'))
        self.next_send = now + HEARTBEAT
        self.last = team .. ' ' .. observed .. ' ' .. bits
    end
    if owned and complete then
        local flags = self:snapshot(owned)
        self.peers[me] = {sent = now, floor = observed, bits = flags, team = team}
        if self.reply then
            local q = self.reply
            self.reply = nil
            self.voted = owned[q.id] and q or nil
            publish(flags, 'A' .. q.token)
        elseif #names > 1 and (self.last ~= team .. ' ' .. observed .. ' ' .. flags
            or now >= self.next_send) then
            -- Repeat the release once. Each client
            -- consumes its matching vote once, so this cannot replay a chime.
            local r = self.release
            if r and now - r.sent < TIMEOUT and self.announced[r.id] then
                publish(flags, 'R' .. r.token)
            else
                publish(flags)
            end
            self.release = nil
        end
    else
        self.peers[me], self.last = nil, nil
        self:cancel_check()
    end

    self:check_collection(now, names, present, complete, publish, audible)
    local id = self.override or floor
    if not id and self.can_infer then id = infer_floor(self.peers, team, now) end
    self.floor = id
    self.status = nil
    if #names > 1 and id and self.zone.index[id] then
        local index = self.zone.index[id]
        local s = {id=id, floor=self.zone.label[id], participants=participants,
            count=0, total=#names, missing={}, unknown={}}
        self.status = s
        for _, name in ipairs(names) do
            local p = self.peers[name]
            if not complete or not present[name] or not p or p.team ~= team or now - p.sent >= TIMEOUT then
                s.unknown[#s.unknown+1] = name
            elseif p.bits:sub(index,index) == '0' then
                s.missing[#s.missing+1] = name
            else
                s.count = s.count + 1
            end
        end
    end

    local checking = self:update_grid(names)
    if self.status and self.grid[id] == 'ready' then self.status.ready = true end
    if self.round and self.round.id ~= checking then self.round = nil end

    -- The bell belongs to the floor in the vote, even after a warp.
    -- Never replace the new floor's HUD or check icon with the old result.
    local function result(key)
        if key == id then return self.status end
        return {id=key, floor=self.zone.label[key], ready=true, count=#names, total=#names}
    end
    local bell = self.bell
    if bell and now - bell.sent >= TIMEOUT then self.bell = nil
    elseif bell and self.grid[bell.id] == 'ready' then
        local slot, delay = 1, 0
        for _, name in ipairs(names) do
            if name == me then break end
            if name ~= bell.leader then slot = slot + 1 end
        end
        for i = 1, slot do delay = delay + chime_gaps[(i-1) % #chime_gaps + 1] end
        local finished = result(bell.id)
        finished.chime_delay = delay
        self.bell = nil
        return finished
    end
    if not self.coordinator or not checking then return end
    local status = result(checking)
    id = checking

    -- Retry the same question. Replacing its token every heartbeat would
    -- discard replies from clients that take longer than two seconds.
    local r = self.round
    if not r or now - r.started >= TIMEOUT then
        self.serial = self.serial + 1
        local token = tostring(id) .. tostring(now) .. tostring(self.serial)
        r = {id=id, token=token, started=now, answers={[me]=true}}
        self.round = r
    end
    for _, name in ipairs(names) do
        if not r.answers[name] then
            if not r.retry or now >= r.retry then
                r.retry = now + HEARTBEAT
                publish(self.peers[me].bits, 'Q' .. r.token)
            end
            return
        end
    end
    self.release = {id=id, token=r.token, sent=now}
    self.round = nil
    self.pending[id], self.grid[id] = nil, 'ready'
    self.announced[id], status.ready = true, true
    publish(self:snapshot(owned), 'R' .. r.token)
    -- Repeat on the next tick so a missed release does not shift a chime by two seconds.
    self.next_send, self.next_tick = 0, 0
    return status
end

return Floors
