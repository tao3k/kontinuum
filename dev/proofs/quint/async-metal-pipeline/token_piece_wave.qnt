// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module token_piece_wave {
  import structured_batch as B from "./structured_batch"
  import structured_writer as W from "./structured_writer"
  import structured_row as R from "./structured_row"
  import output_domain as D from "./output_domain"

  // A finite streaming language of JSON arrays containing one or more 12s.
  // States 0,1,2,3,4 mean start, awaiting '1', awaiting '2', after an
  // element, and closed. Only the last two authorize an application cut.
  pure def byteStep(q: int, v: int): int =
    if (q == 0 and v == 91) 1 else if (q == 1 and v == 49) 2 else if (q == 2 and v == 50) 3
    else if (q == 3 and v == 44) 1 else if (q == 3 and v == 93) 4 else -1
  pure val ids = Set(0,1,2,3,4,5,66,67,193)
  pure def spelling(q: int, t: int): List[int] =
    if (t == 0) [91] else if (t == 1 or t == 66) [91,49] else if (t == 2) [50]
    else if (t == 3) [50,93] else if (t == 4) [49,50,93] else if (t == 5) [91,49,120]
    else if (t == 67) [44] else if (t == 193 and q == 0) [91,49]
    else if (t == 193 and q == 3) [44,49] else []
  pure def post(k: R::Key, t: int): int = {
    val bytes = spelling(k.lr,t)
    if (not(D::content(k.ctx.domain,t)) or bytes == [] or (t == 66 and k.ctx.facts == 6)) -1
    else bytes.foldl(k.lr,byteStep)
  }
  pure def prepare(s: B::S, rows: Set[int]): B::S = {
    val started = rows.fold(s,(acc,id) => B::startMask(acc,id))
    B::scan(rows.fold(started,(acc,id) => {
      val k = B::binding(acc.rows.get(id),id)
      B::shards(id).fold(acc,(u,i) => B::storeShard(u,id,k,i,
        ids.filter(t => t/R::tokenWidth(k) == i and post(k,t) >= 0)))
    }))
  }
  // Symbolic logits rank the preferred ID first and otherwise tie. Output
  // ordinals come from the issued table, including a reversed two-row pack.
  pure def retained(s: B::S, pack: List[int], prefer: int -> int): B::S = {
    val issued = B::issuePacked(s,pack,false)
    val cmd = issued.fifo.head()
    val out = cmd.packed.foldl([], (acc,m) => acc.append(m.allowed.fold(-1,(best,t) =>
      if (t == prefer.get(m.key.row) or best < 0 or (best != prefer.get(m.key.row) and t < best)) t else best)))
    B::retire(B::returnPayload(issued,B::commandKey(cmd),out))
  }
  pure def review(s: B::S, id: int): B::S = {
    val busy = B::startCheck(s,id)
    val r = busy.rows.get(id)
    val k = r.origin.head().key
    val t = r.result.head().value
    val q = post(k,t)
    B::deliverReview(busy,id,r.origin,t,if (q >= 0) [q] else [],spelling(k.lr,t),Set(3,4).contains(q))
  }
  pure def take(s: B::S, id: int): B::S = B::accept(review(s,id),id)
  pure val ready = prepare(B::prefilled,B::both)
  pure val packed = retained(ready,[B::b,B::a],Map(B::a -> 0,B::b -> 193))
  pure val first = take(take(packed,B::a),B::b)
  pure val following = prepare(first,B::both)
  pure val second = retained(following,[B::a,B::b],Map(B::a -> 4,B::b -> 2))
  pure val sealed = take(take(second,B::b),B::a)
  pure def expected(id: int, pos: int): B::Piece = {
    val choice = if (id == B::a) [0,4] else [193,2,193,3]
    val states = if (id == B::a) [0,1] else [0,2,3,2]
    val t = choice[pos-1]
    {stream:id,pos:pos,value:t,bytes:spelling(states[pos-1],t)}
  }

  // ASCII single-line deltas and a fixed SSE envelope. The rendering reads
  // adopted bytes. ID 193 produces different bytes at the two checkpoints.
  pure def frame(xs: List[B::Piece]): List[int] = [100,97,116,97,58,32].concat(W::fixture(xs)).concat([10,10])
  pure val attached = {batch:sealed,writers:Map(B::a -> W::attachWith(sealed,B::a,1,10,frame),
                                              B::b -> W::attachWith(sealed,B::b,1,11,frame))}
  pure def flush(s: W::World, id: int): W::World =
    W::service(W::service(s,id,W::Count(s.writers.get(id).bytes.length())),id,W::FlushOk)

  run pieceBindingTest = {
    val k = B::binding(ready.rows.get(B::a),B::a)
    val a = first.rows.get(B::a)
    val b = first.rows.get(B::b)
    val busy = B::startCheck(second,B::b)
    val original = busy.rows.get(B::b).origin
    val token = busy.rows.get(B::b).result.head().value
    val stale = original.head().with("key",original.head().key.with("lr",1))
    val waiting = B::startMask(first,B::b)
    val bKey = B::binding(b,B::b)
    assert(and {
      Set(ready,packed,first,following,second,sealed).forall(u => B::safeWith(u,expected)),
      ready.rows.get(B::a).mask.head().allowed == Set(0,1,66,193),
      post(k,5) < 0, byteStep(k.lr,spelling(k.lr,5)[0]) >= 0,
      post(k.with("ctx",k.ctx.with("facts",6)),66) < 0, post(k,1) == post(k,66),
      a.pieces == b.pieces, a.cursor == 1, b.cursor == 2,
      B::storeShard(waiting,B::b,bKey.with("lr",1),0,Set(4)) == waiting,
      following.rows.get(B::a).mask.head().allowed == Set(4), following.rows.get(B::b).mask.head().allowed == Set(2,3),
      B::deliverReview(busy,B::b,[stale],token,[3],[50],true) == busy,
      B::deliverReview(busy,B::b,original,3,[4],[50,93],true) == busy,
      sealed.rows.get(B::a).sealedCursor == 4, sealed.rows.get(B::b).sealedCursor == 3,
      W::fixture(sealed.rows.get(B::a).outbox) == [91,49,50,93], W::fixture(sealed.rows.get(B::b).outbox) == [91,49,50],
    })
  }

  run pieceBackpressureTest = {
    val parked = W::issue(W::service(attached,B::a,W::Count(2)),B::a)
    val free = flush(parked,B::b)
    val afterThird = take(retained(prepare(free.batch,Set(B::b)),[B::b],Map(B::b -> 193)),B::b)
    val finalRow = take(retained(prepare(afterThird,Set(B::b)),[B::b],Map(B::b -> 3)),B::b)
    val out = W::nextCutWith(free.with("batch",finalRow),B::b,frame)
    val done = flush(out,B::b)
    assert(and {
      Set(free.batch,afterThird,finalRow,done.batch).forall(u => B::safeWith(u,expected)),
      B::startMask(free.batch,B::a) == free.batch,
      afterThird.rows.get(B::b).staging.head().value == 193, afterThird.rows.get(B::b).staging.head().bytes == [44,49],
      free.writers.get(B::b).accepted == [100,97,116,97,58,32,91,49,50,10,10],
      done.writers.get(B::b).accepted == [100,97,116,97,58,32,44,49,50,93,10,10],
      done.batch.rows.get(B::b).sent == 4, done.batch.rows.get(B::b).sealedCursor == 4,
      done.writers.get(B::a) == parked.writers.get(B::a), done.batch.rows.get(B::a) == sealed.rows.get(B::a),
    })
  }

  run pieceRollbackTest = {
    val free = flush(attached,B::b)
    val third = take(retained(prepare(free.batch,Set(B::b)),[B::b],Map(B::b -> 67)),B::b)
    val saved = retained(prepare(third,Set(B::b)),[B::b],Map(B::b -> 4))
    val orig = saved.rows.get(B::b).origin
    val busy = B::startCheck(saved,B::b)
    val refused = B::deliverReview(busy,B::b,orig,4,[4],[49,50,93],false)
    val retry = B::reject(refused,B::b)
    val retried = prepare(retry,Set(B::b))
    // Independently admit B with the same post-element cursor and a fixed
    // three-byte payload reservation before either token of its first cut.
    val ctx = B::initial.activePlan
    val small = B::updateRow(B::initial,B::b,B::admittedRow(ctx,3,3))
    val resident = B::throughGpu(B::encodeReturn(B::encodeStart(small,B::b),B::b),Set(B::b),true)
    val prefix = take(retained(prepare(resident,Set(B::b)),[B::b],Map(B::b -> 67)),B::b)
    val full = review(retained(prepare(prefix,Set(B::b)),[B::b],Map(B::b -> 4)),B::b)
    assert(and {
      third.rows.get(B::b).cursor == 1, third.rows.get(B::b).sealedCursor == 3,
      B::accept(refused,B::b) == refused, B::accept(full,B::b) == full,
      B::reject(full,B::b).rows.get(B::b).cursor == 3,
      retry.rows.get(B::b).cursor == 3, retry.rows.get(B::b).pieces == 2, retry.rows.get(B::b).staging == [],
      retry.rows.get(B::b).lastWrite == free.batch.rows.get(B::b).lastWrite,
      retried.rows.get(B::b).mask.head().allowed == Set(67,193),
      B::deliverReview(retried,B::b,orig,4,[4],[49,50,93],true) == retried,
    })
  }
}
