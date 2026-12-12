// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module pool_retirement_progress {
  import metal_receipt_custody as M from "./metal_receipt_custody"
  import pool_issuer_restart as P from "./pool_issuer_restart"

  type Proposal = { actor:P::Instance, parent:P::Stamp, help:bool, receipt:bool }
  type World = { engine:M::Run, hotWrites:int, coldWins:int, misses:int }
  pure def poolOf(w:World): P::Root = w.engine.pool.root
  pure def atRoot(w:World,r:P::Root): World =
    w.with("engine",w.engine.with("pool",w.engine.pool.with("root",r)))

  // Cold pages 51/52 are pinned. Page 90 and one hot slot circulate even on
  // the infinite losing schedule. No new pages or issue credits arrive.
  pure def beforeDrain(status:int): World = {
    val m=M::restart(M::cut(status))
    val w={engine:m,hotWrites:0,coldWins:0,misses:0}
    atRoot(w,poolOf(w).with("free",[(90,0)]))
  }
  pure def readyNow(w:World): World = w.with("engine",M::drain(w.engine,(9,41)))
  pure def prepare(w:World,hot:bool,mandatory:bool): Proposal = {
    val root=poolOf(w)
    val admitted=M::readCopy(w.engine)
    val found=admitted.copied and root.live.contains(P::cold)
    {actor:admitted.actor,parent:admitted.accountedFrom,
      help:found and (mandatory or not(hot)),receipt:found}
  }
  pure def hotTicket(w:World,g:int): P::Ticket =
    {...P::cold,generation:poolOf(w).active.generation,serial:100+g,work:100+g,pages:[(90,g)]}
  pure def ordinary(w:World): World = {
    val r=poolOf(w)
    val g=w.hotWrites/2
    val t=hotTicket(w,g)
    val stamped=r.with("stamp",(r.stamp._1+1,100+w.hotWrites))
    if (w.hotWrites%2==0 and r.slots>0 and r.free.select(p=>p==(90,g)).length()==1)
      atRoot(w.with("hotWrites",w.hotWrites+1),{...stamped,slots:r.slots-1,
        free:r.free.select(p=>p!=(90,g)),live:r.live.union(Set(t))})
    else if (w.hotWrites%2==1 and r.live.contains(t))
      atRoot(w.with("hotWrites",w.hotWrites+1),{...stamped,slots:r.slots+1,
        free:r.free.append((90,g+1)),live:r.live.exclude(Set(t)),done:r.done.union(Set(t))})
    else w
  }
  pure def publish(w:World,p:Proposal,coldCaller:bool): World =
    if (p.actor!=poolOf(w).active or p.parent!=poolOf(w).stamp) w.with("misses",w.misses+1)
    else if (p.help) {
      val copy={...w.engine,actor:p.actor,copied:p.receipt,accountedFrom:p.parent}
      val posted=M::post(copy)
      {...w,engine:posted,coldWins:w.coldWins+(if (coldCaller and posted.pool.returns>w.engine.pool.returns) 1 else 0)}
    } else if (coldCaller) w else ordinary(w)

  pure def inventory(w:World): bool = {
    val r=poolOf(w)
    val returns=w.engine.pool.returns
    val aliases=r.free.foldl(Set(),(ids,p)=>ids.union(Set(p._1)))
    val coldFree=r.free.select(p=>p._1==51 or p._1==52)
    all {
      returns==0 or returns==1, w.engine.pinDrops==1,
      r.live.contains(P::cold)==(returns==0), r.done.contains(P::cold)==(returns==1),
      coldFree==(if (returns==1) [(51,5),(52,10)] else []),
      aliases.size()==r.free.length(),
      (r.free.select(p=>p==(90,(w.hotWrites+1)/2)).length()==1)==(w.hotWrites%2==0),
      r.live.contains(hotTicket(w,w.hotWrites/2))==(w.hotWrites%2==1),
      r.slots==2+returns-(w.hotWrites%2),
    }
  }
  pure def lostLap(w:World,mandatory:bool): World = {
    val cold=prepare(w,false,mandatory)
    val hot=publish(w,prepare(w,true,mandatory),false)
    publish(hot,cold,true)
  }

  // One pre-cut hot proposal, two sequential hot attempts, one cold attempt.
  pure def trace(xs:List[int],status:int): World = {
    val before=beforeDrain(status)
    val old=prepare(before,true,true)
    val start=readyNow(before)
    val end=xs.foldl({w:start,hot:old,cold:old},(s,e)=>
      if (e==0) s.with("w",publish(s.w,old,false))
      else if (e==1 or e==3) s.with("hot",prepare(s.w,true,true))
      else if (e==2 or e==4) s.with("w",publish(s.w,s.hot,false))
      else if (e==5) s.with("cold",prepare(s.w,false,true))
      else s.with("w",publish(s.w,s.cold,true)))
    end.w
  }
  // Insert one event into every gap, preserving the causal order of each actor.
  pure val schedules: Set[List[int]] = {
    val hot=[1,2,3,4]
    val withCold=P::permutations([1,2,3,4,5,6]).filter(es=>
      es.select(e=>e<5)==hot and es.select(e=>e>=5)==[5,6])
    withCold.fold(Set(),(acc,es)=>0.to(es.length()).fold(acc,(out,i)=>
      out.union(Set(es.slice(0,i).append(0).concat(es.slice(i,es.length()))))))
  }
  run allHotOrdersTest = {
    val orders=schedules
    assert(orders.size()==105 and orders.forall(es=>Set(1,2).forall(status=>
      trace(es,status).engine.pool.returns==1 and es.indices().forall(i=>
        inventory(trace(es.slice(0,i+1),status))))))
  }
  run twoLapsAreTightTest = {
    val pre=beforeDrain(1)
    val start=readyNow(pre)
    val a=prepare(start,true,true)
    val b=prepare(start,false,true)
    val late=publish(start,prepare(pre,true,true),false)
    val missed=publish(publish(late,a,false),b,true)
    val paid=publish(missed,prepare(missed,true,true),false)
    val dedup=publish(paid,b,true)
    val hotAgain=publish(dedup,prepare(dedup,true,true),false)
    assert(inventory(missed) and missed.misses==2 and missed.engine.pool.returns==0 and
      a.help and b.help and paid.engine.pool.returns==1 and paid.coldWins==0 and
      paid.hotWrites==1 and dedup.engine.pool.returns==1 and hotAgain.hotWrites==2 and inventory(hotAgain))
  }
  run hotOnlyRecoveryTest = assert(Set(1,2).forall(status=>{
    val start=readyNow(beforeDrain(status))
    val once=publish(start,prepare(start,true,true),false)
    val collected=M::collect(once.engine,P::cold)
    inventory(once) and once.misses==0 and once.coldWins==0 and once.engine.pool.returns==1 and
      not(collected.book.keys().contains(M::key(P::cold)))
  }))
  run bypassStarvesTest = {
    val s=readyNow(beforeDrain(1))
    assert(1.to(24).forall(n=>{
      val last=range(0,n).foldl(s,(w,_)=>lostLap(w,false))
      inventory(last) and last.misses==n and last.hotWrites==n and
        poolOf(last).stamp._1==poolOf(s).stamp._1+n and last.engine.pool.returns==0 and
        M::ready(last.engine,P::cold)
    }))
  }
  run unsafeRebaseTest = {
    val pre=beforeDrain(2)
    val prior=prepare(pre,true,true)
    val start=publish(readyNow(pre),prior,false)
    val stale=publish(start,prior,false)
    val mutant=publish(start,prior.with("parent",poolOf(start).stamp),false)
    assert(stale.hotWrites==1 and mutant.hotWrites==2 and mutant.engine.pool.returns==0 and
      publish(start,prepare(start,true,true),false).engine.pool.returns==1)
  }
}
