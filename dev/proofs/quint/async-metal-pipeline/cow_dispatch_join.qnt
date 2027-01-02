// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cow_dispatch_join {
  import packed_row_publication as R from "./packed_row_publication"
  import segmented_device_page_table as D from "./segmented_device_page_table"
  import pool_issuer_restart as P from "./pool_issuer_restart"

  // The continuation supplies work (write operands), never a proposed wait list.
  type Step = Write(R::Branch) | Read(R::Branch) | Join
  type Scope = {issuer:int,packing:int,attempt:int,dir:D::Root}
  type Grant = {key:Scope,serial:int,old:R::H,successor:R::H}
  type S = {key:Scope,pc:List[Step],root:R::Root,edges:List[Grant],local:Set[Grant],
            paid:int->R::H,prior:R::Lease,cmd:List[R::Lease]}
  pure val key:Scope={issuer:7,packing:10,attempt:5,dir:D::key}
  pure def work(a:int,b:int):List[Step]=[Write(R::bid(a)),Write(R::bid(b)),Join]
  pure def start(code:List[Step]):S={key:key,pc:code,root:R::r0,edges:[],local:Set(),paid:Map(),prior:R::c41,cmd:[]}

  // Fixture has one in-flight command and an indexed owner for every write.
  // Its frozen row versions name distinct slabs. An old-command read of the
  // requested tail excludes in-place writes. Unrelated read operands emit no copy.
  pure def dispatch(s:S):S = match s.pc.head() {
    | Join => s
    | Read(_) => s.with("pc",s.pc.tail())
    | Write(b) => {
        val r=s.root
        val i=r.index.get(b)
        val old=r.live.get(b)
        val detach=R::lookup(s.prior,i)==old
        val g={key:s.key,serial:s.edges.length(),old:old,successor:(b,old._2+1)}
        {...s,pc:s.pc.tail(),edges:if (detach) s.edges.append(g) else s.edges}
      }
  }
  pure def authorized(s:S,g:Grant):bool =
    g.key==s.key and g.serial>=0 and g.serial<s.edges.length() and s.edges[g.serial]==g
  pure def finishLocal(s:S,g:Grant):S =
    if (authorized(s,g)) s.with("local",s.local.union(Set(g))) else s
  // The proposal and terminal success carry the original grant. The parent is
  // sampled by the receiving owner and rechecked on installation.
  pure def install(s:S,g:Grant,parent:R::Stamp):S = {
    if (not(authorized(s,g)) or not(s.local.contains(g)) or s.paid.keys().contains(g.serial) or
        s.cmd!=[] or s.key.issuer!=s.root.stamp._1 or s.key.packing!=s.root.stamp._2 or s.key.dir!=s.root.dir) s else {
      val child=R::cow(s.root,parent,g.old,g.successor)
      if (child.stamp==s.root.stamp) s else
        {...s,root:child,paid:s.paid.put(g.serial,g.successor)}
    }
  }
  pure def joined(s:S):bool = s.pc.head()==Join and s.edges.indices().forall(i=>{
    val g=s.edges[i]
    s.paid.keys().contains(i) and s.paid.get(i)==g.successor and
      s.root.live.keys().contains(g.old._1) and s.root.live.get(g.old._1)==g.successor
  })
  pure def reserve(s:S,k:Scope,sample:R::Stamp,width:int):S =
    if (s.cmd!=[] or s.key!=k or k.issuer!=s.root.stamp._1 or k.packing!=s.root.stamp._2 or
        k.dir!=s.root.dir or not(joined(s))) s else
      s.with("cmd",R::bind(s.root,sample,k.issuer,k.packing,k.dir,width,D::t42))
  pure def tryNow(s:S):S=reserve(s,s.key,s.root.stamp,2)
  pure def finish(s:S,n:int):S=finishLocal(s,s.edges[n])
  pure def post(s:S,n:int):S=install(s,s.edges[n],s.root.stamp)
  pure val empty=start(work(17,23))
  pure val two=dispatch(dispatch(empty))
  pure val gap=post(finish(finish(two,0),1),1)
  pure val caught=post(gap,0)
  run delayedProducerTest = {
    val sent=tryNow(caught)
    val l=sent.cmd.head()
    val premature=R::bind(gap.root,gap.root.stamp,7,10,D::key,2,D::t42).head()
    assert(gap.local.contains(two.edges[0]) and gap.paid.keys()==Set(1) and tryNow(gap)==gap and
      reserve(gap,key,gap.root.stamp,0)==gap and not(R::lookup(premature,17)==two.edges[0].successor) and
      l.ticket==D::t42 and not(l.dense) and l.scanned==0 and l.edits==[(23,two.edges[1].successor),(17,two.edges[0].successor)] and
      R::agrees(l,caught.root) and R::agrees(sent.prior,R::r0) and tryNow(sent)==sent)
  }
  run enrollmentFollowsWorkTest = {
    val first=dispatch(empty)
    val early=post(finish(first,0),0)
    val other=start([Read(R::bid(17)),Write(R::bid(31)),Join])
    val otherAttempt=dispatch(dispatch(other))
    val noCopy=dispatch(start([Read(R::bid(23)),Join]))
    assert(tryNow(empty)==empty and tryNow(early)==early and early.paid.keys()==Set(0) and
      otherAttempt.edges.length()==1 and otherAttempt.edges[0].old==R::initial(31) and
      tryNow(otherAttempt)==otherAttempt and tryNow(post(finish(otherAttempt,0),0)).cmd.length()==1 and
      noCopy.edges==[] and tryNow(noCopy).cmd.length()==1 and
      finishLocal(first,two.edges[1])==first and dispatch(two)==two)
  }
  // Same complete root, same receipt for 23 (even its serial), same join PC.
  // Only the execution that actually launched 17 owes that producer a join.
  run indistinguishableRootTest = {
    val reads=dispatch(post(finish(dispatch(start([Write(R::bid(23)),Read(R::bid(17)),Join])),0),0))
    val writes=finish(dispatch(post(finish(dispatch(start(work(23,17))),0),0)),1)
    assert(reads.root==writes.root and reads.paid==writes.paid and reads.pc==writes.pc and
      reads.edges==[writes.edges.head()] and writes.local.contains(writes.edges[1]) and
      tryNow(reads).cmd.length()==1 and tryNow(writes).cmd==[] and
      R::agrees(tryNow(post(writes,1)).cmd.head(),caught.root))
  }
  run exactReceiptTest = {
    val g=two.edges[0]
    val wrong=g.with("key",key.with("attempt",6))
    val alias=g.with("successor",((17,2),1))
    val doomed=caught.with("root",R::cow(caught.root,caught.root.stamp,g.successor,(R::bid(17),2)))
    val matchingRow=gap.with("root",caught.root)
    val narrower=reserve(caught,key,caught.root.stamp,1).cmd.head()
    assert(post(gap,1)==gap and post(two,0)==two and install(gap,wrong,gap.root.stamp)==gap and
      install(gap,alias,gap.root.stamp)==gap and install(gap,g,R::r0.stamp)==gap and
      reserve(caught,key,gap.root.stamp,2)==caught and tryNow(doomed)==doomed and tryNow(matchingRow)==matchingRow and
      reserve(caught,key.with("attempt",6),caught.root.stamp,2)==caught and
      narrower.dense and R::agrees(narrower,caught.root))
  }
  // For each producer, dispatch precedes local completion, which precedes
  // owner installation. Dispatch 17 precedes dispatch 23. Try at every cut.
  pure def step(s:S,e:int):S =
    if (e==0 or e==3) dispatch(s) else if (e==1) finish(s,0) else if (e==4) finish(s,1)
    else if (e==2) post(s,0) else post(s,1)
  run everyCausalCutTest = {
    val orders=P::permutations([0,1,2,3,4,5]).filter(xs=>R::before(xs,0,1) and R::before(xs,1,2) and
      R::before(xs,3,4) and R::before(xs,4,5) and R::before(xs,0,3))
    assert(orders.size()==10 and orders.forall(xs=>0.to(6).forall(i=>{
      val s=xs.slice(0,i).foldl(empty,(u,e)=>step(u,e))
      val out=tryNow(s)
      if (i<6) out.cmd==[] and R::agrees(out.prior,R::r0)
      else out.cmd.length()==1 and R::agrees(out.cmd.head(),s.root) and out.cmd.head().scanned==0 and
           not(out.cmd.head().dense) and R::agrees(out.prior,R::r0)
    })))
  }
}
