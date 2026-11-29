// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cohort_window {
  import gerbil_actor_wave as G from "./gerbil_actor_wave"
  import structured_batch as B from "./structured_batch"
  import lineage_prefix_cut as P from "./lineage_prefix_cut"
  import lineage_attention as L from "./lineage_attention"
  import head_routes as H from "./head_routes"

  // The foreign command occupies the device until q. Its host FIFO is
  // independent. Reserve the local submit slot, B credit and actor turns.
  type Quote = {pack:int, gpu:int}
  pure val entries = G::bReady.catalog.entries
  pure def quote(i:int): Quote = {pack:entries[i].packTicks,gpu:entries[i].deviceTicks}
  pure def gpuEndAt(wake:int,q:int,r:Quote): int =
    G::maxTime(G::turnAt(wake,3,8)+r.pack,q)+r.gpu
  pure def seal(wake:int,q:int,r:Quote): int = {
    val endGpu = gpuEndAt(wake,q,r)
    val seen = G::turnAt(endGpu+1,4,8)+1
    val retired = G::turnAt(seen,5,8)+1
    val admitted = G::turnAt(retired,0,8)+1
    val checked = G::turnAt(admitted+2,1,8)+1
    G::turnAt(checked,14,16)+1
  }
  pure def cost(wake:int,q:int,pair:Quote): int =
    G::maxTime(seal(wake,q,quote(0)),seal(wake,q,pair))
  pure def target(q:int,due:int): int = P::least(due,seal(0,q,quote(0)))
  type Audit = {pending:List[(int,int)], ok:bool, probes:int}
  pure def inspect(s:Audit,wake:int,due:int,pair:Quote): Audit = {
    if (not(s.ok) or s.pending==[]) s else {
      val bounds=s.pending.head()
      val lo=bounds._1
      val hi=bounds._2
      val rest=s.pending.tail()
      val endCost=cost(wake,hi,pair)
      val visited={...s,pending:rest,probes:s.probes+1}
      if (endCost<=target(lo,due)) visited
      else if (endCost>target(hi,due) or cost(wake,lo,pair)>target(lo,due)) visited.with("ok",false)
      else {
        val mid=(lo+hi)/2
        visited.with("pending",rest.append((lo,mid)).append((mid+1,hi)))
      }
    }
  }
  pure def audit(lo:int,hi:int,wake:int,due:int,pair:Quote): Audit =
    range(0,2*(hi-lo)+1).foldl({pending:[(lo,hi)],ok:true,probes:0},(s,_)=>inspect(s,wake,due,pair))
  pure def held(lo:int,hi:int,wake:int,due:int,pair:Quote): bool = {
    val report=audit(lo,hi,wake,due,pair)
    report.ok and report.pending==[]
  }
  run windowIntervalTest = {
    val pair=quote(1)
    val adversary=audit(3,15,3,47,pair)
    val plateau=audit(8,22,19,47,pair)
    val slow={pack:2,gpu:9}
    assert(and {
      target(3,47)==31 and cost(3,3,pair)==31 and target(15,47)==47 and cost(3,15,pair)==47,
      target(7,47)==31 and cost(3,7,pair)==47 and not(adversary.ok),
      seal(0,7,{pack:1,gpu:6})==47 and seal(0,7,quote(0))==31,
      plateau.ok and plateau.probes==1 and not(held(8,23,19,63,pair)),
      not(held(8,22,20,63,pair)) and not(held(8,22,19,46,pair)),
      held(15,15,11,47,slow) and not(held(15,15,19,47,slow)),
      not(held(3,3,11,47,{pack:0,gpu:0})), // cancellation takes the slower solo route
      tuples(0.to(9),0.to(9),Set(3,11,19)).forall(x=>{
        val lo=x._1
        val hi=lo+x._2
        held(lo,hi,x._3,47,pair)==lo.to(hi).forall(q=>cost(x._3,q,pair)<=target(q,47))
      }),
    })
  }

  // Run the genuine row mask, submit, ticket, retirement, actor and B
  // writer transitions. Foreign queue time is an input. Lost notification
  // leaves the durable mask to the independent control scan at phase 2.
  pure def step(s:G::Calendar,readyAt:int,cutoff:int,allowPair:bool,residualAfter:int): G::Calendar = {
    val t=s.clock
    val b=s.env.batch
    val stored=if (t==readyAt) B::allShards(b,B::a).with("bell",-1) else b
    val live=B::scheduledScan(stored,t)
    val w=s.env.with("batch",live)
    val current=s.with("env",w)
    if (t%8!=3) G::onTurn(current) else {
      val lead=live.rows.get(B::b).phase==B::Ready
      val peer=live.rows.get(B::a).phase==B::Ready
      val ids=if (lead and peer and allowPair) [B::b,B::a]
        else if (lead and t>=cutoff) [B::b]
        else if (not(lead) and peer and t>=residualAfter) [B::a] else []
      val certified=live.catalog.entries.select(e=>{
        val cap=quote(if (e.rows==1) 0 else 1)
        (e.rows==1 or e.rows==2) and e.packTicks<=cap.pack and e.deviceTicks<=cap.gpu
      })
      val qualified=live.with("catalog",live.catalog.with("entries",certified))
      val first=B::issuePacked(qualified,ids,false)
      val chosen=if (ids==[B::b,B::a] and first==qualified)
        B::issuePacked(qualified,[B::b],false) else first
      val issued=chosen.with("catalog",live.catalog)
      val tick=current.with("clock",t+1)
      if (issued==live) tick else {
        val cmd=issued.fifo[issued.fifo.length()-1]
        val entry=cmd.entry.head()
        val gpuEnd=G::maxTime(s.deviceFree,t+entry.packTicks)+entry.deviceTicks
        val notice={ticket:B::commandKey(cmd),atTime:gpuEnd+1}
        {...tick,env:w.with("batch",issued),deviceFree:gpuEnd,receipts:s.receipts.append(notice)}
      }
    }
  }
  pure def execute(q:int,arrival:int,cutoff:int,allowPair:bool,residualAfter:int,endTime:int): G::Calendar = {
    val initial={env:G::begin(G::bReady),clock:0,receipts:[],deviceFree:q,checkDue:-1,sealed:-1,writableB:true}
    range(0,endTime).foldl(initial,(s,_)=>step(s,arrival,cutoff,allowPair,residualAfter))
  }
  pure def fitsVisit(lo:int,hi:int,t:int,due:int,otherStart:int): bool =
    G::maxTime(gpuEndAt(t,hi,quote(0)),gpuEndAt(t,hi,quote(1)))<=otherStart and
      held(lo,hi,t,due,quote(1))
  pure def latestVisit(lo:int,hi:int,due:int,otherStart:int): int = {
    val count=if (due<3) 0 else 1+(due-3)/8
    // Feasible visits form a prefix. Sentinels stand outside the calendar.
    val limits=range(0,count).foldl((-1,count),(s,_)=>if (s._2-s._1<=1) s else {
      val mid=(s._1+s._2)/2
      if (fitsVisit(lo,hi,3+8*mid,due,otherStart)) (mid,s._2) else (s._1,mid)
    })
    if (limits._1<0) -1 else 3+8*limits._1
  }
  // Admission sees only the offered range. Actual foreign completion q
  // enters the executor later. A missing B reservation declines the offer.
  pure def offer(lo:int,hi:int,due:int,otherStart:int,pagesLive:bool): List[(int,bool)] = {
    if (lo<0 or hi<lo or seal(0,hi,quote(0))>due or gpuEndAt(0,hi,quote(0))>otherStart) [] else {
      val cut=if (pagesLive) latestVisit(lo,hi,due,otherStart) else -1
      if (cut<0) [(3,false)] else [(cut,true)]
    }
  }
  pure def replay(grant:(int,bool),q:int,arrival:int,revalidated:bool): G::Calendar =
    execute(q,arrival,grant._1,grant._2 and revalidated,0,48)
  run windowDispatchTest = {
    val rows=P::testRows(512).slice(0,2)
    val cert=P::choose(rows[0],rows,P::bookFor(rows[0],rows))
    val qualify=cert.depth==512 and L::shareReadyPair(L::initial,B::b,B::a)
    val cut=latestVisit(8,22,47,47)
    val immediate=execute(15,10,3,true,0,48)
    val grant=offer(8,22,47,47,qualify).head()
    val grouped=replay(grant,15,10,true)
    val absent=replay(grant,15,-1,true)
    val last=replay(grant,15,18,true)
    val late=replay(grant,15,19,true)
    val stale=replay(grant,15,10,false)
    val fastSolo=replay(offer(3,15,47,47,qualify).head(),7,2,true)
    val optimistic=execute(7,2,3,true,0,48)
    val b=grouped.env.batch.rows.get(B::b)
    assert(and {
      cut==19 and latestVisit(3,15,47,47) == -1 and qualify,
      grant==(19,true) and offer(3,15,47,47,true)==[(3,false)] and offer(8,22,46,47,true)==[] and
        offer(8,22,47,47,false)==[(3,false)],
      grouped.sealed==47 and absent.sealed==47 and immediate.sealed==47,
      stale.sealed==47 and stale.receipts.length()==2,
      immediate.receipts.length()==2 and grouped.receipts.length()==1 and absent.receipts.length()==1,
      immediate.deviceFree==23 and grouped.deviceFree==20 and absent.deviceFree==24,
      last.sealed==47 and last.receipts.length()==1 and late.sealed==47 and late.receipts.length()==2,
      immediate.env.batch.rows.get(B::a).result==grouped.env.batch.rows.get(B::a).result,
      grouped.env.batch.rows.get(B::a).phase==B::Review and b.sent==2 and b.lastWrite.length()==2,
      b.lastWrite==immediate.env.batch.rows.get(B::b).lastWrite and b.lastWrite==absent.env.batch.rows.get(B::b).lastWrite,
      grouped.env.consumed==1 and B::safe(grouped.env.batch),
      fastSolo.sealed==31 and optimistic.sealed==47 and
        fastSolo.env.batch.rows.get(B::b).lastWrite==optimistic.env.batch.rows.get(B::b).lastWrite,
      P::bill(rows,cert.depth)._2==516 and rows.foldl(0,(n,r)=>n+P::bill([r],0)._2)==1028,
    })
  }
  run windowQueueBookingTest = {
    // Reserve the next device interval [20,25). Unpaired A is a fresh
    // admission and can use the next submit visit after the booking.
    val grant=offer(8,15,47,20,true).head()
    val arrived=execute(15,10,grant._1,grant._2,25,20)
    val missed=execute(15,18,grant._1,grant._2,25,20)
    val resumed=execute(15,18,grant._1,grant._2,25,55)
    val bOnly=execute(15,18,19,true,25,20)
    assert(and {
      grant==(11,true) and offer(8,15,47,47,true)==[(19,true)] and offer(8,15,47,18,true)==[],
      arrived.receipts.length()==1 and arrived.deviceFree==20 and missed.receipts.length()==1 and missed.deviceFree==19,
      tuples(Set(3,7,8,15),Set(0,3,7),Set(2,31,47)).forall(x=>{
        val hi=x._1+x._2
        val last=range(0,x._3+1).foldl(-1,(s,t)=>
          if (t%8==3 and fitsVisit(x._1,hi,t,x._3,25)) t else s)
        latestVisit(x._1,hi,x._3,25)==last
      }),
      bOnly.deviceFree==26 and resumed.receipts.length()==2 and resumed.deviceFree==32 and resumed.sealed==47 and
        resumed.env.batch.rows.get(B::a).phase==B::Review and resumed.env.batch.rows.get(B::b).sent==2,
    })
  }
  run windowRequoteTest = {
    val before=execute(15,18,19,true,0,19)
    val live=before.env.batch
    val slow=entries[1].with("deviceTicks",13)
    pure def revise(es:List[H::Entry]): G::Calendar =
      before.with("env",before.env.with("batch",live.with("catalog",live.catalog.with("entries",es))))
    val single=step(revise([entries[0],slow]),18,19,true,0)
    val pair=step(revise([slow,entries[1],entries[0]]),18,19,true,0)
    val adopted=range(20,48).foldl(single,(s,_)=>step(s,18,19,true,0))
    assert(if (single.receipts.length()!=1 or pair.receipts.length()!=1) false else and {
      single.env.batch.fifo.head().entry==[entries[0]] and
        single.env.batch.nextEpoch==live.nextEpoch+1 and single.env.batch.rows.get(B::a).phase==B::Ready,
      pair.receipts.length()==1 and pair.env.batch.fifo.head().entry==[entries[1]],
      adopted.sealed==47 and adopted.env.consumed==1 and adopted.env.batch.rows.get(B::b).sent==2,
    })
  }
}
