// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module profile_evidence_search {
  import profile_service_feedback as F from "./profile_service_feedback"
  // The route and two service bits vary independently across eight complete worlds.
  pure val worlds=0.to(7)
  pure val moves=Set(0,1,2)
  pure val probes=Set(0,1,2)
  pure def read(w:int,p:int):int =
    if (p==0) w/4 else if (p==1) (w/2)%2 else w%2
  pure def delta(w:int,a:int):F::Delta =
    if (a!=read(w,0)+1) F::d(0,0)
    else F::d(3,if (read(w,a)==1) 0 else 1)
  pure def winnerSet(w:int):Set[int] = {
    val good=Set(1,2).filter(a => F::decide([Set(delta(w,a))],1,0)==F::Adopt)
    if (good==Set()) Set(0) else good
  }
  pure val winners=worlds.mapBy(w => winnerSet(w))
  pure def common(ws:Set[int],wins:int -> Set[int]):Set[int] =
    if (ws==Set()) Set() else ws.fold(moves,(xs,w) => xs.intersect(wins.get(w)))
  pure def cell(ws:Set[int],p:int,r:int):Set[int] = ws.filter(w => read(w,p)==r)
  pure def price(p:int):int = if (p==0) 1 else if (p==1) 2 else 3
  pure def minChoice(xs:Set[int]):int = xs.fold(-1,(best,n) =>
    if (best<0 or n<best) n else best)
  // Only proper partitions can improve a finite decision with positive fees.
  // Negative entries denote unreachable decisions, including empty evidence at entry.
  type Table = Set[int] -> int
  pure def costAt(ws:Set[int],p:int,prev:Table):int = {
    val children=ws.map(w => cell(ws,p,read(w,p)))
    if (children.size()<2 or children.exists(s => prev.get(s)<0)) -1
    else price(p)+children.fold(0,(worst,s) =>
      if (prev.get(s)>worst) prev.get(s) else worst)
  }
  pure def solve(ps:Set[int]):Table = {
    val subsets=worlds.powerset()
    val initial=subsets.mapBy(ws => if (common(ws,winners)!=Set()) 0 else -1)
    range(0,ps.size()).foldl(initial,(prev,_) => subsets.mapBy(ws =>
      if (common(ws,winners)!=Set()) 0
      else minChoice(ps.map(p => costAt(ws,p,prev)).filter(x => x>=0))))
  }

  // Independent reference: enumerate depth-three strategies. Root answer
  // independently selects one of two orders for the unused probes.
  pure def pathCost(ws:Set[int],w:int,order:List[int]):int =
    order.foldl({ws:ws,spent:0},(s,p) => {
      val decisions=s.ws.map(v => if (read(v,read(v,0)+1)==0) 0 else read(v,0)+1)
      if (decisions.size()==1) s else {ws:cell(s.ws,p,read(w,p)),spent:s.spent+price(p)}
    }).spent
  pure def oracle(ws:Set[int]):int = {
    val trees=probes.fold(Set(),(acc,p) => {
      val rest=probes.exclude(Set(p))
      acc.union(rest.fold(Set(),(xs,left) => xs.union(rest.map(right => (p,left,right)))))
    })
    minChoice(trees.map(t => ws.fold(0,(worst,w) => {
      val root=t._1
      val second=if (read(w,root)==0) t._2 else t._3
      val last=3-root-second
      val spent=pathCost(ws,w,[root,second,last])
      if (spent>worst) spent else worst
    })))
  }
  run searchOracleTest = assert({
    val result=solve(probes)
    worlds.powerset().exclude(Set(Set())).forall(ws => result.get(ws)==oracle(ws)) and
      result.get(worlds)==4 and result.get(Set())== -1
  })
  run searchBudgetTest = assert({
    val rows=solve(probes)
    costAt(worlds,0,rows)==4 and costAt(worlds,1,rows)>4 and costAt(worlds,2,rows)>4 and
      probes.forall(p => solve(probes.exclude(Set(p))).get(worlds)== -1) and
      cell(worlds,0,1).forall(w => pathCost(worlds,w,[0,2,1])<=4) and
      cell(worlds,0,0).forall(w => pathCost(worlds,w,[0,1,2])<=3)
  })
  run searchFixedOrderTest = assert({
    val orders=Set([0,1,2],[0,2,1],[1,0,2],[1,2,0],[2,0,1],[2,1,0])
    val miss=solve(Set(0,1))
    orders.forall(order => worlds.exists(w => pathCost(worlds,w,order)==6)) and
      miss.get(cell(worlds,0,0))==2 and miss.get(cell(worlds,0,1))== -1
  })
  run searchTieTest = assert({
    val ws=Set(0,1,2)
    val tied=Map(0->Set(0,1),1->Set(1,2),2->Set(0,2))
    ws.forall(i => ws.forall(j => tied.get(i).intersect(tied.get(j))!=Set())) and
      common(ws,tied)==Set() and common(Set(0,1),tied)==Set(1) and
      common(Set(),tied)==Set()
  })

  // Existing feedback scope binds the shared Context, starting warmth, execution
  // domain and horizon. C4/ASCENT must also qualify this observer's read effects.
  type Stamp={scope:F::Scope, design:int, grants:int, semantics:int}
  type Reply={stamp:Stamp, p:int, value:int, passive:bool}
  type View={ws:Set[int], stamp:Stamp, grants:Set[int], observed:int -> int, bad:bool}
  pure val key:Stamp={scope:F::scope,design:42,grants:3,semantics:1}
  pure val start:View={ws:worlds,stamp:key,grants:probes,observed:Map(),bad:false}
  pure def bind(s:View,r:Reply):View =
    if (s.bad or r.stamp!=s.stamp or not(r.passive) or not(s.grants.contains(r.p))) s
    else if (s.observed.keys().contains(r.p)) {
      if (s.observed.get(r.p)==r.value) s else s.with("bad",true)
    } else {
      val left=cell(s.ws,r.p,r.value)
      {...s, ws:left, observed:s.observed.put(r.p,r.value), bad:left==Set()}
    }
  pure def ready(s:View):Set[int] = if (s.bad) Set() else common(s.ws,winners)
  pure def share(s:View,live:Stamp,allowed:Set[int]):Set[int] =
    if (s.stamp!=live or not(s.observed.keys().subseteq(allowed))) Set() else ready(s)
  run searchEvidenceTest = assert({
    val gate:Reply={stamp:key,p:0,value:1,passive:true}
    val bit:Reply={stamp:key,p:2,value:1,passive:true}
    val routed=bind(start,gate)
    val done=bind(routed,bit)
    val revoked=routed.with("grants",Set(0,1))
    val scopeChange=key.with("scope",F::scope.with("warm",6))
    val conflict=bind(done,bit.with("value",0))
    val impossible=bind(start,gate.with("value",2))
    ready(routed)==Set() and ready(done)==Set(2) and share(done,key,Set(0,2))==Set(2) and
      share(done,key,Set(0))==Set() and share(done,scopeChange,probes)==Set() and bind(done,bit)==done and
      bind(bind(start,bit),gate)==done and conflict.bad and ready(conflict)==Set() and
      impossible.bad and ready(impossible)==Set() and bind(revoked,bit)==revoked and
      bind(start,gate.with("passive",false))==start and
      Set(scopeChange,key.with("grants",4),key.with("semantics",2),key.with("design",43))
        .forall(k => bind(routed,bit.with("stamp",k))==routed)
  })
  run searchExposureTest = assert({
    // Same structural route and recorded service bit. If issuing the candidate
    // evicts a protected page, the previous menu omits a real world.
    val warm=7
    val chosen=winnerSet(warm)
    val held=F::decide([Set(F::d(3,0))],1,0)
    val evicted=F::decide([Set(F::d(3,1))],1,0)
    chosen==Set(2) and held==F::Adopt and evicted==F::Reject and
      F::decide([Set(F::d(3,0),F::d(3,1))],1,0)==F::Pending
  })
  pure def saving(n:int,r:int,c:int,setup:int,lookups:int,uses:int):int =
    uses*(r+n*c) - (setup+uses*(r+c+lookups))
  run searchEconomicsTest = assert(saving(64,1,3,189,0,1)==0 and
    saving(64,1,3,189,0,2)==189 and saving(64,1,3,0,189,2)==0 and
    6+64*3==198 and 6+3==9)
}
