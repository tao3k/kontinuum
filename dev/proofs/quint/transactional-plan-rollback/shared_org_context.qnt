// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module shared_org_context {
  pure val order = [0,1,2,3,4]
  pure val ids = 0.to(4)
  pure def visible(allow:Set[int]):List[int] =
    order.foldl([], (v,k) => if (allow.contains(k)) v.append(k) else v)
  pure def asSet(v:List[int]):Set[int] = v.foldl(Set(),(s,k) => s.union(Set(k)))
  pure def render(v:List[int],root:int -> int):List[int] =
    v.foldl([], (rows,k) => rows.append(root.get(k)))
  pure val source = ids.mapBy(k => 10+k)
  // One trusted root, exhaustive pairs of governance sets (including
  // disjoint, identical and empty). The physical work set stays internal.
  run sharedContextTest = assert(ids.powerset().forall(a => ids.powerset().forall(b => {
    val workIds = asSet(visible(a)).union(asSet(visible(b)))
    val cache = workIds.mapBy(k => source.get(k))
    val hiddenChanged = ids.mapBy(k => if (a.contains(k)) source.get(k) else 100+k)
    workIds==a.union(b) and render(visible(a),cache)==render(visible(a),source) and
      render(visible(b),cache)==render(visible(b),source) and
      render(visible(a),hiddenChanged)==render(visible(a),source)
  })))
  // Edit one peer, leave its peer untouched, and update only the journal's
  // keys. A duplicated add, absent removal, and repeated replay are included.
  pure def countAt(a:Set[int],b:Set[int],k:int):int =
    (if (a.contains(k)) 1 else 0)+(if (b.contains(k)) 1 else 0)
  run sparseGrantEditTest = assert(ids.powerset().forall(a => ids.powerset().forall(b => {
    val adds = Set(1,4)
    val drops = Set(2,4)
    val touched = adds.union(drops)
    val fresh = a.union(adds).exclude(drops)
    val original = ids.mapBy(k => countAt(a,b,k))
    val revised = touched.fold(original,(c,k) => c.set(k,c.get(k)+
      (if (fresh.contains(k)) 1 else 0)-(if (a.contains(k)) 1 else 0)))
    revised==ids.mapBy(k => countAt(fresh,b,k)) and
      fresh.union(adds).exclude(drops)==fresh and
      ids.forall(k => not(b.contains(k)) or revised.get(k)>0)
  })))
  pure def histories(v:List[int]):Set[List[int]] =
    v.foldl({at:[],seen:Set()},(s,k) => {
      val history = s.at.append(k)
      {at:history,seen:s.seen.union(Set(history))}
    }).seen
  run visibilityBeforeKVTest = assert({
    val a = visible(Set(0,1,2,4))
    val b = visible(Set(0,1,3,4))
    val common = asSet(a).intersect(asSet(b))
    common.size()==3 and histories(a).intersect(histories(b)).size()==2 and
      histories(a).union(histories(b)).size()==6 and
      // Taking global top-1 before rights would hide the best legal result.
      visible(Set(3,4)).nth(0)==3 and not(Set(3,4).contains(order.nth(0)))
  })

  type Grant = {peer:int,incarnation:int,epoch:int,allow:Set[int]}
  type Wait = {root:int,grant:Grant,id:int}
  pure def mayReturn(w:Wait,current:Grant,root:int):bool =
    w.root==root and w.grant.peer==current.peer and w.grant.incarnation==current.incarnation and w.grant.epoch==current.epoch and
      w.grant.allow.contains(w.id) and current.allow.contains(w.id)
  pure val ga = {peer:7,incarnation:1,epoch:1,allow:Set(1,4)}
  pure val gb = {peer:8,incarnation:2,epoch:1,allow:Set(3,4)}
  pure val revoked = {...ga,epoch:2,allow:Set(1)}
  pure val wa = {grant:ga,root:9,id:4}
  pure val wb = {grant:gb,root:9,id:4}

  // One shared receipt arrives for both; user-visible adoption uses the
  // current per-recipient grant, independently of receipt arrival order.
  type Bus = {a:Grant,ready:bool,sa:bool,sb:bool}
  pure def event(s:Bus,e:str):Bus =
    if (e=="revoke") {...s,a:revoked}
    else if (e=="ready") {...s,ready:true}
    else if (e=="deliverA") {...s,sa:s.sa or (s.ready and mayReturn(wa,s.a,9))}
    else {...s,sb:s.sb or (s.ready and mayReturn(wb,gb,9))}
  pure val initial = {a:ga,ready:false,sa:false,sb:false}
  pure val ops = Set("revoke","ready","deliverA","deliverB")
  run revokeTest = assert(ops.forall(x => ops.forall(y => ops.forall(z => ops.forall(t => {
    val trace = [x,y,z,t]
    val result = trace.foldl(initial,event)
    val ref = trace.foldl({rev:false,has:false,a:false,b:false},(s,e) =>
      {rev:s.rev or e=="revoke",has:s.has or e=="ready",
       a:s.a or (e=="deliverA" and s.has and not(s.rev)),b:s.b or (e=="deliverB" and s.has)})
    result.sa==ref.a and result.sb==ref.b and
      not(mayReturn(wa,gb,9)) and not(mayReturn(wa,{...ga,incarnation:2},9)) and not(mayReturn(wb,gb,10)) and not(mayReturn(wa,revoked,9))
  })))))
  run oneRootPublicationTest = assert({
    val newSource = source.set(4,77).set(3,88)
    val aAfter = render(visible(revoked.allow),newSource)
    val bAfter = render(visible(gb.allow),newSource)
    val newWait = {...wb,root:10}
    mayReturn(newWait,gb,10) and not(mayReturn(wb,gb,10)) and
      aAfter==[11] and bAfter==[88,77] and render(visible(gb.allow),source)==[13,14]
  })
  // Small exhaustive equal-page capacity control. Floors 0,1 and 0,4
  // share page 0. A concurrent lease on 1 costs no additional page.
  pure val aTrunk = Set(0,1,2,3)
  pure val bTrunk = Set(0,4,5,6)
  pure val must = Set(0,1).union(Set(0,4)).union(Set(1))
  pure val candidates = 0.to(6).powerset().filter(p => must.subseteq(p) and p.size()<=5)
  pure def fillCost(p:Set[int],aRuns:int):int =
    aRuns*aTrunk.exclude(p).size() + 3*bTrunk.exclude(p).size()
  run poolOptimumTest = assert({
    val forB = must.union(Set(5,6))
    val forA = must.union(Set(2,3))
    must.size()==3 and candidates.forall(p => fillCost(forB,1)<=fillCost(p,1)) and
      candidates.forall(p => fillCost(forA,8)<=fillCost(p,8)) and
      fillCost(forB,1)<fillCost(forA,1) and fillCost(forA,8)<fillCost(forB,8)
  })
}
