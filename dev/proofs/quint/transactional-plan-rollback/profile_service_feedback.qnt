// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module profile_service_feedback {
  import org_context_profile_pricing as P from "./org_context_profile_pricing"
  type Delta = {gain:int, misses:int}
  type Cell = Absent | Score(int)
  type Decision = Adopt | Reject | Pending | Invalid
  pure def d(g:int,h:int):Delta = {gain:g,misses:h}
  pure def greater(a:Cell,b:Cell):Cell = match a {
    | Absent => b
    | Score(av) => match b { | Absent => a | Score(bv) => if (av>=bv) a else b }
  }
  // One row per block, indexed by remaining protected-stream budget.
  pure def best(ms:List[Set[Delta]],cap:int):Cell = {
    val base=range(0,cap+1).foldl([],(cells,_) => cells.append(Score(0)))
    ms.foldl(base,(row,block) => range(0,cap+1).foldl([],(cells,room) => cells.append(
      block.filter(x => x.misses<=room).fold(Absent,(v,x) =>
        match row[room-x.misses] {
          | Absent => v
          | Score(old) => greater(v,Score(x.gain+old))
        }))))[cap]
  }
  pure def valid(ms:List[Set[Delta]],fee:int,cap:int):bool =
    fee>=0 and cap>=0 and ms.indices().forall(i =>
      ms[i]!=Set() and ms[i].forall(x => x.misses>=0))
  pure def decide(ms:List[Set[Delta]],fee:int,cap:int):Decision =
    if (not(valid(ms,fee,cap))) Invalid else {
      val low=ms.foldl(0,(total,block) =>
        match block.fold(Absent,(v,x) => greater(v,Score(-x.gain))) {
          | Score(worstLoss) => total-worstLoss
          | Absent => total  // unreachable after valid
        })
      val high=ms.foldl(0,(v,b) => v+b.fold(0,(a,x) => if (a>x.misses) a else x.misses))
      if (low>fee and high<=cap) Adopt else
        match best(ms,cap) { | Absent => Reject | Score(g) => if (g<=fee) Reject else Pending }
    }

  // Independent reference constructs complete joint worlds, without budget indexing.
  pure def oracle(ms:List[Set[Delta]],fee:int,cap:int):Decision = {
    val allWorlds=ms.foldl(Set(d(0,0)),(ws,b) =>
      ws.fold(Set(),(acc,w) => acc.union(b.map(x => d(x.gain+w.gain,x.misses+w.misses)))))
    val good=allWorlds.filter(w => w.gain>fee and w.misses<=cap)
    if (not(valid(ms,fee,cap))) Invalid else if (good==allWorlds) Adopt
      else if (good==Set()) Reject else Pending
  }
  run feedbackOracleTest = assert({
    val blocks=Set(d(-2,0),d(0,1),d(3,2)).powerset()
    blocks.forall(a => blocks.forall(b => 0.to(3).forall(f => 0.to(4).forall(c =>
      decide([a,b],f,c)==oracle([a,b],f,c))))) and decide([],0,0)==Reject
  })

  // The immutable design ID binds the workload, carryover boundary, comparison
  // protocol, cost, endpoints and horizon. Receipts are terminal logical outcomes.
  type Scope = {context:int, warm:int, domain:int, cutoff:int}
  type Design = {id:int, basePub:int, trialPub:int, eligible:Set[int], scope:Scope}
  type Receipt = {design:int, pub:int, logical:int, endpoint:str, scope:Scope, issued:bool, success:int}
  type Book = {rows:Set[Receipt], conflict:bool}
  pure val scope:Scope = {context:22,warm:5,domain:3,cutoff:100}
  pure val design:Design={id:41,basePub:7,trialPub:8,eligible:1.to(12),scope:scope}
  pure val blank:Book={rows:Set(),conflict:false}
  pure def receipt(id:int,pub:int,v:int):Receipt =
    {design:41,pub:pub,logical:id,endpoint:"client-terminal",scope:scope,issued:true,success:v}
  pure def record(book:Book,p:Design,r:Receipt):Book =
    if (r.design!=p.id or not(Set(p.basePub,p.trialPub).contains(r.pub)) or
        not(p.eligible.contains(r.logical)) or r.endpoint!="client-terminal" or
        r.scope!=p.scope or not(r.issued) or not(Set(0,1).contains(r.success))) book else {
      val previous=book.rows.filter(x => x.logical==r.logical and x.pub==r.pub and x.design==r.design)
      {rows:book.rows.union(Set(r)),conflict:book.conflict or previous.exists(x => x!=r)}
    }
  pure def outcomes(book:Book,p:Design,id:int,pub:int):Set[int] = {
    val seen=book.rows.filter(r => r.design==p.id and r.logical==id and r.pub==pub)
    if (seen==Set()) Set(0,1) else seen.map(r => r.success)
  }
  // Singleton interference blocks apply only to qualified separated episodes.
  pure def optionsFor(book:Book,p:Design,id:int):Set[Delta] =
    outcomes(book,p,id,p.basePub).fold(Set(),(xs,a) =>
      xs.union(outcomes(book,p,id,p.trialPub).map(b =>
        if (id<=4) d(0,if (b<a) 1 else 0) else d(b-a,0))))
  pure def classify(book:Book,p:Design):Decision =
    if (book.conflict) Invalid else decide(
      p.eligible.fold([],(blocks,id) => blocks.append(optionsFor(book,p,id))),1,0)
  pure def pair(book:Book,id:int,a:int,b:int):Book =
    record(record(book,design,receipt(id,7,a)),design,receipt(id,8,b))
  pure val protectedDone = range(1,5).foldl(blank,(s,id) => pair(s,id,1,1))
  pure val partial = pair(range(5,9).foldl(protectedDone,(s,id) => pair(s,id,0,1)),9,1,0)
  pure val enough = pair(partial,10,0,1)
  run feedbackStoppingTest = assert(
    classify(partial,design)==Pending and classify(enough,design)==Adopt and
    classify(record(enough,design,receipt(2,8,0)),design)==Invalid and
    classify({...enough,rows:enough.rows.exclude(Set(receipt(2,8,1)))},design)==Pending and
    0.to(1).forall(a => 0.to(1).forall(b => classify(pair(enough,11,a,b),design)==Adopt)))
  run feedbackReceiptTest = assert({
    val r=receipt(10,8,1)
    val one=record(partial,design,r)
    record(one,design,r)==one and classify(one,design)==Pending and
      record(partial,design,r.with("endpoint","sse-write"))==partial and
      record(partial,design,r.with("issued",false))==partial and
      Set(scope.with("warm",6),scope.with("domain",4),scope.with("cutoff",200),
          scope.with("context",23)).forall(w => record(partial,design,r.with("scope",w))==partial) and
      record(partial,design,r.with("design",42))==partial and
      record(partial,design,r.with("pub",9))==partial and
      record(partial,design,r.with("logical",21))==partial
  })
  run feedbackCouplingTest = assert({
    val shared=Set(d(4,1),d(0,0))
    decide([shared],1,0)==Reject and decide([shared],1,1)==Pending and
      decide([Set(d(1,2))],0,1)==Reject and decide([Set(d(1,0))],1,0)==Reject and
      decide([Set()],0,0)==Invalid
  })
  run feedbackPopulationTest = assert({
    // Both stratum success rates fall while the overall count rises.
    val overall=72+2>9+27
    val stratified=72*10<9*90 and 2*90<27*10
    val twoArms=record(record(blank,design,receipt(11,7,1)),design,receipt(12,8,1))
    val blocks=[optionsFor(twoArms,design,11),optionsFor(twoArms,design,12)]
    overall and stratified and decide(blocks,0,0)==Pending and
      blocks[0].contains(d(-1,0)) and blocks[1].contains(d(1,0))
  })

  pure def allowedChunk(last:int,limit:int,now:int,queue:int,prefill:int,finish:int):bool =
    now+queue+prefill+finish<=last+limit
  run feedbackDeadlineTest = assert(allowedChunk(100,20,109,3,5,3) and
    not(allowedChunk(100,20,109,3,6,3)) and allowedChunk(109,20,109,3,6,3))
  pure def dispatch(cap:int,certifiedLimits:List[int]):List[int] =
    certifiedLimits.foldl([],(xs,lim) => xs.append(if (cap<lim) cap else lim))
  run feedbackActionTest = assert(dispatch(128,[64,32])==dispatch(256,[64,32]) and
    dispatch(128,[64,256])!=dispatch(256,[64,256]))

  // Reuse the existing immutable Profile publication and physical retirement protocol.
  // A design is issued by the trial owner; a live trial stores that exact design.
  type Trial = {p:Design, cut:int, oldRent:int}
  type Owner = {root:P::Root, active:List[Trial], stopping:bool}
  pure def owns(s:Owner,t:Trial):bool =
    s.active==[t] and t.p.trialPub==s.root.pub and t.cut==s.root.cut
  pure def mayIssueTrial(s:Owner,t:Trial,now:int):bool =
    owns(s,t) and not(s.stopping) and now<t.p.scope.cutoff
  pure def closeTrial(s:Owner,t:Trial,book:Book,now:int):Owner =
    if (not(owns(s,t)) or s.stopping) s else if (now>=t.p.scope.cutoff) s.with("stopping",true) else
      match classify(book,t.p) {
        | Adopt => s.with("active",[])
        | Reject => s.with("stopping",true)
        | _ => s
      }
  // One owner linearization with a successful provider restore; refusal can retry.
  pure def settle(s:Owner,t:Trial,providerOk:bool):Owner =
    if (not(owns(s,t)) or not(s.stopping) or not(providerOk)) s else
      {root:P::install(s.root,t.p.trialPub,[P::tuningField("page-tick-price",t.oldRent)]),
       active:[],stopping:false}
  run feedbackRollbackTest = assert({
    val issued=P::issue(P::root,P::stamp(P::root),P::reader)
    val trial=P::install(issued,7,[P::tuningField("page-tick-price",9)])
    val t:Trial={p:design,cut:trial.cut,oldRent:P::root.p.rent}
    val s:Owner={root:trial,active:[t],stopping:false}
    val bad=pair(blank,1,1,0)
    val promoted=closeTrial(s,t,enough,90)
    val stopped=closeTrial(s,t,bad,90)
    val restored=settle(stopped,t,true)
    val overlap=P::install(trial,8,[P::tuningField("page-tick-price",20)])
    val aba=P::install(overlap,9,[P::tuningField("page-tick-price",9)])
    val finished=P::retire(restored.root,issued.cell.flight[0])
    closeTrial(s,t,partial,90)==s and promoted==s.with("active",[]) and
      closeTrial(promoted,t,bad,91)==promoted and
      restored.root.pub==9 and restored.root.p==P::root.p and restored.root.holds==2 and
      finished.reclaimed==2 and P::retire(finished,issued.cell.flight[0])==finished and
      mayIssueTrial(s,t,99) and not(mayIssueTrial(s,t,100)) and not(mayIssueTrial(stopped,t,90)) and
      closeTrial(s,t,partial,100)==stopped and closeTrial(s,t,enough,100)==stopped and
      closeTrial(stopped,t,enough,91)==stopped and settle(stopped,t,false)==stopped and
      settle(stopped.with("root",overlap),t,true)==stopped.with("root",overlap) and
      closeTrial(restored,t,enough,90)==restored and closeTrial(restored,t,bad,90)==restored and
      Set(overlap,aba,trial.with("cut",trial.cut+1)).forall(r =>
        closeTrial(s.with("root",r),t,bad,90)==s.with("root",r) and
        closeTrial(s.with("root",r),t,enough,90)==s.with("root",r)) and
      closeTrial(s,t.with("p",design.with("id",99)),bad,90)==s
  })
}
