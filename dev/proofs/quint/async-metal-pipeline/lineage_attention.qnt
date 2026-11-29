// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module lineage_attention {
  // One sealed full block in a fixed layer/head. slab and generation model
  // the backing handle. version identifies the immutable logical read range.
  type Span = { arena: int, slab: int, generation: int, version: int, block: int, length: int,
                plan: int, layout: int, layer: int, head: int, numeric: int, domain: int }
  type Work = { span: Span, q: int, suffix: int, position: int, mask: int, pureOp: bool }
  type Row = { family: int, incarnation: int, complete: bool, work: Work }
  type Entry = { owner: int, row: Row, ordinal: int }
  type Result = { work: Work, value: int }
  type S = { rows: int -> Row, wanted: Set[int], published: int -> List[Result],
             packet: List[Entry], physical: List[Work], ticket: int, pins: Set[Span], loads: int, computed: int,
             memo: Set[Result], fusedOK: bool }
  pure val ids = Set(0,1)
  pure val span = { arena: 4, slab: 6, generation: 1, version: 9, block: 0, length: 16,
                    plan: 7, layout: 3, layer: 1, head: 0, numeric: 1, domain: 2 }
  pure def row(i: int): Row = { family: 8, incarnation: 1, complete: true,
    work: { span: span, q: i+1, suffix: i, position: 16, mask: 3, pureOp: true } }
  pure val initial = { rows: Map(0 -> row(0),1 -> row(1)), wanted: ids,
    published: Map(0 -> [],1 -> []), packet: [], physical: [], ticket: 0, pins: Set(),
    loads: 0, computed: 0, memo: Set(), fusedOK: true }
  // A discriminating row oracle for custody, not a softmax implementation.
  pure def result(w: Work): Result = { work: w, value: w.q*(w.span.version+w.span.generation)+w.suffix+w.mask+w.position }
  pure def needs(s: S, id: int): bool = s.wanted.contains(id) and s.published.get(id) == []
  pure def common(a: Work,b: Work): bool = a.span == b.span and a.span.length == 16 and a.pureOp and b.pureOp
  pure def pull(s: S, id: int): S = {
    val w = s.rows.get(id).work
    val hits = s.memo.filter(m => m.work == w)
    if (not(needs(s,id)) or not(s.rows.get(id).complete) or not(w.pureOp) or hits.size() != 1) s else
      s.with("published",s.published.set(id,[hits.getOnlyElement()]))
  }
  // A one-command witness. A ready singleton can issue immediately. A shared
  // command needs an independently qualified per-row word schedule.
  pure def shareReadyPair(s: S, lead: int, other: int): bool =
    lead != other and s.fusedOK and needs(s,lead) and needs(s,other) and
      pull(s,lead) == s and pull(s,other) == s and s.rows.get(lead).complete and
      s.rows.get(other).complete and common(s.rows.get(lead).work,s.rows.get(other).work)
  pure def submit(s: S, lead: int): S = {
    val other = 1-lead
    val w = s.rows.get(lead).work
    if (s.packet != [] or not(needs(s,lead)) or pull(s,lead) != s) s else {
      val pair = shareReadyPair(s,lead,other)
      val owners = if (pair) [lead,other] else [lead]
      val distinctQuery = pair and w != s.rows.get(other).work
      val physical = if (distinctQuery) [w,s.rows.get(other).work] else [w]
      val packet = owners.foldl([], (acc,i) => acc.append({ owner: i, row: s.rows.get(i),
        ordinal: if (i == other and distinctQuery) 1 else 0 }))
      { ...s, packet: packet, physical: physical, ticket: s.ticket+1, pins: Set(w.span), loads: s.loads+1,
        computed: s.computed+physical.length() }
    }
  }
  pure def cancel(s: S, id: int): S = s.with("wanted",s.wanted.exclude(Set(id)))
  pure def revise(s: S, id: int): S = {
    val r = s.rows.get(id)
    if (r.incarnation != 1 or not(s.wanted.contains(id))) s else {
      val changed = { ...r, incarnation: 2, work: r.work.with("span",r.work.span.with("generation",2)) }
      { ...s, rows: s.rows.set(id,changed), published: s.published.set(id,[]) }
    }
  }
  pure def retire(s: S, ticket: int): S =
    if (s.packet == [] or ticket != s.ticket) s else {
      val outputs = s.physical.foldl([], (rs,w) => rs.append(result(w)))
      val collected = s.packet.foldl(s,(acc,e) => {
        val r = outputs[e.ordinal]
        if (not(needs(acc,e.owner)) or acc.rows.get(e.owner) != e.row) acc else
          { ...acc, published: acc.published.set(e.owner,[r]),
            memo: if (e.row.complete and e.row.work.pureOp) acc.memo.union(Set(r)) else acc.memo }
      })
      { ...collected, packet: [], physical: [], pins: Set() }
    }
  pure def invariant(s: S): bool = and {
    ids.forall(i => s.published.get(i) == [] or s.published.get(i) == [result(s.rows.get(i).work)]),
    s.memo.forall(r => r.work.pureOp and r == result(r.work)),
    s.pins == s.packet.indices().map(j => s.packet[j].row.work.span),
    s.physical.length() <= s.packet.length(),
    s.packet.indices().forall(j => s.physical[s.packet[j].ordinal] == s.packet[j].row.work),
    s.packet.length() < 2 or (s.fusedOK and s.packet[0].owner != s.packet[1].owner and
      common(s.packet[0].row.work,s.packet[1].row.work)),
  }
  // Only a cached, owned pure result is discretionary. The command's
  // frozen input pins and already published consumer values are independent.
  pure def evict(s: S, w: Work): S = s.with("memo",s.memo.filter(r => r.work != w))
  pure def edges(s: S): Set[S] = Set(submit(s,0),submit(s,1),retire(s,s.ticket),pull(s,0),
    pull(s,1),cancel(s,0),cancel(s,1),revise(s,0),revise(s,1)).exclude(Set(s))

  // Once revisions and demand settle, give each queued command its fence
  // and every ready row a turn. Progress also applies with both rows live.
  pure def serve(s: S): S =
    if (s.packet != []) retire(s,s.ticket) else {
      val id = if (needs(s,0)) 0 else 1
      val hit = pull(s,id)
      if (hit != s) hit else submit(s,id)
    }

  run lineageClosureTest = {
    val domain = 1.to(15).fold((Set(initial),Set(initial)),(acc,_) => {
      val wave = acc._2.fold(Set(),(found,s) => found.union(edges(s))).exclude(acc._1)
      (acc._1.union(wave),wave)
    })._1
    assert(domain.forall(s => {
      val drained = 1.to(5).fold(s,(acc,_) => serve(acc))
      invariant(s) and edges(s).subseteq(domain) and drained.wanted == s.wanted and
        drained.packet == [] and ids.forall(i => not(needs(drained,i)))
    }))
  }
  run lineageDemandTest = {
    val p = submit(initial,1)
    val changed = revise(cancel(p,0),1)
    val obsolete = retire(changed,p.ticket)
    val retry = submit(obsolete,1)
    val ok = retire(retry,retry.ticket)
    val solo = retire(cancel(p,0),p.ticket)
    val nothing = cancel(cancel(initial,0),1)
    val newer = submit(revise(initial,1),0)
    val apart = submit(initial.with("fusedOK",false),0)
    assert(and {
      p.loads == 1, p.computed == 2, p.packet[0].owner == 1, p.packet[1].owner == 0,
      result(row(0).work).value != result(row(1).work).value,
      changed.pins == p.pins, obsolete.published == initial.published, obsolete.memo == Set(), obsolete.pins == Set(),
      retry.packet.length() == 1, retire(retry,p.ticket) == retry, ok.published.get(1) == [result(ok.rows.get(1).work)],
      retire(ok,retry.ticket) == ok, solo.published.get(0) == [], solo.published.get(1) == [result(row(1).work)],
      submit(nothing,0) == nothing, submit(nothing,1) == nothing, newer.packet.length() == 1, apart.packet.length() == 1,
    })
  }
  run lineageMemoTest = {
    val first = submit(cancel(initial,1),0)
    val done = retire(first,first.ticket)
    val again = done.with("wanted",ids)
    val orig = again.rows.get(0)
    val twin = { ...again, rows: again.rows.set(1,{ ...orig, family: 77, incarnation: 4 }) }
    val w = orig.work
    val coldTwin = initial.with("rows",twin.rows)
    val sharedQuery = submit(coldTwin,1)
    val survivor = retire(cancel(sharedQuery,1),sharedQuery.ticket)
    val evicted = evict(twin,w)
    val replay = submit(evicted,1)
    val missingReads = coldTwin.with("rows",coldTwin.rows.set(1,coldTwin.rows.get(1).with("complete",false)))
    val changed = Set(w.with("q",5),w.with("suffix",7),w.with("mask",0),w.with("position",9),
      w.with("span",w.span.with("domain",3)),w.with("span",w.span.with("numeric",2)),w.with("pureOp",false))
    assert(and {
      pull(again,1) == again, pull(twin,1).published.get(1) == [result(w)], pull(twin,1).computed == 1,
      sharedQuery.packet.length() == 2, sharedQuery.physical == [w], sharedQuery.computed == 1,
      survivor.published.get(0) == [result(w)], survivor.published.get(1) == [], survivor.pins == Set(),
      pull(evicted,1) == evicted, replay.computed == 2, evict(replay,w).pins == replay.pins,
      retire(replay,replay.ticket).published == pull(twin,1).published,
      submit(missingReads,1).physical.length() == 1, pull(missingReads.with("memo",twin.memo),1).published.get(1) == [],
      changed.forall(other => {
        val scenario = again.with("rows",again.rows.set(1,orig.with("work",other)))
        pull(scenario,1) == scenario
      }),
      // Wrongly copying A's attention output to B violates the row oracle even though they share k and all prefix pages.
      not(invariant(again.with("published",again.published.set(1,[result(w)])))),
    })
  }

  // Two width-eight groups, already ready on the same command. Each family
  // shares its own sealed interval after a common root, then one private
  // slab per row. A family split pays for its interval in both groups.
  pure def allocations(ns:List[int]): Set[List[int]] =
    ns.foldl(Set(List()),(plans,n)=>plans.fold(Set(),(more,p)=>
      more.union(0.to(n).map(i=>p.append(i))))).filter(p=>p.foldl(0,(total,n)=>total+n)==8)
  pure def price(ns:List[int],blocks:List[int],p:List[int]): int =
    ns.indices().fold(18,(total,i)=>total+blocks[i]*(if (p[i]>0 and p[i]<ns[i]) 2 else 1))
  // Exact minimum extra loads at each occupied width. An absent width is
  // unreachable. A second use of a family pays its depth once.
  pure def bestCut(ns:List[int],blocks:List[int],width:int): (int,List[int]) = {
    val costs=range(0,ns.length()).foldl(Map(0->(0,List())),(prev,i)=>
      range(0,width+1).foldl(Map(),(table,used)=>if (not(prev.keys().contains(used))) table
        else range(0,(if (ns[i]<width-used) ns[i] else width-used)+1).foldl(table,(out,count)=>{
        val w=used+count
        val quote=prev.get(used)._1+(if (count>0 and count<ns[i]) blocks[i] else 0)
        val offer=(quote,prev.get(used)._2.append(count))
        if (not(out.keys().contains(w))) out.put(w,offer)
        else if (quote<out.get(w)._1) out.set(w,offer) else out
      })))
    costs.get(width)
  }
  pure def minSplit(ns:List[int],blocks:List[int],width:int): int = bestCut(ns,blocks,width)._1
  pure def permutation(ns:List[int],p:List[int]): List[int] = {
    val rows=range(0,ns.length()).foldl((List(),List(),0),(s,i)=>
      (s._1.concat(range(s._3,s._3+p[i])),s._2.concat(range(s._3+p[i],s._3+ns[i])),s._3+ns[i]))
    rows._1.concat(rows._2)
  }
  // Physical block IDs place these four families in the source comparator's
  // lexicographic order. Each private final block is present and unique.
  pure def imageRows(root:int): List[List[int]] = {
    val ns=[6,5,3,2]
    val d=[8,32,8,8]
    range(0,4).foldl(List(),(rows,i)=>range(0,ns[i]).foldl(rows,(rs,j)=>
      rs.append(range(0,root).concat(range(100*(i+1),100*(i+1)+d[i])).append(1000+10*i+j))))
  }
  pure def prefixSize(x:List[int],y:List[int]): int =
    range(0,x.length()).foldl(0,(k,i)=>if (k==i and i<y.length() and x[i]==y[i]) k+1 else k)
  // The E1 planner starts a cluster at its first sorted row, uses LCP >= 4
  // as the admission threshold, then pads each cluster to the chosen width.
  pure def sourceGroups(rows:List[List[int]]): List[List[int]] = {
    val clusters=range(0,rows.length()).foldl(List(),(cs,i)=>{
      if (cs==[]) [[i]] else {
        val prev=cs[cs.length()-1]
        if (prefixSize(rows[prev.head()],rows[i])<4) cs.append([i])
        else cs.replaceAt(cs.length()-1,prev.append(i))
      }
    })
    val width=if (clusters.indices().forall(i=>clusters[i].length()<=4)) 4 else 8
    clusters.foldl(List(),(groups,c)=>range(0,(c.length()+width-1)/width).foldl(groups,(gs,i)=>
      gs.append(c.slice(i*width,if ((i+1)*width<c.length()) (i+1)*width else c.length()))))
  }
  pure def stageGroups(rows:List[List[int]],groups:List[List[int]]): int =
    groups.foldl(0,(total,g)=>total+g.foldl(Set(),(seen,id)=>
      seen.union(rows[id].indices().map(b=>(b,rows[id][b])))).size())
  pure def countedSavings(rows:List[List[int]],groups:List[List[int]]): int =
    groups.foldl(0,(total,g)=>{
      val anchor=rows[g.head()]
      val commonBlocks=g.foldl(anchor.length(),(n,id)=>{
        val k=prefixSize(anchor,rows[id])
        if (k<n) k else n
      })
      total+(if (g.length()>=2 and commonBlocks>=4) (g.length()-1)*commonBlocks else 0)
    })
  // Independent shader staging oracle. Resolve every active physical slab
  // at that timestep in each group, count distinct IDs, including private
  // tails and ragged lengths. IDs encode disjoint namespaces in this image.
  pure def staged(ns:List[int],blocks:List[int],p:List[int],first:bool): int = {
    val pages=ns.indices().fold(Set(),(pagesSoFar,i)=>range(0,ns[i]).foldl(pagesSoFar,(seen,j)=>
      if ((j<p[i])!=first) seen else
        seen.union(0.to(blocks[i]+1).map(b=>(b, if (b==0) 0 else if (b<=blocks[i]) 100*(i+1)+b else 1000+10*i+j)))))
    pages.size()
  }
  run lineageCohortPriceTest = {
    val ns=[6,5,3,2]
    val blocks=[8,32,8,8]
    val plans=allocations(ns)
    val contiguous=[6,2,0,0]
    val packed=[6,0,0,2]
    val forced=[5,5,6]
    val unequal=[32,8,1]
    val forcedPlans=allocations(forced)
    val chosen=bestCut(ns,blocks,8)._2
    val physical=permutation(ns,chosen)
    val observations=range(0,16).foldl(Map(),(out,slot)=>{
      val owner=physical[slot]
      // A discriminating private-query result, returned in physical order.
      out.put(owner,19+7*physical[slot])
    })
    val two=[physical.slice(0,8),physical.slice(8,16)]
    val shortRoot=imageRows(1)
    val longRoot=imageRows(4)
    assert(and {
      plans.contains(contiguous) and plans.contains(packed),
      plans.forall(p=>price(ns,blocks,p)==staged(ns,blocks,p,true)+staged(ns,blocks,p,false)),
      price(ns,blocks,contiguous)==106 and price(ns,blocks,packed)==74,
      plans.filter(p=>price(ns,blocks,p)==74)==Set(packed,[0,5,3,0]),
      plans.forall(p=>price(ns,blocks,p)>=74),
      minSplit(ns,blocks,8)==0 and minSplit(forced,unequal,8)==1,
      plans.contains(chosen) and price(ns,blocks,chosen)==74 and
        price(forced,unequal,bestCut(forced,unequal,8)._2)==60,
      physical.length()==16 and observations.keys()==0.to(15) and
        0.to(15).forall(i=>observations.get(i)==19+7*i),
      minSplit([16],[32],8)==32 and minSplit(ns,[0,0,0,0],8)==0,
      sourceGroups(shortRoot).length()==4 and stageGroups(shortRoot,sourceGroups(shortRoot))==76 and
        stageGroups(shortRoot,two)==74,
      sourceGroups(longRoot).length()==2 and stageGroups(longRoot,sourceGroups(longRoot))==112 and
        stageGroups(longRoot,two)==80,
      countedSavings(longRoot,sourceGroups(longRoot))==56 and countedSavings(longRoot,two)==56,
      forcedPlans.forall(p=>price(forced,unequal,p)>=60 and price(forced,unequal,p)==
        staged(forced,unequal,p,true)+staged(forced,unequal,p,false)),
      price(forced,unequal,[5,0,3])==60 and price(forced,unequal,[3,5,0])==91,
    })
  }
}
