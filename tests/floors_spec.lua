-- Run from the addon directory with: lua tests/floors_spec.lua
local Floors = dofile('lm_floors.lua')
local data = {
    Apollyon = {{name='SE2', id=9996}, {name='SE3', id=9997}, {name='Code', id=10045}},
    Temenos = {{name='N-4', id=9959}, {name='Code', id=10044}},
}
local function name(i) return 'Player' .. string.char(64+i) end
local function player(i) return {name=name(i), id=i} end

-- Each client sees itself as p0, including clients in the third party.
local function roster(me, size)
    local p = {party1_leader=3, party1_count=math.min(6,size),
        party2_count=math.min(6,math.max(0,size-6)), party3_count=math.max(0,size-12)}
    if size > 6 then p.alliance_leader = 3 end
    for slot = 0, size-1 do
        local i = (me-1+slot) % size+1
        local key = ({'p','a1','a2'})[math.floor(slot/6)+1] .. (slot%6)
        p[key] = {name=name(i), hpp=i == size and 0 or 100}
    end
    return p
end

local function simulate(size)
    local clients, now, rings = {}, 1000, 0
    local function reset(i, area)
        local f = Floors.new(data)
        f:reset(area)
        clients[i] = {f=f, floor=9996, items={[10045]=true, [9996]=i ~= size}}
    end
    for i = 1, size do reset(i, 'Apollyon') end
    local function run(seconds)
        for _ = 1, seconds do
            now = now+1
            local messages = {}
            for i, c in ipairs(clients) do
                if not c.offline then
                    local result = c.f:tick(now, player(i), roster(i,size), c.floor, c.items, function(msg)
                        assert(#msg < 128)
                        messages[#messages+1] = msg
                    end)
                    if result then
                        assert(result.ready and result.count == size)
                        assert(c.f.coordinator == (i == 3))
                        c.chimes = (c.chimes or 0) + 1
                        rings = rings+1
                    end
                end
            end
            for _, msg in ipairs(messages) do
                for _, c in ipairs(clients) do
                    if not c.offline then assert(c.f:receive(msg,now)) end
                end
            end
        end
        return clients[3].f.status
    end

    local s = run(5)
    assert(s.floor == 'SE2' and s.count == size-1 and s.missing[1] == name(size))
    assert(#s.unknown == 0 and not s.ready and rings == 0)
    -- A previously ready member vanishes just as the last one gets data.
    clients[2].offline, clients[size].items[9996] = true, true
    s = run(8)
    assert(s.unknown[1] == name(2) and #s.missing == 0 and rings == 0)
    clients[2].offline = false
    assert(run(7).ready and rings == size)
    for _, c in ipairs(clients) do assert(c.f.status.ready and c.chimes == 1) end

    -- A leader reload recovers both the floor and the previous announcement.
    reset(3,'Apollyon')
    clients[3].floor = nil
    assert(run(8).ready and rings == size)
    for _, c in ipairs(clients) do
        c.f:warp()
        c.floor, c.items[9997] = 9997, true
    end
    assert(run(7).floor == 'SE3' and rings == 2*size)
    clients[3].f:warp()
    clients[3].floor = nil
    assert(run(1) == nil) -- Lobby, even while other clients are on SE3.

    for i = 1, size do
        reset(i, 'Temenos')
        clients[i].floor, clients[i].items = nil, {[9959]=true}
    end
    assert(run(3) == nil)
    assert(not clients[3].f:select_floor('SE2'))
    assert(clients[3].f:select_floor('n-4'))
    assert(run(7).floor == 'N4' and rings == 3*size)
    assert(clients[1].f.status.ready)
end

for _, size in ipairs({6,12,13}) do simulate(size) end

local f, sent = Floors.new(data), {}
local function tick(t, p, items)
    return f:tick(t, player(1), p, 9996, items, function(msg) sent[#sent+1] = msg end)
end
f:reset('Apollyon')
local own = {[9996]=true}
tick(10, roster(1,1), own)
assert(not f.grouped and not f.status and #sent == 0)
local p = roster(1,2)
p.p2, p.party1_count = {name='Trust', mob={is_npc=true}}, 3
tick(11, p, own)
assert(f.status.participants == 3 and f.status.total == 2 and #sent == 1)
assert(not f.members.Trust)
assert(not f:receive('sync_limbus_chests {}',11))
local msg = sent[1]:gsub('PlayerA','PlayerB')
for _, bad in ipairs({'lm_floor_v2 ?', msg:gsub('Apollyon','Temenos'), msg .. '2',
        msg:gsub('PlayerB','Stranger'), msg:gsub(' 11 ',' 1 '), (msg:gsub(' 11 ',' 13 '))}) do
    assert(f:receive(bad,11) and not f.peers[name(2)])
end
f:receive(msg,11)
tick(12, p, own)
assert(f.status.count == 2 and not f.status.ready)
tick(13, p, nil)
assert(f.status.unknown[1] == name(1)) -- Inventory unavailable.
tick(14, roster(1,1), own)
assert(f.status.total == 2 and f.status.unknown[1] == name(2))
assert(f.status.participants == 1) -- A smaller visible group never drops a required vote.
f:regroup()
tick(15, roster(1,1), own)
assert(not f.grouped and not f.status)
p.p1 = nil
tick(16, p, own)
assert(f.grouped and not f.status) -- Incomplete roster cannot allow a solo sound.
print('Floor tests passed (6, 12, 13 players, reload, timeouts, zoning, regroup, solo and IPC).')

-- Run the coordinator at 10 FPS. Every peer reports its inventory, but one
-- takes longer to answer the live query. A heartbeat alone must never vote.
local function delayed_reply(delay, phase, overtaken)
    local leader=Floors.new(data)
    leader:reset('Apollyon')
    local me,group=player(3),roster(3,13)
    local pending,queries={},{}
    local frame,now,ready,notices=0,0,nil,0
    local function send(msg)
        local token=msg:match(' Q(%d+)$')
        if not token then return end
        queries[#queries+1]=token
        for i=1,13 do
            if i~=3 and (i~=13 or delay) then
                local due=frame+(i==13 and delay or 1)
                pending[due]=pending[due] or {}
                table.insert(pending[due],{i=i,token=token,sent=now})
            end
        end
    end
    local function poll()
        leader.next_tick=now+1
        if leader:tick(now,me,group,9996,{[9996]=true},send) then
            ready,notices=frame,notices+1
        end
    end
    local function receive(i,tag,sent)
        local _,urgent=leader:receive(('lm_floor_v2 Apollyon %s %s %d 9996 10 %s'):format(
            name(i),leader.team,sent or now,tag),now)
        if urgent then poll() end
    end
    for step=0,100 do
        frame,now=step,10000+math.floor((step+phase)/10)
        if step==0 then poll() end
        if step%20==0 then
            for i=1,13 do if i~=3 then receive(i,'D0') end end
        end
        for _,a in ipairs(pending[step] or {}) do
            receive(a.i,'A'..a.token,overtaken and a.sent or nil)
        end
        if now>=leader.next_tick then poll() end
    end
    if delay and delay<60 then
        assert(ready==delay and notices==1,'Expected alert at frame '..delay..', got '..tostring(ready))
        for _,token in ipairs(queries) do assert(token==queries[1]) end
    else
        assert(not ready and not leader.status.ready,'Missing/expired answer released the floor')
        assert(queries[1]==queries[2] and queries[1]~=queries[4],'Retry or timeout mismatch')
    end
    print(('Floor delay %s frames, %d queries, alert frame %s'):format(
        tostring(delay),#queries,tostring(ready)))
end
delayed_reply(1,0)
delayed_reply(15,8)
delayed_reply(23,0)
delayed_reply(49,0)
delayed_reply(nil,0)
delayed_reply(63,0)
delayed_reply(23,0,true) -- A newer inventory heartbeat overtook the answer.

-- A late positive vote cannot replace a newer negative inventory or survive
-- a floor change. A fresh query is required after the data returns.
local guard=Floors.new(data)
guard:reset('Apollyon')
local party=roster(3,3)
local function poll(t)
    return guard:tick(t,player(3),party,9996,own, function() end)
end
local function peer(i,stamp,flags,tag,now)
    guard:receive(('lm_floor_v2 Apollyon %s %s %d 9996 %s %s'):format(
        name(i),guard.team,stamp,flags,tag),now or stamp)
end
poll(100)
peer(1,100,'10','D0')
peer(2,100,'10','D0')
poll(100)
local old='A'..guard.round.token
peer(1,101,'10',old)
peer(2,102,'00','D0')
peer(2,101,'10',old,103)
assert(not poll(103) and guard.status.count==2 and not guard.round)
peer(2,103,'10','D0')
poll(103)
assert('A'..guard.round.token~=old)
peer(2,103,'10',old)
assert(not guard.round.answers[name(2)])
guard:warp()
assert(not guard.round)
print('Stale floor votes and negative inventory checks passed.')

-- SE2, 12 local players, no advisory. The coordinator changes floor
-- 179 ms before receiving the last report. No client may self-release.
do
    local function scenario(late_leader)
        local owned=late_leader and {} or own
        local leader=Floors.new(data)
        leader:reset('Apollyon')
        local sent,now,here={},100,9996
        local function tick()
            return leader:tick(now,player(3),roster(3,12),here,owned,
                function(msg) sent[#sent+1]=msg end)
        end
        local function report(i,bits,tag)
            return leader:receive(('lm_floor_v2 Apollyon %s %s %d %d %s %s'):format(
                name(i),leader.team,now,here or 0,bits,tag or 'D0'),now)
        end
        tick()
        for i=1,12 do
            local missing=i==12 or (late_leader and i==11)
            if i~=3 then report(i,missing and '00' or '10') end
        end
        assert(not tick() and leader.status.count==(late_leader and 9 or 11) and not leader.round)
        local function leave(id,ms,hide)
            now=100+math.floor(ms/1000)
            leader:warp()
            if hide then leader:clear_advisories() end
            here=id
            assert(not tick())
        end
        local function last(ms)
            now=100+math.floor(ms/1000)
            report(12,'10')
            return tick()
        end
        return leader,tick,report,leave,last,owned
    end
    local f,tick,report,leave,last=scenario()
    leave(9997,207)
    assert(not f.grid[9996] and not f.round)
    assert(not last(386))
    assert(f.round and f.round.id==9996 and f.grid[9996]=='pending','Missing post-warp SE2 query')
    assert(f.status.id==9997 and f.status.count==0 and not f.status.ready)
    local answer='A'..f.round.token
    for i=1,11 do if i~=3 then report(i,'10',answer) end end
    assert(not tick() and not f.announced[9996])
    report(12,'10',answer)
    local ready=tick()
    assert(ready and ready.id==9996 and ready.count==12 and f.grid[9996]=='ready')
    assert(f.status.id==9997 and not f.status.ready and not tick())
    assert(not last(550) and not f.round)

    -- Also seen in SW1: the coordinator leaves at 9/12 and its own
    -- bag catches up before the two other reports. Hiding the advisory
    -- between warp and the next tick must preserve the inventory check.
    for _,hint in ipairs({false,true}) do
        local items
        f,tick,report,leave,last,items=scenario(true)
        if hint then f:advisory(true) end
        leave(9997,178,hint)
        assert(not f.grid[9996] and not f.round)
        items[9996]=true
        assert(not tick() and not f.round)
        report(11,'10')
        assert(not tick() and not f.round)
        assert(not last(2322) and f.round and f.round.id==9996)
        assert(f.status.id==9997 and f.status.count==0)
    end

    -- An unconfirmed visit survives another warp and a stale peer. A fresh
    -- inventory report must still be followed by a fresh round of votes.
    f,tick,report,leave,last=scenario()
    leave(9997,207)
    leave(nil,7100)
    assert(not last(7500) and not f.round and not f.grid[9996])
    for i=1,11 do if i~=3 then report(i,'10') end end
    assert(not tick() and f.round and f.round.id==9996 and not f.status)
    for _,action in ipairs({'climb_confirmed','regroup','reset','item_event'}) do
        f,tick,report,leave,last=scenario()
        leave(9997,207)
        if action=='item_event' then f:item_event(9996,false)
        elseif action=='reset' then f:reset('Apollyon')
        else f[action](f) end
        assert(not f.pending[9996] and not f.round)
    end
    print('SE2: 179 ms late report, fresh votes, silent missing client, lobby and cleanup passed.')
end
