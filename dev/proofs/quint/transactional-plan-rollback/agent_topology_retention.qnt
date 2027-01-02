// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module agent_topology_retention {
  // A project page, two modules with two distinct warm pages each, and one
  // cold detail page per selection. The pressure cut must leave <= 3 pages.
  pure val warm = 0.to(4)
  pure val modules = Set(0,1)
  pure def trunk(m:int):Set[int] = Set(0,1+2*m,2+2*m)
  pure def path(m:int,detail:int):Set[int] = trunk(m).union(Set(5+2*m+detail))
  pure val pools = warm.powerset().filter(p => p.size()<=3)
  pure def missing(pool:Set[int],m:int,detail:int):int = path(m,detail).exclude(pool).size()
  run scopeBeforePressureTest = assert(modules.forall(m =>
    Set(0,1).forall(d => missing(trunk(m),m,d)==1)))
  // Includes holey, split, and root-dropping comparators; each is credited
  // for every resident matching page regardless of its prefix position.
  run indistinguishablePastTest = assert(pools.forall(p => modules.exists(m =>
    Set(0,1).forall(d => missing(p,m,d)>=2))) and
    modules.forall(m => Set(0,1).forall(d => missing(Set(0,1,3),m,d)==2)))

  type Grant = {epoch:int,modId:int}
  type State = {current:int,scope:Grant,pool:Set[int],pressure:bool}
  pure val start = {current:7,scope:{epoch:0,modId:0},pool:warm,pressure:false}
  pure def enter(s:State,m:int):State = {...s,scope:{epoch:s.current,modId:m}}
  pure def evict(s:State):State = {
    val keep = if (s.scope.epoch==s.current) trunk(s.scope.modId) else Set(0,1,3)
    {...s,pool:s.pool.intersect(keep),pressure:true}
  }
  // A late declaration cannot restore evicted pages. A stale declaration
  // cannot authorize the old view, even if the selected filename is unchanged.
  pure def mayAdopt(s:State,grant:Grant,m:int):bool =
    grant==s.scope and grant.epoch==s.current and grant.modId==m and trunk(m).subseteq(s.pool)
  run lateOrRevokedTest = assert(modules.forall(m => {
    val onTime = evict(enter(start,m))
    val late = enter(evict(start),m)
    val changed = {...onTime,current:8}
    mayAdopt(onTime,onTime.scope,m) and not(mayAdopt(late,late.scope,m)) and
      not(mayAdopt(changed,onTime.scope,m)) and not(mayAdopt(onTime,onTime.scope,1-m)) and
      missing(late.pool,m,0)==2 and missing(onTime.pool,1-m,1)==3
  }))
  // Same intent supplied to the baseline client before pressure: parity.
  run equalInterfaceTest = assert(modules.forall(m => Set(0,1).forall(d =>
    missing(evict(enter(start,m)).pool,m,d)==missing(trunk(m),m,d))))
}
