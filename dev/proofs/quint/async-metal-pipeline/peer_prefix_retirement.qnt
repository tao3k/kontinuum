// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module peer_prefix_retirement {
  import selected_decode as D from "./selected_decode"
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import token_piece_wave as P from "./token_piece_wave"
  import causal_chunk as C from "./causal_chunk"
  import structured_writer as W from "./structured_writer"
  import terminal_post as T from "./terminal_post"

  type Link = {parent:D::Ticket,child:D::Ticket,wait:R::Key,allocation:int}
  type Signal = Pending | Success | Fault
  type Mail = {key:Link,first:D::Payload}
  type Child = {key:Link,parentId:int,token:int,post:R::Key,kv:List[int]}
  type S = {owner:D::Landing,link:Link,first:List[D::Payload],mail:List[Mail],result:List[Child],
            rootGpu:Signal,childGpu:Signal,rootStatus:Signal,childStatus:Signal,
            pins:Set[D::Ticket],released:List[D::Ticket],writers:int->W::Writer,peerState:List[C::Memory],
            rootOffer:List[D::Payload],childOffer:List[(Signal,List[Child])]}
  pure val initialBatch=P::prepare(D::readyPeer,B::both)
  pure def blank(b:B::S): S = {
    val t=(b.instance,0,b.nextEpoch)
    {owner:{batch:b,origin:[],parent:-1,kv:[]},link:{parent:t,child:(b.instance,1,b.nextEpoch+1),wait:D::key,allocation:b.nextEpoch},
      first:[],mail:[],result:[],rootGpu:Pending,childGpu:Pending,rootStatus:Pending,childStatus:Pending,
      pins:Set(),released:[],writers:Map(),peerState:[],rootOffer:[],childOffer:[]}
  }
  pure def withBatch(s:S,b:B::S): S = s.with("owner",s.owner.with("batch",b))
  // Admission has reserved slots, COW destinations, branch credit and host
  // service. If root commit succeeds alone, return its real ticket for the
  // ordinary host-driven continuation. Never wait on an unsubmitted child.
  pure def enqueue(b:B::S,rootAccepted:bool,childAccepted:bool): S = {
    val s=blank(b)
    if (not(rootAccepted) or b.fifo!=[] or b.rows.get(B::a).phase!=B::Ready or
        B::binding(b.rows.get(B::a),B::a)!=s.link.wait) s else {
      val root=B::issuePackedAt(b,[B::b,B::a],false,0)
      if (root.fifo==[]) s else {
        val accepted=withBatch(s,root).with("pins",Set(s.link.parent))
        if (not(childAccepted)) accepted else {
          val extra:B::Command={instance:b.instance,slot:1,epoch:root.nextEpoch,work:B::FeedbackChild(s.link.parent),
            prefill:false,signaled:false,entry:[],packed:[],outputs:[],producer:[],scratch:[]}
          withBatch(accepted,{...root,fifo:root.fifo.append(extra),nextEpoch:root.nextEpoch+1})
            .with("pins",Set(s.link.parent,s.link.child))
        }
      }
    }
  }
  pure val admitted=enqueue(initialBatch,true,true)
  // A second legal greedy fixture selects 2 for B, leaving its array open.
  // The root and serial paths read the same hidden-dependent preference.
  pure def rootData(t:D::Ticket): D::Payload = {
    val first=D::firstPhase(t,193)
    val hp=D::phase(D::base,[D::peer,D::root]).out[0].h
    val b=D::rankFirst(initialBatch.rows.get(B::b).mask.head().allowed,D::scoreChoice(hp+1))
    first.with("heads",[b,first.heads[1]])
  }
  pure def gpuRoot(s:S,ok:bool,frameStored:bool): S = {
    if (s.rootGpu!=Pending or not(s.pins.contains(s.link.parent))) s else {
      val v=rootData(s.link.parent)
      {...s,rootGpu:if (ok) Success else Fault,first:[v],
        mail:if (frameStored and s.pins.contains(s.link.child)) [{key:s.link,first:v}] else []}
    }
  }
  // Same-queue visibility and bounded, initialized storage are provider
  // obligations. A fully written mailbox can precede a late root fault.
  // Even then the child only writes its own reserved scratch.
  pure def completeFrame(p:D::Payload): bool =
    p.next==[] and p.heads.length()==2 and D::book.edges.keys().contains(p.heads[1]) and
      Set(0,1).forall(l=>0.to(12).forall(i=>p.mem.keys().contains(C::addr(C::table,l,C::cell(41,i)))))
  pure def gpuChild(s:S,ok:bool): S = {
    if (s.rootGpu==Pending or s.childGpu!=Pending or not(s.pins.contains(s.link.child))) s else {
      val got=if (s.mail==[] or s.mail.head().key!=s.link or s.mail.head().first.submission!=s.link.parent or
          not(completeFrame(s.mail.head().first))) [] else {
        val v=D::feedback(s.mail.head().first,D::book)
        if (v.next==[]) [] else {
          val f=v.next.head()
          [{key:s.link,parentId:f.parent,token:f.id,post:f.edge.after,kv:D::selectedPrefix(v.mem,2)}]
        }
      }
      {...s,childGpu:if (ok) Success else Fault,result:got}
    }
  }
  // Notices may arrive in reverse order. Their identity and the original
  // command's status qualify the fence. A younger fence stays in the FIFO.
  pure def notice(s:S,t:D::Ticket): S = {
    val b=s.owner.batch
    if (not(s.pins.contains(t))) s
    else if (t==s.link.parent and s.rootGpu!=Pending and s.rootStatus==Pending) {
      val words=if (s.rootGpu==Success) s.first.head().heads else []
      withBatch(s,B::returnPayload(b,t,words)).with("rootStatus",s.rootGpu)
    } else if (t==s.link.child and s.childGpu!=Pending and s.childStatus==Pending) {
      val cmds=b.fifo.foldl([], (xs,c)=>xs.append(if (B::commandKey(c)==t and c.work==B::FeedbackChild(s.link.parent))
        c.with("signaled",true) else c))
      withBatch(s,b.with("fifo",cmds)).with("childStatus",s.childGpu)
    } else s
  }
  pure def release(s:S,t:D::Ticket): S =
    {...s,pins:s.pins.exclude(Set(t)),released:s.released.append(t)}
  // Logical projection of the pages visible to B. This does not charge a
  // physical KV copy. A native state handle must preserve these exact words.
  pure def peerView(mem:C::Memory): C::Memory =
    [0,1].foldl(Map(),(m,l)=>range(0,23).foldl(m,(u,p)=>{
      val addr=C::addr(C::table,l,C::cell(52,p))
      u.put(addr,mem.get(addr))
    }))
  pure def reapRoot(s:S): S = {
    val b=s.owner.batch
    if (s.rootStatus==Pending or b.fifo==[] or B::commandKey(b.fifo.head())!=s.link.parent) s else {
      val receipts=B::retireWithReceipt(b)
      if (receipts==[]) s else {
        val delivered=withBatch(s,receipts.head()._2)
        val bRow=delivered.owner.batch.rows.get(B::b)
        val owned=s.rootStatus==Success and bRow.phase==B::Review and
          bRow.origin==[R::sourceAt(s.link.parent,0,B::binding(initialBatch.rows.get(B::b),B::b))]
        release({...delivered,first:[],rootOffer:if (s.rootStatus==Success) s.first else [],
          peerState:if (owned) [peerView(s.first.head().mem)] else []},s.link.parent)
      }
    }
  }
  pure def adoptRootA(s:S): S = {
    val a=s.owner.batch.rows.get(B::a)
    val sameWait=a.phase==B::Review and B::binding(a,B::a)==s.link.wait and
      a.origin==[R::sourceAt(s.link.parent,1,s.link.wait)] and R::samePlan(a.ctx,s.owner.batch.activePlan)
    if (s.rootOffer==[]) s else {
      val cleared=s.with("rootOffer",[])
      if (not(sameWait)) cleared else {
        val p=s.rootOffer.head()
        if (p.submission!=s.link.parent or p.heads.length()!=2) cleared else {
          val landed=D::landFirst(s.owner.batch,s.link.parent,p)
          if (landed.origin==[]) withBatch(cleared,landed.batch) else cleared.with("owner",landed)
        }
      }
    }
  }
  pure def reapChild(s:S): S = {
    val b=s.owner.batch
    if (b.fifo==[] or B::commandKey(b.fifo.head())!=s.link.child or
        b.fifo.head().work!=B::FeedbackChild(s.link.parent) or s.childStatus==Pending) s else {
      val receipts=B::retireWithReceipt(b)
      if (receipts==[]) s else
        release(withBatch(s,receipts.head()._2),s.link.child).with("mail",[]).with("result",[])
          .with("childOffer",[(s.childStatus,s.result)])
    }
  }
  // Each actor gets bounded, separately reserved result storage. A slow A
  // cannot hold either FIFO slot once its completion has been transferred.
  pure def adoptChildA(s:S): S = {
    val owner=s.owner
    val b=owner.batch
    if (s.rootOffer!=[] or s.childOffer==[]) s else {
      val out=s.with("childOffer",[])
      val reply=s.childOffer.head()
      val a=b.rows.get(B::a)
      val active=owner.origin==[R::sourceAt(s.link.parent,1,s.link.wait)] and a.phase==B::NeedMask and
        a.held and a.staging.length()==1 and a.staging[0].value==owner.parent and
        B::binding(a,B::a)==D::after(s.link.wait,P::post(s.link.wait,owner.parent)) and R::samePlan(a.ctx,b.activePlan)
      if (s.rootStatus!=Success or not(active)) out
        else if (reply._1==Fault) out.with("owner",D::revoke(out.owner))
        else if (reply._2==[]) out
        else {
          val f=reply._2.head()
          if (f.key!=s.link or f.parentId!=owner.parent or B::binding(a,B::a)!=f.post) out else {
            val source=R::sourceAt(s.link.child,0,f.post)
            val checked=P::take(B::updateRow(out.owner.batch,B::a,B::candidate(a,source,f.token)),B::a)
            if (checked.rows.get(B::a).committed!=2) out else
              {...out,owner:{batch:checked,origin:[],parent:-1,kv:f.kv}}
          }
        }
    }
  }
  pure def flushB(s:S): S = {
    val r=s.owner.batch.rows.get(B::b)
    if (r.phase!=B::Review) s else {
      val b=P::take(s.owner.batch,B::b)
      if (b.rows.get(B::b).outbox==[]) withBatch(s,b) else {
        val w=if (s.writers.keys().contains(B::b)) W::nextCutWith({batch:b,writers:s.writers},B::b,P::frame)
              else {batch:b,writers:Map(B::b->W::attachWith(b,B::b,1,11,P::frame))}
        val done=P::flush(w,B::b)
        withBatch(s,done.batch).with("writers",done.writers)
      }
    }
  }
  pure def revokeA(s:S): S = s.with("owner",D::revoke(s.owner))
  pure def rootFirst(s:S): S = adoptRootA(flushB(reapRoot(notice(s,s.link.parent))))
  pure def finishChild(s:S): S = adoptChildA(reapChild(notice(s,s.link.child)))
  pure def drained(s:S): bool =
    s.pins==Set() and s.first==[] and s.mail==[] and s.result==[] and s.rootOffer==[] and s.childOffer==[] and
      s.released==[s.link.parent,s.link.child] and s.owner.batch.fifo==[]
  run prefixFaultTest = assert(Set(false,true).forall(rootOk=>Set(false,true).forall(childOk=>
    Set(false,true).forall(wrote=>{
      val start=gpuRoot(admitted,rootOk,wrote)
      val early=rootFirst(start)
      val end=finishChild(gpuChild(early,childOk))
      val both=gpuChild(start,childOk)
      val young=notice(both,both.link.child)
      val reverse=adoptChildA(reapChild(rootFirst(young)))
      val ok=rootOk and childOk and wrote
      and {
        start.owner.batch.rows.get(B::b).sent==0,early.owner.batch.rows.get(B::b).sent==(if (rootOk) 2 else 0),
        early.pins==Set(early.link.child),B::freeSlot(early.owner.batch,0),not(B::freeSlot(early.owner.batch,1)),
        reapChild(young)==young,drained(end),end==reverse,finishChild(end)==end and reapRoot(end)==end,
        end.owner.batch.rows.get(B::a).committed==(if (ok) 2 else 0),
        not(ok) or end.owner.kv==D::selectedPrefix(D::device(end.link.parent,D::book,193).mem,2),
        rootOk or (end.writers.keys()==Set() and end.owner.kv==[]),
        rootOk or not(wrote) or both.result.length()==1,
        end.writers==early.writers,
      }
    }))))
  run prefixAdmissionTest = {
    val partial=enqueue(initialBatch,true,false)
    val finished=rootFirst(gpuRoot(partial,true,false))
    val denied=enqueue(initialBatch,false,true)
    val busy=enqueue(admitted.owner.batch,true,true)
    val early=rootFirst(gpuRoot(admitted,true,true))
    val cancelled=finishChild(gpuChild(revokeA(early),true))
    val wrong=early.link.with("allocation",early.link.allocation+1)
    val stale=early.with("mail",[early.mail.head().with("key",wrong)])
    val missed=finishChild(gpuChild(stale,true))
    assert(and {
      denied.pins==Set() and denied.owner.batch==initialBatch,busy.pins==Set() and busy.owner.batch==admitted.owner.batch,
      partial.owner.batch.fifo.length()==1,finished.pins==Set() and finished.released==[partial.link.parent],
      finished.owner.parent==193 and finished.owner.batch.rows.get(B::b).sent==2,
      drained(cancelled),cancelled.owner.batch.rows.get(B::a).committed==0 and cancelled.owner.kv==[],
      cancelled.writers==early.writers,drained(missed) and missed.owner.kv==early.owner.kv,
      notice(early,early.link.parent)==early,notice(early,(1,1,early.link.child._3+2))==early,
    })
  }

  // Only the owner can reserve a new position. A missing physical page
  // leaves the ordinary row unsubmitted, preserving its input and mask.
  pure def offerPeer(s:S,pages:C::Tables,pos:int): S =
    if (pages.get(52).length()<=pos/8 or s.peerState==[]) s else
      withBatch(s,B::issuePackedAt(P::prepare(s.owner.batch,Set(B::b)),[B::b],false,0))
  pure def runPeer(s:S,pages:C::Tables,pos:int,input:int): S = {
    val b=s.owner.batch
    val cmd=b.fifo[b.fifo.length()-1]
    val step=[0,1].foldl({mem:s.peerState.head(),out:[D::row(52,pos,input)]},
      (acc,l)=>C::layer(pages,l,acc.out,[0],Set(0),acc.mem))
    val k=cmd.packed.head().key
    val pref=if (k.lr==3) (if (step.out.head().h%2==0) 193 else 67) else (if (k.lr==1) 4 else 3)
    val t=D::rankFirst(cmd.packed.head().allowed,pref)
    withBatch(s,B::returnPayload(b,B::commandKey(cmd),[t])).with("peerState",[step.mem])
  }
  run prefixNextCutTest = {
    val root=flushB(reapRoot(notice(gpuRoot(admitted,true,true),admitted.link.parent)))
    val b3=offerPeer(root,C::table,23)
    val younger=B::commandKey(b3.owner.batch.fifo[1])
    val finished=runPeer(gpuChild(b3,true),C::table,23,2)
    val headDone=reapChild(notice(finished,finished.link.child))
    val third=flushB(withBatch(headDone,B::retire(headDone.owner.batch)))
    val token=third.owner.batch.rows.get(B::b).staging.head().value
    val pages=C::table.set(52,[0,2,3,4])
    val b4=offerPeer(third,pages,24)
    val computed=runPeer(b4,pages,24,token)
    val fourth=flushB(withBatch(computed,B::retire(computed.owner.batch)))
    val logical=C::serial([D::pre,D::peer,D::row(52,23,2),D::row(52,24,token)])
    val refThird=if (logical.out[2].h%2==0) 193 else 67
    val refFourth=if (refThird==67) 4 else 3
    val last=fourth.owner.batch.rows.get(B::b)
    assert(and {
      root.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
      b3.childGpu==Pending and b3.pins==Set(b3.link.child),younger._2==b3.link.parent._2 and younger!=b3.link.parent,
      notice(b3,b3.link.parent)==b3, B::retire(finished.owner.batch)==finished.owner.batch,
      headDone.owner.batch.fifo.length()==1 and headDone.owner.batch.rows.get(B::a).committed==0,
      fourth.rootOffer.length()==1 and fourth.childOffer.length()==1,
      adoptChildA(fourth)==fourth and adoptChildA(adoptRootA(fourth)).owner.batch.rows.get(B::a).committed==2,
      offerPeer(third,C::table,24)==third,token==refThird and last.lastWrite[1].value==refFourth,
      last.sent==4 and fourth.owner.batch.fifo==[],
      fourth.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10],
      0.to(24).forall(p=>Set(0,1).forall(l=>fourth.peerState.head().get(C::addr(pages,l,C::cell(52,p)))==
        logical.mem.get(C::key(l,C::cell(52,p))))),
    })
  }
  run prefixEarlyWriteTest = {
    val written=gpuRoot(admitted,false,true)
    val illegitimate=flushB(withBatch(written,D::receive(written.owner.batch,written.link.parent,written.first.head())))
    val actual=rootFirst(written)
    assert(illegitimate.writers.get(B::b).accepted.length()==11 and actual.writers.keys()==Set() and
      finishChild(gpuChild(actual,true)).owner.kv==[])
  }
  // All orders of two genuine notices, A's actor turn and cancellation
  // after device completion. The FIFO drainer runs on notices. A delayed
  // actor consumes retained receipts independently of the original slots.
  run prefixOrderTest = {
    val start=gpuChild(gpuRoot(admitted,true,true),true)
    val orders=C::orders(4)
    assert(orders.size()==24 and orders.forall(order=>{
      val raced=order.foldl(start,(s,i)=>
        if (i==0 or i==1) reapChild(reapRoot(notice(s,if (i==0) s.link.parent else s.link.child)))
        else if (i==2) adoptChildA(adoptRootA(s)) else revokeA(s))
      val end=flushB(adoptChildA(adoptRootA(raced)))
      val won=order==[0,1,2,3] or order==[1,0,2,3]
      and { drained(end),end.owner.batch.rows.get(B::b).sent==2,
        end.owner.batch.rows.get(B::a).committed==(if (won) 2 else 0),
        if (won) end.owner.kv==D::selectedPrefix(D::device(end.link.parent,D::book,193).mem,2) else end.owner.kv==[],
      }
    }))
  }
  run prefixTornMailboxTest = {
    val full=gpuRoot(admitted,false,true)
    val msg=full.mail.head()
    val f=msg.first
    val malformed=Set(f.with("heads",[2]),f.with("heads",[2,255]),f.with("mem",Map()))
    val wrong=gpuRoot(admitted,true,true)
    val swapped=wrong.with("mail",[msg.with("first",f.with("heads",[2,1]))])
    val late=finishChild(gpuChild(rootFirst(swapped),true))
    assert(malformed.forall(bad=>{
      val child=gpuChild(full.with("mail",[msg.with("first",bad)]),true)
      val end=finishChild(rootFirst(child))
      child.result==[] and drained(end) and end.writers.keys()==Set() and end.owner.kv==[]
    }) and drained(late) and late.owner.batch.rows.get(B::a).committed==0 and
      late.owner.parent==193 and late.owner.batch.rows.get(B::b).sent==2)
  }
  run prefixBackpressureTest = {
    val full=T::fullPost(2)
    val blockedProducer=T::post(full,B::a)
    val start=gpuRoot(admitted,true,true)
    val retired=reapRoot(notice(start,start.link.parent))
    val owner=P::take(retired.owner.batch,B::b)
    val w=W::attachWith(owner,B::b,1,11,P::frame)
    val blocked=W::service({batch:owner,writers:Map(B::b->w)},B::b,W::Blocked)
    val waiting=withBatch(retired,blocked.batch).with("writers",blocked.writers)
    val end=adoptChildA(adoptRootA(reapChild(notice(gpuChild(waiting,true),waiting.link.child))))
    val resumed=P::flush({batch:end.owner.batch,writers:end.writers},B::b)
    assert(and {
      blockedProducer.waiting==[B::a] and T::post(blockedProducer,B::b)==blockedProducer,
      drained(end) and end.owner.batch.rows.get(B::a).committed==2,
      end.owner.batch.rows.get(B::b).committed==2 and end.owner.batch.rows.get(B::b).sent==0,
      end.writers.get(B::b).accepted==[] and offerPeer(end,C::table,23).owner.batch.fifo==[],
      resumed.batch.rows.get(B::b).sent==2 and resumed.writers.get(B::b).accepted==w.bytes,
    })
  }
  run prefixReboundOwnerTest = {
    // Rebind A's numeric row after root retirement, before either receipt
    // reaches its actor. Both old GPU leases must still drain. The fresh
    // incarnation already owns a distinct state image.
    val s=reapRoot(notice(gpuRoot(admitted,true,true),admitted.link.parent))
    val a=s.owner.batch.rows.get(B::a)
    val fresh=B::emptyRow(a.ctx.with("incarnation",a.ctx.incarnation+1))
    val newKv=D::selectedPrefix(D::device(s.link.parent,D::book,1).mem,2)
    val rebound=s.with("owner",{batch:B::updateRow(s.owner.batch,B::a,fresh),origin:[],parent:-1,kv:newKv})
    val drainedGpu=reapChild(notice(gpuChild(rebound,true),s.link.child))
    val end=flushB(adoptChildA(adoptRootA(drainedGpu)))
    val existing=s.with("owner",s.owner.with("kv",newKv))
    val wrong=existing.with("rootOffer",[s.rootOffer.head().with("heads",[2,1])])
    assert(adoptRootA(wrong).owner==existing.owner and drained(end) and end.owner.kv==newKv and end.owner.batch.rows.get(B::a)==fresh and
      end.owner.batch.rows.get(B::b).sent==2)
  }
  // The child borrows the selected GPU ID and one page-table word at
  // parent ordinal one. Same-queue GPU writes after the child are ordered.
  // Eager host repacking can race a page-table read even on that queue.
  pure def childWithPage(first:D::Payload,block:int): C::State = {
    val row=D::row(41,13,first.heads[1])
    [0,1].foldl({mem:first.mem,out:[row]},(s,l)=>{
      val r=s.out.head()
      val m=s.mem.put(C::addr(C::table,l,r.cell),C::project(l,r))
      val kv=C::prefix(r,l,m,(layer,c)=>if (c.pos>=8 and c.pos<13) (layer,block,c.pos%8) else C::addr(C::table,layer,c))
      {mem:m,out:[C::finish(r,kv)]}
    })
  }
  pure def pageForChild(width:int,saved:bool): int =
    if (width<2 or saved) 1 else 2
  run prefixBorrowTest = {
    val first=rootData(admitted.link.parent)
    val oracle=D::phase(first.mem,[D::row(41,13,first.heads[1])])
    assert(and {
      childWithPage(first,pageForChild(1,false))==oracle,
      childWithPage(first,pageForChild(2,true))==oracle,
      D::selectedPrefix(childWithPage(first,pageForChild(2,false)).mem,2)!=D::selectedPrefix(oracle.mem,2),
    })
  }
}
