// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module org_context_region_placement {
  // All leaf IDs precede parent IDs. Parents have unique immutable producer
  // identities. Edge sets use those same IDs throughout one qualified view.
  type Item = {id:int, parent:bool, deps:Set[int], pages:int, work:int, holding:int, ok:bool}
  type Choice = {price:int, kept:Set[int]}
  pure def leafItem(id:int,deps:Set[int],work:int):Item =
    {id:id,parent:false,deps:deps,pages:1,work:work,holding:0,ok:true}
  pure def upstream(id:int,pages:int,work:int):Item =
    {id:id,parent:true,deps:Set(),pages:pages,work:work,holding:0,ok:true}
  pure def diamond(p:int):List[Item] =
    [leafItem(0,Set(3),1),leafItem(1,Set(3),1),leafItem(2,Set(),12),upstream(3,p,240)]
  pure def ids(xs:List[Item]):Set[int] = xs.foldl(Set(),(acc,x) => acc.union(Set(x.id)))
  pure def paid(xs:List[Item],kept:Set[int]):int =
    xs.foldl(0,(n,x) => n+(if (kept.contains(x.id)) x.pages else 0))
  pure def legal(xs:List[Item],kept:Set[int],b:int):bool =
    kept.subseteq(ids(xs)) and paid(xs,kept)<=b and
      xs.indices().forall(i => not(kept.contains(xs[i].id)) or xs[i].ok)
  // Independent reference walks actual cold leaf dependencies; shared
  // physical producers execute once. Demand may change after a forecast.
  pure def bill(xs:List[Item],kept:Set[int],demand:Set[int]):int = {
    val cold = xs.select(x => not(x.parent) and demand.contains(x.id) and not(kept.contains(x.id)))
    val parents = cold.foldl(Set(),(us,x) => us.union(x.deps))
    val leafCost = cold.foldl(0,(n,x) => n+x.work)
    leafCost + xs.foldl(0,(n,x) => n +
      (if (kept.contains(x.id)) x.holding else if (x.parent and parents.contains(x.id)) x.work else 0))
  }
  pure def bestOf(x:int,y:int):int = if (x<y) x else y
  pure def oracle(xs:List[Item],b:int):int = {
    val demand = ids(xs.select(x => not(x.parent)))
    val valid = ids(xs).powerset().filter(ks => legal(xs,ks,b))
    valid.fold(bill(xs,Set(),demand),(low,k) => bestOf(low,bill(xs,k,demand)))
  }

  pure def plan(xs:List[Item],b:int):Choice = {
    val masks = ids(xs.select(x => x.parent)).powerset()
    val reverse = xs.foldl([],(r,x) => [x].concat(r))
    val caps = 0.to(b)
    val empty = caps.mapBy(_ => masks.mapBy(_ => {price:0,kept:Set()}))
    val result = reverse.foldl(empty,(previous,x) => caps.mapBy(left => masks.mapBy(u => {
      val later = if (x.parent) u else u.union(x.deps)
      val drop = previous.get(left).get(later)
      val charged = if (not(x.parent) or u.contains(x.id)) x.work else 0
      val miss = drop.with("price",drop.price+charged)
      if (not(x.ok) or x.pages>left) miss else {
        val prev = previous.get(left-x.pages).get(u)
        val keep = {price:prev.price+x.holding,kept:prev.kept.union(Set(x.id))}
        if (keep.price<miss.price) keep else miss
      }
    })))
    result.get(b).get(Set())
  }

  // Validate the two-level slice before pricing. IDs denote distinct physical
  // allocations after alias normalization. Each parent precedes its consumers
  // at execution time; in the pricing table leaves propagate demand first.
  pure def validGraph(xs:List[Item]):bool = {
    val producers = ids(xs.select(x => x.parent))
    ids(xs).size()==xs.length() and xs.indices().forall(i => {
      val x = xs[i]
      x.pages>=0 and x.work>=0 and x.holding>=0 and
        (if (x.parent) x.deps.size()==0 else x.deps.subseteq(producers)) and
        (not(x.parent) or xs.indices().forall(j => j<=i or xs[j].parent))
    })
  }
  run graphAdmissionTest = assert({
    val xs = diamond(3)
    validGraph(xs) and not(validGraph(xs.replaceAt(0,xs[0].with("deps",Set(7)))))
      and not(validGraph(xs.append(xs[3])))
      and not(validGraph(xs.replaceAt(3,xs[3].with("deps",Set(0)))))
      and not(validGraph([xs[3],xs[0]]))
  })
  pure def relaxation(xs:List[Item],b:int,price:int):int = {
    val raw = xs.foldl(0,(v,x) => v + (if (x.parent) 0 else
      if (x.ok) bestOf(x.work,x.holding+price*x.pages) else x.work))-price*b
    if (raw>0) raw else 0
  }
  run planningGateTest = assert({
    val small = diamond(1)
    val large = diamond(3)
    relaxation(small,2,1)==1 and oracle(small,2)==2 and
      Set(0,1,3,13).forall(p => 0.to(4).forall(b =>
        relaxation(large,b,p)<=oracle(large,b)))
  })

  // One Org field and one qualified position-local numerical producer.
  // Two operators K and V can use the same H only when their entire binding
  // matches. The pre-existing cut/lease contract qualifies each retained value.
  type Binding = { corpus:int, domain:int, projection:int, op:int, pos:int, inputs:int }
  pure val stamp = {corpus:9,domain:3,projection:5,op:8,pos:17,inputs:4}
  pure def hidden(k:Binding):int = 5*k.inputs + k.pos
  pure def leavesAt(h:int):(int,int) = (2*h+1,3*h)
  pure def guardedRead(old:Binding,current:Binding,lease:bool,grant:bool):List[(int,int)] =
    if (not(grant)) [] else {
      val h = if (old==current and lease) hidden(old) else hidden(current)
      [leavesAt(h)]
    }
  run currentUseTest = assert({
    val changed = stamp.with("inputs",7)
    val moved = stamp.with("pos",18)
    val revoked = guardedRead(stamp,stamp,true,false)
    guardedRead(stamp,stamp,true,true)==[leavesAt(hidden(stamp))] and revoked==[]
      and guardedRead(stamp,changed,true,true)==[leavesAt(hidden(changed))]
      and guardedRead(stamp,moved,true,true)==[leavesAt(hidden(moved))]
      and hidden(stamp)!=hidden(moved)
  })
  // Move each parent's pricing row immediately after its last possible read.
  // Stage.live is the universe of pending bits on entry, prior to that row.
  type Stage = {x:Item,live:Set[int]}
  pure def lastRead(ls:List[Item],id:int):int =
    ls.indices().fold(-1,(v,i) => if (ls[i].deps.contains(id) and i>v) i else v)
  pure def stages(xs:List[Item]):List[Stage] = {
    val ls = xs.select(x => not(x.parent))
    val ps = xs.select(x => x.parent)
    val order = range(0,ls.length()).foldl(ps.select(p => lastRead(ls,p.id)<0),(acc,i) =>
      acc.append(ls[i]).concat(ps.select(p => lastRead(ls,p.id)==i)))
    order.foldl({live:Set(),rows:[]},(s,x) =>
      {live:if (x.parent) s.live.exclude(Set(x.id)) else s.live.union(x.deps),
       rows:s.rows.append({x:x,live:s.live})}).rows
  }
  pure def frontier(xs:List[Item],b:int):int = {
    val reverse = stages(xs).foldl([],(r,x) => [x].concat(r))
    val caps = 0.to(b)
    val empty = caps.mapBy(_ => Map(Set()->0))
    val tables = reverse.foldl(empty,(after,stage) => caps.mapBy(left => stage.live.powerset().mapBy(u => {
      val x = stage.x
      val keepMask = if (x.parent) u.exclude(Set(x.id)) else u
      val missMask = if (x.parent) keepMask else u.union(x.deps)
      val miss = after.get(left).get(missMask) + (if (not(x.parent) or u.contains(x.id)) x.work else 0)
      if (not(x.ok) or x.pages>left) miss else
        bestOf(miss,x.holding+after.get(left-x.pages).get(keepMask))
    })))
    tables.get(b).get(Set())
  }
  run frontierOracleTest = assert({
    val parents = Set(3,4).powerset()
    parents.forall(a => parents.forall(b => 0.to(3).forall(cap => {
      val xs = [leafItem(0,a,3),leafItem(1,b,5),leafItem(2,Set(4),2),upstream(3,2,7),upstream(4,1,3)]
      frontier(xs,cap)==oracle(xs,cap)
    })))
  })
  run connectedFrontierTest = assert({
    // One connected chain: only neighboring leaves share each producer.
    val xs = [leafItem(0,Set(4),1),leafItem(1,Set(4,5),2),
              leafItem(2,Set(5,6),3),leafItem(3,Set(6),4),
              upstream(4,2,8),upstream(5,3,9),upstream(6,1,10)]
    val rows = stages(xs)
    val width = rows.foldl(0,(m,row) => if (m<row.live.size()) row.live.size() else m)
    val perBudget = rows.foldl(1,(n,row) => n+row.live.powerset().size())
    width==2 and perBudget==18 and 0.to(4).forall(b => frontier(xs,b)==oracle(xs,b))
  })

  run physicalOracleTest = assert({
    val deps = Set(3,4).powerset()
    deps.forall(a => deps.forall(b => Set(true,false).forall(ok => 0.to(3).forall(cap => {
      val xs = [leafItem(0,a,3),leafItem(1,b,5).with("ok",ok),
        leafItem(2,Set(4),2).with("holding",2),upstream(3,2,7),upstream(4,1,3)]
      val got = plan(xs,cap)
      legal(xs,got.kept,cap) and bill(xs,got.kept,Set(0,1,2))==got.price and got.price==oracle(xs,cap)
    }))))
  })
  // Strong myopic control re-evaluates the union after every proposed hold
  // and includes parents. Ties keep the earlier retained candidate.
  pure def greedy(xs:List[Item],b:int):Set[int] = {
    val demand = ids(xs.select(x => not(x.parent)))
    xs.foldl(Set(),(held,_) =>
      xs.foldl(held,(winner,x) => {
        val cand = held.union(Set(x.id))
        if (legal(xs,cand,b) and bill(xs,cand,demand)<bill(xs,winner,demand)) cand else winner
      }))
  }
  run complementTest = assert({
    val xs = diamond(3)
    val d = Set(0,1,2)
    val winner = plan(xs,2)
    val rival = greedy(xs,2)
    winner=={kept:Set(0,1),price:12} and bill(xs,rival,d)==241 and rival==Set(0,2)
      and bill(xs,Set(),d)-bill(xs,Set(0),d)==1
      and bill(xs,Set(1),d)-bill(xs,Set(0,1),d)==241
  })
  run parentAlternativeTest = assert({
    val xs = diamond(1)
    val split = [leafItem(0,Set(3,4,5),1),leafItem(1,Set(3,4,5),1),leafItem(2,Set(),12),
                 upstream(3,1,80),upstream(4,1,80),upstream(5,1,80)]
    plan(xs,2)=={price:2,kept:Set(2,3)} and greedy(xs,2)==Set(2,3)
      and plan(split,2).price==12 and bill(split,greedy(split,2),Set(0,1,2))==94
  })
  run staleForecastTest = assert({
    val xs = diamond(3)
    val candidate = plan(xs,2).kept
    val fallback = greedy(xs,2)
    val full = Set(0,1,2)
    val onlyC = Set(2)
    val stale = xs.replaceAt(0,xs[0].with("ok",false))
    bill(xs,candidate,onlyC)==12 and bill(xs,fallback,onlyC)==0
      and not(Set(full,onlyC).forall(d => bill(xs,candidate,d)+1<=bill(xs,fallback,d)))
      and not(legal(stale,candidate,2)) and plan(stale,2).price==241
  })
  run splitBudgetTest = assert({
    val left = [leafItem(0,Set(3),1),leafItem(1,Set(3),1),upstream(3,2,30)]
    val right = [leafItem(2,Set(4),4),upstream(4,1,18)]
    val whole = [left[0],left[1],right[0],left[2],right[1]]
    0.to(4).forall(cap => {
      val best = 0.to(cap).fold(oracle(whole,0),(v,j) =>
        bestOf(v,plan(left,j).price+plan(right,cap-j).price))
      best==oracle(whole,cap)
    }) and bill([left[0],left[2]],Set(),Set(0))+
           bill([left[1],left[2]],Set(),Set(1))==62
       and bill(left,Set(),Set(0,1))==32
  })
}
