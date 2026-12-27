-- From the addon directory, run: lua tests/matter_spec.lua (Lua 5.1 or 5.2).
-- Execute the real addon with a simulated clock, inventory and Windower events.
if not string.strip_colors then
    function string.strip_colors(s) return (s:gsub('[\30\31\127].', '')) end
end
local function noop() end
local function client(zone, initial)
    local c = {now=0, held=initial, shards=0, sounds=0, misses=0, totals={}}
    local events, timers = {}, {}
    local function register(event, fn)
        events[event] = events[event] or {}
        table.insert(events[event], fn)
        return fn
    end
    function c:fire(event, ...)
        for _, fn in ipairs(events[event] or {}) do fn(...) end
    end
    function c:wait(seconds)
        for _=1,seconds do
            self.now = self.now + 1
            for _, fn in ipairs(timers[self.now] or {}) do fn() end
        end
    end
    function c:click(npc)
        self:fire('outgoing chunk', 0x01A, {Target=npc})
    end
    function c:climb(n)
        self:fire('incoming chunk', 0x02A, {
            ['Message ID']=zone == 37 and 7281 or 7289, ['Param 1']=5-n})
    end
    function c:weekly()
        local _, row = next(self.settings.matter_history)
        local key = zone == 37 and 'temenos' or 'apollyon'
        return row and row[key] or 0, row and row[key..'_climbs'] or 0
    end
    local function player() return {id=101, name='Tester', race=1} end
    local function ui() return {pos=noop,size=noop,fit=noop,show=noop,hide=noop,text=noop} end
    local modules = {
        splash={start_splash=noop}, logger=true, texts={new=ui}, images={new=ui},
        packets={parse=function(_,packet) return packet end},
        config={load=function(_,defaults) c.settings=defaults return defaults end, save=noop}
    }
    local w = {
        addon_path='', register_event=register, unregister_event=noop,
        get_windower_settings=function() return {ui_x_res=800,ui_y_res=600} end,
        ffxi={
            get_info=function() return {zone=zone} end,
            get_player=player, get_mob_by_target=player,
            get_items=function(bag)
                if bag~=0 then return {} end
                return {{id=zone==37 and 9999 or 10000,count=c.held}, {id=10006,count=c.shards}}
            end
        },
        add_to_chat=function(_,msg)
            local value=msg:match('Matter weekly total: (%d+/%d+)')
            if value then table.insert(c.totals,value) end
        end,
        play_sound=function(path)
            assert(path=='data/faa.wav')
            c.sounds=c.sounds+1
        end,
    }
    local env=setmetatable({
        windower=w, _addon={}, require=function(k) return modules[k] or require(k) end,
        log=function(msg) if msg=='No matter...' then c.misses=c.misses+1 end end,
        os={time=function() return 1800000000+c.now end, date=os.date, clock=function() return c.now end},
        coroutine={schedule=function(fn,delay)
            local due=c.now+delay
            timers[due]=timers[due] or {}
            table.insert(timers[due],fn)
        end},
    }, {__index=_G})
    local chunk=assert(loadfile('LimbusMatters.lua','t',env))
    if setfenv then setfenv(chunk,env) end
    chunk()
    return c
end

local function repeat_click(c,npc)
    c:click(npc)
    c:wait(2)
    c:click(npc)
end

-- Model the observed drops. Interaction times are synthetic.
local c=client(37,49)
for i,npc in ipairs({16929363,16929364,16929365,16929362}) do
    repeat_click(c,npc)
    c:wait(2)
    c:climb(i)
    c:wait(1)
    if i~=3 then c.held=c.held+1 end
    c:wait(i==3 and 45 or 4)
end
local total,climbs=c:weekly()
print(('Temenos: 49 -> %d held, %d/%d weekly, messages [%s]'):format(
    c.held,total,climbs,table.concat(c.totals,', ')))
assert(total==3 and climbs==4 and #c.totals==3,'Expected 3/4 and one credit per gain')
assert(c.misses==1 and c.sounds==1,'Expected one failed opening')

for _,scenario in ipairs({{37,16929362},{38,16933565}}) do
    local zone,npc=scenario[1],scenario[2]
    -- Several reads of the same increase, including a click after the drop.
    local one=client(zone,12)
    repeat_click(one,npc)
    one.held=13
    one:wait(1)
    one:click(npc)
    one:wait(7)
    assert(one:weekly()==1 and #one.totals==1 and one.misses==0 and one.sounds==0)
    -- A new attempt after a successful batch can fail independently.
    one:click(npc)
    one:wait(6)
    assert(one.misses==0 and one.sounds==0)
    one:wait(39)
    assert(one:weekly()==1 and one.misses==1 and one.sounds==1)
    local a=client(zone,12)
    -- A fast exit must not lose a gain visible to the first check.
    repeat_click(a,npc)
    a.held=13
    a:wait(4)
    assert(a:weekly()==1,'First scheduled check delayed')
    a:fire('zone change',247,zone)
    a:wait(3)
    assert(a:weekly()==1)
    -- Late inventory change between callbacks, including a multi-item gain.
    local b=client(zone,12)
    repeat_click(b,npc)
    b:wait(4)
    assert(b.misses==0 and b.sounds==0)
    b.held=14
    b:wait(2)
    assert(b:weekly()==2 and #b.totals==1 and b.misses==0)
    -- Two actual increases within a burst must both be counted.
    local d=client(zone,12)
    repeat_click(d,npc)
    d.held=13
    d:wait(4)
    d.held=14
    d:wait(2)
    assert(d:weekly()==2 and #d.totals==2)
    -- A new opening has its own baseline after the timers drain.
    d.held=5
    d:click(npc)
    d.held=6
    d:wait(6)
    assert(d:weekly()==3)
    -- Do not replay an old callback after leaving and re-entering.
    local e=client(zone,12)
    e:click(npc)
    e:fire('zone change',247,zone)
    e:fire('zone change',zone,247)
    e.held=13
    e:wait(6)
    assert(e:weekly()==0 and e.sounds==0)
    -- Relogging also invalidates old checks, even within the same area.
    local g=client(zone,12)
    g:click(npc)
    g:fire('login')
    g.held=13
    g:wait(6)
    assert(g:weekly()==0 and g.sounds==0)
    -- A muted, failed opening still reports once. Shard tracking survives.
    local f=client(zone,12)
    f.settings.toggle_sound=false
    repeat_click(f,npc)
    f:click(npc)
    f.shards=2
    f:wait(7)
    assert(f.misses==0)
    f:wait(40)
    assert(f:weekly()==0 and f.misses==1 and f.sounds==0)
    if zone==37 then assert(f.settings.temenos_last_5k=='N')
    else assert(f.settings.apollyon_last_5k=='NE') end
    local id=zone==37 and 9999 or 10000
    local kind=zone==37 and 'alabaster' or 'murky'
    local receipt='Obtained: \30\2Fistful of '..kind..' matter.\30\1\127\49'
    local function receive(x) x:fire('incoming text',receipt,receipt,123,123,false) end

    -- A local receipt may arrive before the first check, between retries
    -- or well before Windower updates the stack. Never add the two signals.
    for _,when in ipairs({4,12,41}) do
        local x=client(zone,40)
        repeat_click(x,npc)
        x:climb(1)
        x:wait(when-2)
        receive(x)
        receive(x)
        x:wait(5)
        assert(x:weekly()==1 and #x.totals==1,'Missing receipt after '..when..'s')
        x.held=41
        x:fire('add item',0,1,id,41)
        x:wait(55)
        assert(x:weekly()==1 and #x.totals==1 and x.misses==0 and x.sounds==0)
    end

    -- A late bag with no chat line and no item event must still count.
    for _,delay in ipairs({7,13,28,41}) do
        local x=client(zone,63)
        x:click(npc)
        x:climb(1)
        x:wait(delay)
        assert(x:weekly()==0 and x.misses==0)
        x.held=64
        x:wait(46-delay)
        assert(x:weekly()==1 and #x.totals==1 and x.sounds==0 and x.misses==0)
    end

    local late=client(zone,40)
    late:click(npc)
    late:wait(18)
    late.held=41
    late:fire('add item',0,1,id,41)
    assert(late:weekly()==1,'A real increase should be counted immediately')
    receive(late)
    late:wait(60)
    assert(late:weekly()==1 and #late.totals==1 and late.misses==0)

    -- Only exact, original, local messages for the current area qualify.
    local neg=client(zone,40)
    neg:click(npc)
    neg:wait(8)
    neg:fire('incoming text','(Someone) '..receipt,receipt,123,123,false)
    neg:fire('incoming text',receipt,receipt,123,123,true)
    neg:fire('incoming text',receipt,receipt,13,13,false)
    neg:fire('incoming text',receipt,receipt,211,211,false)
    neg:fire('incoming text','Obtained: Fistful of '..(zone==37 and 'murky' or 'alabaster')..' matter.',receipt,123,123,false)
    neg:fire('add item',0,1,id,40)
    neg:wait(36)
    assert(neg:weekly()==0 and neg.misses==0)
    neg:wait(1)
    assert(neg.misses==1 and neg.sounds==1)
    receive(neg)
    neg.held=41
    neg:fire('add item',0,1,id,41)
    neg:wait(5)
    assert(neg:weekly()==0 and neg.misses==1)

    local fast=client(zone,10)
    fast:click(npc)
    fast:climb(1)
    receive(fast)
    fast:fire('zone change',247,zone)
    fast:wait(55)
    assert(fast:weekly()==1 and #fast.totals==1 and fast.misses==0)

    -- A receipt that precedes its inventory update must not be credited
    -- twice if the next chest check is already in progress.
    local consecutive=client(zone,40)
    consecutive:click(npc)
    consecutive:climb(1)
    receive(consecutive)
    consecutive:wait(7)
    assert(consecutive:weekly()==1)
    consecutive:click(npc+1)
    consecutive:climb(2)
    consecutive.held=41
    consecutive:wait(8)
    assert(consecutive:weekly()==1,'Old gain leaked into next opening')
    consecutive.held=42
    consecutive:fire('add item',0,1,id,42)
    consecutive:wait(50)
    assert(consecutive:weekly()==2 and #consecutive.totals==2 and consecutive.misses==0)

    local gone=client(zone,12)
    gone:click(npc)
    gone:wait(8)
    gone:fire('logout')
    gone.held=13
    gone:wait(60)
    assert(gone:weekly()==0 and gone.sounds==0)
    print('Zone '..zone..' passed: late receipts, late bags, overlap, filters, timeout and fast exit.')
end
