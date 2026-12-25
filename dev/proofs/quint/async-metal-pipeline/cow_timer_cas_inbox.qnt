// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cow_timer_cas_inbox {
  import cow_timer_inbox as I from "./cow_timer_inbox"
  import cow_wake_help as H from "./cow_wake_help"
  import cow_join_park as P from "./cow_join_park"
  import cow_seal_discovery as D from "./cow_seal_discovery"
  import descendant_cow_join as N from "./descendant_cow_join"
  import sealed_cow_outbox as O from "./sealed_cow_outbox"

  type Cell = Marker | Record({alarm:I::Alarm,tail:int})
  type Box = {epoch:int,head:int,arena:int->Cell}
  type Call = {epoch:int,id:int,expected:int}
  type Cut = {box:Box,old:int}
  pure val base:Box = {epoch:4,head:0,arena:Map(0->Marker)}
  pure val hot:I::Alarm = {offer:H::token.with("node",9000),due:8}
  pure def sample(b:Box,id:int):Call = {epoch:b.epoch,id:id,expected:b.head}
  // Preparation allocates an immutable node. It cannot change the public head.
  pure def prepare(b:Box,c:Call,a:I::Alarm):Box =
    if (b.epoch!=c.epoch or b.arena.keys().contains(c.id)) b
    else b.with("arena",b.arena.put(c.id,Record({alarm:a,tail:c.expected})))
  pure def cas(b:Box,c:Call):Cut = {
    val ready = if (b.epoch!=c.epoch or not(b.arena.keys().contains(c.id))) false
      else match b.arena.get(c.id) { | Marker => false | Record(n) => n.tail==c.expected }
    if (not(ready)) {box:b,old:-1}
    else {box:if (b.head==c.expected) b.with("head",c.id) else b,old:b.head}
  }
  pure def pending(b:Box):bool = b.arena.get(b.head)!=Marker
  // Single consumer. Peek only skips an empty pass. The exchange itself
  // returns the real head, independent of what the earlier load observed.
  pure def takeCut(b:Box,fresh:int,work:bool):Cut =
    if (not(work) or b.arena.keys().contains(fresh)) {box:b,old:-1}
    else {box:{...b,head:fresh,arena:b.arena.put(fresh,Marker)},old:b.head}
  pure def walk(b:Box,root:int):List[I::Alarm] = {
    val last = range(0,b.arena.keys().size()).foldl({id:root,nodes:[]},(v,_) =>
      if (v.id<0) v else match b.arena.get(v.id) {
        | Marker => v.with("id",-1)
        | Record(n) => {id:n.tail,nodes:v.nodes.append(n.alarm)}
      })
    last.nodes
  }
  pure def retry(b:Box,c:Call,returned:int,fresh:int,a:I::Alarm):Box = {
    if (returned==c.expected or b.epoch!=c.epoch) b
    else {val attempt = sample(b,fresh)
          cas(prepare(b,attempt,a),attempt).box}
  }
  pure def runnable(w:I::Wheel,now:int):bool =
    w.mode==I::Check or w.mode==I::Pull or
      ((w.mode==I::Sleep or w.mode==I::Enter) and (w.mail or (w.saved>=0 and w.saved<=now)))

  // Two producers freeze independent candidates. Interleave their prepare/CAS
  // pairs and the shard's load/exchange pair, preserving each party's order.
  run casAllCutsTest = {
    val positions=0.to(5)
    val pairs=positions.powerset().filter(xs=>xs.size()==2)
    val orders=pairs.map(c=>pairs.filter(h=>c.intersect(h)==Set()).map(h=>{cold:c,hot:h})).flatten()
    assert(orders.size()==90 and orders.forall(o=>{
      val start={box:base,c:sample(base,11),h:sample(base,12),rc:-1,rh:-1,
                 peek:false,cut:-1,pc:0,ph:0,pd:0}
      val s=range(0,6).foldl(start,(v,i)=>{
        if (o.cold.contains(i)) {
          if (v.pc==0) { val c=sample(v.box,11)
                         {...v,c:c,box:prepare(v.box,c,I::wanted),pc:1} }
          else { val r=cas(v.box,v.c)
                 {...v,box:r.box,rc:r.old,pc:2} }
        } else if (o.hot.contains(i)) {
          if (v.ph==0) { val h=sample(v.box,12)
                         {...v,h:h,box:prepare(v.box,h,hot),ph:1} }
          else { val r=cas(v.box,v.h)
                 {...v,box:r.box,rh:r.old,ph:2} }
        } else if (v.pd==0) {...v,peek:pending(v.box),pd:1}
        else { val r=takeCut(v.box,20,v.peek)
               {...v,cut:r.old,box:r.box,pd:2} }
      })
      val c=retry(s.box,s.c,s.rc,13,I::wanted)
      val h=retry(c,s.h,s.rh,14,hot)
      val last=takeCut(h,21,pending(h))
      val seen=walk(last.box,s.cut).concat(walk(last.box,last.old))
      seen.length()==2 and seen.select(a=>a==I::wanted)==[I::wanted] and
        seen.select(a=>a==hot)==[hot] and not(pending(last.box))
    }))
  }

  run casControlsTest = {
    val c=sample(base,1)
    val privateOnly=prepare(base,c,I::wanted)
    val first=cas(privateOnly,c)
    val h=sample(first.box,2)
    val second=cas(prepare(first.box,h,hot),h)
    val detached=takeCut(second.box,3,true)
    val late=cas(detached.box,c)
    // Mutants: plain store after an earlier head load loses the hot record.
    // Reusing the original empty sentinel re-enables a stale raw CAS.
    val wrongCut=walk(detached.box,first.box.head)
    val aba=cas(detached.box.with("head",0),c)
    val foreign=cas(detached.box,c.with("epoch",5))
    assert(cas(base,c).old == -1 and not(pending(privateOnly)) and takeCut(privateOnly,3,false).old == -1 and
      first.old==c.expected and walk(first.box,first.box.head)==[I::wanted] and
      walk(detached.box,detached.old)==[hot,I::wanted] and wrongCut==[I::wanted] and
      late.old!=c.expected and late.box==detached.box and aba.old==c.expected and pending(aba.box) and
      foreign.box==detached.box and not(runnable(I::asleep(-1),100)))
  }

  // In every round 17 has a sealed private candidate. The other producer
  // wins before 17's CAS. The next round must build a new successor.
  run casBeforeWinTest = assert(1.to(8).forall(n=>{
    val state=range(0,n).foldl({box:base,allLost:true},(v,i)=>{
      val cold=sample(v.box,2*i+1)
      val other=sample(v.box,2*i+2)
      val prepared=prepare(prepare(v.box,cold,I::wanted),other,hot)
      val winner=cas(prepared,other)
      val loser=cas(winner.box,cold)
      {box:loser.box,allLost:v.allLost and loser.old==other.id and loser.box==winner.box}
    })
    val alarms=walk(state.box,state.box.head)
    val rebase=sample(state.box,2*n+1)
    val success=cas(prepare(state.box,rebase,I::wanted),rebase)
    state.allLost and alarms.length()==n and alarms.select(a=>a==I::wanted)==[] and
      walk(success.box,success.box.head)==[I::wanted].concat(alarms)
  }))

  // A returning publisher and a fired callback can both help the home.
  // Permit a take at every cut, including before the parker receipt.
  run casHomeRaceTest = {
    val c=sample(base,1)
    val won=cas(prepare(base,c,I::wanted),c)
    val cut=takeCut(won.box,2,true)
    val w=I::base.with("heap",walk(cut.box,cut.old))
    val fired=I::fire({wheel:w,home:H::published},I::wanted,16).home
    val orders=0.to(7).powerset().filter(xs=>xs.size()==4)
    assert(orders.size()==70 and orders.forall(pub=>0.to(8).forall(pop=>{
      val endState=range(0,8).foldl({home:fired,pc:0},(v,i)=>{
        val s=if (i==pop) H::take(v.home) else v.home
        if (not(pub.contains(i))) {home:H::assist(s,H::token),pc:v.pc}
        else {
          val updated=if (v.pc==0) H::reserve(s,H::token)
            else if (v.pc==1) H::link(s,H::original)
            else if (v.pc==2) H::nudge(s,H::original) else H::ack(s,H::original)
          {home:updated,pc:v.pc+1}
        }
      })
      val taken=H::take(endState.home)
      H::safe(taken) and taken.w.acks.contains(H::token.key) and taken.credit==0 and
        taken.links==[H::original] and taken.takes==taken.links and H::take(taken)==taken
    })))
  }

  type System={box:Box,batch:I::Batch,call:Call,returned:int}
  // The same shard and home are used for all three generations. The old
  // lock is deliberately held throughout. No action on this route reads it.
  pure def wheelAt(now:int):I::Wheel =
    {...I::base,mode:I::Sleep,saved:I::cutoff(I::base,16,now),held:true,mail:false}
  pure def serve(b:Box,s:H::S,clock:int,id:int,runCas:bool):System = {
    val a:I::Alarm={offer:H::binding(s.w.key),due:clock+10}
    val c=sample(b,id)
    val prepared=prepare(b,c,a)
    val issued=if (runCas) cas(prepared,c) else {box:prepared,old:-1}
    val w=wheelAt(clock)
    val cut=takeCut(issued.box,id+1,runnable(w,clock+16) and pending(issued.box))
    val acquired=w.with("heap",walk(cut.box,cut.old))
    val fired=I::fire({wheel:acquired,home:s},a,clock+16)
    val repaired=I::repair(fired,a)
    {box:cut.box,batch:repaired.with("home",H::take(repaired.home)),call:c,returned:issued.old}
  }
  run casPaused17SubmitTest = {
    val before=serve(base,H::published,0,1,false)
    val first=serve(base,H::published,0,1,true)
    val r=first.batch.home
    val parked=r.with("w",P::wait(r.w))
    val leaf=parked.with("w",parked.w.with("w",D::record(parked.w.w,N::grand)))
    val second=serve(first.box,leaf,16,3,true)
    val waiting=second.batch.home
    val p=waiting.with("w",P::wait(waiting.w))
    val receipt=p.with("w",p.w.with("w",D::receipt(p.w.w)))
    val third=serve(second.box,receipt,32,5,true)
    val done=third.batch.home
    val resumedRoot=retry(third.box,first.call,first.returned,7,I::wanted)
    val stale=cas(third.box,first.call)
    val resumed=H::leave(H::ack(H::nudge(H::link(H::reserve(done,H::token),H::original),H::original),H::original))
    assert(before.batch.home.links==[] and before.batch.home.w.w.core.tree.batch.cmd==[] and
      Set(first,second,third).forall(x=>x.batch.wheel.held and not(x.batch.wheel.mail)) and
      r.takes==[H::original] and r.w.w.core.tree.book.keys().contains(N::grand) and
      p.w.w.core.tree.batch.cmd==[] and not(P::exited(done.w)) and
      done.w.w.core.tree.batch.cmd.length()==1 and O::validSubmit(done.w.w.core) and
      done.links==done.takes and done.links.length()==3 and done.links.select(t=>t==H::original)==[H::original] and
      first.returned==first.call.expected and resumedRoot==third.box and
      stale.box==third.box and stale.old!=first.call.expected and
      resumed.links==done.links and resumed.takes==done.takes and resumed.credit==0 and
      resumed.w.w.core.tree.batch.cmd==done.w.w.core.tree.batch.cmd and P::exited(resumed.w) and H::safe(resumed))
  }
}
