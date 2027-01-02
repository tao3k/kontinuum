// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module pool_issuer_restart {
  type Instance = { generation:int, endpoint:int }
  type Page = (int,int)
  type Ticket = { pool:int, actorId:int, generation:int, serial:int, work:int, pages:List[Page] }
  type Stamp = (int,int)
  type Root = { stamp:Stamp, active:Instance, live:Set[Ticket], done:Set[Ticket],
                free:List[Page], slots:int, extraIssue:bool }
  type Run = { root:Root, probe:Stamp, ack:bool, switches:int, returns:int, issued:int }
  pure val old = {generation:3,endpoint:70}
  pure val cold = {pool:4,actorId:12,generation:3,serial:2,work:20,pages:[(51,4),(52,9)]}
  pure val base = (2,2)
  pure val emptyProbe = (-1,-1)
  pure val initial = {root:{stamp:base,active:old,live:Set(cold),done:Set(),free:[],
                           slots:2,extraIssue:false},probe:emptyProbe,ack:false,switches:0,returns:0,issued:0}

  // Simultaneous restart offers name the same predecessor. Reobtaining a
  // root after an unrelated write must still check this predecessor.
  pure def replace(w:Run,from:Instance,expected:Stamp,endpoint:int,mode:int): Run =
    if (w.root.active!=from or w.root.stamp!=expected or from.endpoint==endpoint) w
    else { ...w,switches:w.switches+1,root:{...w.root,stamp:(expected._1+1,endpoint),
      active:{generation:from.generation+1,endpoint:endpoint},
      live:if (mode==2) Set() else w.root.live} }

  // This issue had already passed the old actor's turn check at base. Mode 1
  // installs its stale image even after a successful supervisor replacement.
  pure def finishOld(w:Run,mode:int): Run =
    if (w.root.stamp!=base and mode!=1) w
    else {...w,issued:w.issued+1,root:{...initial.root,stamp:(3,32),extraIssue:true,slots:1}}

  pure def bump(pages:List[Page]): List[Page] =
    pages.foldl([],(xs,p)=>xs.append((p._1,p._2+1)))

  // The receipt is retained by the producer until observed committed or
  // already settled. A failed attempt has no acknowledgement. Mode 3 trusts
  // current issuer only. Mode 4 frees from the callback again on replay.
  pure def close(w:Run,t:Ticket,verified:bool,prepared:Stamp,mode:int): Run =
    if (not(verified) or t.pool!=4 or prepared!=w.root.stamp or
       (mode==3 and t.generation!=w.root.active.generation)) w
    else if (w.root.done.contains(t) and mode!=4) w
    else if (not(w.root.live.contains(t)) and not(mode==4 and w.root.done.contains(t))) w
    else {...w,returns:w.returns+1,root:{...w.root,stamp:(prepared._1+1,41+w.returns),
      live:w.root.live.exclude(Set(t)),done:w.root.done.union(Set(t)),slots:w.root.slots+1,
      free:w.root.free.concat(bump(t.pages))}}

  // Ack is a separate, replayable observation of a committed tombstone.
  pure def acknowledge(w:Run,t:Ticket,verified:bool): Run =
    if (verified and t.pool==4 and w.root.done.contains(t)) w.with("ack",true) else w

  pure def step(w:Run,event:int,mode:int): Run =
    if (event==0) replace(w,old,base,71,mode)
    else if (event==1) replace(w,old,base,72,mode)
    else if (event==2) finishOld(w,mode)
    else if (event==3) w.with("probe",w.root.stamp)
    else if (event==4) close(w,cold,true,w.probe,mode)
    else close(w,cold,true,w.root.stamp,mode)
  pure def play(order:List[int],mode:int): Run =
    order.foldl(initial,(w,e)=>step(w,e,mode))

  // Issue audit and physical grant audit live outside the candidate root.
  pure def safe(w:Run): bool = all {
    w.switches<=1, w.issued<=1, w.returns<=1,
    (w.root.active==old)==(w.switches==0),
    w.root.extraIssue==(w.issued==1),
    w.root.live.contains(cold)==(w.returns==0),
    w.root.done.contains(cold)==(w.returns==1),
    w.root.free==(if (w.returns==0) [] else [(51,5),(52,10)]),
    w.root.slots==2-w.issued+w.returns,
    not(w.ack) or w.root.done.contains(cold),
  }
  pure def recover(w:Run,mode:int): Run = {
    val current=replace(w,old,w.root.stamp,71,mode)
    acknowledge(close(current,cold,true,current.root.stamp,mode),cold,true)
  }
  pure def permutations(xs:List[int]): Set[List[int]] =
    xs.foldl(Set([]),(orders,e)=>orders.fold(Set(),(acc,seq)=>
      0.to(seq.length()).fold(acc,(out,i)=>
        out.union(Set(seq.slice(0,i).append(e).concat(seq.slice(i,seq.length())))))))

  run allRestartOrdersTest = {
    val schedules=permutations([0,1,2,3,4,5]).filter(xs=>xs.indices().exists(i=>xs[i]==3 and xs.indices().exists(j=>j>i and xs[j]==4)))
    assert(schedules.size()==360 and schedules.forall(xs=>{
      val end=recover(play(xs,0),0)
      0.to(6).forall(i=>safe(play(xs.slice(0,i),0))) and safe(end) and
        end.switches==1 and end.returns==1 and end.ack and end.root.active.generation==4
    }))
  }
  run oldCandidateAndReceiptTest = assert(Set(71,72).forall(e=>{
    val won=replace(initial,old,base,e,0)
    val oldAttempt=finishOld(won,0)
    val refused=close(oldAttempt,cold,false,oldAttempt.root.stamp,0)
    val settled=close(refused,cold,true,refused.root.stamp,0)
    val replay=close(settled,cold,true,settled.root.stamp,0)
    val wrongInc=cold.with("generation",4)
    val other=close(won,wrongInc,true,won.root.stamp,0)
    val wrongPage=close(won,cold.with("pages",[(51,4),(52,10)]),true,won.root.stamp,0)
    oldAttempt==won and refused==won and other==won and wrongPage==won and
      replay==settled and safe(replay) and replay.returns==1
  }))
  run restartBeforeAckTest = {
    val published=close(initial,cold,true,base,0)
    val elected=replace(published,old,published.root.stamp,72,0)
    val repeated=close(elected,cold,true,elected.root.stamp,0)
    val acked=acknowledge(repeated,cold,true)
    assert(not(acknowledge(initial,cold,true).ack) and not(published.ack) and
      repeated==elected and acked.ack and safe(acked) and acked.returns==1 and
      not(acknowledge(repeated,cold.with("serial",1),true).ack))
  }
  run reusedPagesTest = {
    val retired=recover(initial,0)
    val hotTicket={...cold,serial:5,generation:4,work:10,pages:retired.root.free}
    val reused={...retired,ack:false,root:{...retired.root,stamp:(5,55),live:Set(hotTicket),
      free:[],slots:retired.root.slots-1}}
    val delayed=acknowledge(close(reused,cold,true,reused.root.stamp,0),cold,true)
    assert(delayed.root==reused.root and delayed.root.live==Set(hotTicket) and delayed.ack and
      delayed.returns==1 and close(reused,hotTicket.with("generation",3),true,reused.root.stamp,0)==reused)
  }
  run brokenRestartTest = {
    val fence=replace(initial,old,base,71,0)
    val dropped=replace(initial,old,base,71,2)
    val leaked=recover(fence,3)
    val once=close(fence,cold,true,fence.root.stamp,0)
    val twice=close(once,cold,true,once.root.stamp,4)
    assert(not(safe(finishOld(fence,1))) and not(safe(dropped)) and
      leaked.returns==0 and not(leaked.ack) and leaked.root.live.contains(cold) and
      twice.returns==2 and not(safe(twice)))
  }
}
