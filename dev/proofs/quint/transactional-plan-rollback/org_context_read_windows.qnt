// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module org_context_read_windows {
  import org_context_demand_buffer as B from "./org_context_demand_buffer"

  type Span = {lo:int, hi:int}
  pure def span(lo:int,hi:int):Span = {lo:lo,hi:hi}
  pure def valid(s:Span):bool = 0<=s.lo and s.lo<=s.hi
  pure def hits(s:Span,r:Span):bool = s.lo<=r.hi and r.lo<=s.hi
  pure def min2(a:int,b:int):int = if (a<=b) a else b
  pure def max2(a:int,b:int):int = if (a>=b) a else b

  // Independent reference enumerates every subset and every actual handoff tick.
  pure def supplies(pool:List[Span],ids:Set[int],r:Span):bool =
    ids.exists(i => r.lo.to(r.hi).exists(t => pool[i].lo<=t and t<=pool[i].hi))
  pure def optimum(pool:List[Span],rs:List[Span]):int =
    pool.indices().powerset().filter(ids => rs.indices().forall(j => supplies(pool,ids,rs[j])))
      .fold(pool.length()+1,(b,ids) => min2(b,ids.size()))

  // The prefix index on ready ticks stores one maximum-expiry offer. The fold
  // traverses integer ticks only for this small model. A sparse index traverses events.
  pure def choose(pool:List[Span],rs:List[Span],endTick:int):List[int] = {
    val index = range(0,endTick+1).foldl({best:-1,rows:[]},(state,d) => {
      val winner = pool.indices().filter(i => pool[i].lo==d).fold(state.best,(b,i) =>
        if (b<0) i else if (pool[b].hi<pool[i].hi or (pool[b].hi==pool[i].hi and i<b)) i else b)
      {best:winner,rows:state.rows.append(winner)}
    })
    val solved = range(0,endTick+1).foldl({front:-1,ids:[],ok:true},(prev,d) =>
      rs.select(r => r.hi==d).foldl(prev,(s,r) => {
        val i = index.rows[d]
        if (not(s.ok) or r.lo<=s.front) s
        else if (i<0) s.with("ok",false)
        else if (pool[i].hi<r.lo) s.with("ok",false)
        else {front:pool[i].hi,ids:s.ids.append(i),ok:true}
      }))
    val inputs=pool.indices().forall(i => valid(pool[i])) and
      rs.indices().forall(i => valid(rs[i]) and rs[i].hi<=endTick)
    if (inputs and solved.ok) solved.ids else [-1]
  }
  pure def count(pool:List[Span],rs:List[Span],endTick:int):int = {
    val ids=choose(pool,rs,endTick)
    if (ids==[-1]) pool.length()+1 else ids.length()
  }

  pure val spans = [span(0,0),span(0,1),span(0,2),span(1,1),span(1,2),span(2,2)]
  // Canonical index order is explicit to keep indices independent of Set iteration.
  pure def subsetList(xs:List[Span],ids:Set[int]):List[Span] =
    range(0,xs.length()).foldl([],(acc,i) => if (ids.contains(i)) acc.append(xs[i]) else acc)
  run offerOracleTest = assert(spans.indices().powerset().forall(calendar => {
    val pool=subsetList(spans,calendar)
    val readSets=spans.indices().powerset()
    readSets.forall(ids => {
      val rs=subsetList(spans,ids)
      val chosen=choose(pool,rs,2)
      val best=optimum(pool,rs)
      if (chosen==[-1]) best==pool.length()+1 else
        chosen.length()==best and rs.indices().forall(j =>
          supplies(pool,chosen.foldl(Set(),(a,i) => a.union(Set(i))),rs[j]))
    })
  }))

  pure def regular(n:int,slack:int):List[Span] =
    range(0,n).foldl([],(xs,i) => xs.append(span(i,i+slack)))
  pure def waitTicks(pool:List[Span],chosen:List[int],rs:List[Span]):int =
    rs.foldl(0,(n,r) => n+chosen.foldl(r.hi+1,(t,i) =>
      if (hits(pool[i],r)) min2(t,max2(pool[i].lo,r.lo)) else t)-r.lo)
  run frontierTest = assert({
    val pool=regular(76,3)
    val rs=regular(64,12)
    val chosen=choose(pool,rs,75)
    chosen==[12,28,44,60] and waitTicks(pool,chosen,rs)==312
      and count(pool,regular(64,0),63)==16 and count(pool,regular(64,11),74)==5
      and count(regular(76,0),rs,75)==5 and count(regular(64,63),regular(64,0),63)==1
  })
  pure def certificate(pool:List[Span],rs:List[Span],kept:Set[int],witness:Set[int]):bool =
    kept.subseteq(pool.indices()) and witness.subseteq(rs.indices()) and
      witness.size()==kept.size() and rs.indices().forall(i => supplies(pool,kept,rs[i])) and
      witness.forall(i => witness.forall(j => i==j or
        pool.indices().forall(k => not(hits(pool[k],rs[i]) and hits(pool[k],rs[j])))))
  run proposalTest = assert({
    val pool=regular(76,3)
    val rs=regular(64,12)
    val kept=Set(12,28,44,60)
    val proof=Set(0,16,32,48)
    certificate(pool,rs,kept,proof) and not(certificate(pool,rs,kept,Set(0,1,32,48))) and
      not(certificate(pool,rs,kept,Set(0,16,32,72))) and
      not(certificate(pool,rs,Set(12,28,44),Set(0,16,32))) and
      not(certificate(pool.append(span(0,63)),rs,kept,proof))
  })
  run variableLeaseTest = assert({
    val pool=[span(1,1),span(0,3),span(2,2),span(3,3)]
    val rs=[span(3,3),span(0,1)]
    choose(pool,rs,3)==[1] and optimum(pool,rs)==1 and
      not(supplies(pool,Set(0),rs[0])) and supplies(pool,Set(0,3),rs[0]) and
      count([],rs,3)==1 and choose([],rs,3)==[-1] and choose(pool,[],3)==[]
  })
  // This owner only sees a request at its release. Tick-local zero lead.
  // It serves any ready readers eagerly on an existing lease, and builds
  // only when a pending read is due and no existing lease serves it.
  pure def online(rs:List[Span],last:int,hold:int):{through:int,left:Set[int],used:List[int],acks:Set[int]} =
    range(0,last+1).foldl({through:-1,left:Set(),used:[],acks:Set()},(s,t) => {
      val posted=rs.indices().filter(i => rs[i].lo==t)
      val pending=s.left.union(posted)
      val urgent=pending.exists(i => rs[i].hi==t)
      val activate=urgent and s.through<t
      val until=if (activate) t+hold else s.through
      val served=pending.filter(i => t<=until and t<=rs[i].hi)
      {through:until,left:pending.exclude(served),used:if (activate) s.used.append(t) else s.used,
        acks:s.acks.union(served)}
    })
  run onlineOracleTest = assert(spans.indices().powerset().forall(ids => 0.to(2).forall(h => {
    val rs=subsetList(spans,ids)
    val served=online(rs,2,h)
    served.left==Set() and served.acks==rs.indices() and
      served.used.length()==optimum(regular(3,h),rs)
  })))
  run warmAndDeadlineTest = assert({
    val pool=regular(3,0)
    val rs=[span(0,0),span(1,1),span(2,2)]
    val warm=span(0,1)
    val misses=rs.select(r => not(hits(warm,r)))
    count(pool,rs,2)==3 and count(pool,misses,2)==1 and
      choose(pool,rs,1)==[-1] and choose([span(2,1)],rs,2)==[-1] and
      choose(pool,[span(1,0)],2)==[-1]
  })
  // The issue cutoff accounts for cold work and logical actor service. A late
  // publication can still join a physically resident result on a fresh grant.
  type Offer = {issue:int, value:Span, pages:int, fanout:int}
  pure def admitted(o:Offer,seen:int,turn:int,cold:int,free:int,readers:int):bool =
    valid(o.value) and seen>=0 and turn>=0 and cold>=0 and o.pages>0 and readers>0 and
      o.issue>=seen+turn and o.issue+cold<=o.value.lo and
      o.pages<=free and readers<=o.fanout
  run causalCutTest = assert({
    val long={issue:0,value:span(1,4),pages:2,fanout:4}
    val short={...long,issue:1,value:span(2,2)}
    val later={...long,issue:3,value:span(4,4)}
    val rs=[span(2,2),span(4,4)]
    val options=[long,short,later]
    val early=options.select(o => admitted(o,0,0,1,2,2)).foldl([],(xs,o) => xs.append(o.value))
    val late=options.select(o => admitted(o,1,0,1,2,2)).foldl([],(xs,o) => xs.append(o.value))
    count(early,rs,4)==1 and count(late,rs,4)==2
      and not(admitted(long,0,1,1,2,2)) and not(admitted(long,0,0,2,2,2))
      and not(admitted(long,0,0,1,1,2)) and not(admitted(long,0,0,1,2,5))
  })

  // Physical capacity can couple otherwise individually admissible leases.
  run coupledCalendarTest = assert({
    val leases=[span(0,1),span(1,2)]
    val rs=[span(0,0),span(2,2)]
    val used=choose(leases,rs,2)
    val peak=0.to(2).map(t => used.foldl(0,(n,i) =>
      n+(if (leases[i].lo<=t and t<=leases[i].hi) 1 else 0)))
    used==[0,1] and peak.contains(2) and optimum(leases,rs)==2
  })

  type Timer = {epoch:int, reader:B::Reader, issue:int, key:B::Key}
  pure def fire(s:B::State,alarm:Timer,epoch:int,t:int,booked:bool):B::State =
    if (alarm.epoch==epoch and t==alarm.issue and booked and s.wait.contains(alarm.reader)
        and B::allowed(s.c,alarm.reader) and B::key(s.c)==alarm.key) B::service(s) else s
  pure def use(s:B::State,r:B::Reader,w:Span,held:Span,t:int,original:B::Ticket):B::State =
    if (s.serial==original.gen and B::key(s.c)==original.key and
        w.lo<=t and t<=w.hi and held.lo<=t and t<=held.hi) B::adopt(s,r) else s
  pure val rd=B::reader(B::base,8,1)
  pure val alarm={epoch:7,reader:rd,issue:4,key:B::key(B::base)}
  pure val initial=B::request(B::start(B::base),rd)
  // Same logical read identifier and value on a later generation.
  run rebindTest = assert({
    val launched=fire(initial,alarm,7,4,true)
    val old=launched.flight[0]
    val done=B::finish(launched,old)
    val live=span(5,7)
    val pending=B::request(B::evict(use(done,rd,live,live,6,old)),rd)
    val newAlarm={...alarm,epoch:8,issue:8}
    val issued=fire(pending,newAlarm,8,8,true)
    val fresh=issued.flight[0]
    val replaced=B::finish(issued,fresh)
    val newLease=span(9,11)
    fire(pending,newAlarm.with("epoch",7),8,8,true)==pending and fire(initial,alarm,7,5,true)==initial and
      fire(initial,alarm,7,4,false)==initial and fire(launched,alarm,7,4,true)==launched and
      B::finish(issued,old)==issued and replaced.wait.contains(rd) and
      use(replaced,rd,newLease,newLease,10,old)==replaced and
      use(replaced,rd,span(11,13),newLease,12,fresh)==replaced and
      use(replaced,rd,span(11,13),newLease,10,fresh)==replaced and
      not(use(replaced,rd,newLease,newLease,10,fresh).wait.contains(rd))
  })
  // Reuse the real model's request, publication, adoption and ticket transitions.
  // One actor owns each read. The same physical value may serve distinct peers.
  run actorDeliveryTest = assert(Set(1,64).forall(peers => {
    val rs=regular(64,12)
    val planned=choose(regular(76,3),rs,75)
    val end=range(0,76).foldl({cell:B::start(B::base),available:span(0,-1),waitCost:0,valid:true},
      (state,t) => {
        val resident=if (t>state.available.hi) B::evict(state.cell) else state.cell
        val posted=if (t<64) B::request(resident,B::reader(B::base,t,t%peers)) else resident
        val booked=planned.indices().exists(i => planned[i]==t)
        val trigger=rd.with("id",t-12).with("peer",(t-12)%peers)
        val started=if (booked) fire(posted,{...alarm,issue:t,reader:trigger},7,t,true) else posted
        val done=B::complete(started)
        val active=if (booked) span(t,t+3) else state.available
        val receipt={gen:done.serial,key:B::key(done.c)}
        val served=done.wait.fold({cell:done,delay:state.waitCost},(z,r) => {
          val landed=use(z.cell,r,rs[r.id],active,t,receipt)
          {cell:landed,delay:z.delay+(if (landed.wait.contains(r)) 0 else t-r.id)}
        })
        {cell:served.cell,available:active,waitCost:served.delay,
          valid:state.valid and served.cell.wait.forall(r => t<rs[r.id].hi)}
      })
    end.valid and end.cell.deliveries.size()==64 and end.cell.builds==4 and end.waitCost==312
  }))

  run holdingPriceTest = assert({
    val pool=[span(0,3),span(0,0),span(3,3)]
    val rs=[span(0,0),span(3,3)]
    val price=[9,1,1]
    val legal=pool.indices().powerset().filter(ids => rs.indices().forall(i => supplies(pool,ids,rs[i])))
    val cheapest=legal.fold(12,(b,ids) => min2(b,ids.fold(0,(p,i) => p+price[i])))
    val minimumCalls=choose(pool,rs,3)
    minimumCalls==[0] and minimumCalls.foldl(0,(p,i) => p+price[i])==9 and cheapest==2
  })
  pure def event(s:B::State,k:int):B::State =
    if (k==0) fire(s,alarm,7,4,true)
    else if (k==1) B::cancel(s,rd)
    else if (k==2) B::publish(s,{...B::base,rev:2,allowed:Set()})
    else B::complete(s)
  run revokeRaceTest = assert(0.to(3).allListsUpTo(4).forall(trace => {
    val s=trace.foldl(initial,(a,k) => event(a,k))
    val attempted = use(s,rd,span(4,6),span(4,6),5,{gen:1,key:B::key(B::base)})
    s.builds<=1 and (not(attempted.deliveries.contains(rd)) or
      (s.wait.contains(rd) and B::allowed(s.c,rd) and B::readyFor(s,alarm.key)))
  }))
}
