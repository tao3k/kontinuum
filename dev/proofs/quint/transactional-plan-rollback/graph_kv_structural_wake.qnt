// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_structural_wake {
  pure val bits = Set(false, true)
  pure def related(sdir:int, tdir:int, declared:int, observed:int, sb:bool, tb:bool):bool =
    sb and tb and sdir != tdir and declared == observed
  run pairTest = assert(0.to(1).forall(s => 0.to(1).forall(t =>
    0.to(1).forall(k => 0.to(1).forall(v => bits.forall(a => bits.forall(b =>
      (s != t or not(related(s,t,k,v,a,b))) and
      (not(related(s,t,k,v,a,b)) or (k==v and a and b)))))))) and
    related(0,1,7,7,true,true) and not(related(0,1,7,7,true,false)))

  pure val ids = 0.to(3)
  // Keys 0,1 and 2 are represented by disjoint arbitrary subsets and the rest.
  pure def holders(s:Set[int], t:Set[int], key:int):Set[int] =
    if (key==0) s else if (key==1) t else ids.exclude(s.union(t))
  pure def changed(s:Set[int], t:Set[int], active:Set[int], a:int, b:int):Set[int] = {
    val x = holders(s,t,a)
    val y = holders(s,t,b)
    ids.filter(i => active.contains(i) and x.contains(i) != y.contains(i))
  }
  run subscribersTest = assert(ids.powerset().forall(s => ids.exclude(s).powerset().forall(t =>
    ids.powerset().forall(active => 0.to(2).forall(a => 0.to(2).forall(b => {
      val expected = changed(s,t,active,a,b)
      val fromKeys = if (a==b) Set() else active.intersect(holders(s,t,a).union(holders(s,t,b)))
      val before = active.intersect(holders(s,t,a))
      val after = active.intersect(holders(s,t,b))
      expected==fromKeys and ids.powerset().forall(notify =>
        (before.exclude(notify).union(after.intersect(notify))==after)==expected.subseteq(notify))
    }))))))
  run scopeTest = assert({
    val active = Set(0,3)
    val s = Set(0,1)
    val t = Set(2,3)
    changed(s,t,active,0,1)==Set(0,3) and changed(s,t,active,1,1)==Set() and
      // Changed grant at the same key. A key-only delta misses this revocation.
      s.intersect(active)!=s.intersect(Set(3)) and
      // A new addressed publication can carry a different receipt at the same Boolean.
      (true,7)!=(true,8) and
      // The same bucket count forces different addressed recipients.
      Set(0,1).size()==Set(2,3).size() and
      changed(Set(0,1),Set(),ids,1,0)!=changed(Set(2,3),Set(),ids,1,0) and
      // Contradiction at one candidate cannot reject an entire grant.
      not(related(1,1,7,7,true,true)) and related(1,2,7,7,true,true)
  })

  pure def countSlots(free:Set[int], start:int, end:int):int =
    free.filter(t => t>=start and t<end).size()
  pure def smaller(a:int,b:int):int = if (a<b) a else b
  run serviceTest = assert(0.to(4).powerset().forall(free => 0.to(5).forall(a =>
    a.to(5).forall(b => 0.to(6).forall(work => {
      val early = countSlots(free,a,5)
      val late = countSlots(free,b,5)
      val uncovered = if (work>late) work-late else 0
      smaller(work,early)-smaller(work,late)==smaller(countSlots(free,a,b),uncovered)
    })))) and countSlots(Set(0,4),1,4)==0)

  // One request and a trusted metadata port. A post-open eligibility check
  // consumes both authenticated reads. A receipt event carries the ticket.
  type Use = { epoch:int, stamp:int, granted:bool, live:bool, opened:bool,
               bound:bool, ticket:int, receipt:int, commits:int }
  pure val initial:Use = {epoch:1, stamp:0, granted:true, live:true, opened:false,
                          bound:false, ticket:0, receipt:0, commits:0}
  pure def current(s:Use):bool = s.live and s.granted and s.epoch==s.stamp
  pure def step(s:Use, e:int):Use =
    if (e==0 and s.live and s.granted and not(s.opened)) s.with("opened",true).with("stamp",s.epoch)
    else if (e==1 and s.opened and current(s)) s.with("bound",true).with("ticket",s.epoch)
    else if (e==2 and s.bound) s.with("receipt",s.ticket)
    else if (e==3) s.with("granted",false).with("epoch",s.epoch+1)
    else if (e==4) s.with("granted",true).with("epoch",s.epoch+1)
    else if (e==5) s.with("live",false)
    else if (e==6) s.with("epoch",s.epoch+1)
    else if (e==7 and s.commits==0 and current(s) and s.bound and s.ticket==s.epoch and s.receipt==s.ticket)
      s.with("commits",1)
    else if (e==8) s.with("receipt",-1)
    else s
  pure def replay(events:List[int]):Use = events.foldl(initial,(s,e)=>step(s,e))
  run custodyTest = assert(replay([0,1,2,7,7]).commits==1 and
    Set(3,4,5,6).forall(change => 0.to(3).forall(cut => {
      val prefix = [0,1,2,7]
      val events = prefix.slice(0,cut).append(change).concat(prefix.slice(cut,4))
      // A revision before preparation can be captured under fresh authority.
      replay(events).commits==(if (cut==0 and (change==4 or change==6)) 1 else 0)
    })) and replay([0,1,8,7]).commits==0 and replay([0,3,4,1,2,7]).commits==0 and
    replay([0,1,8,7,2,7]).commits==1)

  // Only a contiguous, authoritative update can advance the index. An owner
  // inventory may repair a gap at the requested frontier.
  type Index = { cursor:int, complete:bool, members:Set[int] }
  pure def delta(x:Index, base:int, tip:int, leaving:Set[int], entering:Set[int]):Index =
    if (tip<=x.cursor) x
    else if (not(x.complete) or base!=x.cursor or tip!=base+1) x.with("complete",false)
    else {cursor:tip,complete:true,members:x.members.exclude(leaving).union(entering)}
  run gapTest = assert({
    val x = {cursor:2,complete:true,members:Set(0,3)}
    val y = delta(x,2,3,Set(3),Set(1))
    val z = delta(y,4,5,Set(0),Set(2))
    y.members==Set(0,1) and delta(y,2,3,Set(3),Set(1))==y and not(z.complete) and
      not(delta(z,3,4,Set(),Set(2)).complete) and z.cursor==3
  })
  pure def price(n:int,k:int,p:int,edits:int): (int,int,int) =
    (n*(96+k), n*(2+2*p), 2048+4*edits+n*(6+2*p))
  run priceTest = assert(price(24,4,4,6)==(2400,240,2408) and
    price(25,4,4,6)==(2500,250,2422) and price(1,200,200,6)==(296,402,2478) and
    price(25,4,4,6)._3+4+1+2048+2==4477 and
    0.to(60).forall(n => ((price(n,4,4,6)._3 < price(n,4,4,6)._1)==(n>=25)) and
      ((price(n,4,4,6)._3+2055 < price(n,4,4,6)._1)==(n>=48))))
  pure def directory(n:int,words:int,changes:int):int = n*(4+7*words+changes)
  pure def occupiedWords(xs:Set[int]):Set[int] = xs.map(i => i/64)
  pure def retrieve(xs:Set[int]):Set[int] =
    occupiedWords(xs).fold(Set(),(out,w) => out.union(0.to(1023).filter(i => i/64==w and xs.contains(i))))
  run directoryTest = assert({
    val grouped = Set(64,65,66,67)
    val spread = Set(0,64,128,192)
    retrieve(grouped)==grouped and retrieve(spread)==spread and
      occupiedWords(grouped).size()==1 and occupiedWords(spread).size()==4 and
      Set(24,25,94,95,2072,2073).forall(n =>
        ((price(n,4,4,6)._3 < directory(n,1,4))==(n>=2073)) and
        ((price(n,4,4,6)._3 < directory(n,4,4))==(n>=95)))
  })
}
