// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module direct_mask_reservation {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import output_domain as O from "./output_domain"
  import head_routes as H from "./head_routes"
  import mask_shard_publication as P from "./mask_shard_publication"
  import dense_mask_handoff as D from "./dense_mask_handoff"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  type Phase = Idle | Building | Draining | InFlight
  type Lease = { queue: int, slot: int, generation: int }
  type Task = (int,int)      // ordinal, word-range owner
  type Prep = { lease: Lease, phase: Phase, table: List[R::Key], entry: List[H::Entry], live: Set[Task],
                written: Set[Task], image: D::Slot }
  type Priority = { key: R::Key, entry: H::Entry, slot: int }
  type S = { batch: B::S, slots: int -> Prep, retired: int, priority: List[Priority] }
  pure def idle(id: int): Prep =
    { lease:{queue:1,slot:id,generation:0}, phase:Idle, table:[], entry:[],live:Set(), written:Set(), image:D::empty(id) }
  pure val start: S = {batch:B::prefilled, slots:Map(0->idle(0),1->idle(1)), retired:B::prefilled.nextEpoch-1,priority:[]}
  pure def updateSlot(s: S,p: Prep): S = s.with("slots",s.slots.set(p.lease.slot,p))
  pure def ids(table: List[R::Key]): List[int] = table.foldl([],(xs,k) => xs.append(k.row))
  pure def charged(s: S): int = s.slots.keys().fold(0,(n,i) => n+s.slots.get(i).live.size())
  pure def grant(s: S,id: int,rows: List[int]): S = {
    val p = s.slots.get(id)
    val members = rows.indices().map(i => rows[i])
    val needed = members.fold(0,(n,r) => n+B::shards(r).size())
    if (p.phase != Idle or rows == [] or rows.length() != members.size() or not(members.subseteq(B::both))
        or charged(s)+needed > 7 or not(members.forall(r => s.batch.rows.get(r).phase == B::NeedMask))) s
    else {
      val q = rows.foldl(s.batch,(b,r) => B::startMask(b,r))
      val table = rows.foldl([],(xs,r) => xs.append(B::binding(q.rows.get(r),r)))
      val candidates = q.catalog.entries.select(e => e.kind == H::Dense and e.rows == rows.length() and
        (s.priority == [] or (s.priority.head().slot == id and [s.priority.head().key] == table and e == s.priority.head().entry)) and
        e.packTicks >= 0 and e.deviceTicks > 0 and table.indices().forall(i =>
          table[i].ctx.order == e.order and R::samePlan(table[i].ctx,q.activePlan)))
      val jobs = rows.indices().fold(Set(),(acc,b) => acc.union(B::shards(rows[b]).map(i => (b,i))))
      if (not(R::samePlan(q.catalog.bound,q.activePlan)) or candidates == [] or
          not(members.forall(r => q.rows.get(r).phase == B::Masking))) s else
        updateSlot(s.with("batch",q),{ ...p, lease:{queue:1,slot:id,generation:p.lease.generation+1},
          phase:Building, table:table, entry:[candidates.head()],live:jobs, written:Set() })
    }
  }
  // This is a worker's final packed word, including a zero for an empty
  // word. There is no source-word array and no submit-time payload copy.
  pure def write(s: S,l: Lease,j: Task): S = {
    val p = s.slots.get(l.slot)
    if (p.lease != l or not(p.live.contains(j)) or p.written.contains(j)) s else {
      val k = p.table[j._1]
      val words = O::words(k.ctx.domain)
      val span = R::tokenWidth(k)/64
      val allowed = P::expected(k,j._2)
      val data = range(0,words).select(w => w/span == j._2).foldl(p.image.data,(mem,w) =>
        mem.put(j._1*words+w,allowed.filter(t => t/64 == w).fold(0,(n,t) => n+2^(t%64))))
      updateSlot(s,{ ...p, written:p.written.union(Set(j)), image:p.image.with("data",data) })
    }
  }
  // An authentic final physical access releases this worker's write right.
  // A cancelled task can acknowledge quiescence without ever writing.
  pure def leave(s: S,l: Lease,j: Task): S = {
    val p = s.slots.get(l.slot)
    if (p.lease != l or not(p.live.contains(j)) or (p.phase != Draining and not(p.written.contains(j)))) s
    else {
      val live = p.live.exclude(Set(j))
      val k = p.table[j._1]
      val batch = if (p.phase == Draining) s.batch
        else B::storeShard(s.batch,k.row,k,j._2,P::expected(k,j._2))
      updateSlot(s.with("batch",batch),{ ...p,live:live,phase:if (p.phase == Draining and live == Set()) Idle else p.phase })
    }
  }
  // Cancel the entire preparation and its row owners in this trace. Their
  // next incarnations may use fresh storage while these raw writers drain.
  pure def cancel(s: S,l: Lease): S = {
    val p = s.slots.get(l.slot)
    if (p.phase != Building or p.lease != l) s else {
      val batch = ids(p.table).foldl(s.batch,(q,id) => B::updateRow(q,id,B::stopCut(q.rows.get(id))))
      val current = s.priority
      val priority = if (current != [] and current.head().slot == l.slot and [current.head().key] == p.table) [] else current
      updateSlot({ ...s,batch:batch,priority:priority },p.with("phase",if (p.live == Set()) Idle else Draining))
    }
  }
  pure def finishWorkers(s: S,l: Lease): S =
    s.slots.get(l.slot).live.fold(s,(u,j) => leave(write(u,l,j),l,j))

  // Empty-queue specialization of the Lean admission. A needs four worker
  // grants and slot 0. Reserve a ready singleton dense path for B on slot 1.
  // The general (possibly occupied) board and both placement costs are in Lean.
  pure def protectAndGrantA(s: S,deadline: int): S = {
    val q = s.batch
    val b = q.rows.get(B::b)
    val nextCost = q.catalog.entries.select(e => e.kind == H::Dense and e.rows == 1 and e.packTicks >= 0 and e.deviceTicks > 0 and
      e.order == b.ctx.order and 12+8+e.packTicks+e.deviceTicks+56 <= deadline)
    if (q.fifo != [] or s.priority != [] or s.slots.get(1).phase != Idle or charged(s) != 0 or
        b.prefixState != B::Resident or b.phase != B::NeedMask or b.payloadLimit < 0 or
        not(R::samePlan(b.ctx,q.activePlan)) or nextCost == [] or
        (not(b.held) and B::used(b) >= 1)) s else {
      val peer = grant(s,0,[B::a])
      if (peer == s) s else peer.with("priority",[{key:B::binding(b,B::b),entry:nextCost.head(),slot:1}])
    }
  }
  // Cancellation from the original branch owner between reserving the B
  // opportunity and granting B's nursery. A new incarnation is untouched.
  pure def withdrawBeforeGrant(s: S,offer: Priority): S = {
    val row = s.batch.rows.get(offer.key.row)
    if (s.priority != [offer] or s.slots.get(offer.slot).phase != Idle) s else {
      val q = if (B::binding(row,offer.key.row) == offer.key)
        B::updateRow(s.batch,offer.key.row,B::stopCut(row)) else s.batch
      { ...s,batch:q,priority:[] }
    }
  }

  pure def submit(s: S,l: Lease,rows: List[int]): S = {
    val p = s.slots.get(l.slot)
    if (p.phase != Building or p.lease != l or p.live != Set() or ids(p.table) != rows or
        (s.priority != [] and (s.priority.head().slot != l.slot or [s.priority.head().key] != p.table or
          [s.priority.head().entry] != p.entry)) or
        not(s.batch.catalog.entries.indices().exists(i => [s.batch.catalog.entries[i]] == p.entry))) s
    else {
      val captured = s.batch.catalog.with("entries",p.entry)
      val q = B::issuePackedAt(B::scheduledScan(s.batch.with("catalog",captured),2),rows,false,l.slot)
                 .with("catalog",s.batch.catalog)
      if (q.fifo.length() != s.batch.fifo.length()+1) s else {
        val c = q.fifo[q.fifo.length()-1]
        val bound = D::reserve(p.image,c)
        if (bound.mode != D::Filling or bound.table != p.table or c.entry.head().kind != H::Dense) s
        else {
          // Every task was granted once and all released. The owner sets
          // current flags and commits the very same resources and ordinal table.
          val image = D::commit({ ...bound, enabled:rows.indices(), filled:rows.indices() })
          updateSlot({ ...s,batch:q,priority:[] },{ ...p,phase:InFlight,image:image })
        }
      }
    }
  }
  pure def signal(s: S,id: int,scores: List[int]): S = {
    val image = s.slots.get(id).image
    s.with("batch",D::execute(s.batch,image,image.ticket,scores))
  }
  pure def retire(s: S,t: D::Ticket): S = {
    val p = s.slots.get(t._2)
    val released = D::release(s.batch,p.image,t)
    if (p.phase != InFlight or t._3 != s.retired+1 or released == p.image) s
    else {
      // Capture the selected ID's physical membership while the image is
      // held. Later review uses the retained ID/key and the original parser.
      val c = s.batch.fifo.head()
      val values = if (c.outputs.length() != p.table.length()) [] else
        range(0,p.table.length()).foldl([],(xs,b) => {
          val token = c.outputs[b]
          val ok = token >= 0 and token < p.table[b].ctx.domain.rows and D::bit(p.image,b,token)
          xs.append(if (ok) token else -1)
        })
      val batch = s.batch.with("fifo",s.batch.fifo.replaceAt(0,c.with("outputs",values)))
      updateSlot({ ...s,batch:B::retire(batch),retired:t._3 },{ ...p,phase:Idle,image:released })
    }
  }
  pure def runB(s: S,prefer: int): S = {
    val b = grant(s,1,[B::b])
    val l = b.slots.get(1).lease
    val submitted = submit(finishWorkers(b,l),l,[B::b])
    val consumed = retire(signal(submitted,1,[prefer]),submitted.slots.get(1).image.ticket)
    consumed.with("batch",T::take(consumed.batch,B::b))
  }
  run heldPeerTest = {
    val a = protectAndGrantA(start,82)
    val al = a.slots.get(0).lease
    val waiting = cancel(write(a,al,(0,0)),al)
    val b = grant(waiting,1,[B::b])
    val bl = b.slots.get(1).lease
    val ready = finishWorkers(b,bl)
    val issued = submit(ready,bl,[B::b])
    val ticket = issued.slots.get(1).image.ticket
    val signaled = signal(issued,1,[193])
    val retired = retire(signaled,ticket)
    val step1 = retired.with("batch",T::take(retired.batch,B::b))
    val step2 = runB(step1,2)
    val attached = W::attachWith(step2.batch,B::b,1,11,T::frame)
    val flushed = T::flush({ batch:step2.batch,writers:Map(B::b->attached) },B::b)
    val step3 = runB(step2.with("batch",flushed.batch),193)
    val step4 = runB(step3,3)
    val flushed2 = T::flush(W::nextCutWith(flushed.with("batch",step4.batch),B::b,T::frame),B::b)
    val drained = waiting.slots.get(0).live.fold(step2,(s,j) => leave(s,al,j))
    // A guessed submit epoch on reserve leaves a durable hole in native FIFO.
    val gap = ready.with("batch",ready.batch.with("nextEpoch",ready.batch.nextEpoch+1))
    val blocked = signal(submit(gap,bl,[B::b]),1,[193])
    assert(and {
      waiting.slots.get(0).phase == Draining, charged(b) == 7, waiting.batch.fifo == [],
      submit(waiting,al,[B::a]) == waiting, ticket == (1,1,start.batch.nextEpoch),
      issued.batch.fifo.head().slot == 1, retired.retired == ticket._3,
      step2.slots.get(0) == waiting.slots.get(0), step2.retired == ticket._3+1,
      flushed.writers.get(B::b).accepted == [100,97,116,97,58,32,91,49,50,10,10],
      step4.slots.get(0) == waiting.slots.get(0), charged(step4) == 4, step4.retired == ticket._3+3,
      flushed2.batch.rows.get(B::b).sent == 4,
      flushed2.writers.get(B::b).accepted == [100,97,116,97,58,32,44,49,50,93,10,10],
      drained.slots.get(0).phase == Idle, charged(drained) == 0,
      leave(drained,al,(0,0)) == drained, retire(step2,ticket) == step2,
      blocked.batch.fifo.head().signaled, retire(blocked,blocked.slots.get(1).image.ticket) == blocked,
    })
  }
  run priorityCommitTest = {
    val a = protectAndGrantA(start,82)
    val al = a.slots.get(0).lease
    val b = grant(a,1,[B::b])
    val bl = b.slots.get(1).lease
    val ready = finishWorkers(finishWorkers(b,al),bl)
    val first = submit(ready,bl,[B::b])
    val pair = submit(first,al,[B::a])
    val ta = pair.slots.get(0).image.ticket
    val tb = pair.slots.get(1).image.ticket
    val early = signal(pair,0,[0])
    val late = signal(early,1,[193])
    val done = retire(retire(late,tb),ta)
    val revoked = ready.with("batch",ready.batch.with("catalog",ready.batch.catalog.with("entries",[])))
    val stoppedB = cancel(ready,bl)
    val resumedA = submit(stoppedB,al,[B::a])
    val withdrew = withdrawBeforeGrant(a,a.priority.head())
    val alone = submit(finishWorkers(withdrew,al),al,[B::a])
    assert(and {
      protectAndGrantA(start,80) == start, a.priority.length() == 1, submit(ready,al,[B::a]) == ready,
      submit(revoked,bl,[B::b]) == revoked, first.priority == [],
      cancel(ready,bl.with("generation",0)) == ready, stoppedB.priority == [],
      resumedA.slots.get(0).image.ticket._3 == start.retired+1,
      withdrawBeforeGrant(b,a.priority.head()) == b, withdrawBeforeGrant(a,a.priority.head().with("slot",0)) == a,
      withdrew.priority == [], withdrew.batch.rows.get(B::b).phase == B::RowError,
      alone.slots.get(0).image.ticket._3 == start.retired+1,
      tb._3 == start.retired+1, ta._3 == tb._3+1, retire(early,ta) == early,
      done.retired == ta._3, done.batch.rows.get(B::a).result.head().value == 0,
      done.batch.rows.get(B::b).result.head().value == 193,
    })
  }
  run stagedFallbackTest = {
    // Compare both placements under the same slot-1 offer. Its older GPU
    // command still owns all physical resources when B's input becomes ready.
    val peer = grant(start,1,[B::a])
    val a = peer.slots.get(1).lease
    val older = submit(finishWorkers(peer,a),a,[B::a])
    val ta = older.slots.get(1).image.ticket
    val hostBuilt = older.with("batch",D::collect(older.batch,Set(B::b)))
    val free = retire(signal(hostBuilt,1,[0]),ta)
    val q = B::issuePackedAt(free.batch,[B::b],false,1)
    val cmd = q.fifo.head()
    val staged = D::load(free.slots.get(1).image,cmd)
    val saved = B::retire(D::execute(q,staged,D::ticket(cmd),[193]))
    // Direct placement must first retire the same predecessor, then build.
    val direct = runB(retire(signal(older,1,[0]),ta),193)
    assert(and {
      grant(older,1,[B::b]) == older, hostBuilt.slots == older.slots,
      hostBuilt.batch.rows.get(B::b).phase == B::Ready, not(hostBuilt.batch.fifo.head().signaled),
      staged.ticket._3 == ta._3+1, staged.mode == D::Committed, D::outputs(staged,[193]) == [193],
      T::take(saved,B::b).rows.get(B::b) == direct.batch.rows.get(B::b),
    })
  }
  run frozenGroupTest = {
    val both = grant(start,0,[B::b,B::a])
    val l = both.slots.get(0).lease
    val onlyB = B::shards(B::b).fold(both,(s,i) => leave(write(s,l,(0,i)),l,(0,i)))
    val ready = finishWorkers(onlyB,l)
    val issued = submit(ready,l,[B::b,B::a])
    val image = issued.slots.get(0).image
    val copied = D::load(D::empty(0),issued.batch.fifo.head())
    val signaled = signal(issued,0,[193,0])
    val retired = retire(signaled,image.ticket)
    val erased = image.with("data",image.data.set(193/64,0))
    val bad = retire(updateSlot(signaled,signaled.slots.get(0).with("image",erased)),image.ticket)
    val nextRows = retired.with("batch",T::take(T::take(retired.batch,B::b),B::a))
    val reused = grant(nextRows,0,[B::a,B::b])
    val l2 = reused.slots.get(0).lease
    val second = submit(finishWorkers(reused,l2),l2,[B::a,B::b])
    val nextImage = second.slots.get(0).image
    val staleWord = 1*nextImage.stride+193/64
    val missedZero = nextImage.with("data",nextImage.data.set(staleWord,image.data.get(staleWord)))
    assert(and {
      charged(both) == 7, submit(onlyB,l,[B::b]) == onlyB, submit(onlyB,l,[B::b,B::a]) == onlyB,
      grant(onlyB,1,[B::b]) == onlyB, submit(ready,l,[B::a,B::b]) == ready,
      D::outputs(image,[193,0]) == [193,0], image == copied, image.data == ready.slots.get(0).image.data,
      bad.batch.rows.get(B::b).phase == B::RowError, bad.slots.get(0).phase == Idle,
      l2 != l, leave(reused,l,(0,0)) == reused, write(reused,l,(0,0)) == reused,
      D::outputs(second.slots.get(0).image,[4,2]) == [4,2],
      // Even an old high-scoring permitted token disappears when a worker
      // writes the complete final word, including words now entirely zero.
      not(D::bit(nextImage,1,193)), D::outputs(nextImage,[4,193]) == [4,2],
      D::outputs(missedZero,[4,193]) == [4,193],
    })
  }
}
