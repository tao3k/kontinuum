// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module ordered_pool_retirement {
  import metal_receipt_custody as M from "./metal_receipt_custody"
  import pool_issuer_restart as P from "./pool_issuer_restart"

  type World = { m:M::Run, order:List[P::Ticket], paid:List[P::Ticket], capacity:int, epoch:int }
  type Draft = { actor:P::Instance, parent:P::Stamp, chosen:List[P::Ticket] }
  pure val olderA={...P::cold,serial:17,work:70,pages:[(70,0)]}
  // Same serial as cold #2, different original issuer generation.
  pure val olderB={...P::cold,generation:2,serial:2,work:71,pages:[(71,0)]}
  pure def hot(g:int): P::Ticket =
    {...P::cold,generation:4,serial:100+g,work:100+g,pages:[(90,g)]}
  pure val spare={...P::cold,generation:4,serial:99,work:99,pages:[(91,0)]}

  pure def start(cap:int,full:bool): World = {
    val old={...P::initial.root,live:if (full) Set(olderA,olderB,P::cold,hot(0)) else Set(P::cold,hot(0)),
      free:[(91,0)],slots:1}
    val m=M::restart(M::blank.with("pool",P::initial.with("root",old)))
    {m:m,order:[],paid:[],capacity:cap,epoch:38}
  }
  pure def putPool(w:World,p:P::Run): World = w.with("m",w.m.with("pool",p))
  // One native owner serializes completed drains. Retry cannot assign a new place.
  pure def drain(w:World,t:P::Ticket,status:int,front:bool): World = {
    val n=(9,0,w.epoch+1,0,5,1)
    val bound=M::register(w.m,t,n,w.m.book.keys().size()<w.capacity)
    if (not(M::matches(bound,t,n))) w
    else {
      val cmd=M::submit(bound.with("slot",{ticket:t,native:n,submitted:false,status:0}))
      val ended=M::capture(M::gpuExit(cmd,status),n)
      val m=M::drain(ended,(9,n._3))
      if (not(M::ready(m,t))) w else {...w,m:m,epoch:n._3,
        order:if (front) [t].concat(w.order) else w.order.append(t)}
    }
  }
  pure def due(w:World): List[P::Ticket] =
    w.order.select(t=>w.m.pool.root.live.contains(t) and M::ready(w.m,t))
  pure def sample(w:World): Draft = {
    val ready=due(w)
    {actor:w.m.pool.root.active,parent:w.m.pool.root.stamp,chosen:ready.slice(0,if (ready.length()==0) 0 else 1)}
  }
  // Stage only a funded issue. The caller publishes once, including when the
  // open-stream control stages this issue in a hot settlement's private child.
  pure def issue(r:P::Root,t:P::Ticket): P::Root =
    if (r.slots<=0 or r.live.contains(t) or r.done.contains(t) or
       r.free.select(p=>p==t.pages[0]).length()!=1) r
    else {...r,live:r.live.union(Set(t)),slots:r.slots-1,free:r.free.select(p=>p!=t.pages[0])}

  pure def publish(w:World,p:Draft,turnover:bool): World = {
    val root=w.m.pool.root
    if (root.active!=p.actor or root.stamp!=p.parent) w
    else if (p.chosen.length()==0) {
      val nextRoot=issue(root,spare)
      if (nextRoot==root) w else putPool(w,w.m.pool.with("root",nextRoot.with("stamp",(root.stamp._1+1,1000))))
    } else {
      val t=p.chosen[0]
      val closed=P::close(w.m.pool,t,M::ready(w.m,t),p.parent,0)
      if (closed==w.m.pool) w else {
        val r=closed.root
        val child=if (turnover and t.pages[0]._1==90)
          issue(r,hot(t.pages[0]._2+1)) else r
        {...putPool(w,closed.with("root",child)),paid:w.paid.append(t)}
      }
    }
  }
  pure def collect(w:World,t:P::Ticket): World = {
    val m=M::collect(w.m,t)
    if (m.book.keys().size()==w.m.book.keys().size()) w
    else {...w,m:m,order:w.order.select(x=>M::key(x)!=M::key(t))}
  }
  pure def safe(w:World): bool = {
    val r=w.m.pool.root
    val distinct=w.order.foldl(Set(),(ids,t)=>ids.union(Set(M::key(t))))
    val count=w.paid.select(t=>t==P::cold).length()
    val allPages=r.live.fold(r.free,(ps,t)=>ps.concat(t.pages))
    val ids=allPages.foldl(Set(),(acc,p)=>acc.union(Set(p._1)))
    all {
      distinct.size()==w.order.length(), w.order.length()==w.m.book.keys().size(),
      distinct.size()<=w.capacity, ids.size()==allPages.length(),
      count<=1, r.live.contains(P::cold)==(count==0), r.done.contains(P::cold)==(count==1),
      r.free.select(p=>p._1==51 or p._1==52)==(if (count==1) [(51,5),(52,10)] else []),
      w.paid.length()==w.m.pool.returns, r.slots>=0,
    }
  }

  // Two predecessors. The old draft predates all three drains on this parent.
  pure def witness(status:int): World =
    drain(drain(drain(start(6,true),olderA,1,false),olderB,2,false),P::cold,status,false)
  pure def serve(w:World): World = publish(w,sample(w),false)
  run tightCutTest = assert(Set(1,2).forall(status=>{
    val w=witness(status)
    val old=sample(start(6,true))
    val late=publish(w,old,false)
    val a=serve(late)
    val b=serve(a)
    val cold=serve(b)
    val fast=serve(serve(serve(w)))
    safe(w) and due(w)==[olderA,olderB,P::cold] and safe(late) and
      a.paid==[olderA] and b.paid==[olderA,olderB] and safe(b) and
      cold.paid==[olderA,olderB,P::cold] and cold.m.pool.root.stamp._1==old.parent._1+4 and
      safe(cold) and fast.paid==cold.paid and fast.m.pool.root.stamp._1==old.parent._1+3 and
      publish(cold,sample(b),false)==cold and drain(w,P::cold,status,false)==w
  }))
  run capacityAndLateDrainTest = {
    val older=drain(drain(drain(start(4,true),olderA,1,false),olderB,1,false),hot(0),1,false)
    val full=drain(older,P::cold,2,false)
    val first=serve(full)
    val issued=publish(full,sample(start(4,true)),false)
    val blocked=drain(issued,spare,1,false)
    val cleared=collect(serve(issued),olderA)
    val late=drain(cleared,spare,1,false)
    val done=serve(serve(serve(first)))
    assert(safe(full) and due(full)==[olderA,olderB,hot(0),P::cold] and blocked==issued and
      safe(late) and due(late)==[olderB,hot(0),P::cold,spare] and
      safe(done) and done.paid==[olderA,olderB,hot(0),P::cold])
  }

  // Preserve the causal order of the two probes and their delayed CAS.
  // Service after the prefix only until the original exact deadline.
  run interleavedHelpersTest = {
    val es=P::permutations([0,1,2,3,4]).filter(xs=>
      xs.select(i=>i==1 or i==2)==[1,2] and xs.select(i=>i==3 or i==4)==[3,4])
    val w=witness(1)
    val old=sample(start(6,true))
    val check=es.forall(xs=>{
      val s=xs.foldl({w:w,a:old,b:old,ok:true},(s,e)=>{
        val u=if (e==0) drain(s.w,hot(0),2,false) else if (e==2) publish(s.w,s.a,false)
          else if (e==4) publish(s.w,s.b,false) else s.w
        {w:u,a:if (e==1) sample(u) else s.a,b:if (e==3) sample(u) else s.b,ok:s.ok and safe(u)}
      })
      val limit=w.m.pool.root.stamp._1+3
      val last=range(0,limit-s.w.m.pool.root.stamp._1).foldl(s.w,(w,_)=>serve(w))
      s.ok and safe(last) and last.paid==[olderA,olderB,P::cold]
    })
    assert(es.size()==30 and check)
  }

  // Replace only the enqueue discipline across the paired open-stream runs.
  // The hot lane reuses page 90 and one admission credit. Collection is a
  // separate native action; cold's record remains discoverable until settled.
  pure def openStream(n:int,front:bool): World = {
    val cut=drain(start(3,false),P::cold,1,front)
    range(0,n).foldl(cut,(w,g)=>{
      val ready=drain(w,hot(g),1,front)
      val p=sample(ready)
      val moved=publish(ready,p,true)
      if (p.chosen.length()==0) moved else collect(moved,p.chosen[0])
    })
  }
  run frontInsertionStarvesTest = {
    val cut=drain(start(3,false),P::cold,1,true)
    val controls=1.to(24).forall(n=>{
      val stuck=openStream(n,true)
      all {safe(stuck), stuck.paid.length()==n, stuck.m.pool.root.stamp._1==cut.m.pool.root.stamp._1+n,
        stuck.m.pool.root.live==Set(P::cold,hot(n)), stuck.m.pool.root.slots==cut.m.pool.root.slots,
        due(stuck)==[P::cold], M::ready(stuck.m,P::cold)}
    })
    val fifo=openStream(1,false)
    val closed=drain(cut,hot(0),1,true)
    val finite=serve(serve(closed))
    assert(controls and safe(fifo) and fifo.paid==[P::cold] and
      safe(finite) and finite.paid==[hot(0),P::cold])
  }
}
