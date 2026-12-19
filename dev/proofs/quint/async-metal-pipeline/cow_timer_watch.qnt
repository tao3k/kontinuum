// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cow_timer_watch {
  import cow_timer_cas_inbox as C from "./cow_timer_cas_inbox"
  import cow_timer_inbox as I from "./cow_timer_inbox"
  import cow_wake_help as H from "./cow_wake_help"
  import cow_join_park as P from "./cow_join_park"
  import cow_seal_discovery as D from "./cow_seal_discovery"
  import descendant_cow_join as N from "./descendant_cow_join"
  import sealed_cow_outbox as O from "./sealed_cow_outbox"

  type Watch = {epoch:int, index:int, tag:int, offer:H::Offer, consumed:int, due:int}
  type Cell = {w:Watch, ready:bool}
  type Bank = {epoch:int, width:int, serial:int, seats:int->Cell}
  pure val empty:Bank = {epoch:4,width:3,serial:0,seats:Map()}
  pure val initial = H::start.with("w",P::start)
  // One shard owner binds on admission. A live binding cannot be displaced.
  pure def bind(b:Bank,s:H::S,j:int,due:int):Bank =
    if (j<0 or j>=b.width or due<0 or b.seats.keys().contains(j) or s.w.phase!=P::Preparing or
        b.seats.keys().exists(i=>b.seats.get(i).w.offer==H::binding(s.w.key))) b
    else {
      val w={epoch:b.epoch,index:j,tag:b.serial,offer:H::binding(s.w.key),consumed:s.w.sample,due:due}
      {...b,serial:b.serial+1,seats:b.seats.put(j,{w:w,ready:false})}
    }
  pure def matches(b:Bank,w:Watch):bool = b.epoch==w.epoch and b.seats.keys().contains(w.index) and
    b.seats.get(w.index).w==w
  pure def park(b:Bank,s:H::S,j:int):H::S = {
    if (not(b.seats.keys().contains(j))) s else {
      val w=b.seats.get(j).w
      if (not(matches(b,w)) or w.offer!=H::binding(s.w.key) or w.consumed!=s.w.sample) s
      else s.with("w",P::wait(s.w))
    }
  }
  // A probe reads the pinned attempt's acquired directory/row receipt.
  // A helper may have claimed home already. The published ready descriptor persists.
  pure def readSeat(b:Bank,s:H::S,j:int,now:int):List[Watch] = {
    if (not(b.seats.keys().contains(j))) [] else {
      val cell=b.seats.get(j)
      val w=cell.w
      if (matches(b,w) and w.offer.key.scope==s.w.w.core.tree.batch.key and w.due<=now and
          ((s.w.sample==w.consumed and H::eligible(s,w.offer)) or cell.ready)) [w] else []
    }
  }
  // Strong tagged CAS. A failed comparison against Ready joins that binding.
  pure def adopt(b:Bank,w:Watch):Bank = if (not(matches(b,w))) b else {
    val cell=b.seats.get(w.index)
    if (cell.ready) b else b.with("seats",b.seats.put(w.index,cell.with("ready",true)))
  }
  pure def hint(b:Bank,s:H::S,j:int,now:int,a:I::Alarm):Bank =
    readSeat(b,s,j,now).foldl(b,(v,w)=>if (w.offer==a.offer and w.due==a.due) adopt(v,w) else v)
  // Ready survives a pause before callback registration or any of the four home steps.
  pure def help(b:Bank,s:H::S,w:Watch,now:int):H::S = {
    if (not(matches(b,w)) or not(b.seats.get(w.index).ready) or now<w.due) s else {
      val a:I::Alarm={offer:w.offer,due:w.due}
      val running=I::fire({wheel:I::base.with("heap",[a]),home:s},a,now).home
      H::assist(running,w.offer)
    }
  }
  pure def finish(b:Bank,s:H::S,w:Watch):H::S =
    H::take(range(0,4).foldl(s,(v,_)=>help(b,v,w,100)))
  pure def release(b:Bank,s:H::S,w:Watch):Bank =
    if (not(matches(b,w)) or not(b.seats.get(w.index).ready) or not(s.w.acks.contains(w.offer.key)) or
        not(s.takes.indices().exists(i=>s.takes.nth(i).offer==w.offer))) b
    else b.with("seats",b.seats.keys().exclude(Set(w.index)).mapBy(i=>b.seats.get(i)))

  type Cursor = {pos:int,left:int}
  type Turn = {c:Cursor, inspected:int}
  pure def tick(c:Cursor,width:int,quota:int,hot:bool):Turn =
    if (hot and c.left>0) {c:c.with("left",c.left-1),inspected:-1} else
      {c:{pos:if (c.pos+1<width) c.pos+1 else 0,left:quota},inspected:c.pos}
  pure def bound(c:Cursor,width:int,quota:int,j:int):int =
    (if (c.pos<=j) j-c.pos else width-c.pos+j)*(quota+1)+c.left+1
  pure def route(c:Cursor,width:int,quota:int,n:int,hot:Set[int]):List[int] =
    range(0,n).foldl({c:c,seen:[]},(v,i)=>{
      val t=tick(v.c,width,quota,hot.contains(i))
      {c:t.c,seen:if (t.inspected<0) v.seen else v.seen.append(t.inspected)}
    }).seen
  pure val worst:Cursor={pos:0,left:2}
  pure val bank=bind(empty,initial,2,10)
  pure val target=bank.seats.get(2).w
  pure val idle=park(bank,initial,2)
  pure val sealed=idle.with("w",P::inspect(P::commit17(idle.w)))
  pure def probe(b:Bank,s:H::S,j:int,now:int):Bank =
    readSeat(b,s,j,now).foldl(b,(v,w)=>adopt(v,w))
  // Keep this original admission receipt with the attempted hint across
  // suspension and physical seat reuse. It was issued only after bind.
  pure def admission(b:Bank,w:Watch):List[Watch] = if (matches(b,w)) [w] else []
  pure def retryHint(saved:List[Watch],w:Watch,expected:int,returned:int):bool =
    expected!=returned and saved!=[w]

  run watchBudgetTest = {
    val schedules=0.to(8).powerset()
    assert(schedules.size()==512 and schedules.forall(hot=>{
      val seen=route(worst,3,2,9,hot)
      seen.indices().exists(i=>seen.nth(i)==2)
    }) and 0.to(2).forall(p=>0.to(2).forall(r=>0.to(2).forall(j=>{
      val c={pos:p,left:r}
      val n=bound(c,3,2,j)
      val path=route(c,3,2,n,0.to(n))
      n<=9 and path.nth(path.length()-1)==j and path.select(v=>v==j)==[j]
    }))) and route(worst,3,2,8,0.to(8))==[0,1] and route({pos:2,left:0},3,0,3,0.to(2))==[2,0,1])
  }

  // Both producers and the daemon receive service on every iteration.
  // Each acquired cut contains a real hot node, never the cold candidate.
  pure def lostRound(b:C::Box,i:int):{box:C::Box,lost:bool} = {
    val a=C::sample(b,3*i+1)
    val h=C::sample(b,3*i+2)
    val prepared=C::prepare(C::prepare(b,a,I::wanted),h,C::hot)
    val won=C::cas(prepared,h)
    val missed=C::cas(won.box,a)
    val cut=C::takeCut(missed.box,3*i+3,true)
    {box:cut.box,lost:won.old==a.expected and missed.old==h.id and missed.box==won.box and
      C::walk(cut.box,cut.old)==[C::hot]}
  }
  run watchStarvationTest = {
    val state=range(0,9).foldl({box:C::base,c:worst,b:bank,first:0,lost:true},(v,i)=>{
      val x=lostRound(v.box,i)
      val t=tick(v.c,3,2,true)
      val b=probe(v.b,sealed,t.inspected,16)
      {box:x.box,c:t.c,b:b,first:if (v.first==0 and b!=v.b) i+1 else v.first,lost:v.lost and x.lost}
    })
    // Mutant: every arrival refills the hot budget before scheduling.
    val unfair=range(0,30).foldl(worst,(c,_)=>tick(c.with("left",2),3,2,true).c)
    val once=lostRound(C::base,0)
    assert(once.lost and not(retryHint(admission(bank,target),target,0,2)) and
      retryHint(admission(empty,target),target,0,2) and
      state.lost and state.first==9 and state.b.seats.get(2).ready and
      not(C::pending(state.box)) and finish(state.b,sealed,target).takes==[H::original] and
      unfair==tick(unfair.with("left",2),3,2,true).c and unfair.pos==0 and
      not(C::runnable(I::asleep(-1),100)) and C::runnable(I::asleep(16),16))
  }

  run watchAdmissionTest = {
    val first=probe(bank,sealed,2,16)
    val noSeal=readSeat(bank,idle,2,100)
    val elsewhere=sealed.with("w",sealed.w.with("key",sealed.w.key.with("home",99)))
    val tooLate=park(bank,initial.with("w",P::commit17(initial.w)),2)
    assert(park(empty,initial,2)==initial and bind(bank,initial,2,10)==bank and
      bind(bank,initial,1,10)==bank and bind(empty,initial,3,10)==empty and
      idle.w.phase==P::Parked and idle.w.fifo==[] and noSeal==[] and
      readSeat(bank,sealed,2,9)==[] and readSeat(bank,elsewhere,2,100)==[] and
      tooLate.w.phase!=P::Parked and release(first,sealed,target)==first and
      readSeat(first,sealed,2,16)==[target] and help(bank,sealed,target,100)==sealed)
  }

  // First adopter stops before even reserving home. Subsequent indexed
  // visits each perform one fresh, bounded help step, even under hot load.
  run watchServicedTakeoverTest = {
    val ready=probe(bank,sealed,2,16)
    val steps=range(0,36).foldl({s:sealed,c:worst,links:[],acks:[]},(v,i)=>{
      val t=tick(v.c,3,2,true)
      val offers=readSeat(ready,v.s,t.inspected,16)
      val s=offers.foldl(v.s,(h,w)=>help(ready,h,w,16))
      {s:s,c:t.c,links:if (s.links!=v.s.links) v.links.append(i+1) else v.links,
       acks:if (s.w.acks!=v.s.w.acks) v.acks.append(i+1) else v.acks}
    })
    val taken=H::take(steps.s)
    assert(steps.links==[18] and steps.acks==[36] and taken.links==[H::original] and
      taken.takes==taken.links and taken.credit==0 and H::safe(taken) and
      H::leave(taken).links==taken.links and P::exited(H::leave(taken).w))
  }

  // A real optional fast hint races the independently reconstructed offer.
  // Separate adoption from assistance so the first adopter can stop forever.
  run watchHelperCutsTest = {
    val p=C::sample(C::base,1)
    val actual=C::cas(C::prepare(C::base,p,I::wanted),p)
    val cut=C::takeCut(actual.box,2,true)
    val a=C::walk(cut.box,cut.old).head()
    val audit=probe(bank,sealed,2,16)
    val fast=hint(bank,sealed,2,16,a)
    val orders=0.to(7).powerset().filter(ps=>ps.size()==4)
    assert(audit==fast and hint(audit,sealed,2,16,C::hot)==audit and
      hint(bank,sealed,2,16,C::hot)==bank and adopt(fast,target)==audit and
      orders.size()==70 and orders.forall(ps=>0.to(8).forall(pop=>{
        val e=range(0,8).foldl({b:bank,s:sealed},(v,i)=>{
          val s=if (i==pop) H::take(v.s) else v.s
          val b=if (ps.contains(i)) hint(v.b,s,2,16,a) else probe(v.b,s,2,16)
          {b:b,s:help(b,s,target,16)}
        })
        val endState=H::take(e.s)
        H::safe(endState) and endState.links==[H::original] and endState.takes==endState.links and
          endState.credit==0 and endState.w.acks.contains(target.offer.key)
      })) and finish(audit,sealed,target).links==[H::original])
  }

  run watchCommand42Test = {
    val a=probe(bank,sealed,2,16)
    val first=finish(a,sealed,target)
    val b=bind(release(a,first,target),first,2,22)
    val child=b.seats.get(2).w
    val p=park(b,first,2)
    val leaf=p.with("w",p.w.with("w",D::record(p.w.w,N::grand)))
    val b2=probe(b,leaf,2,32)
    val second=finish(b2,leaf,child)
    val c=bind(release(b2,second,child),second,2,38)
    val row=c.seats.get(2).w
    val q=park(c,second,2)
    val receipt=q.with("w",q.w.with("w",D::receipt(q.w.w)))
    val c2=probe(c,receipt,2,48)
    val submitted=finish(c2,receipt,row)
    val returned=H::leave(H::link(help(c2,submitted,target,100),H::original))
    assert(first.w.w.core.tree.book.keys().contains(N::grand) and first.w.w.core.open==1 and
      target.tag!=child.tag and adopt(b,target)==b and help(b,p,target,100)==p and
      release(b,first,target)==b and hint(b,leaf,2,32,I::wanted)==b and
      second.w.w.core.tree.closed and readSeat(c,q,2,48)==[] and q.w.w.core.tree.batch.cmd==[] and
      q.w.w.slots==receipt.w.w.slots and c2.seats.get(2).ready and
      H::safe(submitted) and submitted.links==submitted.takes and submitted.takes.length()==3 and
      submitted.w.w.core.tree.batch.cmd.length()==1 and O::validSubmit(submitted.w.w.core) and
      not(P::exited(submitted.w)) and P::exited(returned.w) and returned.links==submitted.links and
      returned.takes==submitted.takes and returned.w.w.core.tree.batch.cmd==submitted.w.w.core.tree.batch.cmd)
  }
}
