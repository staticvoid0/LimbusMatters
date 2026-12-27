local Gauges = require('lm_gauges')
local function sequence(values,ko,label,size)
    label=label or 'NW1'
    local area=label:match('^[NS][WE]%d$') and 'Apollyon' or 'Temenos'
    local g=Gauges.new()
    local f={me='A',area=area,team='99',grouped=true,
        floor=1,retired={},announced={},zone={index={[1]=1},label={[1]=label}},
        members={A=true,B=true},peers={A={floor=1,team='99'},B={floor=1,team='99'}},
        status={count=0,total=2,participants=size or 13,missing={},unknown={'A','B'}}}
    g:update(f,4)
    local tokens={}
    for i,v in ipairs(values) do
        local t=g:sample(v,i~=ko,5)
        if t then tokens[#tokens+1]=t end
    end
    return g,tokens,f
end
local valid={0,10,20,30,40,50,60,70,80,90,0}
local eight={0,255,8,16,24,32,40,48,56,64,72,80,88,96,0}
local a,b=sequence(eight,nil,'SW2')
assert(a:finish(b[1],true,6))
for i=3,#eight do
    local r,u=sequence(eight,i,'SW2')
    assert(not r:finish(u[1],true,6),'KO during 8-point cycle')
end
for i=1,#valid do
    local g,t=sequence(valid,i)
    assert(not g:finish(t[1],true,6),'KO during sequence')
end
for _,case in ipairs({
    {0,255,8,16,24,32,40,48,56,64,72,80,88,96,0},
    {0,255,50,60,70,80,90,0}, {255,60,70,80,90,0},
    {10,20,10,10,20,30,40,50,60,70,80,90,0},
    {0,255,10,255,10,70,80,90,0}, {70,80,90,0},
    {70,80,70,70,80,90,90,0,0}, {80,88,80,88,96,0},
    {80,88,96,88,88,96,0}, {80,88,96,0,96,0}
}) do
    local passed=0
    for _,label in ipairs({'NW1','SW2'}) do
        local g,t=sequence(case,nil,label)
        if #t>0 and g:finish(t[#t],true,6) then passed=passed+1 end
    end
    assert(passed==1,table.concat(case,','))
end
for _,case in ipairs({
    {0,10,0}, {0,90,0}, {80,90,0}, {70,90,0},
    {80,96,0}, {88,96,0}, {70,80,0}, {70,80,88,96,0},
    {0,8,16,24,32,40,48,56,64,72,80,88,96,255,0},
    {0,8,16,24,32,40,48,56,64,72,80,88,0},
    {70,80,70,90,0}, {70,80,90,80,0}, {70,80,90,0,255},
    {0,10,20,30,40,50,60,70,80,90,255,0},
    {0,10,20,30,40,50,60,70,80,90,0,90},
    {70,80,90,0,8}, {80,88,96,0,10}, {70,80,90,0,20}, {80,88,96,0,16},
    {70,80,90,10}, {80,88,96,8}, {88,96,0,8}, {80,90,0,10},
    {80,88,96,0,8,16}, {70,80,90,0,10,20}, {80,88,96,0,8,255}
}) do
    for _,label in ipairs({'NW1','SW2'}) do
        local g,t=sequence(case,nil,label)
        for _,token in ipairs(t) do assert(not g:finish(token,true,6),table.concat(case,',')) end
    end
end
-- SW2: a terminal bounce restarts the check. A kill 320 ms after
-- the second zero must neither cancel it nor grant an early finish.
for _,step in ipairs({8,10}) do
    local tail=step==8 and {80,88,96,0,96,0} or {70,80,90,0,90,0}
    local label=step==8 and 'SW2' or 'NE1'
    local r,u=sequence(tail,nil,label)
    assert(#u==2 and not r:finish(u[1],true,5))
    local token,reason=r:sample(step,true,5.320)
    assert(not token and reason=='next-step' and r.pending==u[2] and not r.done)
    assert(not r:sample(step,true,5.400))
    assert(r:finish(u[2],true,6) and not r:finish(u[2],true,6))
    local down,q=sequence(tail,nil,label)
    down:sample(step,false,5.320)
    assert(not down:finish(q[2],true,6))
    local late,k=sequence(tail,nil,label)
    late:sample(step,true,5.320)
    assert(not late:finish(k[2],false,6))
end
local cycle,timer=sequence({0,10,20,30,40,50,60,70,80,90,0,10})
assert(#timer==1 and cycle:finish(timer[1],true,6))
print('First matching increment preserved the original timer, including final bounces and KO guards.')
local g,t=sequence({0,10,20,10,20,30,40,50,60,70,80,90,0,90,0})
assert(#t==2 and not g:finish(t[1],true,6) and g:finish(t[2],true,6))
assert(not g:finish(t[2],true,7))
local h,q=sequence(valid)
assert(not h:finish(q[1],false,6))
local bounce=sequence({70,80,90,0,90})
assert(not bounce:sample(0,true,6.01))
local lag=sequence({70,80,90,80})
lag:sample(90,true,6.01)
assert(not lag:sample(0,true,6.02))
print('Late starts, KO, jumps, resets, inactivity, bounded echoes and reset callbacks passed.')

-- Additional Apollyon tails. A quick kill may produce the next
-- increment while the reset timer is still running.
for _,seq in ipairs({
    {9,18,27,36,45,54,63,72,81,90,99,0},
    {11,22,33,45,56,67,78,90,0},
    {9,72,81,90,99,90,99,0,99,0,9},
    {11,56,67,78,67,78,90,0,90,0,11},
}) do
    local label=seq[1]==9 and 'SE2' or 'NW1'
    local g,t,f=sequence(seq,nil,label,12)
    assert(#t>0 and g:finish(t[#t],true,6) and g.stride==seq[1],table.concat(seq,','))
    assert(select(2,g:receive(f,'lm_gauge_v3 Apollyon B 99 1 6 '..seq[1]..' 12',6)))
    for i=1,#seq do
        local down,tokens=sequence(seq,i,label,12)
        assert(not down:finish(tokens[#tokens],true,6),'KO on step '..i)
    end
    for _,label in ipairs({'N1','W3','E4','C2'}) do
        local _,bad=sequence(seq,nil,label)
        assert(#bad==0)
    end
end
for _,seq in ipairs({
    {90,99,0},{78,90,0},{81,90,0},{67,78,0},{67,90,0},{81,99,0},
    {67,78,90,99,0},{81,90,99,255,0},{81,90,99,0,11},{67,78,90,0,9},
    {81,90,99,0,9,18},{67,78,90,0,11,22},{67,78,90,0,90},{81,90,99,0,99},
}) do
    for _,label in ipairs({'NE1','SE4'}) do
        local g,t=sequence(seq,nil,label,12)
        for _,token in ipairs(t) do assert(not g:finish(token,true,6),table.concat(seq,',')) end
    end
end
print('Apollyon: 9 and 11, echoes, zero bounces, KO, truncated tails and cross-area guards passed.')

-- Temenos: a 15-step bar has a nonuniform tail and can echo 73 before 80.
local central={13,0,6,0,6,13,20,26,33,40,46,53,60,66,73,80,86,93,0}
for i=1,#central do
    local cg,ct=sequence(central,i,'C1')
    assert(not cg:finish(ct[1],true,6),'KO on Central')
end
for _,values in ipairs({
    {6,0,6}, {13,0}, {80,0}, {86,93,0}, {80,93,0}, {80,86,0},
    {80,86,93,255,0}, {80,86,93,0,13}, {80,86,93,0,6,13},
    {80,86,93,0,93}, {80,86,93,0,8}, valid,eight
}) do
    local cg,ct=sequence(values,nil,'C3')
    for _,token in ipairs(ct) do assert(not cg:finish(token,true,6)) end
end
for _,label in ipairs({'C1','C2','C3'}) do
    local cg,ct,cf=sequence({80,73,80,86,80,86,93,86,93,0,93,0,6},nil,label)
    assert(#ct==2 and not cg:finish(ct[1],true,6) and cg:finish(ct[2],true,6))
    assert(cg:message(cf)=='lm_gauge_v3 Temenos A 99 1 6 6 13')
    for _,wrong in ipairs({'8','10','15'}) do
        assert(not select(2,cg:receive(cf,'lm_gauge_v3 Temenos B 99 1 6 '..wrong..' 13',6)))
    end
    assert(select(2,cg:receive(cf,'lm_gauge_v3 Temenos B 99 1 6 6 13',6)))
end
for _,wing in ipairs({'N','W','E'}) do
    for level=1,4 do
        local label=wing..level
        local og,ot,of=sequence(valid,nil,label)
        assert(#ot==1 and og:finish(ot[1],true,6))
        assert(not select(2,og:receive(of,'lm_gauge_v3 Temenos B 99 1 6 6 13',6)))
        for _,other in ipairs({eight,central}) do
            local _,ignored=sequence(other,nil,label)
            assert(#ignored==0)
        end
    end
end
local _,outside=sequence(central)
assert(#outside==0)
for _,label in ipairs({'C4','N5','Code','Unknown'}) do
    local bad,bt=sequence(valid,nil,label)
    assert(#bt==0 and not bad.floor)
end
print('Temenos: 15 floors, area-specific patterns, transient zeroes, KO and IPC validation passed.')

local f={me='A',area='Apollyon',members={A=true,B=true},team='99',grouped=true,
    floor=9990,retired={},announced={},peers={},zone={index={[9990]=1},label={[9990]='NE1'}},
    status={count=0,total=2,participants=13,missing={'A','B'},unknown={}}}
f.peers.A={bits='02',floor=f.floor,team=f.team}
f.peers.B={bits='01',floor=f.floor,team=f.team}
local function begin()
    local r=Gauges.new()
    f.status.count,f.status.missing,f.peers.A.bits=0,{'A','B'},'02'
    r:update(f,100)
    f.status.count,f.status.missing,f.peers.A.bits=1,{'B'},'12'
    r:update(f,102)
    return r
end
local r=begin()
local function send(msg)
    local handled,accepted,why=r:receive(f,'lm_gauge_v3 '..msg..' 13',102)
    assert(handled)
    return accepted,why
end
for _,msg in ipairs({'garbage','Apollyon C 99 9990 102 10','Apollyon B 98 9990 102 8',
    'Apollyon B 99 9991 102 8','Temenos B 99 9990 102 10','Apollyon A 99 9990 102 12',
    'Apollyon A 99 9990 103 8','Apollyon A 99 9990 99 8'}) do
    assert(not send(msg))
end
assert(send('Apollyon B 99 9990 102 10'))
assert(not send('Apollyon B 99 9990 102 10'))
assert(not r:update(f,102)) -- real gain with no matching bar
assert(not send('Apollyon A 99 9990 102 8')) -- rejected before recording a mixed stride
assert(not r:update(f,102)) -- incompatible bar
r=begin()
assert(send('Apollyon A 99 9990 102 10'))
assert(send('Apollyon B 99 9990 102 10'))
assert(not r:update(f,109)) -- stale
r=begin()
assert(send('Apollyon A 99 9990 102 10'))
assert(send('Apollyon B 99 9990 102 10'))
assert(r:update(f,102))
f.status.unknown={'A'}
assert(not r:update(f,103))
f.status.unknown={}
assert(not r:update(f,111))
f.team='100'
assert(not r:update(f,111) and not next(r.seen))
f.area='Temenos'
assert(not r:update(f,112) and not r:matches(f))
print('Fresh matching gain, stride, roster, peer, area, team and timeout checks passed.')

-- Reference kill counts under full credit, indexed by participant count.
-- The larger sizes include projections. Test the arithmetic separately
-- from recorded 12/13-character tails and the inventory checks above.
local combinations=0
for _,case in ipairs({
    {80, {4,5,5,5,5,6,6,7,7,8,8,9,10,12,14,16,20,27}, {'NW','NE','N','W','E'}},
    {100,{5,6,6,6,7,7,8,8,9,10,10,12,13,15,17,20,25,34}, {'SW','SE'}},
    {120,{6,7,7,8,8,8,9,10,10,11,12,14,15,18,20,24,30,40}, {'C'}},
}) do
    local target,counts,wings=unpack(case)
    for size,kills in ipairs(counts) do
        local values,points={},0
        for i=1,kills-1 do
            points=points+21-size
            assert(points<target)
            values[i]=math.floor(points*100/target)
        end
        assert(points+21-size>=target)
        values[kills]=0
        for _,wing in ipairs(wings) do
            local levels=wing=='C' and 3 or (wing=='NW' or wing=='NE') and 5 or 4
            for level=1,levels do
                local trial,tokens=sequence(values,nil,wing..level,size)
                assert(#tokens==1 and trial:finish(tokens[1],true,6),wing..level..' size '..size)
                assert(trial.stride==values[1])
                combinations=combinations+1
            end
        end
    end
end
assert(combinations==594)
for _,size in ipairs({0,19,2.5}) do assert(not sequence(valid,nil,'NW1',size).floor) end
for _,label in ipairs({'NW6','SE5','SW5','NE0'}) do assert(not sequence(valid,nil,label,13).floor) end
for _,case in ipairs({
    {'C1',{75,82,90,97,0,7}}, {'W3',{56,67,78,90,0,11}},
    {'NE1',{56,67,78,90,0,11}}, {'SE2',{72,81,90,99,0,9}},
}) do
    local trial,tokens=sequence(case[2],nil,case[1],12)
    assert(#tokens==1 and trial:finish(tokens[1],true,6))
    local _,wrong=sequence(case[2],nil,case[1],13)
    assert(#wrong==0)
end

-- Two PCs and two PCs plus a trust both start Central at 15.
-- The old reset, gains and IPC must not survive the change in size.
do
    local trial,tokens,party=sequence({63,79,95,0},nil,'C1',2)
    assert(#tokens==1 and trial.stride==15)
    local old='lm_gauge_v3 Temenos B 99 1 6 15 2'
    assert(select(2,trial:receive(party,old,6)))
    party.status.participants=3
    assert(not trial:matches(party))
    trial:update(party,6)
    assert(not trial:finish(tokens[1],true,6) and not next(trial.seen))
    assert(not select(2,trial:receive(party,old,6)))
    assert(not trial:receive(party,'lm_gauge_v2 Temenos B 99 1 6 15',6))
    assert(select(2,trial:receive(party,'lm_gauge_v3 Temenos B 99 1 6 15 3',6)))
    for _,v in ipairs({60,75,90}) do trial:sample(v,true,7) end
    local token=trial:sample(0,true,7)
    assert(trial:finish(token,true,8))
    assert(trial:message(party)=='lm_gauge_v3 Temenos A 99 1 8 15 3')
    party.status.participants=2
    trial:update(party,8)
    assert(not trial:message(party))
    trial:sample(63,false,9)
    party.status.participants=3
    trial:update(party,9)
    for _,v in ipairs({60,75,90,0}) do assert(not trial:sample(v,true,10)) end
    assert(trial.ko and not trial.pending)
end
print('594 modeled cases, measured 12-player tails, trust changes, KO and mixed-size IPC passed.')
