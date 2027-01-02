// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module profile_witness_maintenance {
  import profile_evidence_search as Search from "./profile_evidence_search"
  type Edge = {src:int,dst:int,key:int}
  pure def edge(u:int,v:int,k:int):Edge = {src:u,dst:v,key:k}
  pure val initialEdges=Set(edge(0,1,0),edge(0,1,1),edge(1,2,2),edge(1,2,3))
  pure val guards=0.to(3)
  type Cut = {side:Set[int],watch:Set[int]}
  pure val left:Cut={side:Set(0),watch:Set(0,1)}
  pure val right:Cut={side:Set(0,1),watch:Set(2,3)}
  pure def crosses(e:Edge,c:Cut):bool = c.side.contains(e.src) and not(c.side.contains(e.dst))
  pure def covered(es:Set[Edge],c:Cut):bool =
    es.forall(e => not(crosses(e,c)) or c.watch.contains(e.key))
  pure def certified(es:Set[Edge],off:Set[int],c:Cut):bool =
    c.side.contains(0) and not(c.side.contains(2)) and covered(es,c) and c.watch.subseteq(off)

  // Independent reference: compute the reachable vertices after opening every
  // unregistered guard. The fixtures have three vertices, even in cyclic variants.
  pure def noRoute(es:Set[Edge],off:Set[int]):bool =
    not(range(0,3).foldl(Set(0),(seen,_) =>
      seen.union(es.filter(e => seen.contains(e.src) and not(off.contains(e.key))).map(e => e.dst))).contains(2))
  pure def price(ids:Set[int],fees:int -> int):int = ids.fold(0,(v,k) => v+fees.get(k))
  pure def hits(paths:Set[Set[int]],ids:Set[int]):bool = paths.forall(p => p.intersect(ids)!=Set())
  type Load = {path:Set[int], units:int}
  pure def dual(paths:Set[Set[int]],eligible:Set[int],f:int -> int,chosen:Set[int],packed:Set[Load]):bool =
    chosen.subseteq(eligible) and hits(paths,chosen) and
    packed.forall(q => paths.contains(q.path) and q.units>=0) and
    eligible.forall(k => packed.filter(q => q.path.contains(k)).fold(0,(v,q) => v+q.units)<=f.get(k)) and
    price(chosen,f)==packed.fold(0,(v,q) => v+q.units)
  pure val paths=Set(Set(0,2),Set(0,3),Set(1,2),Set(1,3))
  run witnessOracleTest = assert({
    val optional=Set(edge(0,2,1),edge(1,0,3),edge(2,1,0))
    optional.powerset().forall(add => guards.powerset().forall(w => {
      val es=initialEdges.union(add)
      val allCompletions=guards.powerset().filter(o => w.subseteq(o)).forall(o => noRoute(es,o))
      val someBoundary=Set(left.side,right.side).exists(s => certified(es,w,{side:s,watch:w}))
      allCompletions==someBoundary and noRoute(es,w)==someBoundary
    })) and guards.powerset().forall(w => hits(paths,w)==(left.watch.subseteq(w) or right.watch.subseteq(w)))
  })
  run witnessPackingTest = assert({
    val fees=Map(0->1,1->1,2->2,3->2)
    val good=Set({path:Set(0,2),units:1},{path:Set(1,3),units:1})
    val overload=Set({path:Set(0,2),units:2},{path:Set(1,3),units:2})
    val madeUp=Set({path:Set(0),units:1},{path:Set(1),units:1})
    val labels=Set(Set(0,2),Set(1,2))
    val triangle=Set(Set(0,1),Set(1,2),Set(0,2))
    dual(paths,guards,fees,left.watch,good) and not(dual(paths,guards,fees,right.watch,overload)) and
      not(dual(paths,guards,fees,left.watch,madeUp)) and
      hits(labels,Set(2)) and price(Set(2),Map(2->1))==1 and
      triangle.forall(a => triangle.forall(b => a.intersect(b)!=Set())) and
      not(0.to(2).exists(k => hits(triangle,Set(k)))) and hits(triangle,Set(0,1))
  })
  run witnessSharedCostTest = assert({
    val peers=0.to(5)
    val f=peers.union(Set(6)).mapBy(k => if (k==6) 10 else 2)
    // Enumerate all assignments, including mixtures of private and common keys.
    val paid=peers.powerset().map(priv => price(
      if (priv==peers) priv else priv.union(Set(6)),f))
    val n=64
    paid.forall(x => x>=10) and paid.contains(10) and paid.contains(12) and
      n*2+n==192 and 10+n==74 and 10+n+2*n>192
  })
  run witnessRepriceTest = assert({
    val ls=0.to(63)
    val rs=Set(64,65)
    val domain=ls.union(rs)
    val cheap=domain.mapBy(k => if (k<64) 1 else 8)
    val hot=domain.mapBy(k => if (k<64) 1 else 40)
    price(rs,cheap)==16 and price(ls,cheap)==64 and price(rs,hot)==80 and
      0.to(63).forall(i => {
        val w=ls.exclude(Set(i)).union(Set(65))
        not(ls.subseteq(w)) and not(rs.subseteq(w)) and w.intersect(Set(i,64))==Set()
      })
  })

  type Event={parent:int,child:int,opened:Set[int],added:Set[Edge],newScope:bool}
  type State={head:int,seen:int,scope:Search::Stamp,es:Set[Edge],off:Set[int],journal:List[Event],
              cert:int -> Cut,gen:int -> int,posts:int -> Set[int],sidePosts:int -> Set[int],dirty:Set[int]}
  type Plan={id:int,at:int,expected:int,scope:Search::Stamp,c:Cut}
  pure val ids=Set(42,43)
  pure val initial:State={head:0,seen:0,scope:Search::key,es:initialEdges,off:guards,journal:[],
    cert:Map(42->right,43->left),gen:Map(42->1,43->1),
    posts:Map(0->Set(43),1->Set(43),2->Set(42),3->Set(42)),sidePosts:Map(0->ids,1->Set(42)),dirty:Set()}
  pure def publish(s:State,newOff:Set[int],es:Set[Edge],key:Search::Stamp):State = {
    val e:Event={parent:s.head,child:s.head+1,opened:s.off.exclude(newOff),added:es.exclude(s.es),newScope:key!=s.scope}
    {...s,head:e.child,scope:key,off:newOff,es:es,journal:s.journal.append(e)}
  }
  pure def writer(s:State,newOff:Set[int],es:Set[Edge]):State = publish(s,newOff,es,s.scope)
  pure def owners(post:int -> Set[int],k:int):Set[int] = if (post.keys().contains(k)) post.get(k) else Set()
  pure def uncovered(s:State,e:Edge):Set[int] =
    owners(s.sidePosts,e.src).exclude(owners(s.sidePosts,e.dst)).exclude(owners(s.posts,e.key))
  pure def catchUp(s:State,e:Event):State =
    if (s.seen>=s.head or e.parent!=s.seen or e!=s.journal[s.seen]) s else {
      val byKey=e.opened.fold(Set(),(xs,k) => xs.union(owners(s.posts,k)))
      val byTopology=e.added.fold(Set(),(xs,edgeAdded) => xs.union(uncovered(s,edgeAdded)))
      {...s,seen:e.child,dirty:if (e.newScope) ids else s.dirty.union(byKey).union(byTopology)}
    }
  pure def poll(s:State):State = if (s.seen<s.head) catchUp(s,s.journal[s.seen]) else s
  pure def usable(s:State,i:int,g:int,scope:Search::Stamp,allowed:bool):bool =
    s.seen==s.head and s.gen.get(i)==g and scope==s.scope and allowed and not(s.dirty.contains(i))
  pure def prepare(s:State,i:int,c:Cut):Plan =
    {id:i,at:s.head,expected:s.gen.get(i),scope:s.scope,c:c}
  pure def rebind(tab:int -> Set[int],id:int,old:Set[int],fresh:Set[int]):int -> Set[int] = {
    val removed=old.exclude(fresh).fold(tab,(index,k) => index.put(k,owners(index,k).exclude(Set(id))))
    fresh.exclude(old).fold(removed,(index,k) => index.put(k,owners(index,k).union(Set(id))))
  }
  pure def install(s:State,p:Plan):State =
    if (s.head!=p.at or s.seen!=s.head or p.scope!=s.scope or s.gen.get(p.id)!=p.expected or
        not(certified(s.es,s.off,p.c))) s else {
      val old=s.cert.get(p.id)
      {...s,cert:s.cert.put(p.id,p.c),gen:s.gen.put(p.id,p.expected+1),dirty:s.dirty.exclude(Set(p.id)),
       posts:rebind(s.posts,p.id,old.watch,p.c.watch),sidePosts:rebind(s.sidePosts,p.id,old.side,p.c.side)}
    }
  pure def indexMatches(s:State):bool =
    0.to(2).union(s.sidePosts.keys()).forall(v => ids.forall(i =>
      owners(s.sidePosts,v).contains(i)==s.cert.get(i).side.contains(v))) and
    guards.union(s.posts.keys()).forall(k => ids.forall(i =>
      owners(s.posts,k).contains(i)==s.cert.get(i).watch.contains(k)))
  pure def safe(s:State):bool = indexMatches(s) and ids.forall(i =>
    not(usable(s,i,s.gen.get(i),s.scope,true)) or
      (certified(s.es,s.off,s.cert.get(i)) and noRoute(s.es,s.off)))

  run witnessHandoffTest = assert({
    val a=writer(initial,Set(1,2,3),initialEdges)
    val b=writer(a,Set(1,3),initialEdges)
    val first=poll(b)
    val done=poll(first)
    val fake=b.journal[0].with("opened",Set())
    val stale=prepare(initial,42,left)
    val aback=writer(a,guards,initialEdges)
    val sameFacts=poll(poll(aback))
    safe(a) and not(usable(a,42,1,a.scope,true)) and
      catchUp(b,b.journal[1])==b and catchUp(b,fake)==b and first.seen==1 and
      not(usable(first,42,1,first.scope,true)) and safe(done) and done.dirty==ids and
      not(noRoute(done.es,done.off)) and catchUp(done,b.journal[1])==done and
      install(done,stale)==done and install(sameFacts,stale)==sameFacts and
      not(usable(initial,42,1,Search::key.with("design",99),true)) and
      not(usable(initial,42,1,initial.scope,false))
  })
  run witnessRepairTest = assert({
    val edit=writer(initial,Set(0,1,3),initialEdges)
    val atHead=poll(edit)
    val leftPlan=prepare(atHead,42,left)
    val repaired=install(atHead,leftPlan)
    val rival=prepare(atHead,42,left.with("watch",left.watch.union(Set(3))))
    val conflict=install(repaired,rival)
    val hot=poll(writer(repaired,Set(1,3),initialEdges))
    val lag=install(edit,prepare(edit,42,left))
    val stillRight=install(atHead,prepare(atHead,42,right))
    atHead.dirty==Set(42) and safe(atHead) and lag==edit and stillRight==atHead and
      usable(repaired,42,2,repaired.scope,true) and not(usable(repaired,42,1,repaired.scope,true)) and
      conflict==repaired and safe(repaired) and hot.dirty==ids and safe(hot)
  })
  run witnessBoundaryIndexTest = assert({
    val changed=install(initial,prepare(initial,42,left))
    val keysToTry=guards.union(Set(4))
    Set(initial,changed).forall(s => 0.to(2).forall(u => 0.to(2).forall(v => keysToTry.forall(k => {
      val e=edge(u,v,k)
      uncovered(s,e)==ids.filter(i => not(covered(Set(e),s.cert.get(i))))
    })))) and indexMatches(changed) and
      poll(writer(changed,guards,initialEdges.union(Set(edge(0,1,4))))).dirty==ids
  })
  run witnessScopeTest = assert({
    val changed=publish(initial,guards,initialEdges,Search::key.with("semantics",2))
    val caught=poll(changed)
    val old=prepare(initial,42,right)
    changed.scope!=initial.scope and not(usable(changed,42,1,changed.scope,true)) and
      not(usable(caught,42,1,caught.scope,true)) and caught.dirty==ids and
      install(caught,old)==caught and safe(caught)
  })
  run witnessInsertionTest = assert({
    val internal=poll(writer(initial,guards,initialEdges.union(Set(edge(1,0,4)))))
    val watched=poll(writer(initial,guards,initialEdges.union(Set(edge(0,2,2)))))
    val short=poll(writer(initial,guards,initialEdges.union(Set(edge(0,2,4)))))
    val deleted=poll(writer(initial,guards,initialEdges.exclude(Set(edge(1,2,2)))))
    internal.dirty==Set() and watched.dirty==Set(43) and short.dirty==ids and
      not(noRoute(short.es,short.off)) and deleted.dirty==Set() and safe(deleted) and
      safe(internal) and safe(watched) and safe(short)
  })

  pure def flip(xs:Set[int],k:int):Set[int] =
    if (xs.contains(k)) xs.exclude(Set(k)) else xs.union(Set(k))
  run witnessInterleaveTest = assert({
    val stale=prepare(initial,42,left)
    val result=range(0,4).foldl(Set(initial),(frontier,_) => frontier.fold(frontier,(acc,s) =>
      acc.union(Set(poll(s),writer(s,flip(s.off,0),s.es),writer(s,flip(s.off,2),s.es),
        writer(s,s.off,s.es.union(Set(edge(0,2,4)))),install(s,prepare(s,42,left)),install(s,stale)))))
    result.size()>100 and result.forall(s => safe(s))
  })
  pure def fullBill(batches:int,shared:int):int = shared+66+batches+1
  pure def watchBill(build:int,sideWork:int,shared:int):int = shared+2+build+1+64+66+sideWork
  run witnessBillTest = assert({
    val shared=200
    fullBill(66,shared)==watchBill(0,0,shared) and fullBill(67,shared)>watchBill(0,0,shared) and
      fullBill(76,shared)==watchBill(10,0,shared) and fullBill(1,shared)<watchBill(0,0,shared) and
      fullBill(69,shared)==watchBill(0,3,shared) and fullBill(70,shared)>watchBill(0,3,shared)
  })
}
