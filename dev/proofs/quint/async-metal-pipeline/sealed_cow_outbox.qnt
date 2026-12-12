// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module sealed_cow_outbox {
  import descendant_cow_join as N from "./descendant_cow_join"
  import cow_dispatch_join as J from "./cow_dispatch_join"
  import packed_row_publication as R from "./packed_row_publication"
  import segmented_device_page_table as D from "./segmented_device_page_table"
  import pool_issuer_restart as P from "./pool_issuer_restart"

  type Key={scope:J::Scope, path:N::Path, gen:int}
  type Image={key:Key, slots:List[N::Fork]}
  type EndRef={key:Key, n:int}
  type Read={key:Key, serial:int, payload:N::Fork}
  type S={tree:N::S, open:int, images:N::Path->Image, need:Set[N::Path], reads:N::Path->Read, tails:N::Path->N::Fork}
  // Extensional map removal in the specification.
  pure def without(m: N::Path -> v,p:N::Path): N::Path -> v =
    m.keys().exclude(Set(p)).mapBy(k=>m.get(k))
  pure val start:S={tree:N::start,open:1,images:Map(),need:Set(),reads:Map(),tails:Map()}
  pure def debt(e:N::Entry):int=if (e.cursor==e.watermark) 0 else 1
  pure def scan(s:S):int=s.tree.book.keys().filter(p=>debt(s.tree.book.get(p))==1).size()
  pure def hasGap(e:N::Entry):bool=e.cursor<e.watermark

  // Exactly one packing-actor turn. A successful next-serial transfer creates
  // one child. Every other import and every END creates none.
  pure def update(s:S,p:N::Path,t:N::S):S={
    if (not(s.tree.book.keys().contains(p))) s else {
      val before=s.tree.book.get(p)
      val after=t.book.get(p)
      val born=after.cursor-before.cursor
      {...s, tree:t, open:s.open-debt(before)+debt(after)+born,
        tails:if (hasGap(after)) s.tails else without(s.tails,p),
        need:if (hasGap(after)) s.need.union(Set(p)) else s.need.exclude(Set(p))}
    }
  }
  pure def push(s:S,msg:N::Fork):S=update(s,msg.parent,N::receiveFork(s.tree,msg))
  pure def freeze(s:S,p:N::Path,gen:int):S={
    if (s.images.keys().contains(p) or s.tree.local.get(p).stopped) s else {
      val t=N::stop(s.tree,p)
      val key:Key={scope:t.batch.key,path:p,gen:gen}
      {...s,tree:t,images:s.images.put(p,{key:key,slots:t.local.get(p).out})}
    }
  }
  pure def notice(s:S,p:N::Path):EndRef={
    val im=s.images.get(p)
    {key:im.key,n:im.slots.length()}
  }
  pure def endAt(s:S,h:EndRef):S={
    val p=h.key.path
    if (not(s.images.keys().contains(p))) s
    else if (notice(s,p)!=h) s
    else update(s,p,N::receiveEnd(s.tree,p,h.key.scope,h.n))
  }
  // Authenticated END may also carry the exact last fork, minted from the
  // same freeze. Reception consults the directory header and cursor only.
  type Tail={header:EndRef,last:List[N::Fork]}
  pure def tailAtSender(s:S,p:N::Path):Tail={
    val h=notice(s,p)
    {header:h,last:if (h.n==0) [] else [s.images.get(p).slots[h.n-1]]}
  }
  pure def inlineEnd(s:S,t:Tail):S={
    val h=t.header
    val p=h.key.path
    val e=endAt(s,h)
    if (not(e.images.keys().contains(p)) or not(e.tree.book.keys().contains(p)) or t.last.length()!=1) e
    else {
      val m=t.last.head()
      val parent=e.tree.book.get(p)
      if (notice(e,p)!=h or parent.watermark!=h.n or parent.cursor>=h.n or m.seq+1!=h.n or
          m.scope!=h.key.scope or m.parent!=p) e else if (parent.cursor==m.seq) push(e,m)
      else e.with("tails",e.tails.put(p,m))
    }
  }
  // Drop the stopped producer's private copy. The shared attempt owns the image.
  pure def forgetSender(s:S,p:N::Path):S={
    val t=s.tree
    if (not(s.images.keys().contains(p)) or not(t.local.get(p).stopped)) s else
      s.with("tree",t.with("local",t.local.put(p,t.local.get(p).with("out",[]))))
  }
  pure def tailReady(s:S,p:N::Path):bool=if (not(s.tails.keys().contains(p))) false
    else s.tails.get(p).seq==s.tree.book.get(p).cursor
  pure def acquire(s:S,p:N::Path):S={
    if (not(s.need.contains(p)) or tailReady(s,p) or s.reads.keys().contains(p) or not(s.images.keys().contains(p))) s else {
      val im=s.images.get(p)
      val i=s.tree.book.get(p).cursor
      s.with("reads",s.reads.put(p,{key:im.key,serial:i,payload:im.slots[i]}))
    }
  }
  pure def finishRead(s:S,r:Read):S={
    val p=r.key.path
    if (not(s.reads.keys().contains(p))) s
    else if (s.reads.get(p)!=r or not(s.images.keys().contains(p))) s
    else {
      val clear=s.with("reads",without(s.reads,p))
      if (s.images.get(p).key!=r.key or r.key.scope!=s.tree.batch.key or
          r.payload.scope!=r.key.scope or r.payload.parent!=p or r.payload.seq!=r.serial or
          s.tree.book.get(p).cursor!=r.serial) clear else push(clear,r.payload)
    }
  }
  pure def service(s:S,p:N::Path):S={
    val a=acquire(s,p)
    if (a.reads.keys().contains(p)) finishRead(a,a.reads.get(p))
    else if (tailReady(a,p)) push(a,a.tails.get(p)) else a
  }
  pure def collect(s:S,p:N::Path):S={
    if (not(s.tree.book.keys().contains(p)) or s.reads.keys().contains(p)) s
    else if (debt(s.tree.book.get(p))!=0) s else s.with("images",without(s.images,p))
  }
  pure def attempt(s:S,who:N::Role):S={
    val t=s.tree
    val c=if (who==N::Packing(t.batch.key) and s.open==0) t.with("closed",true) else t
    s.with("tree",N::reserve(c,who))
  }
  pure def sound(s:S):bool=s.open==scan(s) and
    s.need==s.tree.book.keys().filter(p=>hasGap(s.tree.book.get(p))) and
    s.tails.keys().forall(p=>s.need.contains(p) and s.tails.get(p).parent==p and
      s.tails.get(p).seq+1==s.tree.book.get(p).watermark) and
    attempt(s,N::owner).tree==N::attempt(s.tree)

  // Reach the two-paid-row cut from the single root credit using real updates.
  pure val spawned=start.with("tree",N::fork(N::fork(N::start,N::home,17),N::home,23))
  pure val root=freeze(spawned,N::home,6)
  pure val first=push(root,root.images.get(N::home).slots[0])
  pure val both=push(first,root.images.get(N::home).slots[1])
  pure def fromParents(base:S,operand:int,gen:int):S={
    val t=N::fork(base.tree,N::a,operand)
    val paid=N::pay(N::pay(N::copied(N::copied(t,N::a),N::b),N::a),N::b)
    val sealed=freeze(freeze(base.with("tree",paid),N::a,gen),N::b,8)
    endAt(endAt(sealed,notice(sealed,N::home)),notice(sealed,N::b))
  }
  pure def initial(operand:int):S=fromParents(both,operand,7)
  pure val source=initial(31)
  pure val msg=source.images.get(N::a).slots[0]
  pure val ref17=notice(source,N::a)
  pure val gap=forgetSender(endAt(source,ref17),N::a)
  pure val held=acquire(gap,N::a)
  pure val reply=held.reads.get(N::a)
  pure val imported=finishRead(held,reply)
  pure def leafEnd(s:S):S={
    val f=freeze(s,N::grand,9)
    if (not(f.images.keys().contains(N::grand))) f else endAt(f,notice(f,N::grand))
  }
  pure def row31(s:S):S=s.with("tree",N::pay(N::copied(s.tree,N::grand),N::grand))
  pure def validSubmit(s:S):bool={
    val t=attempt(s,N::owner).tree
    if (t.batch.cmd.length()!=1) false else {
      val cmd=t.batch.cmd.head()
      cmd.ticket==D::t42 and cmd.dense and cmd.scanned==64 and R::agrees(cmd,t.batch.root) and
        R::lookup(cmd,31)==(R::bid(31),1) and R::agrees(t.batch.prior,R::r0)
    }
  }
  run missingPacketTest={
    val ended=leafEnd(imported)
    val completed=row31(ended)
    assert([start,spawned,root,first,both,source,gap,held,imported,ended,completed].foldl(true,(ok,s)=>ok and sound(s)) and
      gap.tree.local.get(N::a).out==[] and gap.open==1 and gap.need==Set(N::a) and
      acquire(held,N::a)==held and collect(held,N::a)==held and imported.open==1 and
      imported.tree.book.get(N::grand).grant==2 and imported.need==Set() and
      ended.open==0 and attempt(ended,N::owner).tree.batch.cmd==[] and
      attempt(completed,N::Child(N::a))==completed and validSubmit(completed))
  }
  run inlineTailTest={
    val inlinePacket=tailAtSender(source,N::a)
    val arrived=inlineEnd(forgetSender(source,N::a),inlinePacket)
    val doubleGap=inlineEnd(root,tailAtSender(root,N::home))
    val once=service(doubleGap,N::home)
    val twice=service(once,N::home)
    val drained=inlineEnd(held,inlinePacket)
    assert(arrived==imported and arrived.reads==Map() and arrived.need==Set() and
      validSubmit(row31(leafEnd(arrived))) and inlineEnd(arrived,inlinePacket)==arrived and
      push(arrived,msg)==arrived and inlineEnd(push(gap,msg),inlinePacket).tree==arrived.tree and
      doubleGap.tree.book.get(N::home).cursor==0 and doubleGap.need==Set(N::home) and
      not(tailReady(doubleGap,N::home)) and tailReady(once,N::home) and acquire(once,N::home)==once and
      twice.tails==Map() and twice.tree.book.get(N::home).cursor==2 and twice.tree.book.keys().contains(N::b) and
      sound(doubleGap) and sound(once) and sound(twice) and
      collect(drained,N::a)==drained and finishRead(drained,reply)==arrived)
  }
  run overlappingReadersTest={
    val pushed=push(held,msg)
    val stale=finishRead(pushed,reply)
    val retired=collect(stale,N::a)
    // Same physical descriptor index under a different generation. An old
    // completion cannot cancel the new read lease even at the same serial.
    val nextKey=J::key.with("attempt",8)
    val nextRoot=N::start.with("batch",N::start.batch.with("key",nextKey))
    val nextForks=N::fork(N::fork(nextRoot,N::home,17),N::home,23)
    val nextSealed=freeze(start.with("tree",nextForks),N::home,6)
    val nextParents=push(push(nextSealed,nextForks.local.get(N::home).out[0]),nextForks.local.get(N::home).out[1])
    val nextSource=fromParents(nextParents,31,8)
    val newer=acquire(endAt(nextSource,notice(nextSource,N::a)),N::a)
    val newKey=newer.reads.get(N::a).key
    val foreign=ref17.with("key",ref17.key.with("scope",J::key.with("attempt",8)))
    assert(sound(pushed) and sound(stale) and sound(retired) and pushed.open==1 and
      collect(pushed,N::a)==pushed and stale.tree==imported.tree and
      not(retired.images.keys().contains(N::a)) and finishRead(retired,reply)==retired and
      endAt(retired,ref17)==retired and push(imported,msg)==imported and
      finishRead(newer,reply)==newer and service(newer,N::a).tree.book.keys().contains(N::grand) and
      endAt(source,foreign)==source and
      endAt(source,ref17.with("n",0))==source and endAt(source,ref17.with("key",ref17.key.with("gen",newKey.gen)))==source)
  }
  run adversarialRepairsTest={
    val other=initial(37)
    val torn=gap.with("open",0)
    val wrong=attempt(torn,N::owner).tree.batch.cmd.head()
    val missingImage=gap.with("images",without(gap.images,N::a))
    assert(ref17==notice(other,N::a) and source.tree.book==other.tree.book and
      msg.target!=other.images.get(N::a).slots[0].target and
      service(source,N::a)==source and not(attempt(source,N::owner).tree.closed) and
      service(missingImage,N::a)==missingImage and not(attempt(missingImage,N::owner).tree.closed) and
      R::lookup(wrong,31)==R::initial(31) and not(sound(torn)))
  }

  // END(17), push(31), one pull turn, END(31), and payment(31) may reorder.
  // At every cut additionally drop all remaining push packets and service the
  // sealed parent directly, then give the leaf an END and row-delivery turn.
  pure def event(s:S,i:int,useInline:bool):S=if (i==0) {
    if (useInline) inlineEnd(s,tailAtSender(source,N::a)) else endAt(s,ref17)
  } else if (i==1) push(s,msg)
    else if (i==2) service(s,N::a) else if (i==3) leafEnd(s) else row31(s)
  run allRepairOrdersTest={
    val orders=P::permutations([0,1,2,3,4])
    assert(orders.size()==120 and Set(false,true).forall(useInline=>orders.forall(order=>0.to(5).forall(k=>{
      val cut=order.slice(0,k).foldl(source,(s,i)=>event(s,i,useInline))
      val recover=service(forgetSender(endAt(cut,ref17),N::a),N::a)
      val finished=row31(leafEnd(recover))
      sound(cut) and sound(recover) and sound(finished) and validSubmit(finished)
    }))))
  }
}
