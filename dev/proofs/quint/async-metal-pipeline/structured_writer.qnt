// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module structured_writer {
  import structured_batch as B from "./structured_batch"

  type Key = { branch: int, incarnation: int, connection: int, cutEnd: int }
  type Op = { key: Key, serial: int, offset: int }
  type Phase = Open | Closing | Abandoned | Flushed
  type Reply = Count(int) | Blocked | FlushOk | FailedAfter(int)
  type Writer = { key: Key, bytes: List[int], accepted: List[int], serial: int, cursor: int,
                  pending: bool, phase: Phase }
  type World = { batch: B::S, writers: int -> Writer }

  // The unframed writer fixture receives the owner's sealed byte image.
  pure def fixture(pieces: List[B::Piece]): List[int] =
    pieces.foldl([], (buf,p) => buf.concat(p.bytes))
  pure def attachWith(s: B::S, id: int, life: int, conn: int, render: List[B::Piece] => List[int]): Writer = {
    val r = s.rows.get(id)
    { key: { branch: id, incarnation: life, connection: conn, cutEnd: r.committed },
      bytes: render(r.outbox), accepted: [], serial: 0, cursor: 0, pending: false, phase: Open }
  }
  pure def attach(s: B::S, id: int, life: int, conn: int): Writer = attachWith(s,id,life,conn,fixture)
  pure val cold = { batch: B::sealedCuts,
    writers: Map(B::a -> attach(B::sealedCuts,B::a,1,10), B::b -> attach(B::sealedCuts,B::b,1,11)) }
  pure def putWriter(s: World, id: int, w: Writer): World =
    s.with("writers",s.writers.set(id,w))
  pure def operation(w: Writer): Op = { key: w.key, serial: w.serial, offset: w.cursor }
  pure def issue(s: World, id: int): World = {
    val w = s.writers.get(id)
    if (w.phase != Open or w.pending) s
    else putWriter(s,id,{ ...w, serial: w.serial+1, pending: true })
  }
  pure def cancel(s: World, id: int): World = {
    val w = s.writers.get(id)
    if (w.phase != Open) s else
      putWriter(s,id,w.with("phase",if (w.pending) Closing else Abandoned))
  }
  // The old row has left model service. A separately admitted replacement
  // arrives with a sealed cut; its branch number and cut end can repeat.
  pure def rebind(s: World, id: int, r: B::Row, life: int, conn: int): World = {
    val w = s.writers.get(id)
    if (w.phase != Abandoned or w.pending or life <= w.key.incarnation or
        conn == w.key.connection or r.outbox.length() == 0) s else {
      val batch = B::updateRow(s.batch,id,r)
      putWriter(s.with("batch",batch),id,attach(batch,id,life,conn))
    }
  }
  // Count(n) specifies known local acceptance of n fresh suffix bytes.
  // FlushOk also establishes that the backend no longer borrows the image.
  // FailedAfter(n) quantifies over the prefix possibly accepted by the sink;
  // the writer receives only failure and never uses n to retry.
  pure def receiveImage(w: Writer, op: Op, reply: Reply): Writer = {
    val remaining = w.bytes.length()-w.cursor
    if (not(w.pending) or operation(w) != op) w else {
      val retired = w.with("pending",false)
      val after = if (w.phase == Closing) Abandoned else Open
      match reply {
        | Blocked => retired.with("phase",after)
        | Count(n) => if (n <= 0 or n > remaining) w else
          { ...retired, phase: after, cursor: w.cursor+n,
            accepted: w.accepted.concat(w.bytes.slice(w.cursor,w.cursor+n)) }
        | FailedAfter(n) => if (n < 0 or n > remaining) w else
          { ...retired, phase: Abandoned,
            accepted: w.accepted.concat(w.bytes.slice(w.cursor,w.cursor+n)) }
        | FlushOk => if (remaining != 0) w else
          retired.with("phase",if (w.phase == Closing) Abandoned else Flushed)
      }
    }
  }
  pure def receipt(s: World, id: int, op: Op, reply: Reply): World = {
    val before = s.writers.get(id)
    val after = receiveImage(before,op,reply)
    val retired = if (before.phase!=Flushed and after.phase==Flushed) s.with("batch",B::writeChunk(s.batch,id)) else s
    putWriter(retired,id,after)
  }
  pure def service(s: World, id: int, reply: Reply): World = {
    val sent = issue(s,id)
    receipt(sent,id,operation(sent.writers.get(id)),reply)
  }
  pure def paths(s: World): Set[World] = {
    val w = s.writers.get(B::b)
    val remaining = w.bytes.length()-w.cursor
    if (w.phase == Flushed) Set() else if (remaining == 0) Set(service(s,B::b,FlushOk))
    else 1.to(remaining).map(n => service(s,B::b,Count(n)))
  }

  // Park A inside the first two-byte code point, then cover all positive
  // segmentations of B's four bytes and the final flush. Blocked completions
  // may repeat between any two services; only the operation identity changes.
  run partitionsTest = {
    val start = service(cold,B::a,Count(1))
    val domain = 1.to(5).fold(Set(start),(states,_) =>
      states.fold(states,(acc,s) => acc.union(paths(s))))
    assert(and {
      start.writers.get(B::a).accepted == [194],
      domain.exists(s => s.batch == B::saturated),
      domain.forall(s => {
        val w = s.writers.get(B::b)
        val afterBlock = service(s,B::b,Blocked)
        val other = s.writers.get(B::a)
        and {
          paths(s).subseteq(domain), other == start.writers.get(B::a),
          s.batch.rows.get(B::a) == cold.batch.rows.get(B::a),
          w.accepted == w.bytes.slice(0,w.cursor),
          afterBlock.batch == s.batch, afterBlock.writers.get(B::b).cursor == w.cursor,
          afterBlock.writers.get(B::b).accepted == w.accepted,
          if (w.phase == Flushed) and { w.accepted == w.bytes, s.batch == B::saturated,
              B::startMask(s.batch,B::b) != s.batch, paths(s) == Set() }
          else and { s.batch == B::sealedCuts, B::startMask(s.batch,B::b) == s.batch, paths(s) != Set() },
        }
      }),
    })
  }

  run staleAndDuplicateTest = {
    val pending = issue(cold,B::b)
    val old = operation(pending.writers.get(B::b))
    val retry = issue(receipt(pending,B::b,old,Blocked),B::b)
    val current = operation(retry.writers.get(B::b))
    val drained = receipt(retry,B::b,current,Count(4))
    val flushing = issue(drained,B::b)
    val flush = operation(flushing.writers.get(B::b))
    val done = receipt(flushing,B::b,flush,FlushOk)
    val refundOnPop = B::writeChunk(pending.batch,B::b)
    assert(and {
      retry != pending, current.offset == old.offset, receipt(retry,B::b,old,Count(4)) == retry,
      receipt(retry,B::b,current.with("offset",1),Count(3)) == retry,
      receipt(pending,B::b,old,FlushOk) == pending, receipt(retry,B::b,current,Count(5)) == retry,
      drained.batch == cold.batch, B::startMask(drained.batch,B::b) == drained.batch,
      receipt(flushing,B::b,current,Count(4)) == flushing,
      done.batch == B::saturated, receipt(done,B::b,flush,FlushOk) == done,
      B::startMask(refundOnPop,B::b) != refundOnPop, B::startMask(pending.batch,B::b) == pending.batch,
    })
  }

  // Run two more decode steps on B after its first flush. The same A image
  // and its parked write survive both device rounds and a second B flush.
  pure def bStep(s: B::S): B::S = {
    val ready = B::scan(B::allShards(B::startMask(s,B::b),B::b))
    B::accept(B::checked(B::throughGpu(ready,Set(B::b),false),B::b),B::b)
  }
  pure def nextCutWith(s: World, id: int, render: List[B::Piece] => List[int]): World = {
    val old = s.writers.get(id)
    val r = s.batch.rows.get(id)
    if (old.phase != Flushed or r.committed <= old.key.cutEnd or r.sent != old.key.cutEnd
        or r.outbox.length() == 0) s else
      putWriter(s,id,attachWith(s.batch,id,old.key.incarnation,old.key.connection,render))
  }
  pure def nextCut(s: World, id: int): World = nextCutWith(s,id,fixture)
  run continuedDecodeTest = {
    val parked = issue(service(cold,B::a,Count(1)),B::a)
    val first = service(service(parked,B::b,Count(4)),B::b,FlushOk)
    val one = first.with("batch",bStep(first.batch))
    val two = one.with("batch",bStep(one.batch))
    val sealed = nextCut(two,B::b)
    val split = service(sealed,B::b,Count(1))
    val stalled = service(split,B::b,Blocked)
    val end = service(service(stalled,B::b,Count(3)),B::b,FlushOk)
    assert(and {
      nextCut(one,B::b) == one, two.batch.rows.get(B::b).sent == 2,
      sealed.writers.get(B::b).key.cutEnd == 4, stalled.batch == two.batch,
      end.batch == B::nextBoundary(B::saturated), end.writers.get(B::b).accepted == fixture(end.batch.rows.get(B::b).lastWrite),
      end.writers.get(B::a) == parked.writers.get(B::a), end.writers.get(B::a).pending,
    })
  }

  run disconnectTest = {
    val start = service(cold,B::a,Count(1))
    val pending = issue(start,B::a)
    val old = operation(pending.writers.get(B::a))
    val closing = cancel(pending,B::a)
    val doneB = service(service(closing,B::b,Count(4)),B::b,FlushOk)
    val canceled = receipt(doneB,B::a,old,Count(1))
    val replacement = cold.batch.rows.get(B::a)
    val fresh = issue(rebind(canceled,B::a,replacement,2,12),B::a)
    val current = operation(fresh.writers.get(B::a))
    val unconfirmed = service(cold,B::b,Count(4))
    val stopFlush = cancel(issue(unconfirmed,B::b),B::b)
    val lateFlush = receipt(stopFlush,B::b,operation(stopFlush.writers.get(B::b)),FlushOk)
    assert(and {
      closing.writers.get(B::a).phase == Closing, closing.writers.get(B::a).pending,
      issue(closing,B::a) == closing, canceled.writers.get(B::a).phase == Abandoned,
      rebind(closing,B::a,replacement,2,12) == closing,
      rebind(fresh,B::a,replacement,3,13) == fresh,
      canceled.writers.get(B::a).accepted == [194,161], canceled.batch == B::saturated,
      receipt(fresh,B::a,old,Count(1)) == fresh, fresh.batch == B::saturated,
      service(receipt(fresh,B::a,current,Count(4)),B::a,FlushOk).batch == B::writeChunk(B::saturated,B::a),
      // Each matching field is material, even at an identical offset/serial.
      receipt(fresh,B::a,current.with("key",current.key.with("incarnation",1)),Count(1)) == fresh,
      receipt(fresh,B::a,current.with("key",current.key.with("connection",10)),Count(1)) == fresh,
      receipt(fresh,B::a,current.with("key",current.key.with("cutEnd",4)),Count(1)) == fresh,
      receipt(fresh,B::a,current.with("key",current.key.with("branch",B::b)),Count(1)) == fresh,
      lateFlush.batch == cold.batch, lateFlush.writers.get(B::b).phase == Abandoned,
      0.to(3).forall(n => {
        val lost = receipt(pending,B::a,old,FailedAfter(n))
        val w = lost.writers.get(B::a)
        and { w.phase == Abandoned, not(w.pending), w.accepted == w.bytes.slice(0,1+n),
              lost.batch == cold.batch, issue(lost,B::a) == lost, cancel(lost,B::a) == lost,
              receipt(lost,B::a,old,Count(1)) == lost }
      }),
    })
  }
}
