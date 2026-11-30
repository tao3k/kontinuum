// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module metal_receipt_custody {
  import pool_issuer_restart as P from "./pool_issuer_restart"

  type Key = (int,int,int,int)
  type Native = (int,int,int,int,int,int) // queue, slot, epoch, row, mask version, attempt
  type Row = { ticket:P::Ticket, native:Native, status:int, drained:bool }
  type Slot = { ticket:P::Ticket, native:Native, submitted:bool, status:int }
  type Run = { pool:P::Run, book:Key -> Row, slot:Slot, hint:bool, accountedFrom:P::Stamp,
               actor:P::Instance, copied:bool, pinDrops:int }
  pure def key(t:P::Ticket): Key = (t.pool,t.actorId,t.generation,t.serial)
  pure val original=(9,0,41,0,5,1)
  pure val rebound=(9,0,42,0,5,1)
  pure val nextTicket={...P::cold,serial:55,work:10,pages:[]}
  pure val blank:Run={pool:P::initial.with("root",P::initial.root.with("live",Set(P::cold,nextTicket))),book:Map(),
    slot:{ticket:P::cold,native:original,submitted:false,status:0},
    hint:false,accountedFrom:P::emptyProbe,actor:P::old,copied:false,pinDrops:0}

  pure def register(w:Run,t:P::Ticket,n:Native,credit:bool): Run =
    if (not(credit) or not(w.pool.root.live.contains(t)) or w.pool.root.done.contains(t)
        or w.book.keys().contains(key(t))) w
    else {...w,book:w.book.put(key(t),{ticket:t,native:n,status:0,drained:false})}
  pure def matches(w:Run,t:P::Ticket,n:Native): bool =
    w.book.keys().contains(key(t)) and w.book.get(key(t)).ticket==t and w.book.get(key(t)).native==n
  pure def submit(w:Run): Run =
    if (not(w.slot.submitted) and w.slot.status==0 and matches(w,w.slot.ticket,w.slot.native)
        and w.book.get(key(w.slot.ticket)).status==0 and not(w.book.get(key(w.slot.ticket)).drained))
      {...w,slot:w.slot.with("submitted",true)} else w
  pure def gpuExit(w:Run,status:int): Run =
    if (w.slot.submitted and w.slot.status==0 and Set(1,2).contains(status))
      {...w,slot:w.slot.with("status",status)} else w

  // Publish from the retained command, with no dependency on an actor hint.
  pure def capture(w:Run,n:Native): Run = {
    val t=w.slot.ticket
    if (n!=w.slot.native or not(w.slot.submitted) or w.slot.status==0 or not(matches(w,t,n))) w
    else if (w.book.get(key(t)).status!=0) w
    else {...w,book:w.book.set(key(t),w.book.get(key(t)).with("status",w.slot.status))}
  }
  pure def notice(w:Run): Run =
    if (w.book.keys().contains(key(P::cold)) and w.book.get(key(P::cold)).status!=0)
      w.with("hint",true) else w
  pure def drain(w:Run,fifo:P::Stamp): Run = {
    val t=w.slot.ticket
    val n=w.slot.native
    if (fifo!=(n._1,n._3) or not(w.slot.submitted) or not(matches(w,t,n)) or
        w.book.get(key(t)).status==0 or w.book.get(key(t)).drained) w
    else {...w,book:w.book.set(key(t),w.book.get(key(t)).with("drained",true)),
      slot:w.slot.with("submitted",false),pinDrops:w.pinDrops+1}
  }
  pure def reuseSlot(w:Run): Run =
    if (w.slot.submitted or w.pinDrops!=1) w else
      submit(register({...w,slot:{ticket:nextTicket,native:rebound,submitted:false,status:0}},
        nextTicket,rebound,true))

  pure def ready(w:Run,t:P::Ticket): bool =
    w.book.keys().contains(key(t)) and w.book.get(key(t)).ticket==t and
      w.book.get(key(t)).drained and w.book.get(key(t)).status!=0
  pure def scan(w:Run): Set[P::Ticket] =
    w.pool.root.live.union(w.pool.root.done).filter(t=>ready(w,t))
  pure def readCopy(w:Run): Run =
    {...w,copied:scan(w).contains(P::cold),actor:w.pool.root.active,accountedFrom:w.pool.root.stamp}
  pure def post(w:Run): Run =
    if (not(w.copied) or w.actor!=w.pool.root.active) w
    else {...w,pool:P::close(w.pool,P::cold,true,w.accountedFrom,0)}

  pure def restart(w:Run): Run =
    {...w,pool:P::replace(w.pool,P::old,w.pool.root.stamp,71,0),hint:false,copied:false}

  pure def removeRecord(w:Run,t:P::Ticket): Run = {
    val keep=w.book.keys().exclude(Set(key(t)))
    {...w,book:keep.mapBy(k=>w.book.get(k))}
  }
  // The native collector reads the actual committed root (ack may be lost).
  pure def collect(w:Run,t:P::Ticket): Run =
    if (ready(w,t) and w.pool.root.done.contains(t) and not(w.pool.root.live.contains(t)))
      removeRecord(w,t) else w

  pure def beforeNotice(status:int): Run =
    capture(gpuExit(submit(register(blank,P::cold,original,true)),status),original)
  pure def cut(status:int): Run = notice(beforeNotice(status))
  pure def recover(w:Run): Run = {
    val native=drain(w,(9,41))
    collect(post(readCopy(native)),P::cold)
  }

  pure def safe(w:Run,status:int): bool = all {
    P::safe(w.pool), w.pinDrops<=1,
    w.pool.root.live.contains(P::cold) implies
      (w.book.keys().contains(key(P::cold)) and w.book.get(key(P::cold)).status==status),
    (w.pool.returns==1) implies w.pinDrops==1,
    not(w.book.keys().contains(key(P::cold))) implies
      (w.pool.root.done.contains(P::cold) and w.pinDrops==1),
  }
  pure def finished(w:Run,status:int): bool = all {
    safe(w,status),w.pool.returns==1,w.pool.root.slots==3,
    w.pool.root.free==[(51,5),(52,10)],not(w.book.keys().contains(key(P::cold))),
  }
  pure def step(w:Run,e:int): Run =
    if (e==0) restart(w)
    else if (e==1) drain(w,(9,41))
    else if (e==2) reuseSlot(w)
    else if (e==3) readCopy(w)
    else if (e==4) post(w)
    else collect(w,P::cold)
  pure def afterOrder(xs:List[int],status:int): Run = xs.foldl(cut(status),(w,e)=>step(w,e))
  pure def precedes(xs:List[int],a:int,b:int): bool =
    xs.indices().exists(i=>xs[i]==a and xs.indices().exists(j=>j>i and xs[j]==b))

  run everyReceiptOrderTest = {
    val orders=P::permutations([0,1,2,3,4,5]).filter(xs=>precedes(xs,1,2) and precedes(xs,3,4))
    assert(orders.size()==180 and orders.forall(xs=>Set(1,2).forall(status=>{
      val last=afterOrder(xs,status)
      0.to(6).forall(i=>safe(afterOrder(xs.slice(0,i),status),status)) and
        finished(recover(last),status)
    })))
  }
  run restartDropsOnlyHintTest = assert(Set(1,2).forall(status=>{
    val old=cut(status)
    val fresh=restart(old)
    val archived=reuseSlot(drain(fresh,(9,41)))
    val read=readCopy(archived)
    val booked=post(read)
    val deleted=collect(booked,P::cold)
    old.hint and not(fresh.hint) and not(readCopy(fresh).copied) and fresh.book==old.book and
      archived.slot.native==rebound and archived.book.get(key(P::cold)).native==original and
      archived.book.get(key(P::cold)).status==status and read.copied and
      read.book==archived.book and collect(read,P::cold)==read and
      post(booked).pool.returns==1 and finished(deleted,status) and
      post(deleted).pool.returns==1 and not(readCopy(deleted).copied) and
      register(deleted,P::cold,original,true)==deleted
  }))
  run nativeIdentityAndCreditTest = {
    val pending=gpuExit(submit(register(blank,P::cold,original,true)),2)
    val logged=capture(pending,original)
    val wrongRow=(9,0,41,1,5,1)
    val wrongEpoch=(9,0,40,0,5,1)
    val wrongMask=(9,0,41,0,6,1)
    val wrongAttempt=(9,0,41,0,5,2)
    val forged=P::cold.with("pages",[(51,5),(52,9)])
    assert(not(submit(register(blank,P::cold,original,false)).slot.submitted) and
      submit(drain(logged,(9,41)))==drain(logged,(9,41)) and
      not(notice(pending).hint) and drain(pending,(9,41))==pending and
      capture(pending,wrongRow)==pending and capture(pending,wrongEpoch)==pending and
      capture(pending,wrongMask)==pending and capture(pending,wrongAttempt)==pending and
      capture(pending,(8,0,41,0,5,1))==pending and
      capture(gpuExit(logged,1),original)==logged and drain(logged,(9,40))==logged and
      not(ready(drain(logged,(9,41)),forged)))
  }
  run beforeCaptureCrashTest = assert(Set(1,2).forall(status=>{
    val pending=gpuExit(submit(register(blank,P::cold,original,true)),status)
    val replacement=restart(pending)
    val recorded=capture(replacement,original)
    not(notice(pending).hint) and not(replacement.hint) and
      not(ready(replacement,P::cold)) and drain(replacement,(9,41))==replacement and
      not(recorded.hint) and finished(recover(recorded),status)
  }))
  run lostAckAndReusedPagesTest = {
    val booked=post(readCopy(drain(cut(1),(9,41))))
    val fresh=restart(booked)
    val deleted=collect(fresh,P::cold)
    val hot={...P::cold,serial:6,generation:4,work:10,pages:deleted.pool.root.free}
    val newRoot={...deleted.pool.root,stamp:(6,54),live:deleted.pool.root.live.union(Set(hot)),free:[],slots:2}
    val reused={...deleted,pool:deleted.pool.with("root",newRoot)}
    val late=P::close(reused.pool,P::cold,true,newRoot.stamp,0)
    assert(not(booked.pool.ack) and scan(fresh).contains(P::cold) and finished(deleted,1) and
      late.root==newRoot and late.returns==1 and collect(reused,hot)==reused)
  }
  run unsafeCustodyTest = {
    val delivered=cut(1)
    val volatileOnly=restart(removeRecord(delivered,P::cold))
    val readyOld=drain(delivered,(9,41))
    val destructive=restart(removeRecord(readCopy(readyOld),P::cold))
    val slotOnly=reuseSlot(readyOld)
    assert(not(safe(volatileOnly,1)) and recover(volatileOnly).pool.returns==0 and
      not(safe(destructive,1)) and recover(destructive).pool.returns==0 and
      slotOnly.slot.native!=original and slotOnly.slot.status==0 and ready(slotOnly,P::cold) and
      not(safe(removeRecord(readyOld,P::cold),1)))
  }
}
