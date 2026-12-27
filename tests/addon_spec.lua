-- Run from the addon directory with Lua 5.1 or 5.2, without Windower.
-- Deliver IPC one frame later. Clients run independent copies of the addon.
local clients, queue, frame, zone = {}, {}, 0, 38
local size, leader, fps = 13, 3, 10
local drop_answer, drop_release = false, false
local drop_vote, drop_complete, silent_client
local function noop() end
-- Match the color control pairs removed by Windower's chat library.
if not string.strip_colors then
    function string.strip_colors(s) return (s:gsub('[\30\31\127].', '')) end
end
-- Synthetic Windower fields. Only item assignments prefilter the raw bag byte.
local blobs, serial = {}, 0
local function make_chunk(id,fields)
    serial=serial+1
    local bag=(id==0x01F and 11 or 15)
    local head=string.char(id,22,serial%256,0)
    local raw=head..string.rep('\0',bag-5)..string.char(fields.Bag or 0)..string.rep('\0',44-bag)
    fields._id, fields._size=id,#raw
    blobs[raw]=fields
    return raw
end
local function parse_mock(_,p) return blobs[p] or (type(p)=='table' and p or nil) end
local function player(i) return {name='Player'..string.char(64+i), id=i, index=i, vitals={hp=100}} end
local trusts=0
local function roster(i)
    local p = {alliance_leader=leader, party1_count=math.min(size,6), party2_count=math.max(0,math.min(6,size-6)), party3_count=math.max(0,size-12)}
    for slot=0,size-1 do
        local key = ({'p','a1','a2'})[math.floor(slot/6)+1] .. (slot%6)
        p[key] = player((i+slot-1)%size+1)
    end
    p.party1_count=p.party1_count+trusts
    for k=1,trusts do p['p'..(size+k-1)]={name='NPC'..k,mob={is_npc=true}} end
    return p
end

local function start(i, saved)
    local c = {events={}, bag={}, chimes={}, notices=0, timers={}, logs={}}
    c.full_notices, c.fanfares = {}, 0
    local function schedule(fn, delay)
        -- Ignore the unrelated history and splash messages.
        if delay == 7 or delay == 10 then return end
        local due = frame+math.ceil(delay*fps)
        local timers = c.timers[due] or {}
        c.timers[due] = timers
        timers[#timers+1] = fn
    end
    local function register(name, fn)
        local list = c.events[name] or {}
        c.events[name] = list
        list[#list+1] = fn
        return list
    end
    function c:fire(event,...)
        for _, fn in ipairs(self.events[event] or {}) do fn(...) end
    end
    local modules = {
        lm_gauges=require('lm_gauges'), lm_floors=require('lm_floors'), lm_receipts=require('lm_receipts'), splash={start_splash=noop}, logger=true,
        config={load=function(_, defaults) c.settings=saved or defaults return c.settings end, save=noop},
        packets={parse=parse_mock},
        images={new=function() return {pos=noop,size=noop,fit=noop,
            show=function() c.check=true end,hide=function() c.check=false end} end},
        texts={new=function() return {hide=noop,show=noop,text=function(_,s)
            c.raw_hud=s
            c.hud=s:gsub('\\cs%([%d,]+%)',''):gsub('\\cr','')
        end} end},
    }
    local w = {
        addon_path='',register_event=register,unregister_event=noop,
        get_windower_settings=function() return {ui_x_res=800,ui_y_res=600} end,
        ffxi={
            get_info=function() return {zone=zone} end,
            get_player=function() return player(i) end,
            get_party=function() return roster(i) end,
            get_items=function(bag) assert(bag==3) return c.bag end,
        },
        send_ipc_message=function(msg) queue[#queue+1]={i,msg} end,
        play_sound=function(path)
            if path=='data/full.wav' then c.fanfares=c.fanfares+1 return end
            assert(path=='data/check.wav')
            c.chimes[#c.chimes+1]=frame
        end,
        add_to_chat=function(_,msg)
            if msg:find('ALL DATA COMPLETE!',1,true) then c.full_notices[#c.full_notices+1]=msg end
            if msg:find('ALL READY!',1,true) then c.notices=c.notices+1 c.last_notice=msg end
        end,
    }
    local env=setmetatable({
        _addon={},windower=w,coroutine={schedule=schedule},log=function(msg)
            c.last_log=msg
            c.logs[#c.logs+1]=msg
        end,
        require=function(k) return assert(modules[k],k) end,
        os={time=function() return 1800000000+math.floor(frame/fps) end,
            clock=function() return frame/fps end,date=os.date},
    },{__index=_G})
    local chunk=assert(loadfile('LimbusMatters.lua','t',env))
    if setfenv then setfenv(chunk,env) end
    chunk()
    c:fire('load')
    clients[i]=c
    return c
end

local function fire(...)
    for _,c in ipairs(clients) do c:fire(...) end
end
local function advance(n, pause_render)
    for _=1,n do
        frame=frame+1
        for _,c in ipairs(clients) do
            local timers=c.timers[frame]
            c.timers[frame]=nil
            for _,fn in ipairs(timers or {}) do fn() end
        end
        local pending=queue
        queue={}
        for _,msg in ipairs(pending) do
            for i,c in ipairs(clients) do
                if drop_answer and i==leader and msg[1]==5 and msg[2]:match(' A%d+$') then
                    drop_answer=false
                elseif drop_release and i==2 and msg[2]:match(' R%d+$') then
                    drop_release=false
                elseif drop_vote and i==leader and msg[1]==5 and msg[2]:match(' [VS]%d+$') then
                    drop_vote=false
                elseif drop_complete and i==drop_complete and msg[2]:match(' C%d+$') then
                    drop_complete=nil
                elseif msg[1]~=i and msg[1]~=silent_client then
                    c:fire('ipc message',msg[2])
                end
            end
        end
        if not pause_render then fire('prerender') end
    end
end
local function has(c,s) return c.hud:find(s,1,true) end
local function check_arrow(c,column)
    local arrow=string.char(226,150,178)
    for line in c.hud:gmatch('[^\n]+') do
        local pos=line:find(arrow,1,true)
        if pos then assert(pos==4+4*(column-1),c.hud) return end
    end
    error('Missing silver arrow')
end
local function chest(c,npc,column)
    c:fire('outgoing chunk',0x05B,{Target=npc,['Automated Message']=true})
    check_arrow(c,column)
end

for i=1,size do start(i) end
local host=clients[leader]
-- Start partway through the Apollyon cycle. Preserve the saved rank-1 entry.
check_arrow(host,1)
chest(host,16933564,3) -- SW4 -> NE5
chest(host,16933565,4) -- NE5 -> SE4
host=start(leader,host.settings)
check_arrow(host,4)
chest(host,16933565,4) -- repeated opening
chest(host,16933566,1)
chest(host,16933563,2)

fire('outgoing chunk',0x05C,{_unknown1=24})
advance(24)
assert(has(host,'SW4 Data 0/13'))
fire('add item',3,1,10045,1) -- Code alone never contributes.
for i=1,size-1 do clients[i]:fire('add item',3,2,9989,1) end
advance(5)
assert(has(host,'SW4 Data 12/13') and has(host,player(size).name))
for _,c in ipairs(clients) do assert(#c.chimes==0 and not c.check) end
local last=frame
clients[size]:fire('add item',3,2,9989,1)
advance(4,true) -- The confirmation exchange must not depend on rendering.
assert(#host.chimes==1 and host.notices==1)
for i,c in ipairs(clients) do if i~=leader then assert(#c.chimes==0) end end
advance(60)
local slots={}
for i,c in ipairs(clients) do
    assert(#c.chimes==1 and c.check and has(c,'ALL READY!'),c.hud)
    assert(not slots[c.chimes[1]],'Overlapping chimes')
    slots[c.chimes[1]]=true
    assert(c.notices==(i==leader and 1 or 0))
end
local first, last_gap, varied = host.chimes[1], nil, false
for i,c in ipairs(clients) do
    if i ~= leader then
        local gap = c.chimes[1]-first
        assert(gap>=2 and gap<=8, 'Chime gap outside test range')
        if last_gap and last_gap~=gap then varied=true end
        first,last_gap=c.chimes[1],gap
    end
end
assert(varied and first-host.chimes[1]>=48 and first-host.chimes[1]<=55)
print(('Last item to leader %.1fs, last chime %.1fs (%d FPS, one frame per IPC hop)'):format(
    (host.chimes[1]-last)/fps,(clients[size].chimes[1]-last)/fps,fps))
host:fire('addon command','status')
assert(host.last_log:find('13/13 - ALL READY!',1,true),host.last_log)

-- The prior bag still lacks the new item for 43 seconds. Then it still
-- contains the item when the removal event arrives.
frame=frame+43*fps
advance(5)
for _,c in ipairs(clients) do
    assert(c.check and #c.chimes==1)
    c.bag[2]={id=9989,count=1}
end
advance(2)
fire('remove item',3,2,9989,1)
advance(3)
assert(has(host,'SW4 Data 0/13') and not host.check)
for _,c in ipairs(clients) do c.bag[2]=nil end

zone=37
fire('zone change',37,38)
check_arrow(host,1)
for i=0,3 do chest(host,16929362+i,(i+1)%4+1) end
clients[size].settings.toggle_sound=false
fire('outgoing chunk',0x05C,{_unknown1=14})
advance(6)
fire('add item',3,2,9959,1)
advance(60)
for i,c in ipairs(clients) do
    assert(c.check and has(c,'N4 Data 13/13'))
    assert(#c.chimes==(i==size and 1 or 2))
end
print('Addon tests passed: rotations, saved state, 13 clients, delayed bags, removals and per-client sound.')

-- Drop a confirmation, then drop the release to just one participant.
-- A later heartbeat should recover it without a second chorus.
clients[size].settings.toggle_sound=true
fire('outgoing chunk',0x05C,{_unknown1=24})
advance(4)
drop_answer,drop_release=true,true
fire('add item',3,3,9966,1)
advance(5)
assert(not drop_answer and drop_release and not host.check)
local previous=host.notices
advance(105)
assert(not drop_release and host.notices==previous+1)
for i,c in ipairs(clients) do
    assert(c.check and #c.chimes==(i==size and 2 or 3))
end
print('Lost answer and lost release both recovered with one chime per client.')

-- A late bag must not stall a valid receipt. A missing client must still
-- prevent the group alert, even if the other twelve received their data.
local function receipt_test(area, code, id, name, other)
    if area~=zone then
        local old=zone
        zone=area
        fire('zone change',zone,old)
    end
    fire('outgoing chunk',0x05C,{_unknown1=code})
    advance(22)
    local before, notices = #host.chimes, host.notices
    local raw='Obtained temporary item: \30\2'..name..'\30\1.\127\49'
    local function receive(c) c:fire('incoming text',raw,'[12:00:00] '..raw,123,123,false) end
    for i=1,size-1 do receive(clients[i]) end
    local late=clients[size]
    late:fire('incoming text',other,raw,123,123,false)
    late:fire('incoming text','(PlayerA) '..raw,raw,123,123,false)
    late:fire('incoming text',raw,raw,13,13,false)
    late:fire('incoming text',raw,raw,8,8,false)
    late:fire('incoming text',raw,raw,123,123,true)
    late:fire('incoming text','Obtained temporary item: Temenos code.',raw,123,123,false)
    advance(30)
    assert(host.notices==notices and #host.chimes==before and has(host,'Data 12/13'),host.hud)
    local start=frame
    receive(late)
    advance(4,true)
    assert(host.notices==notices+1 and #host.chimes==before+1)
    host:fire('addon command','status')
    assert(host.last_log:find('13/13 - ALL READY!',1,true),host.last_log)
    advance(29*fps)
    assert(has(host,'ALL READY!'))
    fire('add item',3,4,id,1)
    for _,c in ipairs(clients) do
        receive(c)
        c.bag[4]={id=id,count=1}
    end
    advance(25)
    assert(host.notices==notices+1 and #host.chimes==before+1)
    print(('%s: leader %.1fs after last receipt, delayed bag 29s, no repeat'):format(
        name,(host.chimes[before+1]-start)/fps))
    fire('remove item',3,4,id,1)
    advance(12)
    assert(has(host,'Data 0/13') and not host.check)
    for _,c in ipairs(clients) do c.bag[4]=nil end
end
receipt_test(37,41,9977,'Temenos central tower F1 data','Obtained temporary item: Temenos central tower F2 data.')
receipt_test(38,35,9994,'Apollyon NE #5 data','Obtained temporary item: Apollyon NW #5 data.')

-- Use real temporary item IDs. Code must neither fill a gap nor be required.
local temenos={9956,9957,9958,9959,9963,9964,9965,9966,9970,9971,9972,9973,9977,9978,9979}
local apollyon={}
for id=9981,9998 do apollyon[#apollyon+1]=id end
local function fill(c,ids,except)
    c.bag={}
    for j,id in ipairs(ids) do
        if id~=except then c.bag[j]={id=id,count=1} end
    end
end
local function fresh(area,ids,except)
    zone,queue=area,{}
    for i=1,size do fill(start(i),ids,i==size and except or nil) end
end
local function check_full(n,sounds,chest_name,skip)
    local total=0
    for i,c in ipairs(clients) do
        local expected=(skip==i and 0 or n)
        assert(#c.full_notices==expected,player(i).name..' alerts '..#c.full_notices..' expected '..expected)
        assert(has(c,'Full Data: 13/13') and has(c,'Chest: '..chest_name),c.hud)
        if expected>0 then
            assert(c.full_notices[expected]:find('(13/13) Recommended chest: '..chest_name..'.',1,true))
        end
        total=total+c.fanfares
    end
    assert(total==sounds,'Fanfares '..total..' expected '..sounds)
end

fresh(38,apollyon,9988) -- Missing SW3, not the current floor.
clients[size].bag[19]={id=10045,count=1}
for _,c in ipairs(clients) do chest(c,16933565,4) end -- NE5 -> SE4
fire('outgoing chunk',0x05C,{_unknown1=35})
advance(75)
for _,c in ipairs(clients) do
    assert(has(c,'NE5 Data 13/13') and has(c,'ALL READY!'),c.hud)
    assert(has(c,'Full Data: 12/13') and has(c,'PlayerM (SW3)'),c.hud)
    assert(#c.full_notices==0 and c.fanfares==0 and #c.chimes==1)
end
clients[4]:fire('addon command','full')
assert(clients[4].last_log=='PlayerM missing: SW3')
leader=6
fire('outgoing chunk',0x05C,{_unknown1=1})
advance(30)
clients[1].settings.toggle_sound=false
clients[size]:fire('add item',3,8,9988,1)
advance(5,true)
for _,c in ipairs(clients) do assert(#c.full_notices==1, 'No IPC-only confirmation') end
advance(5)
check_full(1,1,'SE4')
assert(clients[2].fanfares==1)
clients[size]:fire('add item',3,8,9988,1)
clients[size].bag[8]={id=9988,count=1}
leader=2
fire('outgoing chunk',0x05C,{_unknown1=24})
advance(75)
check_full(1,1,'SE4')
print('Apollyon: earlier SW3 missing despite NE5 ready, all windows alerted in lobby, one sound across leader changes.')

-- A single reload and then a full restart with saved data both stay quiet.
local returning=start(7,clients[7].settings)
fill(returning,apollyon)
advance(95)
check_full(1,1,'SE4',7)
fresh(37,temenos)
advance(70)
check_full(0,0,'N4')
fire('zone change',37,37)
fire('addon command','regroup')
advance(55)
check_full(0,0,'N4')

-- One client disappears while its previous complete heartbeat is fresh.
-- The coordinator must verify even the previously complete clients.
clients[1]:fire('addon command','full','off')
assert(clients[1].settings.full_alert==false)
clients[size]:fire('remove item',3,3,9958,1)
advance(12)
silent_client=4
clients[size].bag[3]=nil
clients[size]:fire('add item',3,3,9958,1)
advance(82)
assert(has(clients[2],'Unknown: PlayerD'),clients[2].hud)
for _,c in ipairs(clients) do assert(#c.full_notices==0 and c.fanfares==0) end
silent_client=nil
drop_vote,drop_complete=true,8
advance(125)
assert(not drop_vote and not drop_complete)
check_full(1,1,'N4',1)
clients[1]:fire('addon command','full','on')
clients[size].bag[3]={id=9958,count=1}
advance(33)
check_full(1,1,'N4',1)
print('Temenos: reload, absent peer, lost vote, lost release, per-character opt-out and reactivation.')

-- Simultaneous last floor and collection. All 13 still play their floor
-- chimes. After actual data consumption the next set can announce again.
fresh(37,temenos,9979)
fire('outgoing chunk',0x05C,{_unknown1=43})
advance(32)
clients[size]:fire('add item',3,15,9979,1)
advance(75)
check_full(1,1,'N4')
for _,c in ipairs(clients) do assert(#c.chimes==1 and has(c,'C3 Data 13/13')) end
fire('remove item',3,4,9959,1)
fire('remove item',3,6,9964,1)
advance(16)
clients[1]:fire('addon command','full')
assert(clients[1].last_log=='PlayerM missing: N4, W2',clients[1].last_log)
fire('add item',3,4,9959,1)
advance(15)
for _,c in ipairs(clients) do assert(#c.full_notices==1) end
fire('add item',3,6,9964,1)
advance(45)
check_full(2,2,'N4')
print('C3 and Full Data together: 13 floor chimes preserved, one celebration per collection.')

-- Change leaders with the previous leader's request still on the wire.
-- Local chest orders can differ. Each hint must match its own arrow.
fresh(37,temenos,9956)
chest(clients[3],16929362,2) -- N4 -> W4 for this character only.
advance(35)
for _,c in ipairs(clients) do c.settings.toggle_sound=false end
clients[size]:fire('add item',3,1,9956,1)
advance(1)
local pending_query=false
for _,msg in ipairs(queue) do
    if msg[1]==leader and msg[2]:match(' F%d+$') then pending_query=true end
end
assert(pending_query,'Expected a full check in transit')
leader=7
advance(90)
for i,c in ipairs(clients) do
    local which=i==3 and 'W4' or 'N4'
    assert(#c.full_notices==1 and c.fanfares==0 and has(c,'Chest: '..which),c.hud)
    assert(c.full_notices[1]:find('Recommended chest: '..which,1,true))
end
silent_client=9
advance(80)
assert(has(clients[leader],'Unknown: PlayerI') and not has(clients[leader],'Chest:'))
silent_client=nil
advance(75)
for _,c in ipairs(clients) do assert(#c.full_notices==1 and has(c,'Chest:')) end
print('In-flight leader change, per-window chest order, muted group and silent reconfirmation passed.')

local saved_dialog=package.loaded.dialog
package.loaded.dialog={
    open_dat_by_zone_id=function(z,lang)
        assert((z==37 or z==38) and lang=='english')
        return {read=function() return 'dat' end,close=noop}
    end,
    encode_string=function(s) return s end,
    get_ids_matching_entry=function(_,s)
        assert(s:find('Obtained temporary item:',1,true))
        return {7070}
    end,
    get_entry=function(_,id) assert(id==7070) return '\31yObtained temporary item: \1\5#\130\128\128\128.\1271\0\7' end,
}

-- A slow bag must not evict an earlier receipt after one minute. Replay
-- the NW4 order with synthetic packet ids and no usable chat on one client.
-- A missing local report, including a KO, must not be inferred from peers.
local function early_floor()
    zone,queue,leader=38,{},3
    local late=size
    for i=1,size do start(i) end
    local host=clients[leader]
    fire('outgoing chunk',0x05C,{_unknown1=14})
    advance(25)
    local function receipt(c)
        local t='Obtained temporary item: Apollyon NW #4 data.'
        c:fire('incoming text',t,t,121,121,false)
    end
    for i=1,size-1 do receipt(clients[i]) end
    advance(5)
    assert(has(host,'NW4 Data 12/13'))
    frame=frame+91*fps
    advance(42)
    assert(has(host,'NW4 Data 12/13') and host.notices==0)
    local function incoming(id,p,modified,injected,blocked)
        clients[late]:fire('incoming chunk',id,p,modified,injected,blocked)
    end
    local function grant(owner,index,msg,item)
        return make_chunk(0x02A,{Player=owner,['Player Index']=index,['Message ID']=msg,['Param 1']=item})
    end
    local ok=grant(late,late,7070,9984)
    incoming(0x02A,ok,ok,true,false)
    incoming(0x02A,ok,ok,false,true)
    incoming(0x02A,grant(1,1,7070,9984),ok)
    incoming(0x02A,grant(0,0,7070,9984))
    incoming(0x02A,grant(late,1,7070,9984))
    incoming(0x02A,grant(late,late,6395,9984))
    incoming(0x02A,make_chunk(0x02A,{Player=late,['Message ID']=7070,['Param 2']=9984}))
    incoming(0x02A,make_chunk(0x027,{Player=late,['Player Index']=late,['Message ID']=7070,['Param 1']=9984}))
    incoming(0x02A,grant(late,late,7070,10045))
    incoming(0x02A,grant(late,late,7070,9995))
    incoming(0x02A,grant(late,late,7070,9959))
    incoming(0x027,make_chunk(0x027,{Player=late,['Message ID']=7070,['Param 1']=9984}))
    incoming(0x053,make_chunk(0x053,{param=9984,['Message ID']=7070}))
    incoming(0x075,string.rep('\0',36)..'\2\0\0\0'..string.rep('d',100))
    for _,id in ipairs({0x01F,0x020}) do
        incoming(id,make_chunk(id,{Bag=0,Index=1,Count=1,Item=9984}))
        incoming(id,make_chunk(id,{Bag=3,Index=0,Count=1,Item=9984}))
        incoming(id,make_chunk(id,{Bag=3,Index=1,Count=0,Item=9984}))
        incoming(id,make_chunk(id,{Bag=3,Index=1,Count=1,Item=9983}))
        incoming(id,make_chunk(id,{Bag=3,Index=1,Count=1,Item=9984}),nil,true)
        incoming(id,'bad')
    end
    advance(12)
    assert(host.notices==0 and has(host,'NW4 Data 12/13'),host.hud)
    incoming(0x02A,grant(late,late,0x8000+7070,9984))
    advance(4,true)
    assert(host.notices==1 and #host.chimes==1)
    incoming(0x02A,ok)
    receipt(clients[late])
    fire('add item',3,2,9984,1)
    advance(65)
    for _,c in ipairs(clients) do assert(#c.chimes==1) end
    fire('remove item',3,2,9984,1)
    incoming(0x02A,ok)
    receipt(clients[late])
    advance(15)
    assert(has(host,'NW4 Data 0/13'))
    print('Local receipt: 91s bag delay, no credit for another player, gauge, Code or invalid messages.')
    -- Positive temporary assignment, independent of dialog data or chat.
    fire('zone change',37,38)
    fire('outgoing chunk',0x05C,{_unknown1=14})
    advance(22)
    for i,c in ipairs(clients) do
        local kind=i%2==0 and 0x020 or 0x01F
        c:fire('incoming chunk',kind,make_chunk(kind,{Bag=3,Index=2,Count=1,Item=9959}))
    end
    advance(65)
    assert(host.notices==2 and has(host,'N4 Data 13/13'))
    for _,c in ipairs(clients) do assert(#c.chimes==2) end
    fire('incoming chunk',0x02A,{['Message ID']=7281,['Param 1']=4})
    incoming(0x02A,grant(late,late,7070,9959))
    advance(24)
    assert(has(host,'N4 Data 0/13'),host.hud)
    print('Both assignment paths passed in Temenos. Confirmed opening cleared stale evidence.')
end
early_floor()
package.loaded.dialog=saved_dialog

-- New advisory regression tests run inside the 13-client mock above.
do
    local function test_raw(n)
        return string.rep('\0',36)..'\2'..string.rep('\0',23)..string.char(n)..string.rep('\0',111)
    end
    local function begin()
        clients, queue, zone, leader, silent_client, frame, size = {}, {}, 38, 3, nil, 0, 13
        for i=1,size do start(i) end
        fire('outgoing chunk',0x05C,{_unknown1=31})
        advance(21)
        assert(has(clients[3],'NE1 Data 0/13'))
    end
    local function progress(c, v, injected, blocked)
        c:fire('incoming chunk',0x075,test_raw(v),nil,injected,blocked)
    end
    local function run_bars(last)
        for n=0,90,10 do
            for i,c in ipairs(clients) do if i < 13 or last then progress(c,n) end end
        end
        for i,c in ipairs(clients) do if i < 13 or last then progress(c,0) end end
    end
    local function received(limit)
        for i=1,limit do clients[i]:fire('incoming text','Obtained temporary item: Apollyon NE #1 data.',nil,121,nil,false) end
    end
    local function pending(expect)
        for _,c in ipairs(clients) do
            assert((not not has(c,'Bars complete'))==expect, c.hud)
            assert(not has(c,'ALL READY!') and not c.check and c.notices==0 and #c.chimes==0 and c.fanfares==0,c.hud)
        end
    end
    begin()
    run_bars(true)
    advance(8)
    pending(false) -- No new receipt or inventory evidence on any client.
    received(8)
    advance(6)
    pending(true)
    for _,c in ipairs(clients) do
        assert(has(c,'NE1 Data 8/13') and has(c,'Full Data: 0/13'), c.hud)
        assert(has(c,'Data pending'))
    end
    advance(70)
    pending(true)
    for i=9,13 do clients[i]:fire('add item',3,1,9990,1) end
    advance(64)
    for _,c in ipairs(clients) do
        assert(not has(c,'Bars complete') and has(c,'ALL READY!') and #c.chimes==1 and c.fanfares==0,c.hud)
    end
    print('13 clients: advisory only with real corroboration. No duplicate sounds, false ownership, chest or chime.')
    begin()
    received(12)
    run_bars(false)
    local last=clients[13]
    for v=0,80,10 do progress(last,v) end
    progress(last,90,true,false)
    progress(last,90,false,true)
    progress(last,0)
    advance(13)
    pending(false)
    for v=0,90,10 do progress(last,v) end
    progress(last,0)
    advance(1)
    fire('outgoing chunk',0x05C,{_unknown1=32})
    advance(23)
    pending(false)
    assert(has(clients[1],'NE2 Data 0/13'))
    print('A missing cycle, blocked/injected traffic and a warp during the stable-zero check were all rejected.')
    begin()
    run_bars(true)
    silent_client=13
    received(7)
    advance(75)
    assert(not has(clients[3],'Bars complete') and has(clients[3],'Unknown'),clients[3].hud)
    silent_client=nil
    print('Missing member prevented advisory.')
    begin()
    fire('outgoing chunk',0x05C,{_unknown1=41})
    advance(24)
    for i,c in ipairs(clients) do
        if i~=13 then c:fire('add item',3,1,9990,1) end
    end
    advance(5)
    for _,v in ipairs({0,255,8,16,24,32,40,48,56,64,72,80,88,96,0}) do
        for _,c in ipairs(clients) do progress(c,v) end
    end
    for i=1,7 do clients[i]:fire('add item',3,2,9995,1) end
    advance(11)
    pending(false) -- Player M lacks NE1, although SE1 progress is complete.
    clients[13]:fire('add item',3,1,9990,1)
    advance(12)
    pending(true)
    assert(has(clients[1],'SE1 Data 7/13'))
    print('SE1: 8-point progress, divergent NE1 inventory and late recovery passed.')
    begin()
    for i,c in ipairs(clients) do
        local seq=i==13 and {60,70,80,70,70,80,90,0,90,0} or {70,80,90,0}
        for _,v in ipairs(seq) do progress(c,v) end
    end
    fire('incoming text','Acquired Apollyon Units: 0.\r\nRemaining Apollyon Units: 134000.\r\nTotal Apollyon Units: 516000/516000.',nil,121,nil,false)
    advance(9)
    pending(false)
    received(12)
    advance(6)
    pending(true)
    fire('addon command','bars','off')
    advance(3)
    pending(false)
    for _,c in ipairs(clients) do
        assert(c.settings.gauge_trial==false)
    end
    run_bars(true)
    advance(10)
    pending(false)
    clients[13]:fire('add item',3,1,9990,1)
    advance(65)
    for _,c in ipairs(clients) do
        assert(has(c,'ALL READY!') and #c.chimes==1,c.hud)
    end
    local reloaded=start(1,clients[1].settings)
    reloaded:fire('addon command','trial')
    assert(reloaded.last_log:find('OFF',1,true))
    reloaded:fire('addon command','bars','on')
    assert(reloaded.settings.gauge_trial==true)
    print('13 clients: late starts, repeated samples, Units ignored, bar toggle and independent floor alerts passed.')
    begin()
    received(12)
    run_bars(false)
    for _,v in ipairs({80,88,96,0}) do progress(clients[13],v) end
    advance(13)
    pending(false)
    print('A different final pattern on the delayed client blocked the hint.')

    -- Inspect the actual text passed to Windower, including color escapes.
    local green, gray, silver, yellow = '15,235,15','110,110,110','192,192,192','255,215,0'
    local function cell(c,label)
        local pattern = label:gsub('%-','%%-')
        return assert(c.raw_hud:match('\\cs%(([%d,]+)%)'..pattern..'%s*\\cr'),c.raw_hud)
    end
    local function check_cell(label, expected, blink)
        local seen={}
        for j=1,12 do
            advance(1)
            for i,c in ipairs(clients) do
                local tint=cell(c,label)
                assert(tint==expected or (blink and tint==silver),i..' '..label..' expected '..expected..' got '..tint)
                if tint==expected then seen[i]=true end
            end
        end
        for i=1,#clients do assert(seen[i],'Missing base color on client '..i) end
    end
    local function warp(code) fire('outgoing chunk',0x05C,{_unknown1=code}) end
    local function nw1()
        begin()
        warp(11)
        advance(23)
        for i=1,10 do clients[i]:fire('add item',3,1,9981,1) end
        advance(6)
        check_cell('NW1',gray,true) -- Even on the ten clients with real data.
        run_bars(true)
        advance(9)
        pending(true)
        check_cell('NW1',yellow,true)
    end
    local function finish_nw1()
        for i=11,13 do clients[i]:fire('add item',3,1,9981,1) end
    end
    local function check_concert(label)
        local slots={}
        for i,c in ipairs(clients) do
            assert(#c.chimes==1 and not slots[c.chimes[1]], i..' chimes '..#c.chimes)
            slots[c.chimes[1]]=true
            assert(not c.check and not has(c,'ALL READY!') and c.fanfares==0,c.hud)
            assert(c.notices==(i==leader and 1 or 0))
            if i==leader then assert(c.last_notice:find(label..' Data '..size..'/'..size,1,true),c.last_notice) end
        end
    end
    nw1()
    clients[1]:fire('outgoing chunk',0x05C,{_unknown1=12})
    advance(7)
    check_cell('NW1',yellow,true) -- staggered movement
    warp(12)
    advance(25)
    check_cell('NW1',yellow,false)
    check_cell('NW2',gray,true)
    drop_answer,drop_release=true,true
    finish_nw1()
    advance(6)
    assert(not drop_answer and drop_release)
    for _,c in ipairs(clients) do
        assert(cell(c,'NW1')==yellow and #c.chimes==0 and has(c,'NW2 Data 0/13'),c.hud)
    end
    advance(115)
    check_cell('NW1',green,false)
    check_cell('NW2',gray,true)
    check_concert('NW1')
    for _,c in ipairs(clients) do
        assert(has(c,'NW2 Data 0/13') and not has(c,'Bars complete'))
    end
    fire('add item',3,2,9982,1)
    advance(70)
    check_cell('NW2',green,true)
    for _,c in ipairs(clients) do assert(c.check and #c.chimes==2 and has(c,'ALL READY!')) end
    fire('remove item',3,1,9981,1)
    advance(6)
    check_cell('NW1',gray,false)
    print('NW1 gray/yellow/green, staggered warps, lost vote/release, 13 delayed chimes, NW2 independence and item removal passed.')

    nw1()
    warp(1)
    advance(20)
    check_cell('NW1',yellow,false)
    finish_nw1()
    advance(75)
    check_cell('NW1',green,false)
    check_concert('NW1')
    print('Lobby confirmation and chime after an early exit passed.')

    nw1()
    warp(12)
    advance(6)
    silent_client=13
    finish_nw1()
    advance(80)
    for _,c in ipairs(clients) do assert(#c.chimes==0) end
    assert(cell(clients[3],'NW1')==gray and has(clients[3],'Unknown'))
    silent_client=nil
    advance(94)
    check_cell('NW1',green,false)
    check_concert('NW1')
    print('An absent report could not turn a previous floor green or ring early.')

    nw1()
    warp(12)
    advance(9)
    fire('addon command','bars','off')
    advance(4)
    check_cell('NW1',gray,false)
    fire('addon command','group','off')
    advance(3)
    for i,c in ipairs(clients) do
        if i<=10 then c.bag[1]={id=9981,count=1} end
    end
    advance(8)
    for i,c in ipairs(clients) do assert(cell(c,'NW1')==(i<=10 and green or gray)) end
    -- An explicit floor after a simultaneous reload has no warp to start from.
    clients,queue,frame={}, {},0
    for i=1,size do start(i) end
    fire('addon command','floor','NW4')
    advance(25)
    local seen_silver=false
    for j=1,12 do
        advance(1)
        if cell(clients[1],'NW4')==silver then seen_silver=true end
    end
    assert(seen_silver,'Manual floor never flashed')
    check_cell('NW4',gray,true)
    -- A staggered SE2 -> SE3 warp can leave the coordinator one floor
    -- ahead of some followers. No valid bar on the leader is required.
    local function apollyon_visit(code,id,label,sequence,show_hint)
        clients,queue,frame,size,leader,zone={}, {},0,12,3,38
        for i=1,size do start(i) end
        warp(code)
        advance(23)
        for _,v in ipairs(sequence) do
            for _,c in ipairs(clients) do progress(c,v) end
        end
        for i=1,11 do clients[i]:fire('add item',3,1,id,1) end
        advance(12)
        pending(show_hint)
        check_cell(label,show_hint and yellow or gray,true)
        for _,c in ipairs(clients) do assert(has(c,label..' Data 11/12'),c.hud) end
    end
    apollyon_visit(42,9996,'SE2',{81,99,0},false)
    for _,i in ipairs({12,leader}) do
        clients[i]:fire('outgoing chunk',0x05C,{_unknown1=43})
    end
    advance(2)
    clients[12]:fire('add item',3,1,9996,1)
    advance(2)
    for i,c in ipairs(clients) do
        if i~=12 and i~=leader then c:fire('outgoing chunk',0x05C,{_unknown1=43}) end
    end
    advance(90)
    check_cell('SE2',green,false)
    check_cell('SE3',gray,true)
    check_concert('SE2')
    for _,c in ipairs(clients) do
        assert(has(c,'SE3 Data 0/12') and has(c,'Full Data: 0/12'),c.hud)
    end

    -- Both new patterns can advise, including an echo followed by
    -- the first kill of the next cycle. No real Data means no chime.
    for _,case in ipairs({
        {21,9986,'SW1',{72,81,90,99,90,99,0,9}},
        {11,9981,'NW1',{56,67,78,67,78,90,0,90,0,11}},
    }) do
        local code,id,label,seq=unpack(case)
        apollyon_visit(code,id,label,seq,true)
        warp(code+1)
        advance(80)
        check_cell(label,yellow,false)
        pending(false)
        clients[12]:fire('add item',3,1,id,1)
        advance(80)
        check_cell(label,green,false)
        check_concert(label)
    end
    print('12 clients: staggered SE2 without hint, NW and SW with hints, one chime each.')

    -- Temenos must finish the old floor even if the leader's bag catches
    -- up after everyone warps. The new floor must never inherit the hint.
    local function temenos_late(code,id,label,cell_name,values)
        clients,queue,frame,size,leader,zone={}, {},0,13,3,37
        for i=1,size do start(i) end
        warp(code)
        advance(23)
        for _,v in ipairs(values) do
            for _,c in ipairs(clients) do progress(c,v) end
        end
        advance(8)
        pending(false)
        for i,c in ipairs(clients) do
            if i~=leader then c:fire('add item',3,1,id,1) end
        end
        advance(7)
        pending(true)
        check_cell(cell_name,yellow,true)
        for _,c in ipairs(clients) do
            assert(has(c,label..' Data 12/13') and has(c,'Full Data: 0/13'),c.hud)
        end
        warp(code+1)
        advance(25)
        check_cell(cell_name,yellow,false)
        clients[leader]:fire('add item',3,1,id,1)
        advance(80)
        check_cell(cell_name,green,false)
        check_concert(label)
        for _,c in ipairs(clients) do
            assert(has(c,label:sub(1,1)..'2 Data 0/13') and not has(c,'Bars complete'),c.hud)
        end
    end
    temenos_late(11,9956,'N1','N-1',{10,0,10,70,80,90,0,90,0,10})
    temenos_late(41,9977,'C1','C-1',{13,0,73,80,73,80,86,93,86,93,0,93,0,6})
    print('Temenos: verified yellow, late leader inventory, 13 chimes and clean next-floor HUD.')

    -- The progress bar includes visible trusts. The count, votes and
    -- concert must always use just the human characters.
    for _,case in ipairs({
        {2,0,38,21,9986,'SW1',{57,76,95,0}},
        {3,0,37,41,9977,'C1',{60,75,90,0}},
        {4,0,38,11,9981,'NW1',{42,63,85,0}},
        {2,3,37,11,9956,'N1',{40,60,80,0}},
        {3,3,38,11,9981,'NW1',{56,75,93,0}},
        {6,0,38,21,9986,'SW1',{60,75,90,0}},
        {12,0,37,41,9977,'C1',{82,90,97,0}},
    }) do
        local players,npcs,area,code,id,label,seq=unpack(case)
        clients,queue,frame,size,leader,zone,trusts={}, {},0,players,1,area,npcs
        for i=1,size do start(i) end
        warp(code)
        advance(23)
        for _,v in ipairs(seq) do
            for _,c in ipairs(clients) do progress(c,v) end
        end
        for i=1,size-1 do clients[i]:fire('add item',3,1,id,1) end
        advance(14)
        pending(true)
        for _,c in ipairs(clients) do
            assert(has(c,label..' Data '..(size-1)..'/'..size),c.hud)
        end
        clients[size]:fire('add item',3,1,id,1)
        advance(69)
        for _,c in ipairs(clients) do assert(has(c,'ALL READY!') and #c.chimes==1,c.hud) end
    end
    trusts=0
    print('Small groups, trusts and 12-player Central passed.')

    clients,queue,frame,size,leader,zone={}, {},0,1,1,37
    local solo=start(1)
    solo.bag[1]={id=9959,count=1}
    advance(15)
    check_cell('N-4',green,false)
    check_cell('N-3',gray,false)
    print('Bar opt-out, personal colors with group disabled and solo Temenos passed.')

end
