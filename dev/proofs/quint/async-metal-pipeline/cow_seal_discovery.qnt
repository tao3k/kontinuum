// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cow_seal_discovery {
  import sealed_cow_outbox as O from "./sealed_cow_outbox"
  import descendant_cow_join as N from "./descendant_cow_join"
  import cow_dispatch_join as J from "./cow_dispatch_join"
  import packed_row_publication as R from "./packed_row_publication"


  // One attempt-owned directory. images in O are provisional until the
  // indexed slot below commits. The slot retains the authentic payload.
  type S={core:O::S, slots:List[O::Image], byPath:N::Path->int, next:int,
    repair:List[N::Path], queued:Set[N::Path], linked:bool, rowReady:bool}
  pure val start:S={core:O::source,slots:[],byPath:Map(),next:0,
    repair:[],queued:Set(),linked:true,rowReady:false}
  pure def cut(s:S,c:O::S):S=s.with("core",c)

  pure def record(s:S,p:N::Path):S={
    val c=s.core
    if (s.byPath.keys().contains(p) or not(c.tree.local.keys().contains(p))) s else {
      val f=if (p==N::grand) O::freeze(c,p,9) else c
      if (not(f.images.keys().contains(p))) s else {
        val im=f.images.get(p)
        val src=f.tree.local.get(p)
        if (im.key.scope!=f.tree.batch.key or im.key.path!=p or not(src.stopped) or src.out!=im.slots) s
        else {...s,core:f,slots:s.slots.append(im),byPath:s.byPath.put(p,s.slots.length())}
      }
    }
  }
  pure def commitAt(s:S,p:N::Path,sample:int):S=if (sample==s.slots.length()) record(s,p) else s
  // The immutable directory itself supplies exit evidence after a lost ACK.
  pure def depart(s:S,key:O::Key,i:int):S={
    val c=s.core
    val p=key.path
    if (not(s.byPath.keys().contains(p)) or not(c.tree.local.keys().contains(p))) s
    else if (s.byPath.get(p)!=i or i<0 or i>=s.slots.length()) s else {
      val im=s.slots[i]
      val src=c.tree.local.get(p)
      if (im.key!=key or key.scope!=c.tree.batch.key or not(src.stopped) or src.out!=im.slots) s
      else cut(s,c.with("tree",c.tree.with("local",O::without(c.tree.local,p))))
    }
  }
  pure def addRepair(s:S,p:N::Path):S=
    if (s.core.need.contains(p) and not(s.queued.contains(p)))
      {...s,repair:s.repair.append(p),queued:s.queued.union(Set(p))} else s
  // Point lookup by the newly enrolled scoped path or by the one visited slot.
  // The committed image supplies the END; there is no sender-side replay.
  pure def adopt(s:S,p:N::Path):S={
    if (not(s.byPath.keys().contains(p)) or not(s.core.tree.book.keys().contains(p))) s else {
      val im=s.slots[s.byPath.get(p)]
      if (im.key.path!=p or im.key.scope!=s.core.tree.batch.key) s else {
        val h:O::EndRef={key:im.key,n:im.slots.length()}
        addRepair(cut(s,O::endAt(s.core,h)),p)
      }
    }
  }
  pure def discover(s:S):S={
    if (s.next>=s.slots.length()) s else
      adopt(s.with("next",s.next+1),s.slots[s.next].key.path)
  }
  // A separate row receipt can become available before owner enrollment.
  pure def payIfReady(s:S,p:N::Path):S={
    if (p!=N::grand or not(s.rowReady) or not(s.core.tree.book.keys().contains(p))) s else {
      val tree=s.core.tree
      val msg=O::msg  // The only independent authenticated row completion in this fixture.
      val g=tree.batch.edges[tree.book.get(p).grant]
      if (p!=msg.parent.append(msg.seq) or g.key!=msg.scope or g.old!=msg.old or g.successor!=msg.target) s
      else {
        val installed=J::install(J::finishLocal(tree.batch,g),g,tree.batch.root.stamp)
        cut(s,s.core.with("tree",tree.with("batch",installed)))
      }
    }
  }
  pure def receipt(s:S):S=payIfReady(s.with("rowReady",true),N::grand)
  pure def repairOne(s:S,checkOnEnroll:bool):S={
    if (s.repair==[]) s else {
      val p=s.repair.head()
      val i=s.core.tree.book.get(p).cursor
      val advance=O::service(s.core,p)
      val u=addRepair(cut({...s,repair:s.repair.tail(),queued:s.queued.exclude(Set(p))},advance),p)
      if (advance.tree.book.get(p).cursor==i) u else {
        val kid=p.append(i)
        payIfReady(if (checkOnEnroll) adopt(u,kid) else u,kid)
      }
    }
  }
  // The existing home-ready entry runs this bounded turn. A pending attempt
  // replaces that entry at the tail even if its acquire read found no record.
  pure def ownerWork(s:S,checkOnEnroll:bool):S={
    val u=repairOne(discover(s),checkOnEnroll)
    u.with("core",O::attempt(u.core,N::owner))
  }
  pure def turn(s:S,checkOnEnroll:bool):S={
    if (not(s.linked)) s else {
      val u=ownerWork(s,checkOnEnroll)
      u.with("linked",u.core.tree.batch.cmd==[])
    }
  }
  pure def tick(s:S):S=turn(s,true)
  pure def safe(s:S):bool={
    val c=s.core
    val grandKnown=c.tree.book.keys().contains(N::grand)
    val validClose=if (not(grandKnown)) false else
      c.tree.book.get(N::grand).watermark==0 and c.tree.book.get(N::a).cursor==1
    val cmd=c.tree.batch.cmd
    val indexed=s.byPath.keys().size()==s.slots.length() and s.slots.indices().forall(i=>{
      val im=s.slots[i]
      val p=im.key.path
      s.byPath.keys().contains(p) and s.byPath.get(p)==i and im.key.scope==c.tree.batch.key and
        c.images.keys().contains(p) and c.images.get(p)==im
    })
    val exitedSafely=c.tree.local.keys().contains(N::a) or s.byPath.keys().contains(N::a)
    indexed and exitedSafely and s.next>=0 and s.next<=s.slots.length() and
      O::sound(c) and (not(c.tree.closed) or validClose) and (cmd==[] or
      (validClose and s.rowReady and O::validSubmit(c))) and
      s.queued==s.core.need and s.repair.length()==s.queued.size() and
      s.repair.indices().forall(i=>s.core.need.contains(s.repair[i])) and
      (cmd==[] or not(s.linked))
  }
  pure val key17=O::ref17.key
  pure def leave17(s:S):S=if (s.byPath.keys().contains(N::a))
    depart(s,key17,s.byPath.get(N::a)) else depart(s,key17,0)
  pure val gone=leave17(record(start,N::a))
  run exitAndDiscoveryTest={
    val known=discover(gone)
    val child=repairOne(known,true)
    val stopped=tick(record(child,N::grand))
    val sent=tick(receipt(stopped))
    assert(depart(start,key17,0)==start and record(gone,N::a)==gone and
      gone.slots.length()==1 and gone.slots[0].slots==[O::msg] and gone.core.need==Set() and
      not(gone.core.tree.local.keys().contains(N::a)) and not(gone.core.tree.closed) and
      depart(record(start,N::a),key17.with("gen",8),0)==record(start,N::a) and
      depart(record(start,N::a),key17,1)==record(start,N::a) and
      known.core.need==Set(N::a) and known.core.open==1 and child.core.open==1 and
      child.core.tree.book.get(N::grand).grant==2 and stopped.core.tree.closed and
      stopped.core.tree.batch.cmd==[] and O::validSubmit(sent.core) and sent.core.tree.batch.cmd.length()==1 and
      tick(sent)==sent and [gone,known,child,stopped,sent].foldl(true,(ok,s)=>ok and safe(s)))
  }
  run childSealedFirstTest={
    val early=tick(record(start,N::grand))
    val raced=commitAt(early,N::a,0)
    val both=leave17(commitAt(raced,N::a,1))
    val sent=tick(receipt(both))
    val bad=turn(receipt(both),false)
    val childFirst=receipt(leave17(record(record(start,N::grand),N::a)))
    val firstVisit=tick(childFirst)
    assert(raced==early and leave17(raced)==raced and early.next==1 and early.core.need==Set() and early.core.open==1 and early.linked and
      both.byPath.get(N::grand)==0 and both.byPath.get(N::a)==1 and
      firstVisit.core.tree.batch.cmd==[] and tick(firstVisit).core.tree.batch.cmd.length()==1 and
      sent.next==2 and safe(sent) and sent.core.tree.batch.cmd.length()==1 and
      bad.next==2 and bad.core.open==1 and bad.core.tree.book.get(N::grand).watermark<0 and
      turn(bad,false)==bad and bad.core.tree.batch.cmd==[])
  }
  run lossAndStarvationControlsTest={
    val both=leave17(record(record(start,N::a),N::grand))
    val unfound=receipt(both).with("linked",false)
    // Mutant keeps bytes but permits exit without publishing a discovery slot.
    val orphan=receipt(gone.with("slots",[]).with("byPath",Map()))
    val expired=gone.with("core",gone.core.with("open",0))
    val wrong=O::attempt(expired.core,N::owner).tree.batch.cmd.head()
    assert(tick(start)==start and start.linked and tick(unfound)==unfound and
      unfound.core.tree.batch.cmd==[] and tick(orphan)==orphan and orphan.core.images.keys().contains(N::a) and
      orphan.core.tree.batch.cmd==[] and R::lookup(wrong,31)==R::initial(31) and not(O::sound(expired.core)))
  }

  // Each event is the only source of its evidence; no FORK or END message
  // occurs. Retry a blocked normal exit from the published directory only.
  pure def event(s:S,e:int):S=if (e==0) record(s,N::a) else if (e==1) record(s,N::grand)
    else if (e==2) leave17(s) else if (e==3) receipt(s) else tick(s)
  pure val actions=0.to(4)
  pure def successors(s:S):Set[S]=actions.map(e=>event(s,e))
  pure def evidence(s:S):bool=s.rowReady and
    s.byPath.keys().contains(N::a) and s.byPath.keys().contains(N::grand)
  pure def spent(s:S):bool=s.core.tree.batch.cmd!=[]
  pure def remaining(s:S):int=if (spent(s)) 0 else if (spent(tick(s))) 1 else 2
  // Explicit closure over *full* states. Prove the exploration depth by
  // checking one more expansion adds no states, including stuttering cycles.
  pure val reachable=range(0,7).foldl(Set(start),(layer,_)=>
    layer.union(layer.map(s=>successors(s)).flatten()))
  run allCustodyCutsTest={
    assert(reachable.contains(start) and reachable.forall(s=>{
      val nexts=successors(s)
      val progresses=spent(tick(tick(s))) and (spent(s) or remaining(tick(s))<remaining(s)) and
        nexts.forall(t=>evidence(t) and remaining(t)<=remaining(s))
      safe(s) and nexts.subseteq(reachable) and (spent(s) or s.linked) and
        (not(evidence(s)) or progresses)
    }))
  }
}
