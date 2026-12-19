// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module descendant_cow_join {
  import cow_dispatch_join as J from "./cow_dispatch_join"
  import packed_row_publication as R from "./packed_row_publication"
  import segmented_device_page_table as D from "./segmented_device_page_table"
  import pool_issuer_restart as P from "./pool_issuer_restart"

  type Path = List[int]
  type Role = Packing(J::Scope) | Child(Path)
  type Fork = {scope:J::Scope,parent:Path,seq:int,old:R::H,target:R::H}
  type Local = {out:List[Fork],stopped:bool,rowVisible:bool}
  type Entry = {cursor:int,watermark:int,grant:int}
  type S = {batch:J::S,local:Path->Local,book:Path->Entry,closed:bool}
  pure val home:Path=[]
  pure val a:Path=[0]
  pure val b:Path=[1]
  pure val grand:Path=[0,0]
  pure val owner=Packing(J::key)
  pure val fresh:Local={out:[],stopped:false,rowVisible:false}
  pure def entry(g:int):Entry={cursor:0,watermark:-1,grant:g}
  pure val start:S={batch:J::start([J::Join]),local:Map(home->fresh),book:Map(home->entry(-1)),closed:false}

  // Serialized turn of this producer. Log before dispatch; no remote ACK is
  // needed to start local work. Stopped incarnations cannot emit new forks.
  pure def fork(s:S,p:Path,operand:int):S = {
    val l=s.local.get(p)
    if (l.stopped) s else {
      val i=l.out.length()
      val msg={scope:s.batch.key,parent:p,seq:i,old:R::initial(operand),target:(R::bid(operand),1)}
      s.with("local",s.local.put(p,l.with("out",l.out.append(msg))).put(p.append(i),fresh))
    }
  }
  pure def stop(s:S,p:Path):S=s.with("local",s.local.put(p,s.local.get(p).with("stopped",true)))
  pure def copied(s:S,p:Path):S=s.with("local",s.local.put(p,s.local.get(p).with("rowVisible",true)))

  // Only messages minted in this source outbox can arrive. This models the
  // authenticated transport boundary. The owner itself reads its book only.
  pure def receiveFork(s:S,msg:Fork):S = {
    val p=msg.parent
    if (s.closed or msg.scope!=s.batch.key or not(s.book.keys().contains(p))) s else {
      val e=s.book.get(p)
      val path=p.append(msg.seq)
      if (msg.seq!=e.cursor or s.book.keys().contains(path) or (e.watermark>=0 and msg.seq>=e.watermark)) s else {
        val g:J::Grant={key:msg.scope,serial:s.batch.edges.length(),old:msg.old,successor:msg.target}
        {...s,book:s.book.put(p,e.with("cursor",msg.seq+1)).put(path,entry(g.serial)),
          batch:s.batch.with("edges",s.batch.edges.append(g))}
      }
    }
  }
  pure def deliver(s:S,p:Path,i:int):S=receiveFork(s,s.local.get(p).out[i])
  pure def receiveEnd(s:S,p:Path,k:J::Scope,n:int):S = {
    if (s.closed or k!=s.batch.key or not(s.book.keys().contains(p))) s else {
      val e=s.book.get(p)
      if (e.watermark>=0 or n<e.cursor) s else s.with("book",s.book.put(p,e.with("watermark",n)))
    }
  }
  pure def endNotice(s:S,p:Path):S = {
    val l=s.local.get(p)
    if (l.stopped) receiveEnd(s,p,s.batch.key,l.out.length()) else s
  }
  pure def pay(s:S,p:Path):S = {
    if (not(s.book.keys().contains(p)) or not(s.local.get(p).rowVisible)) s else {
      val n=s.book.get(p).grant
      if (n<0) s else {
        val recorded=J::finish(s.batch,n)
        s.with("batch",J::post(recorded,n))
      }
    }
  }
  pure def closeJoin(s:S,who:Role):S =
    if (who==Packing(s.batch.key) and s.book.keys().forall(p=>s.book.get(p).watermark==s.book.get(p).cursor))
      s.with("closed",true) else s
  pure def reserve(s:S,who:Role):S =
    if (not(s.closed) or who!=Packing(s.batch.key)) s else s.with("batch",J::tryNow(s.batch))
  pure def attempt(s:S):S=reserve(closeJoin(s,owner),owner)

  // 17 and 23 have been imported. 17 dispatches 31 locally; both parent
  // rows finish and pay. The owner can receive END(17,1) before FORK(17,0).
  pure val direct=deliver(deliver(fork(fork(start,home,17),home,23),home,0),home,1)
  pure val gapLocal=stop(stop(stop(fork(direct,a,31),a),b),home)
  pure val gap=endNotice(endNotice(pay(pay(copied(copied(gapLocal,a),b),a),b),home),b)
  pure val later=endNotice(gap,a)
  pure val landed=deliver(later,a,0)
  pure val finalEnds=endNotice(stop(landed,grand),grand)
  pure val completed=pay(copied(finalEnds,grand),grand)

  run pendingGrandchildTest = {
    val imported=landed.book.get(grand)
    val shut=closeJoin(finalEnds,owner)
    val sent=attempt(completed)
    val l=sent.batch.cmd.head()
    assert(J::joined(gap.batch) and gap.batch.paid.keys()==Set(0,1) and
      not(gap.book.keys().contains(grand)) and J::tryNow(gap.batch).cmd.length()==1 and
      attempt(gap).batch.cmd==[] and not(closeJoin(later,owner).closed) and
      later.book.get(a).watermark==1 and later.book.get(a).cursor==0 and
      imported.grant==2 and landed.book.get(a).cursor==1 and not(closeJoin(landed,owner).closed) and
      shut.closed and reserve(shut,owner).batch.cmd==[] and
      l.ticket==D::t42 and l.dense and l.scanned==64 and R::agrees(l,sent.batch.root) and
      R::lookup(l,31)==(R::bid(31),1) and R::agrees(sent.batch.prior,R::r0) and attempt(sent)==sent)
  }
  run authorityAndGapTest = {
    val expanded=stop(fork(fork(direct,a,31),a,37),a)
    val premature=endNotice(expanded,a)
    val secondFirst=deliver(premature,a,1)
    val first=deliver(premature,a,0)
    val both=deliver(first,a,1)
    val other=J::key.with("attempt",8)
    assert(closeJoin(completed,Child(a))==completed and closeJoin(completed,Packing(other))==completed and
      reserve(closeJoin(completed,owner),Child(grand)).batch.cmd==[] and
      receiveEnd(gap,a,other,0)==gap and receiveFork(later,later.local.get(a).out[0].with("scope",other))==later and
      fork(later,a,37)==later and secondFirst==premature and deliver(first,a,0)==first and
      both.book.get(a).cursor==2 and both.book.keys().contains([0,1]) and
      endNotice(completed,a)==completed and pay(completed,grand)==completed)
  }
  run tornTransferAndWithheldTest = {
    // Broken split acceptance: dropping the parent's last obligation first
    // leaves zero visible rights and omits both the child's grant and its row.
    val torn=later.with("book",later.book.put(a,later.book.get(a).with("cursor",1)))
    val wrong=attempt(torn).batch.cmd.head()
    // END and row-receipt duplicates can repeat forever while registration
    // is withheld. The successful retry must service the actual missing event.
    val stutter=pay(endNotice(later,a),a)
    assert(wrong.ticket==D::t42 and R::lookup(wrong,31)==R::initial(31) and
      not(R::agrees(wrong,completed.batch.root)) and stutter==later and attempt(stutter)==later)
  }
  run deepAndEmptyTest = {
    val deep=fork(fork(direct,a,31),grand,37)
    val rejected=deliver(deep,grand,0)
    val known=deliver(rejected,a,0)
    val visible=deliver(known,grand,0)
    val zero=endNotice(stop(start,home),home)
    assert(not(deep.book.keys().contains(grand)) and rejected==deep and
      visible.book.keys().contains([0,0,0]) and visible.batch.edges.length()==4 and
      not(closeJoin(visible,owner).closed) and attempt(zero).batch.cmd.length()==1)
  }

  // Adversary orders END(17), registration(31), END(31), row receipt(31).
  // END and row messages from an unknown source are retained for redelivery.
  pure def event(s:S,i:int):S =
    if (i==0) endNotice(s,a) else if (i==1) deliver(s,a,0) else if (i==2) endNotice(s,grand) else pay(s,grand)
  pure def sweep(s:S):S=[0,1,2,3].foldl(s,(u,e)=>event(u,e))
  run allDeliveryOrdersTest = {
    val initial=copied(stop(gap,grand),grand)
    val orders=P::permutations([0,1,2,3])
    assert(orders.size()==24 and orders.forall(xs=>0.to(4).forall(k=>{
      val s=xs.slice(0,k).foldl(initial,(u,e)=>event(u,e))
      val checked=attempt(s)
      val native=s.book.keys().contains(grand)
      val closed=native and s.book.get(a).watermark==1 and s.book.get(grand).watermark==0
      val maySubmit=closed and s.batch.paid.keys().contains(2)
      val finished=attempt(sweep(checked))
      checked.closed==closed and (checked.batch.cmd.length()==1)==maySubmit and
        finished.batch.cmd.length()==1 and R::agrees(finished.batch.cmd.head(),finished.batch.root) and
        finished.batch.cmd.head().dense and R::agrees(finished.batch.prior,R::r0)
    })))
  }
}
