// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module gerbil_actor_wave {
  import head_routes as H from "./head_routes"
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import lineage_attention as L from "./lineage_attention"

  // One local actor wait. Receipt target (fresh async Completion or actor
  // inbox), program wait, and physical GPU result have distinct identities.
  type Wait = { actor: int, program: int, generation: int, cut: int, waitId: int, tag: int, binding: R::Key }
  type Reply = { dest: int, protocol: int, seqno: int, cell: int, wait: Wait, origin: R::Origin }
  type Cell = Vacant | Posting | Published | Abandoned
  type Phase = Parked | Claimed | Applied | Revoked
  type Captured = { prompt: int, mark: int, handler: int }
  type World = { batch: B::S, wait: Wait, replyCell: int, cell: Cell, direct: List[Reply], inbox: List[Reply], grant: List[Reply],
                 saved: Captured, phase: Phase, cancelFlag: bool, consumed: int, contextOnEntry: List[Captured] }
  pure val branchActor = 22
  pure val workerActor = 33
  pure val target = 45
  pure val protocol = 6
  pure val requestSeq = 12
  pure def park(s: B::S, captured: Captured, barrierBetween: bool): List[World] = {
    val w = { actor: branchActor, program: 3, generation: 1, cut: 2, waitId: 7, tag: 18,
              binding: B::binding(s.rows.get(B::b),B::b) }
    if (captured.prompt != w.tag or barrierBetween) [] else
      [{ batch: s, wait: w, replyCell: target, saved: captured, cell: Vacant, direct: [], inbox: [], grant: [], phase: Parked,
         cancelFlag: false, consumed: 0, contextOnEntry: [] }]
  }
  pure def forRow(s: World): Reply = {
    dest: s.wait.actor, protocol: protocol, seqno: requestSeq, cell: s.replyCell,
    wait: s.wait, origin: s.batch.rows.get(B::b).origin.head()
  }
  // Local actor-call-async uses a fresh DirectReplyPeer/Completion.
  // Only one producer wins EMPTY -> POSTING. Release publication makes
  // the payload observable. An in-progress publication may outlive revoke.
  pure def post(s: World, r: Reply): World =
    if (r.cell == s.replyCell and s.cell == Vacant) { ...s, cell: Posting, direct: [r] } else s
  pure def publish(s: World): World = if (s.cell == Posting) s.with("cell",Published) else s
  pure def mail(s: World,r: Reply): World =
    if (r.dest == s.wait.actor and s.inbox.length() < 2) s.with("inbox",s.inbox.append(r)) else s
  pure def authentic(s: World,r: Reply): bool = {
    val b = s.batch.rows.get(B::b)
    r.dest == s.wait.actor and r.protocol == protocol and r.wait == s.wait and
      B::currentResult(s.batch,B::b) and B::binding(b,B::b) == s.wait.binding and
      b.phase == B::Checking and b.origin == [r.origin]
  }
  pure def claim(s: World, caller: int, r: Reply): World =
    if (caller != branchActor or s.phase != Parked or s.cancelFlag or not(authentic(s,r))) s
    else { ...s, phase: Claimed, grant: [r] }
  pure def directTurn(s: World, caller: int): World =
    if (s.cell == Published) claim(s,caller,s.direct.head()) else s
  // Select by envelope protocol/reply sequence. A consumed obsolete envelope
  // never consumes the branch permit. Other protocols remain in the inbox.
  pure def mailboxTurn(s: World, caller: int): World = {
    val matches = s.inbox.indices().filter(i => s.inbox[i].protocol == protocol and s.inbox[i].seqno == requestSeq)
    if (caller != branchActor or matches == Set()) s else {
      val ix = if (matches.contains(0)) 0 else 1
      val r = s.inbox[ix]
      val rest = s.inbox.slice(0,ix).concat(s.inbox.slice(ix+1,s.inbox.length()))
      claim(s.with("inbox",rest),caller,r)
    }
  }
  pure def cancelRequest(s: World): World = s.with("cancelFlag",true)
  // Cancellation/timeout is an owner event. Timeout can abandon only Vacant.
  // If the reply CAS already won, the result can still be posted and ignored.
  pure def revoke(s: World, caller: int): World =
    if (caller == branchActor and (s.phase == Parked or s.phase == Claimed))
      { ...s, phase: Revoked, cell: if (s.cell == Vacant) Abandoned else s.cell }
    else s
  // One serialized owner segment: consume a still-live one-shot, reenter the
  // captured context and seal a valid cut. A later suspension needs a fresh
  // wait. This successful path has no intervening user effect or exception.
  pure def enterWith(s: World, caller: int, review: (B::Row,int) => B::ReviewData): World =
    if (caller != branchActor or s.phase != Claimed or s.cancelFlag) s
    else if (not(authentic(s,s.grant.head())) or s.batch.rows.get(B::b).result.length()!=1) s else {
      val r = s.batch.rows.get(B::b)
      val token = r.result.head().value
      val data = review(r,token)
      val checked = B::deliverReview(s.batch,B::b,[s.grant.head().origin],token,data.successor,data.bytes,data.canSeal)
      { ...s, phase: Applied, batch: B::accept(checked,B::b), consumed: s.consumed+1, contextOnEntry: [s.saved] }
    }
  pure def enter(s: World, caller: int): World = enterWith(s,caller,(r,t)=>
    {successor:[(r.cursor+1)%2],bytes:B::samplePiece(B::b,r.pieces+1,t).bytes,canSeal:true})
  pure val branchContext = { prompt: 18, mark: 90, handler: 54 }
  pure def begin(s: B::S): World = park(s,branchContext,false).head()
  pure val armed = B::issuePacked(B::ready2,[B::b,B::a],false)
  pure val retained = B::retire(B::signal(armed,armed.fifo.head().epoch))
  pure val start = begin(B::startCheck(retained,B::b))
  pure val reply = forRow(start)
  pure val expected = B::accept(B::checked(retained,B::b),B::b)
  pure def safe(s: World): bool = and {
    B::safe(s.batch), s.consumed == (if (s.phase == Applied) 1 else 0),
    s.batch == (if (s.phase == Applied) expected else start.batch),
    s.batch.rows.get(B::a) == start.batch.rows.get(B::a),
    s.contextOnEntry == (if (s.phase == Applied) [branchContext] else []),
    if (s.phase == Revoked or s.cancelFlag) enter(s,branchActor) == s else true,
  }
  pure def events(s: World): Set[World] = {
    // The closure folds enqueue and one owner receive into a single route.
    // The transport test splits these actions and supplies stale envelopes.
    val mailbox = mailboxTurn(mail(s,reply),branchActor)
    Set(post(s,reply),publish(s),directTurn(s,branchActor),mailbox,enter(s,branchActor),
        cancelRequest(s),revoke(s,branchActor)).exclude(Set(s))
  }
  run actorRacesTest = {
    val domain = 1.to(9).fold((Set(start),Set(start)),(acc,_) => {
      val layer = acc._2.fold(Set(),(rs,s) => rs.union(events(s))).exclude(acc._1)
      (acc._1.union(layer),layer)
    })._1
    assert(and {
      domain.forall(s => safe(s) and events(s).subseteq(domain)),
      domain.exists(s => s.cell == Published and s.phase == Revoked and s.consumed == 0),
      domain.exists(s => s.cell == Published and s.phase == Applied),
      domain.forall(s => enter(s,workerActor) == s and directTurn(s,workerActor) == s),
    })
  }
  run actorTransportTest = {
    val old = reply.with("wait",reply.wait.with("waitId",6))
    val bad = Set(old,reply.with("origin",reply.origin.with("ordinal",1)),
                  reply.with("origin",reply.origin.with("ticket",(1,0,1+reply.origin.ticket._3))),
                  reply.with("wait",reply.wait.with("generation",2)),
                  reply.with("wait",reply.wait.with("cut",1)), reply.with("wait",reply.wait.with("tag",19)),
                  reply.with("wait",reply.wait.with("program",4)),
                  reply.with("wait",reply.wait.with("binding",reply.wait.binding.with("ctx",reply.wait.binding.ctx.with("incarnation",2)))),
                  reply.with("wait",reply.wait.with("binding",reply.wait.binding.with("attempt",99))),
                  reply.with("wait",reply.wait.with("actor",workerActor)))
    val other = reply.with("protocol",protocol+1)
    val received = mailboxTurn(mail(mail(start,other),reply),branchActor)
    val inPost = post(start,reply)
    val late = publish(revoke(inPost,branchActor))
    val duplicate = directTurn(publish(post(received,reply)),branchActor)
    val finish = enter(duplicate,branchActor)
    val newWait = { ...start, replyCell: target+1, wait: start.wait.with("waitId",start.wait.waitId+1) }
    val changed = received.with("wait",newWait.wait)
    assert(and {
      park(retained,branchContext.with("prompt",17),false) == [], park(retained,branchContext,true) == [],
      bad.forall(r => directTurn(publish(post(start,r)),branchActor).phase == Parked),
      mailboxTurn(mail(start,old),branchActor).phase == Parked,
      mailboxTurn(mail(start,reply.with("seqno",1)),branchActor).phase == Parked,
      received.phase == Claimed, received.inbox == [other], directTurn(inPost,branchActor) == inPost,
      late.cell == Published, directTurn(late,branchActor) == late, late.phase == Revoked,
      post(revoke(start,branchActor),reply).cell == Abandoned, post(start,reply.with("cell",46)) == start,
      post(newWait,reply) == newWait, mailboxTurn(mail(newWait,reply),branchActor) == newWait,
      enter(changed,branchActor) == changed,
      enter(cancelRequest(received),branchActor).consumed == 0, enter(finish,branchActor) == finish,
      finish.consumed == 1, finish.batch == expected, B::writeChunk(finish.batch,B::b).rows.get(B::b).sent == 2,
    })
  }

  // One protected coalescer wait. Only its owner may choose the frozen
  // layout. At the last group wake a timer and a peer-ready event compete.
  pure val planner = 44
  pure val bReady = B::scan(B::allShards(B::secondMasks,B::b))
  type Wave = { batch: B::S, lineage: L::S, waitId: int, used: bool }
  pure val openWave = { batch: bReady, lineage: L::initial, waitId: 16, used: false }
  pure def maxTime(x: int,y: int): int = if (x >= y) x else y
  pure def bound(t: int,pack: int,device: int): int =
    maxTime(maxTime(maxTime(t,3)+1+pack,5)+device,9)+2
  // Filter the authenticated entries for this turn. Preserve the original
  // catalog in the world and the actual selected entry in the new command.
  pure def timedCatalog(s: B::S, time: int): H::Catalog =
    s.catalog.with("entries",s.catalog.entries.select(e => bound(time,e.packTicks,e.deviceTicks) <= 15))
  pure def onTime(s: B::S, ids: List[int], time: int): B::S =
    B::issuePacked(s.with("catalog",timedCatalog(s,time)),ids,false).with("catalog",s.catalog)
  pure def dispatch(w: Wave, self: int, id: int, time: int, peerReady: bool): Wave = {
    if (self != planner or w.used or id != w.waitId) w else {
      val ready = if (peerReady) B::scan(B::allShards(w.batch,B::a)) else w.batch
      val boundRows = B::both.filter(i => w.lineage.rows.get(i).work.span.plan == ready.rows.get(i).ctx.plan and
        w.lineage.rows.get(i).incarnation == ready.rows.get(i).ctx.incarnation)
      val leadLive = boundRows.contains(B::b) and L::needs(w.lineage,B::b) and L::pull(w.lineage,B::b) == w.lineage
      val compatible = boundRows == B::both and L::shareReadyPair(w.lineage,B::b,B::a)
      val pair = if (peerReady and compatible) onTime(ready,[B::b,B::a],time) else ready
      val future = timedCatalog(ready,time+1).entries
      val possiblePair = compatible and future.indices().exists(i => future[i].rows == 2 and
        B::both.forall(row => ready.rows.get(row).ctx.order == future[i].order))
      val canWait = not(peerReady) and possiblePair and onTime(ready,[B::b],time+1) != ready
      val issued = if (pair != ready or canWait) pair else onTime(ready,[B::b],time)
      if (not(leadLive)) w else { ...w, batch: issued, used: issued.nextEpoch > ready.nextEpoch }
    }
  }
  pure def sealB(retired: B::S): B::S = {
    val s = begin(B::startCheck(retired,B::b))
    enter(directTurn(publish(post(s,forRow(s))),branchActor),branchActor).batch
  }
  run actorDeadlineTest = {
    val solo = dispatch(openWave,planner,16,5,false)
    val grouped = dispatch(openWave,planner,16,5,true)
    val obsoletePeer = openWave.with("lineage",L::revise(L::initial,B::a))
    val cancelledB = openWave.with("lineage",L::cancel(L::initial,B::b))
    val older = B::issuePacked(B::ready2,[B::a],false)
    val twoSlots = B::issuePacked(older,[B::b],false)
    val bFirst = B::signal(twoSlots,twoSlots.fifo[1].epoch)
    val ordered = B::retire(B::retire(B::signal(bFirst,bFirst.fifo.head().epoch)))
    val reference = sealB(retained).rows.get(B::b).outbox
    assert(and {
      dispatch(openWave,planner,16,4,false) == openWave,
      dispatch(openWave,branchActor,16,5,true) == openWave, dispatch(openWave,planner,15,5,true) == openWave,
      solo.used, solo.batch.fifo.head().packed.length() == 1, grouped.used, grouped.batch == armed,
      dispatch(obsoletePeer,planner,16,4,true).batch.fifo.head().packed.length() == 1,
      dispatch(cancelledB,planner,16,5,true) == cancelledB,
      dispatch(solo,planner,16,5,true) == solo, dispatch(grouped,planner,16,5,false) == grouped,
      dispatch(openWave,planner,16,6,true).batch.fifo.head().packed.length() == 1,
      bound(5,2,5) == 15, bound(6,2,5) == 16, dispatch(openWave,planner,16,8,false) == openWave,
      B::retire(bFirst) == bFirst, B::safe(ordered), reference.length() == 2,
      sealB(ordered).rows.get(B::b).outbox == reference,
      Set(solo,grouped).forall(w => {
        val retired = B::retire(B::signal(w.batch,w.batch.fifo.head().epoch))
        sealB(retired).rows.get(B::b).outbox == reference and sealB(retired).rows.get(B::a) == retired.rows.get(B::a)
      }),
    })
  }

  run protectedHeadDeadlineTest = {
    val catalog = openWave.batch.catalog
    val solo = catalog.entries[0]
    val group = catalog.entries[1]
    val slow = group.with("deviceTicks",group.deviceTicks+1)
    val badOrder = group.with("order",group.order+1)
    val tooLate = solo.with("deviceTicks",solo.deviceTicks+10)
    pure def make(entries: List[H::Entry]): Wave = openWave.with("batch",openWave.batch.with("catalog",catalog.with("entries",entries)))
    val slowPair = dispatch(make([slow,solo]),planner,16,5,true)
    val wrong = dispatch(make([badOrder,solo]),planner,16,4,true)
    val laterRecord = dispatch(make([slow,group,solo]),planner,16,5,true)
    val noSolo = make([slow,tooLate])
    val late = dispatch(noSolo,planner,16,5,true)
    val groupOnly = dispatch(make([group]),planner,16,5,true)
    assert(and {
      slowPair.used, slowPair.batch.fifo.head().entry == [solo], wrong.batch.fifo.head().entry == [solo],
      laterRecord.batch.fifo.head().entry == [group], groupOnly.batch.fifo.head().entry == [group],
      not(late.used), late.batch.fifo == [], late.batch.rows.get(B::a).phase == B::Ready,
      dispatch(slowPair,planner,16,5,true) == slowPair,
      sealB(B::retire(B::signal(slowPair.batch,slowPair.batch.fifo.head().epoch))).rows.get(B::b).committed == 2,
    })
  }

  // The old A command owns slot 0. Keep the branch actor parked on B's
  // second cut. Deadlines below are absolute turn boundaries on the unit clock.
  type Receipt = { ticket: (int,int,int), atTime: int }
  type Calendar = { env: World, clock: int, receipts: List[Receipt], deviceFree: int,
                    checkDue: int, sealed: int, writableB: bool }
  pure def clockStart(base: int, aLag: int): Calendar = {
    val issued = B::issuePacked(B::ready2,[B::a],false)
    val a = issued.fifo.head()
    { env: begin(issued), clock: base, deviceFree: base+3, checkDue: -1, sealed: -1, writableB: true,
      receipts: [{ ticket: B::commandKey(a), atTime: base+3+aLag }] }
  }
  pure def onTurn(s: Calendar): Calendar = {
    val t = s.clock
    val w = s.env
    val b = w.batch
    val k = t%8
    val tick = s.with("clock",t+1)
    if (k == 3 and b.rows.get(B::b).phase == B::Ready) {
      val issued = B::issuePacked(b,[B::b],false)
      if (issued.nextEpoch == b.nextEpoch) tick else {
        val cmd = issued.fifo[issued.fifo.length()-1]
        val receipt = { ticket: B::commandKey(cmd), atTime: maxTime(t+1,s.deviceFree)+2+1 }
        { ...tick, env: w.with("batch",issued), receipts: s.receipts.append(receipt) }
      }
    } else if (k == 4) {
      val signaled = s.receipts.foldl(b,(batch,r) =>
        if (r.atTime <= t) B::signalTicket(batch,r.ticket) else batch)
      tick.with("env",w.with("batch",signaled))
    } else if (k == 5) tick.with("env",w.with("batch",B::retire(b)))
    else if (k == 0 and b.rows.get(B::b).phase == B::Review) {
      val checking = B::startCheck(b,B::b)
      if (checking == b) tick else { ...tick, env: w.with("batch",checking), checkDue: t+1+2 }
    } else if (k == 1 and s.checkDue >= 0 and s.checkDue <= t and w.cell == Vacant)
      tick.with("env",publish(post(w,forRow(w))))
    else if (t%16 == 14 and w.cell == Published and w.phase == Parked) {
      val adopted = enter(directTurn(w,branchActor),branchActor)
      { ...tick, env: adopted, sealed: if (adopted.phase == Applied) t+1 else s.sealed }
    } else if (t%16 == 15 and s.writableB) tick.with("env",w.with("batch",B::writeChunk(b,B::b)))
    else tick
  }
  pure def advanceClock(s: Calendar, ticks: int): Calendar =
    1.to(ticks).fold(s,(x,_) => onTurn(x))
  pure def turnAt(t: int, gate: int, cycle: int): int = t+(gate+cycle-t%cycle)%cycle
  pure def predictedSeal(base: int, aLag: int): int = {
    val aRet = turnAt(turnAt(base+3+aLag,4,8)+1,5,8)+1
    val bRecv = maxTime(turnAt(base,3,8)+1,base+3)+2+1
    val bRet = turnAt(maxTime(turnAt(bRecv,4,8)+1,aRet),5,8)+1
    val checked = turnAt(turnAt(bRet,0,8)+1+2,1,8)+1
    turnAt(checked,14,16)+1
  }
  run actorServiceClockTest = {
    val initial = clockStart(0,9)
    val at5 = advanceClock(initial,5)
    val at13 = advanceClock(at5,8)
    val justB = advanceClock(clockStart(0,20),13)
    val blocked = advanceClock(justB,8)
    val beforeWrite = advanceClock(initial,47)
    val stalledWriter = advanceClock(beforeWrite.with("writableB",false),16)
    val cases = tuples(0.to(15),Set(1,9,20))
    assert(and {
      at5.env.batch.fifo.length() == 2, at13.env.batch.fifo.indices().forall(i => at13.env.batch.fifo[i].signaled),
      justB.env.batch.fifo[1].signaled, not(justB.env.batch.fifo[0].signaled),
      blocked.env.batch.fifo == justB.env.batch.fifo, blocked.sealed == -1,
      predictedSeal(0,1) == 31, predictedSeal(0,9) == 47, predictedSeal(0,20) == 63,
      beforeWrite.sealed == 47, beforeWrite.env.batch.rows.get(B::b).sent == 0,
      onTurn(beforeWrite).env.batch.rows.get(B::b).sent == 2,
      stalledWriter.env.batch.rows.get(B::b) == beforeWrite.env.batch.rows.get(B::b),
      onTurn(stalledWriter.with("writableB",true)).env.batch.rows.get(B::b).sent == 2,
      cases.forall(pair => {
        val expectedTime = predictedSeal(pair._1,pair._2)
        val before = advanceClock(clockStart(pair._1,pair._2),expectedTime-pair._1-1)
        val finished = onTurn(before)
        before.sealed == -1 and before.env.batch.rows.get(B::b).outbox == [] and
          finished.sealed == expectedTime and finished.env.consumed == 1 and
          finished.env.batch.rows.get(B::b).outbox == expected.rows.get(B::b).outbox and
          B::safe(finished.env.batch) and onTurn(finished).sealed == expectedTime
      }),
    })
  }
}
