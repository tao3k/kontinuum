// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cohort_planning {
  import cohort_window as C from "./cohort_window"
  import gerbil_actor_wave as G from "./gerbil_actor_wave"
  import structured_batch as B from "./structured_batch"
  import mask_notification as N from "./mask_notification"
  import structured_row as R from "./structured_row"
  import head_routes as H from "./head_routes"
  import lineage_prefix_cut as P from "./lineage_prefix_cut"

  // All endpoints are inclusive. -1 has no admissible wake.
  pure def previous(d:int,phase:int,period:int,post:int): int =
    if (d<phase+post) -1 else phase+((d-post-phase)/period)*period
  type Offer={lo:int,hi:int,due:int,other:int}
  pure def cutoff(target:int,hi:int,other:int,r:C::Quote): int = {
    val owner=previous(target,14,16,1)
    val checked=previous(owner,1,8,1)
    val admitted=previous(checked-2,0,8,1)
    val retired=previous(admitted,5,8,1)
    val fence=previous(retired,4,8,1)
    if (hi+r.gpu>other) -1 else
      previous(P::least(fence-1-r.gpu,other-r.gpu)-r.pack,3,8,0)
  }
  pure def bothCuts(target:int,hi:int,other:int,single:C::Quote,pair:C::Quote): int =
    P::least(cutoff(target,hi,other,single),cutoff(target,hi,other,pair))
  pure def receiptCut(o:Offer,ok:bool,pair:C::Quote): int =
    if (not(ok)) -1 else bothCuts(C::target(o.lo,o.due),o.hi,o.other,C::quote(0),pair)
  pure def fromAudit(o:Offer,ok:bool): int = receiptCut(o,ok,C::quote(1))
  pure def compiled(o:Offer): int =
    fromAudit(o,C::held(o.lo,o.hi,0,o.due,C::quote(1)))
  pure val good:Offer={lo:8,hi:22,due:47,other:47}
  pure val tight=good.with("hi",15).with("other",20)
  pure val ambiguous=good.with("lo",3).with("hi",15)
  run plannerInverseTest = {
    val chosen=compiled(good)
    val cheap={pack:0,gpu:2}
    val compiles=C::held(ambiguous.lo,ambiguous.hi,0,ambiguous.due,cheap)
    assert(and {
      chosen==19 and compiled(tight)==11 and compiled(ambiguous) == -1,
      compiles and receiptCut(ambiguous,compiles,cheap)==3 and
        not(C::held(ambiguous.lo,ambiguous.hi,11,ambiguous.due,cheap)),
      // Actual midpoint visits of the previous six-opportunity search.
      C::fitsVisit(8,22,19,47,47) and not(C::fitsVisit(8,22,35,47,47)) and not(C::fitsVisit(8,22,27,47,47)) and
        [19,35,27].foldl(0,(n,t)=>n+C::audit(8,22,t,47,C::quote(1)).probes)==3 and
        C::audit(8,22,0,47,C::quote(1)).probes==1,
      compiled(good.with("due",46)) == -1 and previous(0,0,8,1) == -1,
      cutoff(31,3,47,{pack:0,gpu:0})==11 and bothCuts(31,3,47,C::quote(0),{pack:0,gpu:0})==3,
      previous(0,0,8,0)==0 and previous(15,14,16,1)==14,
      tuples(Set(0,3,7,8,15),Set(0,3,9),Set(2,31,46,47,63),Set(20,63)).forall(x=>{
        val o={lo:x._1,hi:x._1+x._2,due:x._3,other:x._4}
        compiled(o)==C::latestVisit(o.lo,o.hi,o.due,o.other)
      }),
      // Five timestamps around two deadlines, with independent brute force
      // over every legal wake and every q. This oracle uses no inversion.
      tuples(Set(3,7,8,19,23),Set(31,47)).forall(x=>{
        val o=good.with("lo",x._1).with("hi",x._1+4).with("due",x._2)
        val exhaustive=range(0,o.due+1).foldl(-1,(last,t)=>
          if (t%8==3 and o.lo.to(o.hi).forall(q=> C::cost(t,q,C::quote(1))<=C::target(q,o.due)
            and C::gpuEndAt(t,q,C::quote(0))<=o.other and C::gpuEndAt(t,q,C::quote(1))<=o.other)) t else last)
        compiled(o)==exhaustive
      }),
    })
  }

  // A profile is timing data only. A publisher's receipt binds the live
  // reservation, wait, peer and generation of the immutable page directory.
  type Key={offer:Offer,calendar:int,queue:int,wait:G::Wait,peerWait:int,peer:R::Key,pages:int}
  type Report={scope:int,key:Key,cut:int}
  type Job={scope:int,key:Key,audit:C::Audit,cancelled:bool,finished:bool,exited:bool}
  type Nursery={seq:int,job:List[Job],cell:List[Report]}
  pure val idle:Nursery={seq:0,job:[],cell:[]}
  pure val views=P::testRows(512).slice(0,2)
  pure val prefix=P::choose(views[0],views,P::bookFor(views[0],views))
  // The published ID names this ordered immutable directory in the arena.
  // Each row view includes its own root, epoch, sharing domain and extent.
  pure val directory={id:51,views:views,depth:prefix.depth}
  pure val key:Key={offer:good,calendar:4,queue:8,wait:G::begin(G::bReady).wait,peerWait:7,
    peer:B::binding(G::bReady.rows.get(B::a),B::a),pages:directory.id}
  // The independent B reservation includes either shape's pack plus the
  // mandatory owner lookup. Other leases include unjoined hint senders.
  pure def start(n:Nursery,k:Key,paid:int,reserved:int): Nursery =
    if (n.job!=[] or k.pages!=directory.id or directory.depth<=0 or paid<0 or reserved<0 or paid+reserved+1>7) n else {
      val seq=n.seq+1
      val a={ok:true,pending:[(k.offer.lo,k.offer.hi)],probes:0}
      {...n,seq:seq,cell:[],job:[{scope:seq,key:k,audit:a,cancelled:false,finished:false,exited:false}]}
    }
  pure def cancel(n:Nursery): Nursery =
    if (n.job==[]) n.with("cell",[]) else {...n,cell:[],job:[n.job.head().with("cancelled",true)]}
  pure def probe(n:Nursery): Nursery =
    if (n.job==[] or n.job.head().cancelled or n.job.head().finished) n else {
      val j=n.job.head()
      val o=j.key.offer
      n.with("job",[j.with("audit",C::inspect(j.audit,0,o.due,C::quote(1)))])
    }
  // A partial successful check grants nothing. Inversion and publication
  // consume their own worker service after all required probes.
  pure def finish(n:Nursery): Nursery =
    if (n.job==[] or n.job.head().finished) n else {
      val j=n.job.head()
      if (not(j.cancelled) and j.audit.ok and j.audit.pending!=[]) n else {
        val result=if (j.cancelled) [] else [{scope:j.scope,key:j.key,cut:fromAudit(j.key.offer,j.audit.ok)}]
        {...n,job:[j.with("finished",true)],cell:result}
      }
    }
  pure def observeExit(n:Nursery,scope:int): Nursery =
    if (n.job!=[] and n.job.head().scope==scope and n.job.head().finished)
      n.with("job",[n.job.head().with("exited",true)]) else n
  pure def join(n:Nursery,scope:int): Nursery =
    if (n.job!=[] and n.job.head().scope==scope and n.job.head().exited) n.with("job",[]) else n
  pure def choose(cell:List[Report],scope:int,k:Key,t:int): (int,bool) =
    if (cell.length()==1 and cell.head().scope==scope and cell.head().key==k and cell.head().cut>=t)
      (cell.head().cut,true) else (t,false)
  run plannerLeaseTest = {
    val fresh=start(idle,key,4,2)
    val first=probe(fresh)
    val published=finish(first)
    val closed=join(observeExit(published,1),1)
    val nextJob=start(closed,key,4,2)
    val stopped=cancel(first)
    val slow=start(idle,key.with("offer",ambiguous),4,2)
    val partial=probe(slow)
    assert(and {
      B::workers(B::secondMasks)==7 and N::load(N::hole)==1 and start(idle,key,N::load(N::hole),6)==idle,
      start(idle,key,B::workers(B::secondMasks),0)==idle and start(idle,key,4,3)==idle,
      fresh.job.length()==1 and stopped.job.length()==1 and stopped.cell==[] and join(stopped,1)==stopped,
      start(stopped,key,0,0)==stopped and join(observeExit(finish(stopped),1),1).job==[] and finish(stopped).cell==[],
      join(published,1)==published and observeExit(stopped,1)==stopped and observeExit(nextJob,1)==nextJob,
      first.job.head().audit.probes==1 and choose(published.cell,1,key,3)==(19,true),
      choose(published.cell,1,key.with("pages",4),3)==(3,false) and choose(published.cell,1,key.with("calendar",5),3)==(3,false),
      choose(published.cell,1,key.with("wait",key.wait.with("waitId",key.wait.waitId+1)),3)==(3,false),
      choose(published.cell,1,key.with("offer",ambiguous),3)==(3,false) and cancel(published).cell==[],
      nextJob.job.length()==1 and nextJob.seq==2 and join(nextJob,1)==nextJob and join(closed,1)==closed,
      choose(closed.cell,2,key,3)==(3,false) and choose(closed.cell,1,key,27)==(27,false),
      partial.job.head().audit.pending!=[] and finish(partial)==partial,
    })
  }

  // Two immutable registry handles. Only the two indexed entries pass to
  // the regular row/quote qualifier. The protected single stays pinned.
  type Handles={one:int,two:int}
  pure def handle(c:H::Catalog,at:int,expected:H::Entry): List[H::Entry] =
    if (at>=0 and at<c.entries.length() and c.entries[at]==expected) [c.entries[at]] else []
  // The extra pair guard and the fallback can execute in the SAME visit.
  // These costs precede the route's separately charged pack/device work.
  type TurnWork={limit:int,other:int,peek:int,guard:int,pair:int,single:int}
  pure val room:TurnWork={limit:11,other:3,peek:1,guard:3,pair:2,single:4}
  pure def lookupFits(m:TurnWork): bool =
    m.other+m.peek+m.guard+G::maxTime(m.pair,m.single)<=m.limit
  type Owner={cal:G::Calendar,plan:Nursery,grant:List[(int,bool)],current:Key,positions:Handles,work:TurnWork,hints:N::Ring}
  pure def reserve(o:Offer,q:int): List[Owner] = {
    val w=G::begin(G::bReady)
    val k={...key,wait:w.wait,offer:o}
    val cal={env:w,clock:0,deviceFree:q,checkDue:-1,sealed:-1,writableB:true,receipts:[]}
    if (o.lo<0 or o.hi<o.lo or C::seal(0,o.hi,C::quote(0))>o.due or C::gpuEndAt(0,o.hi,C::quote(0))>o.other) []
    else [{cal:cal,plan:start(idle,k,B::workers(w.batch)+N::hole.ring.writer.length(),1),grant:[],
      current:k,positions:{one:0,two:1},work:room,hints:N::hole.ring}]
  }
  pure def stopB(s:Owner): Owner = {
    val w=s.cal.env
    val stopped=B::updateRow(w.batch,B::b,B::stopCut(w.batch.rows.get(B::b)))
    val owner=G::revoke(G::cancelRequest(w.with("batch",stopped)),G::branchActor)
    {...s,cal:s.cal.with("env",owner),plan:cancel(s.plan),grant:[(3,false)]}
  }
  pure def onTurn(s:Owner,arrival:int): Owner = {
    val t=s.cal.clock
    val w=s.cal.env
    val n=s.plan
    if (t%8!=3) s.with("cal",C::step(s.cal,arrival,3,false,0)) else {
      val fresh=if (lookupFits(s.work)) choose(n.cell,n.seq,s.current,t) else (t,false)
      val decision=if (s.grant==[]) [fresh] else s.grant
      val catalog=w.batch.catalog
      val solo=handle(catalog,s.positions.one,C::entries[0])
      val pair=if (decision.head()._2 and fresh._2) handle(catalog,s.positions.two,C::entries[1]) else []
      val matchNow=fresh._2 and s.current.wait==w.wait and s.current.peer==B::binding(w.batch.rows.get(B::a),B::a)
      val allowed=decision.head()._2 and matchNow and pair!=[] and not(w.cancelFlag)
      val scoped=w.batch.with("catalog",catalog.with("entries",solo.concat(if (allowed) pair else [])))
      val cached=s.cal.with("env",w.with("batch",scoped))
      // Losing the optional entry or peer may spend the reserved solo at
      // this very appointment. Holding at earlier visits needs a live grant.
      val cut=if (allowed) decision.head()._1 else t
      val after=C::step(cached,arrival,cut,allowed,0)
      val restored=after.env.batch.with("catalog",catalog)
      val discarded=if (s.grant==[] and not(decision.head()._2)) cancel(n) else n
      {...s,cal:after.with("env",after.env.with("batch",restored)),grant:decision,plan:discarded}
    }
  }
  pure def advance(s:Owner,arrival:int,until:int): Owner =
    range(s.cal.clock,until).foldl(s,(x,_)=>onTurn(x,arrival))
  pure def built(s:Owner): Owner = s.with("plan",finish(probe(s.plan)))
  // One planner probe occupies the sole control permit through the first
  // submit visit. Neither trace admits a pair in this counterexample.
  pure def inlineWithoutSlot(q:int): G::Calendar = {
    val before=C::execute(q,10,3,false,0,3)
    val missed=before.with("clock",4)
    range(4,48).foldl(missed,(x,_)=>C::step(x,10,3,false,0))
  }
  run plannerTurnTest = {
    val fast=key.offer.with("lo",3).with("hi",3)
    val inline=inlineWithoutSlot(3)
    val eager=C::execute(3,10,3,false,0,48)
    val worker=reserve(fast,3).head()
    val timedOut=advance(worker,10,4)
    val late=advance(built(timedOut),10,48)
    val started=reserve(good,15).head()
    val first=advance(started,10,1)
    val probed=advance(first.with("plan",probe(first.plan)),10,2)
    val timely=advance(probed.with("plan",finish(probed.plan)),10,48)
    val atGate=advance(probed,10,3)
    val claimed=onTurn(atGate,10)
    val expired=advance(claimed.with("plan",finish(claimed.plan)),10,48)
    val tooTight=advance(probed.with("plan",finish(probed.plan)).with("work",room.with("limit",10)),10,48)
    val none=advance(started.with("plan",idle),10,48)
    assert(and {
      eager.sealed==31 and inline.sealed==47 and late.cal.sealed==31 and late.cal.env.consumed==1,
      reserve(good.with("due",46),15)==[] and reserve(good.with("other",25),15)==[],
      inline.env.batch.rows.get(B::b).lastWrite==eager.env.batch.rows.get(B::b).lastWrite,
      timedOut.grant==[(3,false)] and late.grant==timedOut.grant and late.cal.receipts.length()==2,
      timely.grant==[(19,true)] and timely.plan.cell.head().cut==19 and timely.cal.sealed==47 and
        timely.cal.receipts.length()==1 and timely.cal.env.batch.rows.get(B::b).sent==2,
      N::full(started.hints) and not(N::readable(started.hints)) and timely.hints==started.hints and
        timely.plan.job.length()==1 and not(timely.plan.job.head().exited),
      claimed.plan.job.head().cancelled and expired.grant==[(3,false)] and expired.plan.cell==[] and
        expired.cal.receipts.length()==2 and expired.cal.sealed==timely.cal.sealed,
      lookupFits(room) and not(lookupFits(room.with("limit",10))) and tooTight.grant==[(3,false)] and
        tooTight.cal.receipts.length()==2 and tooTight.cal.sealed==47,
      none.cal.receipts.length()==2 and none.cal.sealed==47 and
        timely.cal.env.batch.rows.get(B::b).lastWrite==none.cal.env.batch.rows.get(B::b).lastWrite,
    })
  }
  run plannerRevokeTest = {
    val granted=advance(built(reserve(good,15).head()),10,4)
    val stale=granted.with("current",granted.current.with("pages",4))
    val wide=range(0,32).foldl([], (xs,i)=>xs.append(C::entries[1].with("binary",200+i)))
    val displaced=granted.cal.env.batch.catalog.with("entries",[C::entries[0]].concat(wide).append(C::entries[1]))
    val shifted=granted.with("cal",granted.cal.with("env",granted.cal.env.with("batch",granted.cal.env.batch.with("catalog",displaced))))
    val changed=advance(stale,10,48)
    val missed=advance(shifted,10,48)
    val located=advance(shifted.with("positions",{one:0,two:33}),10,48)
    val killed=advance(stopB(granted),10,48)
    val old=granted.cal.env
    val peerGone=B::updateRow(old.batch,B::a,B::stopCut(old.batch.rows.get(B::a)))
    val peerCancelled=advance({...granted,plan:cancel(granted.plan),current:granted.current.with("peerWait",8),
      cal:granted.cal.with("env",old.with("batch",peerGone))},10,48)
    val invalidCore=C::execute(7,10,19,false,0,48)
    val eagerCore=C::execute(7,10,3,false,0,48)
    assert(and {
      changed.cal.receipts.length()==2 and changed.cal.sealed==47 and changed.cal.env.consumed==1,
      missed.cal.receipts.length()==2 and located.cal.receipts.length()==1 and
        located.cal.env.batch.rows.get(B::b).lastWrite==missed.cal.env.batch.rows.get(B::b).lastWrite,
      killed.cal.env.phase==G::Revoked and killed.cal.env.consumed==0 and killed.cal.env.batch.rows.get(B::b).sent==0 and
        killed.cal.env.batch.rows.get(B::b).outbox==[] and killed.plan.cell==[],
      prefix.depth==512 and peerCancelled.cal.receipts.length()==1 and peerCancelled.cal.sealed==47 and
        peerCancelled.cal.env.batch.rows.get(B::a).phase==B::RowError and
        peerCancelled.cal.env.batch.rows.get(B::b).lastWrite==located.cal.env.batch.rows.get(B::b).lastWrite,
      // q=7 was excluded by the original [8,22] reservation. A revocable
      // prediction would invalidate even the fallback after a missed gate.
      eagerCore.sealed==31 and invalidCore.sealed==47,
    })
  }
}
