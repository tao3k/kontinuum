// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_residual_dispatch {
  type S = {n:int, s:int, q:int}
  pure val ids=0.to(6)
  pure def summary(xs:Set[int]):S =
    xs.fold({n:0,s:0,q:0},(a,i) => {n:a.n+1,s:a.s+i,q:a.q+i*i})
  pure def minus(a:S,b:S):S = {n:a.n-b.n,s:a.s-b.s,q:a.q-b.q}
  type Dec = {ok:bool, keys:Set[int]}
  pure val absent = {ok:false,keys:Set()}
  // Integral square-root search on this finite domain. Re-encode every candidate.
  pure def decode(t:S, domain:Set[int]):Dec = {
    val gap2=2*t.q-t.s*t.s
    val roots=domain.filter(i => i*i==gap2)
    val gap=if (roots.size()==1) roots.getOnlyElement() else -1
    val candidate=if (t.n==0) Set() else if (t.n==1) Set(t.s)
      else Set((t.s-gap)/2,(t.s+gap)/2)
    if (t.n>=0 and t.n<=2 and (t.n!=2 or gap>=0) and
        candidate.subseteq(domain) and summary(candidate)==t) {ok:true,keys:candidate}
    else absent
  }
  pure def admit(exactSubset:bool,sameSeal:bool,complete:bool,ready:bool):bool =
    exactSubset and sameSeal and complete and ready
  // A valid large difference uses the authoritative complete relation. An invalid
  // envelope must refresh its authority before even this slow path is usable.
  pure def resolve(d:Set[int],c:Set[int],certified:bool):Dec =
    if (not(certified)) absent else {
      val a=decode(minus(summary(d),summary(c)),ids)
      if (a.ok) a else {ok:true,keys:d.exclude(c)}
    }
  run exactSetsTest = assert(ids.powerset().forall(d => d.powerset().forall(c => {
    val diff=d.exclude(c)
    val fast=decode(minus(summary(d),summary(c)),ids)
    fast.ok==(diff.size()<=2) and (fast.ok implies fast.keys==diff) and
      resolve(d,c,true)=={ok:true,keys:diff}
  })))
  run corruptedBasisTest = assert({
    val d=Set(1,5,6,8)
    val c=Set(2,3,7)
    val result=decode(minus(summary(d),summary(c)),0.to(8))
    result=={ok:true,keys:Set(8)} and result.keys.subseteq(d.exclude(c)) and result.keys!=d.exclude(c) and
    not(admit(c.subseteq(d),true,true,true)) and resolve(d,c,false)==absent and
    not(admit(true,false,true,true)) and not(admit(true,true,false,true)) and not(admit(true,true,true,false))
  })
  run capacityTest = assert(summary(Set(1,5,6))==summary(Set(2,3,7)) and
    not(decode(summary(Set(1,5,6)),0.to(7)).ok) and
    not(decode({n:2,s:5,q:15},ids).ok) and not(decode({n:2,s:4,q:8},ids).ok))
  pure def updateHoles(previous:Set[int],added:Set[int],retired:Set[int]):Set[int] =
    previous.exclude(added).union(retired)
  run ownerUpdateTest = assert(0.to(4).powerset().forall(d => d.powerset().forall(c =>
    d.exclude(c).powerset().forall(adds => c.powerset().forall(drops =>
      updateHoles(d.exclude(c),adds,drops)==d.exclude(c.union(adds).exclude(drops)))))))
  type Replica={rev:int, epoch:int, holes:Set[int]}
  type Msg={rev:int, base:int, epoch:int, add:Set[int], drop:Set[int]}
  pure def applyChange(st:Replica,m:Msg):Replica =
    if (st.rev==m.rev and st.epoch==m.base and m.epoch==m.base+1)
      {rev:m.rev,epoch:m.epoch,holes:updateHoles(st.holes,m.add,m.drop)} else st
  pure def applySnapshot(st:Replica,rev:int,epoch:int,ks:Set[int]):Replica =
    if (st.rev==rev and epoch>st.epoch) {rev:rev,epoch:epoch,holes:ks} else st
  pure def canInstall(seed:Replica,ownerRev:int,ownerEpoch:int):bool =
    seed.rev==ownerRev and seed.epoch==ownerEpoch
  run lostLineageTest = assert({
    val start={rev:1,epoch:0,holes:Set(1,2)}
    val m={rev:1,base:0,epoch:1,add:Set(1),drop:Set(3)}
    val n={rev:1,base:1,epoch:2,add:Set(2),drop:Set(4)}
    val step=applyChange(start,m)
    val last=applyChange(step,n)
    last.holes==Set(3,4) and applyChange(start,n)==start and applyChange(step,m)==step and
    canInstall(start,1,0) and not(canInstall(start,1,1)) and not(canInstall(start,2,0)) and
    applySnapshot(start,1,2,last.holes)==last and applySnapshot(last,1,1,step.holes)==last and
    applySnapshot(start,2,2,last.holes)==start and applyChange(start,m.with("rev",2))==start
  })
  // Numeric producers may start only once on an exact current epoch. Effects
  // with uncertain receipts return to their owner for reconciliation.
  pure def route(order:List[int],missing:Set[int],effects:Set[int]):List[(int,str)] =
    order.foldl([], (items,i) => items.append((i, if (not(missing.contains(i))) "receipt"
      else if (effects.contains(i)) "reconcile" else "score")))
  run effectTest = assert({
    val d=Set(0,2,3,4)
    val c=Set(0,4)
    val order=[4,3,0,2]
    route(order,resolve(d,c,true).keys,Set(0,3))==
      [(4,"receipt"),(3,"reconcile"),(0,"receipt"),(2,"score")] and
    route(order,resolve(d,c,true).keys,Set(0,3))==route(order,d.exclude(c),Set(0,3))
  })
  // Charge a full first snapshot, then each actual matched or broken edge.
  pure def ledger(gaps:Set[int]):{base:int,raw:int,change:int,owner:int,packed:int,ready:int} = {
    val first={base:1022+28,raw:96,change:96,owner:96+10,packed:4088+17,ready:8}
    1.to(63).fold(first,(a,i) =>
      {base:a.base+4+28,raw:a.raw+96,change:a.change+(if (gaps.contains(i)) 96 else 8),
       owner:a.owner+2+8,packed:a.packed+8+17,ready:a.ready+2+8})
  }
  run pricedTest = assert(Set(Set(),Set(11),Set(11,42),1.to(63)).forall(gs => {
    val a=ledger(gs)
    a.base==3066 and a.base+a.raw==9210 and a.base+a.owner==3802 and
    a.base+a.packed==8746 and a.base+a.ready==3704 and
    a.base+a.change==3666+88*gs.size() and ((a.owner<a.change)==(gs.size()>=2)) and
    a.base+a.change<=9210
  }))
  // Only delivered events enter this controller. It cannot refund the first
  // gap and it skips a handoff after the horizon.
  pure def waitFirst(gs:Set[int]):int =
    range(1,64).foldl({active:false,extra:0},(a,i) =>
      if (a.active) {active:true,extra:a.extra+2}
      else if (gs.contains(i)) {active:i<63,extra:a.extra+88+(if (i<63) 10 else 0)}
      else a).extra
  run onlineTest = assert({
    val family=1.to(8).powerset().union(1.to(63).map(i => Set(i))).union(Set(Set(60,62),1.to(63)))
    family.forall(gs => waitFirst(gs)-(if (88*gs.size()<136) 88*gs.size() else 136)<=134) and
    waitFirst(Set(1))-88==134 and waitFirst(Set())==0 and waitFirst(Set(63))==88 and
    3666+waitFirst(Set(60,62))==3770
  })
}
