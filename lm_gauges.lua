-- Optional advisory for a delayed temporary bag. This module never writes to
-- Floors, never votes on an item and cannot affect collection or sound checks.
local Gauges = {}
Gauges.__index = Gauges
local prefix = 'lm_gauge_v3 '
local window = 6

-- Working model for full credit, inferred from observed bar values.
-- Use the visible party size only to predict a tail, never ownership.
local function ending(size, target)
    if type(size) ~= 'number' or size < 1 or size > 18 or size % 1 ~= 0 then return end
    local gain = 21 - size
    -- Last full-credit kill before the bar rolls over, including exact multiples.
    local last = math.floor((target - 1) / gain)
    local function value(k) return math.floor(k * gain * 100 / target) end
    -- Index 0 allows a short echo of the preceding value.
    local tail = {[0]=value(last-3), value(last-2), value(last-1), value(last)}
    local possible = {}
    for k=0,last do possible[value(k)] = true end
    return tail, value(1), possible
end

local function pattern_for(f)
    local label = f.zone.label and f.zone.label[f.floor]
    if not label then return end
    local size = f.status.participants
    if f.area == 'Apollyon' then
        if label:match('^N[WE][1-5]$') then return ending(size, 80) end
        if label:match('^S[WE][1-4]$') then return ending(size, 100) end
    elseif f.area == 'Temenos' then
        if label:match('^[NEW][1-4]$') then return ending(size, 80) end
        if label:match('^C[1-3]$') then return ending(size, 120) end
    end
end

function Gauges.new()
    return setmetatable({seen={}, missing={}, gains={}}, Gauges)
end

-- Bind to a single observed visit. Do not guess the floor after a reload.
function Gauges:matches(f)
    local mine = f.peers[f.me]
    return self.floor and self.floor == f.floor and self.team == f.team
        and self.roster == f.members and self.area == f.area
        and f.status and self.participants == f.status.participants
        and f.grouped and f.team ~= '0' and mine and mine.floor == self.floor
        and not f.retired[self.floor] and not f.announced[self.floor]
end

-- Entry can already show progress. Require the final three values
-- of the predicted sequence on this client, then a reset to zero.
local function clear(self)
    self.step, self.pending = nil, nil
    self.last, self.echo, self.bounce = nil, nil, nil
end

function Gauges:sample(value, alive, now)
    if self.done or not self.pattern then return end
    if not alive then
        clear(self)
        self.ko = true
    end
    if self.ko then return nil, 'ko-or-no-hp' end
    if value == 255 then
        clear(self)
        return nil, 'inactive'
    end
    if self.last == value then return nil, 'duplicate' end
    local previous = self.last
    self.last = value
    local pattern = self.pattern
    if self.pending then
        -- A quick kill can start the next cycle during the 0.5 s check.
        -- Keep the original timer only for the first matching increment.
        if value == self.stride then return nil, 'next-step' end
        -- Cancel the old callback even if the final sample bounces back.
        self.pending = nil
        if value == pattern[self.step] then
            self.bounce = now
            return nil, 'zero-bounce'
        end
        clear(self)
    end
    if self.bounce then
        if value ~= 0 or now < self.bounce or now-self.bounce > 1 then clear(self) end
        self.bounce = nil
    end
    if self.echo then
        local back = value == pattern[self.step] and now >= self.echo and now-self.echo <= 1
        self.echo = nil
        if back then return nil, 'recovered' end
        clear(self)
    end
    if self.step then
        if value == 0 and self.step == #pattern then
            self.pending = {}
            return self.pending, 'zero-check'
        end
        if value == pattern[self.step-1] then
            self.echo = now
            return nil, 'echo'
        end
        if value == pattern[self.step+1] then
            self.step = self.step + 1
            return nil, 'advance'
        end
        clear(self)
    end
    self.last = value
    -- Skipped samples are fine. A preceding value from a different
    -- sequence (e.g. 70 before 80, 88, 96) invalidates this start.
    if value == pattern[1] and (not previous or self.possible[previous]) then
        self.step = 1
        return nil, 'start'
    end
    return nil, 'no-tail'
end

function Gauges:finish(token, alive, now)
    if not token or self.pending ~= token then return nil, 'cancelled' end
    self.pending = nil
    if not alive then self.ko = true return nil, 'ko-or-no-hp' end
    self.done = now
    return true
end

function Gauges:message(f)
    if self.done and self:matches(f) then
        return prefix .. table.concat({self.area, f.me, self.team, self.floor, self.done, self.stride, self.participants}, ' ')
    end
end

function Gauges:receive(f, line, now)
    if line:sub(1, #prefix) ~= prefix then return false end
    if #line > 104 then return true, false, 'format' end
    -- Two sizes can share the same first increment in Central. Include
    -- the size so an old report cannot validate a different ending.
    local area, name, team, id, sent, stride, size = line:match(
        '^lm_gauge_v3 (%a+) (%a+) (%d+) (%d+) (%d+) (%d+) (%d+)$')
    sent, stride = tonumber(sent), tonumber(stride)
    if not sent or not stride then return true, false, 'format' end
    if not self:matches(f) then return true, false, 'unbound' end
    if area ~= self.area or not self.roster[name] or team ~= self.team
        or tonumber(id) ~= self.floor then return true, false, 'other-group-or-floor' end
    if tonumber(size) ~= self.participants or stride ~= self.stride then
        return true, false, 'other-pattern', name
    end
    if sent < self.started or sent > now or now - sent >= window then return true, false, 'stale', name end
    if self.seen[name] then return true, false, 'duplicate', name end
    self.seen[name] = sent
    return true, true, 'accepted-' .. stride, name
end

-- Observe real 0 -> owned transitions separately from checking eligibility.
-- This preserves the actual gain time if another client's prior bag is late.
function Gauges:update(f, now)
    local s = f.status
    if not s or not self:matches(f) then
        if self.floor then
            clear(self)
            self.seen, self.missing, self.gains = {}, {}, {}
            -- A trust joining or leaving cannot clear a KO on this visit.
            if self.floor ~= f.floor or self.area ~= f.area then self.ko = nil end
            self.done, self.valid, self.floor = nil, nil, nil
        end
        local mine = f.peers[f.me]
        self.pattern, self.stride, self.possible = nil, nil, nil
        if not s or not f.grouped or f.team == '0'
            or not mine or mine.floor ~= f.floor or f.retired[f.floor] or f.announced[f.floor] then
            return nil, 'unbound'
        end
        self.participants = s.participants
        self.pattern, self.stride, self.possible = pattern_for(f)
        if not self.pattern then return nil, 'unbound' end
        self.floor, self.team, self.roster, self.area, self.started = f.floor, f.team, f.members, f.area, now
    end
    if #s.unknown > 0 then
        self.valid = nil
        return nil, 'unknown', s.unknown[1]
    end
    local index = f.zone.index[self.floor]
    local own = f.peers[f.me].bits
    local prior = (own:sub(1,index-1)..own:sub(index+1)):gsub('2','1')
    local different, earliest, latest
    for name in pairs(self.roster) do
        local peer = f.peers[name]
        if not peer or peer.floor ~= self.floor or peer.team ~= self.team then
            self.valid = nil
            return nil, 'other-floor', name
        end
        local rest = (peer.bits:sub(1,index-1)..peer.bits:sub(index+1)):gsub('2','1')
        if prior ~= rest then different = name end
        if peer.bits:sub(index,index) == '0' then
            if not self.missing[name] then self.valid = nil end
            if self.gains[name] then
                self.seen[name], self.valid = nil, nil
            end
            self.missing[name], self.gains[name] = true, nil
        elseif self.missing[name] and not self.gains[name] then
            self.gains[name] = now
        end
    end
    if different then self.valid = nil return nil, 'prior-data-mismatch', different end
    if s.count == s.total then self.valid = nil return nil, 'confirmed' end
    if s.count == 0 then return nil, 'no-data' end
    for _, name in ipairs(s.missing) do
        local stamp = self.seen[name]
        if not stamp then return nil, 'missing-tail', name end
        earliest = math.min(earliest or stamp, stamp)
        latest = math.max(latest or stamp, stamp)
    end
    -- Keep a corroborated yellow hint visible while the same clients wait.
    -- A fresh decision always needs both real Data and its own matching tail.
    if self.valid then return true, 'supported' end
    if not latest or latest-earliest > window or now-earliest > window then return nil, 'stale-tail' end
    for name, gain in pairs(self.gains) do
        local stamp = self.seen[name]
        if stamp and math.max(latest,stamp,gain,now)
            - math.min(earliest,stamp,gain) <= window then
            self.valid = true
            return true, 'supported'
        end
    end
    return nil, 'no-matching-gain'
end

return Gauges
