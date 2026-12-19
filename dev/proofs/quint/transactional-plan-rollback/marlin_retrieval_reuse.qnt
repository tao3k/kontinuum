// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module marlin_retrieval_reuse {
  // Two eligible resident paths and three exact page postings in frozen order.
  pure val paths = Set(1,2)
  pure val postings = paths.powerset()
  pure def linear(rows:List[Set[int]]):int =
    rows.foldl({live:paths,work:0},(s,row) => {
      val live = s.live.intersect(row)
      {live:live,work:s.work + (if (live.size()>0) 16 else 0)}
    }).work
  pure def oracle(rows:List[Set[int]]):int =
    rows.indices().fold(0,(n,i) =>
      n + (if (paths.exists(d => 0.to(i).forall(j => rows[j].contains(d)))) 16 else 0))
  pure def local(rows:List[Set[int]]):int =
    rows.foldl(0,(n,row) => n + (if (row.size()>0) 16 else 0))

  run coherentPathTest = assert(postings.forall(a => postings.forall(o => postings.forall(g =>
    linear([a,o,g]) == oracle([a,o,g])))))
  run sectionRatesTest = assert({
    val together = [[paths,paths,paths],[Set(),Set(),Set()]]
    val apart = [[paths,Set(),paths],[Set(),paths,Set()]]
    0.to(2).forall(i => together.select(v => v[i].size()>0).length()==apart.select(v => v[i].size()>0).length())
      and linear(together[0])+linear(together[1])==48
      and linear(apart[0])+linear(apart[1])==16
      and local([Set(1),Set(2),Set(2)])==48 and linear([Set(1),Set(2),Set(2)])==16
  })

  // IDs intern exact governed structural terms. Neither their enumeration
  // order nor their source positions determine the semantic sort value.
  pure val nodeIds = 0.to(5)
  pure val sortValues = [3,0,1,1,2,2]
  pure def precedes(a:int,b:int):bool =
    sortValues[a]<sortValues[b] or (sortValues[a]==sortValues[b] and a<b)
  // Cold ORDER BY semantic value, stable structural ID, with fixed keys.
  pure val orderedIds = [1,2,3,4,5,0]
  pure def view(members:Set[int],k:int):List[int] =
    orderedIds.select(i => members.contains(i)).slice(0,minCount(k,members.size()))
  pure def minCount(x:int,y:int):int = if (x<y) x else y
  pure def keepWindow(saved:List[int],k:int,changed:Set[int],closed:bool):bool =
    closed and saved.length()==k and
      (k==0 or changed.forall(i => precedes(saved[saved.length()-1],i)))

  run structuralOrderTest = assert(orderedIds.indices().forall(i =>
    orderedIds.indices().forall(j => precedes(orderedIds[i],orderedIds[j])==(i<j))))
  type LocatedFact = { id:int, line:int }
  pure def graphAnswer(facts:List[LocatedFact]):List[int] =
    view(facts.foldl(Set(),(members,f) => members.union(Set(f.id))),2)
  run graphRelocationTest = assert({
    val early = [{id:5,line:1},{id:3,line:4},{id:1,line:7}]
    val late = [{id:1,line:1},{id:5,line:4},{id:3,line:7}]
    graphAnswer(early)==[1,3] and graphAnswer(late)==[1,3]
      and graphAnswer([{id:2,line:1},{id:3,line:4},{id:1,line:7}])==[1,2]
  })

  run rankedFenceTest = assert(nodeIds.powerset().forall(old =>
    nodeIds.powerset().forall(fresh => 0.to(3).forall(k => {
      val diff = old.exclude(fresh).union(fresh.exclude(old))
      val before = view(old,k)
      keepWindow(before,k,diff,true) implies before==view(fresh,k)
    }))))
  run missingRankTest = assert({
    val before = view(Set(1,3,5),2)
    // Same rank, smaller ID enters. A delayed journal omits its insertion.
    val after = view(Set(1,2,3,5),2)
    before!=after and not(keepWindow(before,2,Set(2),true))
      and not(keepWindow(before,2,Set(),false))
      and keepWindow(before,2,Set(4),true)
      and not(keepWindow([1],2,Set(5),true))
      and not(keepWindow(before,2,Set(3),true))
  })

  type Cut = { grant:int, scope:int, root:int, lease:int, allowed:bool }
  pure val issued = { grant:5, scope:2, root:40, lease:7, allowed:true }
  pure def adopt(stamp:Cut,now:Cut):bool =
    now.allowed and stamp.allowed and stamp.grant==now.grant and stamp.scope==now.scope
      and stamp.root==now.root and stamp.lease==now.lease
  run ownerAdoptionTest = assert({
    val successors = Set(issued.with("grant",6),issued.with("scope",3),
      issued.with("root",41),issued.with("lease",8),issued.with("allowed",false))
    adopt(issued,issued) and successors.forall(now => not(adopt(issued,now)))
  })

  // The immutable destination manifest names the exact parent, child and
  // final sequence number. Each sequence addresses its immutable change set.
  type Manifest = { parent:int, child:int, end:int, edits:List[Set[int]] }
  pure def available(m:Manifest,base:int,tip:int,delivered:Set[int]):bool =
    m.parent==base and m.child==tip and m.edits.length()==m.end and
      m.edits.indices().subseteq(delivered)
  pure def changed(m:Manifest,delivered:Set[int]):Set[int] =
    m.edits.indices().intersect(delivered).fold(Set(),(s,i) => s.union(m.edits[i]))
  pure def reuseQuery(m:Manifest,delivered:Set[int],tip:int):bool =
    keepWindow([1,3],2,changed(m,delivered),available(m,40,tip,delivered))
  run journalGapTest = assert({
    val quiet = {parent:40,child:41,end:2,edits:[Set(4),Set(5)]}
    val overtake = quiet.with("edits",[Set(2),Set(5)])
    reuseQuery(quiet,Set(0,1),41) and not(reuseQuery(quiet,Set(0,1),42))
      and not(reuseQuery(quiet.with("parent",39),Set(0,1),41))
      and not(reuseQuery(quiet.with("end",3),Set(0,1),41))
      and not(reuseQuery(overtake,Set(1),41))
      and not(reuseQuery(overtake,Set(0,1),41))
  })

  // Typed terms abbreviate language/owner, enclosing scope, syntaxNode and
  // exact descendant segment. Separately stored offsets come from the
  // current cut after resolving the complete selector.
  type Locator = { language:str, owner:str, scope:str, kind:str, symbol:str, segment:str }
  type Node = { path:Locator, selected:int, atByte:int }
  type Piece = { path:Locator, selected:int, width:int }
  pure def layout(start:int,pieces:List[Piece]):List[Node] =
    pieces.foldl({pos:start,items:[]},(s,p) =>
      {pos:s.pos+p.width,items:s.items.append({path:p.path,selected:p.selected,atByte:s.pos})}).items
  pure val query = {language:"rust",owner:"src/lib.rs",scope:"cfg/fast",kind:"function",
                    symbol:"run_search_view",segment:"signature"}
  pure def locate(tree:List[Node],q:Locator):List[Node] = tree.select(n => n.path==q)
  pure def projection(tree:List[Node],q:Locator):List[int] = {
    val hits = locate(tree,q)
    if (hits.length()==1) [hits[0].selected] else []
  }
  pure def sourcePosition(tree:List[Node],q:Locator):List[int] = {
    val hits = locate(tree,q)
    if (hits.length()==1) [hits[0].atByte] else []
  }
  pure val syntaxNode = {path:query,selected:7,atByte:12}
  pure val sibling = {...syntaxNode,path:query.with("scope","cfg/slow")}
  run selectorIdentityTest = assert({
    val moved = layout(12,[{path:sibling.path,selected:7,width:36},{path:query,selected:7,width:18}])
    projection(moved,query)==[7] and sourcePosition(moved,query)==[48]
      and projection([sibling],query)==[] and sourcePosition([sibling],query)==[]
      and projection([syntaxNode,syntaxNode.with("atByte",90)],query)==[]
      and projection([syntaxNode.with("selected",15)],query)==[15]
  })

  // Each selected field names a complete 16-token page for this fixture.
  // An additional private token is pending. A selector miss triggers
  // authoritative re-resolution before this path can be used.
  type Source = { tree:List[Node], contractId:int, body:int, rows:Set[int] }
  pure def prompt(c:Source):List[int] = {
    val code = projection(c.tree,query)
    if (code==[]) [] else [code[0],c.contractId,view(c.rows,2)[1]]
  }
  pure def pagePostings(target:List[int],one:List[int],two:List[int]):List[Set[int]] =
    [0,1,2].foldl([],(rs,i) => rs.append(paths.filter(d =>
      target[i]==(if (d==1) one[i] else two[i]))))
  run agentReadTest = assert({
    val old = {tree:[syntaxNode],contractId:8,body:0,rows:Set(1,3,5)}
    val fresh = {...old,tree:layout(12,[{path:sibling.path,selected:7,width:36},{path:query,selected:7,width:18}]),body:1,rows:Set(1,3,4,5)}
    val changedCode = fresh.with("tree",[syntaxNode.with("selected",15)])
    val one = prompt(old)
    val two = [99,8,3]
    val same = pagePostings(prompt(fresh),one,two)
    val afterEdit = pagePostings(prompt(changedCode),one,two)
    linear(same)==48 and linear(afterEdit)==0 and local(afterEdit)==32
      and prompt(fresh.with("tree",[sibling]))==[]
      and prompt(fresh.with("rows",Set(1,2,3,4,5)))[2]!=one[2]
  })

  // The interior value depends on the operator's real read set.
  pure def pointwise(tok:int,position:int,op:int):int = 3*tok + position + op
  pure def contextual(prior:int,tok:int,position:int):int = 7*prior + pointwise(tok,position,2)
  // A two-symbol boundary tokenizer joins 'a' + 'b'. The second token alone
  // cannot be materialized from the same local bytes with a different carry.
  pure def framed(carry:int,symbol:int):List[int] =
    if (carry==1 and symbol==2) [12] else [carry,symbol]
  pure def project(xs:List[int]):List[int] = [pointwise(xs[1],1,2),pointwise(xs[2],2,2)]
  run typedRegionTest = assert({
    val target = [7,2,3]
    val donor = [8,2,3]
    project(target)==project(donor) and contextual(target[0],2,1)!=contextual(donor[0],2,1)
      and pointwise(2,1,2)!=pointwise(2,2,2) and pointwise(2,1,2)!=pointwise(2,1,3)
      and framed(1,2)!=framed(0,2)
  })

  // Each step has a distinct first page. All visits after the first can
  // observe their predecessors' full paths. One scalar represents a complete
  // authorized interior producer key. A lost lease makes the entry unusable.
  pure def familyWork(invalidAt:int,changeAt:int):(int,int) =
    {
      val visits = 0.to(63)
      val s = range(0,64).foldl({heads:Set(),slot:-1,trieRows:0,localRows:0},(inner,i) => {
          val k = if (changeAt>=0 and i>=changeAt) 11 else 7
          {heads:inner.heads.union(Set(i)),slot:k,
           trieRows:inner.trieRows + (if (inner.heads.contains(i)) 0 else 256),
           localRows:inner.localRows + (if (inner.slot==k and i!=invalidAt) 0 else 256)}
        })
      if (s.heads==visits) (s.trieRows,s.localRows) else (-1,-1)
    }
  run interiorFamilyTest = assert(familyWork(-1,-1)==(16384,256)
    and familyWork(32,-1)==(16384,512) and familyWork(-1,32)==(16384,512))

  pure val checks = Set(0,1,2)
  pure val orders = [[0,1,2],[0,2,1],[1,0,2],[1,2,0],[2,0,1],[2,1,0]]
  pure val prices = [2,1,8]
  pure def evaluate(results:Set[int],order:List[int]):(bool,int) =
    order.foldl((true,0),(s,p) => if (s._1)
      (results.contains(p),s._2 + prices[p]) else s)
  run orderEquivalenceTest = assert(checks.powerset().forall(ok =>
    orders.indices().forall(i => evaluate(ok,orders[i])._1==(ok==checks))))
  run verificationCostTest = assert({
    val rejectAsp = Set(1,2)
    val rows = [rejectAsp,rejectAsp,rejectAsp,rejectAsp,rejectAsp,rejectAsp,Set(0,2),checks]
    orders.foldl([],(out,order) => out.append(rows.foldl(0,(n,row) => n+evaluate(row,order)._2))) ==
      [26,34,30,78,82,86]
  })
}
