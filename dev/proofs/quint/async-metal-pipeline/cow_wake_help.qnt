// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cow_wake_help {
  import cow_join_park as P from "./cow_join_park"
  import cow_seal_discovery as D from "./cow_seal_discovery"
  import sealed_cow_outbox as O from "./sealed_cow_outbox"
  import descendant_cow_join as N from "./descendant_cow_join"
  import pool_admission_wake as W from "./pool_admission_wake"

  type Offer={key:P::Key,node:int}
  type Ticket={offer:Offer,ordinal:int}
  type Phase=Free | Reserved | Visible | Taken
  // One physical slot reused across generations; ordinal is never reused.
  // actual runnable payload is in w.fifo; credit includes reserved holes.
  type S={w:P::S,stage:Phase,tailNo:int,slot:Ticket,credit:int,live:Set[Offer],running:Set[Offer],deadline:Offer->int,
    directory:P::Key->Ticket,links:List[Ticket],takes:List[Ticket],nudged:Set[Ticket]}
  pure def binding(k:P::Key):Offer={key:k,node:1000+k.generation}
  pure val token=binding(P::original)
  pure val original:Ticket={offer:token,ordinal:0}
  pure val start:S={w:P::wait(P::start),stage:Free,tailNo:0,slot:original,credit:0,
    live:Set(),running:Set(),deadline:Map(),directory:Map(),links:[],takes:[],nudged:Set()}
  pure val published=start.with("w",P::inspect(P::commit17(start.w)))
  pure def eligible(s:S,o:Offer):bool=o==binding(s.w.key) and
    Set(P::Parked,P::Armed).contains(s.w.phase) and P::epoch(s.w.w)>s.w.sample
  // Confirmed live timer registration includes admission to the independent
  // shard and the shard notification when needed. No timer on an idle wait.
  pure def prepare(s:S,o:Offer):S=if (eligible(s,o) and not(s.deadline.keys().contains(o)))
    {...s,live:s.live.union(Set(o)),deadline:s.deadline.put(o,10+s.tailNo)} else s
  pure def fire(s:S,o:Offer,now:int):S=if (s.live.contains(o) and now>=s.deadline.get(o))
    {...s,live:s.live.exclude(Set(o)),running:s.running.union(Set(o))} else s
  pure def protected(s:S,o:Offer):bool=s.live.contains(o) or s.running.contains(o)
  pure def reusable(s:S):bool=s.stage==Free or
    (s.stage==Taken and s.w.acks.contains(s.slot.offer.key))
  // Successful home-root reservation binds the path, actual FIFO position,
  // and its pending credit together. Timer and 17 resolve the same record.
  // PubOwes is the old join model's outstanding publication, not exclusive
  // authority to finish a slot. Both paths go through matches and link.
  pure def reserve(s:S,o:Offer):S=if (not(eligible(s,o)) or not(protected(s,o)) or
      s.directory.keys().contains(o.key) or not(reusable(s))) s else {
    val t={offer:o,ordinal:s.tailNo}
    {...s,w:P::claim(s.w,o.key,P::PubOwes),stage:Reserved,slot:t,tailNo:s.tailNo+1,
      credit:s.credit+1,directory:s.directory.put(o.key,t)}
  }
  pure def matches(s:S,t:Ticket):bool=s.directory.keys().contains(t.offer.key) and
    s.directory.get(t.offer.key)==t and s.slot==t
  // A prepared sample can return after both another helper and dequeue.
  // The only write making the physical occupant runnable is the slot CAS.
  pure def link(s:S,t:Ticket):S=if (not(matches(s,t)) or s.stage!=Reserved) s else
    {...s,stage:Visible,links:s.links.append(t),
      w:{...s.w,phase:P::Linked,fifo:s.w.fifo.append(t.offer.key)}}
  pure def nudge(s:S,t:Ticket):S=if (not(matches(s,t)) or not(Set(Visible,Taken).contains(s.stage))) s
    else s.with("nudged",s.nudged.union(Set(t)))
  pure def ack(s:S,t:Ticket):S=if (not(matches(s,t)) or not(s.nudged.contains(t))) s else
    {...s,w:s.w.with("acks",s.w.acks.union(Set(t.offer.key))),live:s.live.exclude(Set(t.offer)),
      running:s.running.exclude(Set(t.offer))}
  pure def take(s:S):S=if (s.stage!=Visible or s.w.fifo!=[s.slot.offer.key]) s else
    {...s,stage:Taken,credit:s.credit-1,takes:s.takes.append(s.slot),w:P::service(s.w)}
  pure def assist(s:S,o:Offer):S={
    if (not(s.running.contains(o))) s
    else if (not(s.directory.keys().contains(o.key))) reserve(s,o)
    else {
      val t=s.directory.get(o.key)
      if (t.offer!=o or not(matches(s,t))) s
      else if (s.stage==Reserved) link(s,t)
      else if (not(s.nudged.contains(t))) nudge(s,t) else ack(s,t)
    }
  }
  pure def finishBackup(s:S,o:Offer):S=range(0,4).foldl(fire(s,o,100),(v,_)=>assist(v,o))
  pure def leave(s:S):S=s.with("w",P::leave(s.w))
  pure val claimed=reserve(prepare(published,token),token)
  pure def safe(s:S):bool=P::safe(s.w) and
    s.credit==(if (s.stage==Reserved or s.stage==Visible) 1 else 0) and
    s.tailNo==s.directory.keys().size() and
    s.directory.keys().map(k=>s.directory.get(k).ordinal).size()==s.tailNo and
    s.directory.keys().forall(k=>{
      val t=s.directory.get(k)
      val n=s.links.select(v=>v==t).length()
      val d=s.takes.select(v=>v==t).length()
      t.offer==binding(k) and t.ordinal>=0 and t.ordinal<s.tailNo and n<=1 and d<=n and
        (not(s.w.acks.contains(k)) or (s.nudged.contains(t) and n==1)) and
        (s.w.acks.contains(k) or protected(s,t.offer))
    }) and
    (if (s.stage==Visible) s.w.fifo==[s.slot.offer.key] else s.w.fifo==[])
  pure def remaining(s:S):int=if (s.w.acks.contains(token.key)) 0
    else if (s.nudged.contains(original)) 1 else if (s.stage==Reserved) 3 else 2

  run independentTakeoverTest={
    val early=fire(prepare(published,token),token,10)
    val viaTimer=assist(early,token)
    val delivered=finishBackup(claimed,token)
    val wake31=take(delivered)
    val park31=wake31.with("w",P::wait(wake31.w))
    val leaf=park31.with("w",park31.w.with("w",D::record(park31.w.w,N::grand)))
    val second=binding(leaf.w.key)
    val ready=finishBackup(reserve(prepare(leaf,second),second),second)
    val waiting=take(ready)
    val parked=waiting.with("w",P::wait(waiting.w))
    val receipt=parked.with("w",parked.w.with("w",D::receipt(parked.w.w)))
    val third=binding(receipt.w.key)
    val submitted=take(finishBackup(reserve(prepare(receipt,third),third),third))
    val resumed=leave(ack(nudge(link(submitted,original),original),original))
    assert(reserve(published,token)==published and prepare(start,token)==start and
      fire(prepare(published,token),token,9)==prepare(published,token) and
      viaTimer.stage==Reserved and reserve(viaTimer,token)==viaTimer and
      claimed.w.fifo==[] and remaining(claimed)==3 and leave(claimed)==claimed and
      delivered.w.fifo==[token.key] and not(P::exited(delivered.w)) and
      wake31.w.w.core.tree.book.keys().contains(N::grand) and wake31.w.w.core.open==1 and
      waiting.w.w.core.tree.closed and waiting.w.w.core.tree.batch.cmd==[] and
      not(P::exited(submitted.w)) and submitted.w.w.core.tree.batch.cmd.length()==1 and
      O::validSubmit(submitted.w.w.core) and P::exited(resumed.w) and resumed.links==submitted.links and
      resumed.takes==submitted.takes and resumed.w.w.core.tree.batch.cmd==submitted.w.w.core.tree.batch.cmd and
      submitted.tailNo==3 and submitted.slot.ordinal==2 and submitted.links==submitted.takes and
      [claimed,early,viaTimer,delivered,wake31,ready,waiting,submitted,resumed].foldl(true,(ok,s)=>ok and safe(s)))
  }

  run interruptedAfterWriteTest={
    val visible=link(claimed,original)
    val popped=take(visible)
    val finished=finishBackup(popped,token)
    val wrong=original.with("offer",token.with("node",999))
    val foreign=original.with("offer",token.with("key",token.key.with("home",99)))
    val osOrders=0.to(4).powerset().filter(xs=>xs.size()==3)
    assert(safe(popped) and popped.w.fifo==[] and popped.credit==0 and not(reusable(popped)) and
      leave(popped)==popped and popped.stage==Taken and link(popped,original)==popped and
      ack(visible,original)==visible and remaining(finished)==0 and finished.takes==[original] and
      reusable(finished) and nudge(visible,wrong)==visible and link(claimed,foreign)==claimed and
      link(claimed,original.with("ordinal",1))==claimed and osOrders.size()==10 and
      osOrders.forall(xs=>not(W::osRace(xs,true).sleeping)))
  }

  pure def event(s:S,e:int):S=if (e==0) link(s,original) else if (e==1) nudge(s,original)
    else if (e==2) ack(s,original) else if (e==3) take(s) else if (e==4) fire(s,token,100)
    else if (e==5) assist(s,token) else leave(s)
  pure def successors(s:S):Set[S]=0.to(6).map(e=>event(s,e))
  pure val reachable=range(0,8).foldl(Set(claimed),(layer,_)=>layer.union(layer.map(s=>successors(s)).flatten()))
  run allHelperCutsTest=assert(reachable.size()==14 and reachable.forall(s=>{
    val due=fire(s,token,100)
    val t=assist(due,token)
    safe(s) and successors(s).subseteq(reachable) and
      successors(s).forall(u=>remaining(u)<=remaining(s)) and
      (remaining(s)==0 or remaining(t)==remaining(s)-1) and
      finishBackup(s,token).links==[original] and remaining(finishBackup(s,token))==0
  }))
  run lostHelperAndDuplicateControlsTest={
    // Private ownership survives but the only runnable repair path disappears.
    val orphan=claimed.with("live",Set())
    val dead=finishBackup(orphan,token)
    // A running timer callback restricted to the stalled home's dispatch
    // cannot cross its reserved head. This is a safe, repeatable self-loop.
    val sameHome=fire(claimed,token,10)
    val queuedOnly=if (sameHome.stage==Visible) assist(sameHome,token) else take(sameHome)
    val unscheduled=finishBackup(claimed,token)
    // Check-then-push mutant: 17 sampled reserved, helper enqueued, completed,
    // and the owner popped. Replaying an ordinary push appends a second entry.
    val recycled=take(finishBackup(claimed,token))
    val twice={...recycled,links:recycled.links.append(original),credit:recycled.credit+1,
      w:recycled.w.with("fifo",recycled.w.fifo.append(token.key))}
    assert(not(safe(orphan)) and dead==orphan and take(dead)==dead and dead.w.w.core.tree.batch.cmd==[] and
      safe(sameHome) and queuedOnly==sameHome and sameHome.running.contains(token) and sameHome.links==[] and
      safe(unscheduled) and unscheduled.w.fifo==[token.key] and
      finishBackup(unscheduled,token)==unscheduled and unscheduled.w.w.core.tree.batch.cmd==[] and
      twice.links==[original,original] and not(safe(twice)) and link(recycled,original)==recycled)
  }
}
