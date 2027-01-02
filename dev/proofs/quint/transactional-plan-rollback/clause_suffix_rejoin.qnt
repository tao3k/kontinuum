// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module clause_suffix_rejoin {
  // Three reached, aligned occurrences in B. The last one still has work.
  type World = { shown:List[int], q:int, kv:int, receipt:int, syntax:int, rng:int, members:Set[int], alternative:int }
  type Delta = { tokens:List[int], model:int, receipt:int, rng:int }
  type Owner = { generation:int, head:int, committed:int, live:bool, ready:bool }
  type Patch = { branch:str, pc:int, contract:int, reads:Set[(str,int)], delta:Delta }
  type Publication = { owner:Owner, prefix:List[int], effects:List[int], delta:List[Delta] }
  pure val base = { shown:[42],q:0,kv:0,receipt:6,syntax:0,rng:2,members:Set(),alternative:4 }
  pure val owner = { generation:2,head:8,committed:1,live:true,ready:true }
  pure val cuts = [0,1,2]
  pure val allKeys = Set("q","kv","receipt","syntax","rng","member","alternative")
  // Inputs to this anonymous suffix are immutable. A receipt is a qualified
  // operation/argument/result identity. The cold path consumes that receipt.
  pure def value(s:World,k:str): int =
    if (k=="q") s.q else if (k=="kv") s.kv else if (k=="receipt") s.receipt
    else if (k=="syntax") s.syntax else if (k=="rng") s.rng
    else if (k=="member") (if (s.members.contains(7)) 1 else 0) else s.alternative
  pure def afterQ(s:World):World = { ...s,kv:s.kv + s.q % 2 }
  pure def afterKV(s:World):World = { ...s,kv:s.kv % 2 }
  pure def entered(s:World,i:int):World = if (i==0) s else if (i==1) afterQ(s) else afterKV(afterQ(s))
  pure def emit(s:World):Delta = {
    val choice = if (s.members.contains(7)) s.alternative else 0
    {tokens:[s.kv + s.syntax + choice + s.rng],model:s.kv,receipt:s.receipt,rng:s.rng+1}
  }
  // Independent full replay from this boundary, including exposed terminal state.
  pure def cold(s:World,i:int):Delta =
    if (i==0) emit(afterKV(afterQ(s))) else if (i==1) emit(afterKV(s)) else emit(s)
  pure def observed(s:World,i:int):Set[str] = {
    val fixed = Set("kv","receipt","syntax","rng","member")
    val initial = if (i==0) fixed.union(Set("q")) else fixed
    if (s.members.contains(7)) initial.union(Set("alternative")) else initial
  }
  pure def saved(s:World,i:int):Patch = {
    val at = entered(s,i)
    {branch:"B",pc:i,contract:1,reads:observed(at,i).map(k => (k,value(at,k))),delta:cold(at,i)}
  }
  // POO supplies certified old records. ASCENT compares known query answers
  // at the new revision. Missing answers and absent membership are distinct.
  pure def missing(p:Patch,present:Set[str]):Set[str] =
    p.reads.map(pair => pair._1).exclude(present)
  pure def mismatch(p:Patch,live:World,present:Set[str]):Set[str] =
    p.reads.filter(pair => present.contains(pair._1) and value(live,pair._1)!=pair._2).map(pair => pair._1)
  pure def passes(p:Patch,at:World,i:int,present:Set[str]):bool =
    p.branch=="B" and p.pc==i and p.contract==1 and missing(p,present)==Set() and mismatch(p,at,present)==Set()
  pure def hits(old:World,live:World,present:Set[str]):List[int] =
    cuts.select(i => passes(saved(old,i),entered(live,i),i,present))
  pure def firstHit(xs:List[int]):int = if (xs.length()==0) -1 else xs.nth(0)
  // Online repair sees only the current cut. A miss executes one operation.
  // Once it adopts a result, all remaining iterations stutter.
  pure def scan(old:World,live:World,present:Set[str]):{ join:int, at:World, result:List[Delta], probes:int } =
    cuts.foldl({join:-1,at:live,result:[],probes:0},(s,i) => {
      if (s.result!=[]) s else {
        val p = saved(old,i)
        if (passes(p,s.at,i,present)) {...s,join:i,result:[p.delta],probes:s.probes+1}
        else if (i==2) {...s,result:[emit(s.at)],probes:s.probes+1}
        else {...s,at:if (i==0) afterQ(s.at) else afterKV(s.at),probes:s.probes+1}
      }
    })
  pure def applyOnce(s:Publication,grant:Owner,p:Patch,live:World,i:int,present:Set[str]):Publication =
    if (grant==s.owner and grant.live and grant.ready and s.delta==[] and passes(p,entered(live,i),i,present))
      {...s,delta:[p.delta]} else s
  pure val worlds = tuples(Set(0,1,2),Set(0,1,2),Set(6,7),Set(0,1),Set(2,3),Set(false,true)).map(
    ((q,k,r,p,g,m)) => { ...base,q:q,kv:k,receipt:r,syntax:p,rng:g,members:if (m) Set(7) else Set() })
  run spliceTest = assert(Set(base,{...base,members:Set(7)}).forall(old => worlds.forall(live => {
    val matches = hits(old,live,allKeys)
    val first = firstHit(matches)
    val full = cold(live,0)
    val actual = scan(old,live,allKeys)
    actual.join==first and actual.result==[full] and
      actual.probes==(if (first<0) cuts.length() else first+1) and
      matches.indices().forall(j => saved(old,matches.nth(j)).delta==full) and
      (if (first<0) matches==[] else cuts.indices().forall(i => i>=first or not(passes(saved(old,i),entered(live,i),i,allKeys))))
  })))
  pure val edited = {...base,q:2}
  run earliestTest = assert(and {
    firstHit(hits(base,base,allKeys))==0,
    firstHit(hits(base,edited,allKeys))==1,
    firstHit(hits(base,{...edited,kv:2},allKeys))==2,
    firstHit(hits(base,{...edited,kv:1},allKeys))== -1,
    hits(base,{...edited,alternative:55},allKeys)==[1,2],
    hits(base,{...edited,members:Set(7)},allKeys)==[],
    hits(base,edited,allKeys.exclude(Set("member")))==[],
    not(passes({...saved(base,1),pc:0},entered(edited,1),1,allKeys)),
    not(passes({...saved(base,1),contract:2},entered(edited,1),1,allKeys))
  })
  run insufficientTextTest = assert({
    val changedKV = {...edited,kv:1}
    val changedReceipt = {...edited,receipt:7}
    val old = saved(base,1)
    val candidates = Set(changedKV,changedReceipt)
    // A text-only checker sees exactly the same emitted prefix for all three.
    candidates.forall(s => s.shown==base.shown and old.delta!=cold(s,0) and hits(base,s,allKeys)==[]) and
      old.delta.tokens!=cold(changedKV,0).tokens and old.delta.tokens==cold(changedReceipt,0).tokens and
      old.delta.receipt!=cold(changedReceipt,0).receipt and
      Set(("kv",changedKV),("receipt",changedReceipt)).forall(pair => {
        val weak = {...old,reads:old.reads.filter(row => row._1!=pair._1)}
        passes(weak,entered(pair._2,1),1,allKeys) and weak.delta!=cold(pair._2,0)
      })
  })
  run ownershipTest = assert({
    val s = {owner:owner,prefix:[17,42],effects:[base.receipt],delta:[]}
    val p = saved(base,1)
    val end = applyOnce(s,owner,p,edited,1,allKeys)
    end.prefix==s.prefix and end.effects==s.effects and end.delta==[cold(edited,0)] and
      applyOnce(end,owner,p,edited,1,allKeys)==end and
      Set({...owner,head:9},{...owner,generation:3},{...owner,committed:2},
          {...owner,live:false},{...owner,ready:false}).forall(later => {
        val now = {...s,owner:later}
        applyOnce(now,owner,p,edited,1,allKeys)==now
      })
  })
  // Full-projection probes charge one lookup and one comparison per saved row.
  // Cold and repair share prefix work. Cold costs below price B only.
  pure val work = [3,8,32]
  pure def dependencyEdges(s:World):Set[(int,str)] =
    cuts.indices().map(i => saved(s,i).reads.map(row => (i,row._1))).flatten()
  // Eager retention and retirement each cost one unit per descriptor and
  // incidence edge. Shared immutable records are charged once per lifetime.
  pure def upkeepFor(s:World):int = 2*(cuts.length()+dependencyEdges(s).size())
  pure def cost(old:World,live:World,upkeep:int):int = {
    val first = firstHit(hits(old,live,allKeys))
    cuts.foldl(upkeep,(n,i) =>
      if (first>=0 and i>first) n else
        n + 1 + saved(old,i).reads.size() + (if (i==first) 2 else work.nth(i)))
  }
  run costTest = assert(and {
    cost(base,edited,0)==18, cost(base,edited,24)==42, cost(base,edited,25)==43,
    cost(base,{...edited,kv:2},0)==32, cost(base,{...edited,kv:1},0)==62,
    dependencyEdges(base).size()==16, upkeepFor(base)==38,
    upkeepFor(base)+cost(base,edited,0)>43,
    upkeepFor(base)+2*cost(base,edited,0)<2*43,
    1.to(5).forall(n =>
      (upkeepFor(base)+n*cost(base,{...edited,kv:2},0)<n*43)==(n>=4))
  })
}
