// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module pool_retirement_batch {
  import two_queue_receipt_merge as T from "./two_queue_receipt_merge"
  import ordered_pool_retirement as O from "./ordered_pool_retirement"
  import pool_issuer_restart as P from "./pool_issuer_restart"
  import metal_receipt_custody as M from "./metal_receipt_custody"

  type Entry = { t:P::Ticket, native:M::Native, status:int }
  type Draft = { parent:P::Stamp, actor:P::Instance, rows:List[Entry] }

  // Cost unit for the finite fixture: one ticket validation plus one per
  // exclusive page. Each visit stops at the first over-budget original.
  pure def sample(w:T::World,net:int): Draft = {
    val root=w.pool.m.pool.root
    val prefix=w.pool.order.select(t=>root.live.contains(t)).foldl(
      {rows:[],left:net,stop:false},(a,t)=>{
        val cost=1+t.pages.length()
        if (a.stop or cost>a.left or not(M::ready(w.pool.m,t))) a.with("stop",true)
        else {
          val r=w.pool.m.book.get(M::key(t))
          {rows:a.rows.append({t:t,native:r.native,status:r.status}),left:a.left-cost,stop:false}
        }
      })
    {parent:root.stamp,actor:root.active,rows:prefix.rows}
  }
  pure def batch(w:T::World,d:Draft): T::World = {
    val m=w.pool.m
    val pool=m.pool
    val r=pool.root
    val ts=d.rows.foldl([],(acc,e)=>acc.append(e.t))
    val order=w.pool.order.select(t=>r.live.contains(t))
    val checked=d.rows.indices().forall(i=>{
      val e=d.rows[i]
      M::matches(m,e.t,e.native) and M::ready(m,e.t) and m.book.get(M::key(e.t)).status==e.status
    })
    if (r.active!=d.actor or r.stamp!=d.parent or ts.length()==0 or
      ts.length()>order.length() or order.slice(0,ts.length())!=ts or not(checked)) w
    else {
      val originals=ts.foldl(Set(),(a,t)=>a.union(Set(t)))
      val freed=ts.foldl([],(a,t)=>a.concat(P::bump(t.pages)))
      val child={...r,stamp:(r.stamp._1+1,2000+r.stamp._1),live:r.live.exclude(originals),
        done:r.done.union(originals),free:r.free.concat(freed),slots:r.slots+ts.length()}
      val paid={...pool,root:child,returns:pool.returns+ts.length()}
      w.with("pool",O::putPool(w.pool,paid).with("paid",w.pool.paid.concat(ts)))
    }
  }
  pure def serial(w:T::World,n:int): T::World =
    range(0,n).foldl(w,(s,_)=>T::book(s,O::sample(s.pool),false))
  pure def sameLedger(a:T::World,b:T::World): bool = {
    val ra=a.pool.m.pool.root
    val rb=b.pool.m.pool.root
    ra.with("stamp",rb.stamp)==rb and a.pool.paid==b.pool.paid and
      a.pool.m.pool.returns==b.pool.m.pool.returns and a.pool.m.book==b.pool.m.book
  }
  pure def fixture(first:int,status:int): T::World = {
    val a=T::finishNative(T::initWorld(first,true),0,O::olderA,1)
    val b=T::finishNative(a,1,O::olderB,2)
    val c=T::finishNative(b,0,P::cold,status)
    val d=T::finishNative(c,1,O::hot(0),1)
    // Four real merge turns; identical work in the serial comparison.
    range(0,4).foldl(d,(s,_)=>T::visit(s,false))
  }

  run weightedBatchEquivalenceTest = assert(Set(0,1).forall(i=>Set(1,2).forall(status=>{
    val w=fixture(i,status)
    val rev=w.pool.m.pool.root.stamp._1
    0.to(10).forall(net=>{
      val d=sample(w,net)
      val n=d.rows.length()
      val u=batch(w,d)
      val b=serial(w,n)
      T::safe(u) and sameLedger(u,b) and
        u.pool.m.pool.root.stamp._1==rev+(if (n==0) 0 else 1) and
        b.pool.m.pool.root.stamp._1==rev+n and batch(u,d)==u
    })
  })))
  run staleBatchAndBadTailTest = {
    val w=fixture(0,1)
    val d=sample(w,9)
    val u=batch(w,d)
    val changed=serial(w,1)
    val p=w.pool.m.pool
    val restart=w.with("pool",O::putPool(w.pool,P::replace(p,p.root.active,p.root.stamp,72,0)))
    val bad=d.rows[3].with("native",d.rows[0].native)
    val malformed=d.with("rows",d.rows.replaceAt(3,bad))
    val repeated=d.with("rows",d.rows.replaceAt(3,d.rows[0]))
    val rebuilt=batch(changed,sample(changed,9))
    assert(d.rows.length()==4 and T::countPaid(w)==0 and T::countPaid(u)==1 and
      batch(w,malformed)==w and batch(w,repeated)==w and batch(changed,d)==changed and batch(restart,d)==restart and
      batch(u,d)==u and T::safe(rebuilt) and sameLedger(rebuilt,u) and
      M::collect(w.pool.m,P::cold)==w.pool.m and
      not(M::collect(u.pool.m,P::cold).book.keys().contains(M::key(P::cold))))
  }
  // Broken minimum-fill rule. Park/requeue and the home FIFO may run on
  // every turn, but no new arrival is required after one last ticket.
  pure def waitForFull(w:T::World): T::World = {
    val d=sample(w,9)
    if (d.rows.length()<4) w else batch(w,d)
  }
  run partialFlushAndHeadBudgetTest = {
    val w=T::visit(T::finishNative(T::initWorld(0,false),0,P::cold,1),false)
    val blocked=range(0,32).foldl(w,(s,_)=>waitForFull(s))
    val tiny=range(0,32).foldl(w,(s,_)=>batch(s,sample(s,2)))
    val one=batch(w,sample(w,3))
    assert(heldCold(w) and blocked==w and tiny==w and T::safe(one) and
      T::countPaid(one)==1 and one.pool.m.pool.root.stamp._1==w.pool.m.pool.root.stamp._1+1)
  }
  pure def heldCold(w:T::World):bool = T::safe(w) and M::ready(w.pool.m,P::cold) and T::countPaid(w)==0
}
