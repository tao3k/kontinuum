// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module dense_mask_handoff {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import structured_fixture as F from "./structured_fixture"
  import output_domain as D from "./output_domain"
  import head_routes as H from "./head_routes"
  import structured_writer as W from "./structured_writer"
  import mask_shard_publication as Pub from "./mask_shard_publication"
  import token_piece_wave as P from "./token_piece_wave"

  type Ticket = (int,int,int)
  type Mode = Free | Filling | Committed
  type Source = { key: R::Key, words: List[int] }
  type Slot = { mode: Mode, ticket: Ticket, table: List[R::Key], stride: int,
                data: int -> int, enabled: Set[int], filled: Set[int] }
  pure def empty(slot: int): Slot =
    { mode: Free, ticket:(1,slot,-1), table:[], stride:0, data:Map(), enabled:Set(), filled:Set() }
  pure def ticket(c: B::Command): Ticket = B::commandKey(c)
  pure def source(m: R::Mask): Source = {
    key:m.key, words:range(0,m.words).foldl([],(xs,w) => xs.append(
      m.allowed.filter(t => t/64 == w).fold(0,(acc,t) => acc+2^(t%64))))
  }
  // The abstract coalescer issue reserves a slot. Its native commit event is
  // refined into reserve, per-ordinal copy and publish. Old bytes may persist.
  pure def reserve(s: Slot,c: B::Command): Slot =
    if (s.mode != Free or c.slot != s.ticket._2 or c.epoch <= s.ticket._3 or
        c.prefill or c.packed == [] or c.entry.length() != 1 or
        c.entry.head().kind != H::Dense) s else {
      ...s, mode:Filling, ticket:ticket(c), table:c.packed.foldl([],(xs,m) => xs.append(m.key)),
      stride:D::words(c.packed.head().key.ctx.domain), enabled:Set(), filled:Set()
    }
  pure def enable(s: Slot,t: Ticket,b: int): Slot =
    if (s.mode == Filling and s.ticket == t and s.table.indices().contains(b))
      s.with("enabled",s.enabled.union(Set(b))) else s
  pure def copy(s: Slot,t: Ticket,b: int,src: Source): Slot =
    if (s.mode != Filling or s.ticket != t or not(s.table.indices().contains(b)) or
        not(s.enabled.contains(b)) or s.filled.contains(b) or s.table[b] != src.key or
        D::words(src.key.ctx.domain) != s.stride or src.words.length() < s.stride) s
    else { ...s, data:range(0,s.stride).foldl(s.data,(mem,j) => mem.put(b*s.stride+j,src.words[j])),
                 filled:s.filled.union(Set(b)) }
  pure def commit(s: Slot): Slot =
    if (s.mode == Filling and s.enabled == s.table.indices() and s.filled == s.table.indices())
      s.with("mode",Committed) else s
  pure def load(s: Slot,c: B::Command): Slot =
    commit(c.packed.indices().fold(reserve(s,c),(acc,b) =>
      copy(enable(acc,ticket(c),b),ticket(c),b,source(c.packed[b]))))
  pure def bit(s: Slot,b: int,v: int): bool =
    not(s.enabled.contains(b)) or (s.data.get(b*s.stride+v/64)/2^(v%64))%2 == 1
  // Finite scores: prefer the supplied ID, then break ties by smaller ID.
  // Read current resource bytes at device execution, independently of the
  // admission receipt's list of legal tokens.
  pure def outputs(s: Slot,prefer: List[int]): List[int] =
    range(0,s.table.length()).foldl([],(xs,b) => xs.append(
      0.to(s.table[b].ctx.domain.rows-1).filter(v => bit(s,b,v)).fold(-1,(win,v) =>
        if (v == prefer[b] or win < 0 or (win != prefer[b] and v < win)) v else win)))
  pure def execute(q: B::S,s: Slot,t: Ticket,prefer: List[int]): B::S =
    if (s.mode != Committed or t != s.ticket or prefer.length() != s.table.length()) q else B::returnPayload(q,t,outputs(s,prefer))
  pure def release(q: B::S,s: Slot,t: Ticket): Slot =
    if (s.mode == Committed and t == s.ticket and q.fifo != [] and
        ticket(q.fifo.head()) == t and q.fifo.head().signaled) s.with("mode",Free) else s

  pure def collect(q: B::S,members: Set[int]): B::S = {
    val begun = members.fold(q,(s,id) => B::startMask(s,id))
    val acquiredRows = members.fold(begun,(s,id) => {
      val lease = Pub::lease(begun,id,10+2*begun.nextEpoch+id,1)
      Pub::readCell(s,id,Pub::sealed(Pub::fresh(lease)),lease)
    })
    B::scheduledScan(acquiredRows,2)
  }
  // Same loaded model and byte table. A has a branch-local fact excluding
  // 66, B can legally emit either 0 or 66. Seven acquired worker slices.
  pure def acquired(ctx: R::Context): B::S = {
    val base = B::initialize(ctx,F::baseline(ctx))
    val fresh = B::updateRow(base,B::a,B::emptyRow(ctx.with("facts",6)))
    val enc = B::encodeReturn(B::encodeReturn(B::encodeStart(B::encodeStart(fresh,B::a),B::b),B::a),B::b)
    collect(B::throughGpu(enc,B::both,true),B::both)
  }
  run packedDeviceWordsTest = {
    val ready = acquired(F::narrow)
    val issued = B::issuePacked(ready,[B::b,B::a],false)
    val c = issued.fifo.head()
    val t = ticket(c)
    val first = reserve(empty(c.slot),c)
    val bs = source(c.packed[0])
    val asrc = source(c.packed[1])
    val flags = enable(enable(first,t,1),t,0)
    val part = copy(flags,t,1,asrc)
    val bound = commit(copy(part,t,0,bs))
    val done = execute(issued,bound,t,[66,66])
    val rows = B::retire(done)
    val reversed = { ...bound, data:Map(0->asrc.words[0],1->asrc.words[1],2->bs.words[0],3->bs.words[1]) }
    val wrong = B::retire(execute(issued,reversed,t,[66,66]))
    // An unset has_mask bit mirrors the native permissive fallback.
    val unmasked = bound.with("enabled",Set(1))
    // A previously free allocation can contain these bytes. Publishing on
    // flag stores alone exposes old words even with the right slot and ticket.
    val flagsOnly = enable(enable(reserve(empty(c.slot).with("data",reversed.data),c),t,0),t,1)
    assert(and {
      bound.stride == 2, bs.words == [3,4], asrc.words == [3,0], bound == load(empty(c.slot),c),
      copy(flags,t,0,asrc) == flags, copy(flags,t,0,bs.with("words",[3])) == flags,
      commit(flagsOnly) == flagsOnly, outputs(flagsOnly.with("mode",Committed),[66,66]) == [0,66],
      commit(part) == part, execute(issued,part,t,[66,66]) == issued,
      outputs(bound,[66,66]) == [66,0], rows.rows.get(B::b).origin.head().ordinal == 0,
      rows.rows.get(B::a).result.head().value == 0,
      outputs(reversed,[66,66]) == [0,66], P::take(wrong,B::b).rows.get(B::b).cursor == 1,
      P::take(rows,B::b).rows.get(B::b).cursor == 2, wrong.rows.get(B::a).phase == B::RowError,
      outputs(unmasked,[65,65]) == [65,0], not(c.packed[0].allowed.contains(65)),
    })
  }

  run overlappingDeviceSlotsTest = {
    val ready = acquired(F::regular)
    val issued = B::issuePacked(B::issuePacked(ready,[B::b],false),[B::a],false)
    val cb = issued.fifo[0]
    val ca = issued.fifo[1]
    val sb = load(empty(cb.slot),cb)
    val sa = load(empty(ca.slot),ca)
    val lateFirst = execute(issued,sa,ticket(ca),[66])
    val both = execute(lateFirst,sb,ticket(cb),[66])
    val savedB = P::take(B::retire(both),B::b)
    val again = B::issuePacked(P::prepare(savedB,Set(B::b)),[B::b],false)
    val successor = again.fifo[1]
    val recycled = load(release(both,sb,ticket(cb)),successor)
    val bEarly = execute(again,recycled,ticket(successor),[2])
    val finalRows = B::retire(B::retire(bEarly))
    // Alias mutant leaves the entire authentic ticket and row table intact.
    val alias = sb.with("data",sa.data)
    val corrupt = P::take(B::retire(execute(lateFirst,alias,ticket(cb),[66])),B::b)
    assert(and {
      cb.slot != ca.slot, sb.stride == 4, outputs(sb,[66]) == [66], outputs(sa,[66]) == [0],
      B::retire(lateFirst) == lateFirst, release(lateFirst,sa,ticket(ca)) == sa,
      release(lateFirst,sb,ticket(cb)) == sb, reserve(sb,ca) == sb,
      reserve(release(both,sb,ticket(cb)),cb) == release(both,sb,ticket(cb)),
      copy(sb,ticket(cb),0,source(ca.packed[0])) == sb,
      successor.slot == cb.slot, successor.epoch > cb.epoch, recycled.ticket == ticket(successor),
      release(bEarly,recycled,ticket(cb)) == recycled, execute(again,recycled,ticket(cb),[0]) == again,
      outputs(recycled,[2]) == [2], finalRows.rows.get(B::b).result.head().value == 2,
      finalRows.rows.get(B::a).result.head().value == 0,
      outputs(alias,[66]) == [0], corrupt.rows.get(B::b).cursor == 1, savedB.rows.get(B::b).cursor == 2,
    })
  }

  type World = { queue: B::S, slots: int -> Slot }
  pure def progress(u: World,id: int): int = {
    val s = u.slots.get(id)
    if (s.mode == Free) 5 else if (s.mode == Filling) s.enabled.size()+s.filled.size()
    else if (u.queue.fifo.indices().exists(i =>
      ticket(u.queue.fifo[i]) == s.ticket and u.queue.fifo[i].signaled)) 4 else 3
  }
  pure def edges(u: World): Set[World] =
    u.queue.fifo.foldl(Set(),(acc,c) => {
      val s = u.slots.get(c.slot)
      val t = ticket(c)
      val settled = release(u.queue,s,t)
      val stages = Set(enable(s,t,0),copy(s,t,0,source(c.packed[0])),commit(s))
      val cpu = stages.map(p => u.with("slots",u.slots.set(c.slot,p)))
      val gpu = u.with("queue",execute(u.queue,s,t,[66]))
      val retire = if (settled == s) u else
        { queue:B::retire(u.queue), slots:u.slots.set(c.slot,settled) }
      acc.union(cpu).union(Set(gpu,retire))
    }).exclude(Set(u))

  run deviceSlotOrdersTest = {
    val ready = acquired(F::narrow)
    val q = B::issuePacked(B::issuePacked(ready,[B::b],false),[B::a],false)
    val start = { queue:q, slots:q.fifo.foldl(Map(),(m,c) =>
      m.put(c.slot,reserve(empty(c.slot),c))) }
    // Two singleton reservations, each with flag, copy, commit, callback, FIFO retire.
    val states = range(0,10).foldl(Set(start),(front,_) =>
      front.fold(front,(acc,u) => acc.union(edges(u))))
    assert(states.size() == 31 and states.forall(u => {
      val remaining = u.queue.fifo
      and {
        edges(u).subseteq(states), edges(u) == Set() iff remaining == [],
        edges(u).forall(v => progress(v,0)+progress(v,1) == progress(u,0)+progress(u,1)+1),
        progress(u,0)+progress(u,1) == 10 iff remaining == [],
        remaining.indices().forall(i => {
          val c = remaining[i]
          val slot = u.slots.get(c.slot)
          not(c.signaled) or (slot.mode == Committed and
            c.outputs == [if (c.packed[0].key.row == B::b) 66 else 0])
        }),
        remaining != [] or (u.queue.rows.get(B::b).result.head().value == 66 and
          u.queue.rows.get(B::a).result.head().value == 0 and
          u.slots.get(0).mode == Free and u.slots.get(1).mode == Free),
      }
    }))
  }

  // Successful serial rounds reuse the retired physical allocation. The
  // byte reviewer consumes each value read from this command's device words.
  pure def round(q: B::S,free: Slot,pack: List[int],scores: List[int]): { batch: B::S, slot: Slot } = {
    val issued = B::issuePacked(q,pack,false)
    val c = issued.fifo.head()
    val slot = load(free,c)
    val signaled = execute(issued,slot,ticket(c),scores)
    val saved = B::retire(signaled)
    { batch:pack.foldl(saved,(acc,id) => P::take(acc,id)), slot:release(signaled,slot,ticket(c)) }
  }
  run deviceToStreamTest = {
    val r1 = round(acquired(F::regular),empty(0),[B::b,B::a],[193,0])
    val r2 = round(collect(r1.batch,B::both),r1.slot,[B::a,B::b],[4,2])
    val world = {batch:r2.batch,writers:Map(B::a -> W::attachWith(r2.batch,B::a,1,10,P::frame),
                                            B::b -> W::attachWith(r2.batch,B::b,1,11,P::frame))}
    val parked = W::issue(W::service(world,B::a,W::Count(2)),B::a)
    val firstFlush = P::flush(parked,B::b)
    val r3 = round(collect(firstFlush.batch,Set(B::b)),r2.slot,[B::b],[193])
    val r4 = round(collect(r3.batch,Set(B::b)),r3.slot,[B::b],[3])
    val sent = P::flush(W::nextCutWith(firstFlush.with("batch",r4.batch),B::b,P::frame),B::b)
    assert(and {
      r1.slot.ticket._3+3 == r4.slot.ticket._3, r4.slot.mode == Free,
      r2.batch.rows.get(B::b).outbox == [P::expected(B::b,1),P::expected(B::b,2)],
      sent.writers.get(B::a) == parked.writers.get(B::a), sent.batch.rows.get(B::a) == r2.batch.rows.get(B::a),
      sent.batch.rows.get(B::b).sent == 4,
      firstFlush.writers.get(B::b).accepted == [100,97,116,97,58,32,91,49,50,10,10],
      sent.writers.get(B::b).accepted == [100,97,116,97,58,32,44,49,50,93,10,10],
    })
  }
}
