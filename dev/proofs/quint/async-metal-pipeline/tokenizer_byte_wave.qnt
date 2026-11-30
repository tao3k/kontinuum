// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module tokenizer_byte_wave {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import structured_fixture as F from "./structured_fixture"
  import structured_writer as W from "./structured_writer"
  import token_piece_wave as T from "./token_piece_wave"

  // Two admitted immutable images. ID 0 changes from quote/C3 to quote/A.
  // The second byte of ID 4 is zero. ID 5 is mapped to zero bytes, and
  // ID 252 is a control with the same spelling as ordinary ID 2.
  pure val arena = [34,195,169,34,65,34,34,0,120,34,65]
  pure def spans(gen: int): int -> (int,int) =
    Map(0 -> (if (gen == 1) (0,2) else (9,2)),1 -> (2,2),2 -> (0,1),
      3 -> (4,2),4 -> (6,3),5 -> (11,0),6 -> (9,2),65 -> (0,2),130 -> (2,2),252 -> (0,1))
  pure def piece(gen: int,t: int): List[int] = {
    val span = spans(gen).get(t)
    arena.slice(span._1,span._1+span._2)
  }
  pure def ctx(gen: int): R::Context = { ...F::regular, tokenizer: 20+gen, incarnation: gen,
    domain: { rows:256, mapped:Set((0,6),(65,65),(130,130),(252,252)), controls:Set(252) } }
  pure def advance(q: int,byte: int): int =
    if (q == 0 and byte == 34) 1 else if (q == 1 and byte == 195) 2
    else if ((q == 2 and byte == 169) or (q == 1 and byte == 65)) 3
    else if (q == 3 and byte == 34) 4 else -1
  pure def successor(gen: int,k: R::Key,t: int): int =
    if (k.ctx.tokenizer != ctx(gen).tokenizer or not(spans(gen).keys().contains(t)) or t == 252) -1
    else { val bs = piece(gen,t)
      if (bs == []) -1 else bs.foldl(k.lr,advance) }
  pure def resident(gen: int): B::S = {
    val s = B::initialize(ctx(gen),F::baseline(ctx(gen)))
    B::throughGpu(B::encodeReturn(B::encodeReturn(B::encodeStart(B::encodeStart(s,B::a),B::b),B::b),B::a),B::both,true)
  }

  type Grant = { generation: int, original: R::Key }
  type Review = { origin: R::Origin, token: int }
  type Scope = { grant: Grant, pending: Set[int], review: List[Review], closing: bool }
  type S = { batch: B::S, current: int, residentImages: Set[int], scopes: Set[Scope] }
  pure val cold = {batch:resident(1),current:1,residentImages:Set(1),scopes:Set()}
  pure def grant(s: S,id: int): Grant = { generation:s.current, original:B::binding(s.batch.rows.get(id),id) }
  pure def owned(s: S,g: Grant): Set[Scope] = s.scopes.filter(p => p.grant == g)
  pure def permits(s: S): int = s.scopes.fold(0,(n,p) => n+p.pending.size()+p.review.length())
  pure def replace(s: S, old: Scope, fresh: Scope): S = {
    val keep = if (fresh.closing and fresh.pending == Set() and fresh.review == []) Set() else Set(fresh)
    s.with("scopes",s.scopes.exclude(Set(old)).union(keep))
  }
  pure def begin(s: S,id: int): S = {
    val g = grant(s,id)
    val batch = B::startMask(s.batch,id)
    if (batch == s.batch or owned(s,g) != Set() or not(s.residentImages.contains(g.generation))
        or permits(s)+B::shards(id).size() > 7) s else
      { ...s,batch:batch,scopes:s.scopes.union(Set({grant:g,pending:B::shards(id),review:[],closing:false})) }
  }
  pure def returned(s: S,g: Grant,shard: int): S =
    owned(s,g).fold(s,(acc,p) => {
      if (not(p.pending.contains(shard)) or not(s.residentImages.contains(g.generation))) acc else {
        val id = g.original.row
        val batch = if (p.closing) acc.batch else B::storeShard(acc.batch,id,g.original,shard,
          spans(g.generation).keys().filter(t => t/R::tokenWidth(g.original) == shard and successor(g.generation,g.original,t) >= 0))
        replace(acc.with("batch",batch),p,p.with("pending",p.pending.exclude(Set(shard))))
      }
    })
  pure def close(s: S,g: Grant): S =
    owned(s,g).fold(s,(acc,p) => replace(acc,p,p.with("closing",true)))
  pure def allReady(s: S,ids: Set[int]): S = {
    val starts = ids.fold(s,(u,id) => begin(u,id))
    val finished = ids.fold(starts,(u,id) => B::shards(id).fold(u,(v,i) => returned(v,grant(starts,id),i)))
    val scanned = finished.with("batch",B::scan(finished.batch))
    ids.fold(scanned,(u,id) => if (u.batch.rows.get(id).phase == B::RowError) close(u,grant(starts,id)) else u)
  }
  pure def check(s: S,id: int): S = {
    val g = grant(s,id)
    owned(s,g).fold(s,(u,p) => {
      val busy = B::startCheck(u.batch,id)
      if (busy == u.batch or p.closing or p.pending != Set() or permits(u) >= 7) u
      else { val row = busy.rows.get(id)
        replace(u.with("batch",busy),p,p.with("review",[{origin:row.origin.head(),token:row.result.head().value}])) }
    })
  }
  pure def finishReview(s: S,g: Grant): S =
    owned(s,g).fold(s,(u,p) => {
      if (p.review == [] or not(u.residentImages.contains(g.generation))) u
      else if (p.closing) replace(u,p,p.with("review",[]))
      else {
        val id = g.original.row
        val original = p.review.head()
        val t = original.token
        val q = successor(g.generation,g.original,t)
        val checked = B::deliverReview(u.batch,id,[original.origin],t,if (q < 0) [] else [q],piece(g.generation,t),q == 4)
        val batch = if (checked == u.batch) u.batch else if (checked.rows.get(id).reviewed == []) B::reject(checked,id) else B::accept(checked,id)
        replace(u.with("batch",batch),p,{...p,review:[],closing:true})
      }
    })
  pure def take(s: S,id: int): S = finishReview(check(s,id),grant(s,id))
  pure def sweep(s: S): S = s.with("residentImages",s.residentImages.filter(gen =>
    gen == s.current or s.scopes.exists(p => p.grant.generation == gen)))
  pure def drainEdges(u: S, grants: Set[Grant]): Set[S] = grants.fold(Set(),(out,g) =>
    out.union(B::shards(g.original.row).map(i => sweep(returned(u,g,i))))).exclude(Set(u))
  // Substitute two already-prefilled rows once the old GPU FIFO has drained.
  // Cancel the old owner rights; their runnable children still consume permits.
  pure def reload(s: S): S = {
    if (s.current != 1 or s.batch.fifo != []) s else {
      val retired = s.scopes.fold(s,(u,p) => close(u,p.grant))
      { ...retired,batch:resident(2).with("nextEpoch",s.batch.nextEpoch),current:2,
        residentImages:retired.residentImages.union(Set(2)) }
    }
  }
  pure val ready = allReady(cold,B::both)
  pure val wave = ready.with("batch",T::retained(ready.batch,[B::b,B::a],Map(B::a -> 2,B::b -> 0)))
  pure val first = take(take(wave,B::b),B::a)
  pure def singleton(s: S,id: int,t: int): S = {
    val r = allReady(s,Set(id))
    take(r.with("batch",T::retained(r.batch,[id],Map(id -> t))),id)
  }

  // A single-line SSE event with a JSON string value. This fixture's
  // language contains only quote, ASCII A and the complete C3 A9 scalar.
  pure def frame(xs: List[B::Piece]): List[int] = [100,97,116,97,58,32,34].concat(
    W::fixture(xs).foldl([], (raw,v) => raw.concat(if (v == 34) [92,34] else [v]))).concat([34,10,10])

  run exactBytesTest = {
    val aSealed = singleton(first,B::a,3)
    val writer = W::attachWith(aSealed.batch,B::a,1,10,frame)
    val parked = W::issue(W::service({batch:aSealed.batch,writers:Map(B::a -> writer)},B::a,W::Count(1)),B::a)
    val bSealed = singleton(aSealed.with("batch",parked.batch),B::b,1)
    val w = W::attachWith(bSealed.batch,B::b,1,11,frame)
    val combined = {batch:bSealed.batch,writers:parked.writers.put(B::b,w)}
    val flushed = T::flush(combined,B::b)
    val k = grant(cold,B::b).original
    assert(and {
      ready.scopes.size() == 2, permits(ready) == 0, first.scopes == Set(),
      ready.batch.rows.get(B::b).mask.head().allowed == Set(0,2,6,65),
      successor(1,k,4) < 0, [34].foldl(0,advance) == 1,
      spans(1).keys().contains(5), piece(1,5) == [], not(spans(1).keys().contains(7)),
      first.batch.rows.get(B::b).cursor == 2, first.batch.rows.get(B::b).outbox == [],
      begin(aSealed,B::a) == aSealed, W::fixture(bSealed.batch.rows.get(B::b).outbox) == [34,195,169,34],
      flushed.writers.get(B::b).accepted == [100,97,116,97,58,32,34,92,34,195,169,92,34,34,10,10],
      flushed.writers.get(B::a) == parked.writers.get(B::a), flushed.batch.rows.get(B::b).sent == 2,
    })
  }

  run sharedImageTest = {
    val seven = begin(begin(cold,B::a),B::b)
    val ga = grant(cold,B::a)
    val gb = grant(cold,B::b)
    val replaced = sweep(reload(seven))
    val drainB = B::shards(B::b).fold(replaced,(u,i) => returned(u,gb,i))
    val fresh = begin(drainB,B::b)
    val drainA = B::shards(B::a).fold(fresh,(u,i) => returned(u,ga,i))
    val reclaimed = sweep(drainA)
    // Include every ordering of the seven original returns. An old image is
    // eligible for reclamation exactly when its last child has returned.
    val grants = Set(ga,gb)
    val graph = 1.to(7).fold(Set(replaced),(layer,_) => layer.fold(layer,(out,u) => out.union(drainEdges(u,grants))))
    assert(and {
      permits(seven) == 7, seven.scopes.size() == 2, permits(replaced) == 7, begin(replaced,B::b) == replaced,
      permits(fresh) == 7, fresh.scopes.size() == 2, drainA.batch == fresh.batch,
      reclaimed.residentImages == Set(2), permits(reclaimed) == 3,
      returned(reclaimed,ga,0) == reclaimed, returned(reclaimed,gb,0) == reclaimed,
      graph.size() == 128, graph.forall(u => {
        val edges = drainEdges(u,grants)
        u.batch == replaced.batch and u.residentImages.contains(1) == (permits(u) > 0) and permits(u) <= 7 and
          edges.subseteq(graph) and ((edges == Set()) == (permits(u) == 0)) and
          edges.forall(v => permits(v)+1 == permits(u))
      }),
    })
  }

  run reviewerLifetimeTest = {
    val before = check(wave,B::b)
    val old = grant(wave,B::b)
    val switched = sweep(reload(before))
    val replacement = singleton(switched,B::b,0)
    val finalState = sweep(finishReview(replacement,old))
    assert(and {
      before.scopes.size() == 2, permits(before) == 1,
      switched.residentImages == Set(1,2), permits(switched) == 1,
      first.batch.rows.get(B::b).staging.head().bytes == [34,195],
      replacement.batch.rows.get(B::b).staging.head().bytes == [34,65],
      finalState.batch == replacement.batch, finalState.batch.rows.get(B::b).cursor == 3,
      finalState.residentImages == Set(2), finishReview(finalState,old) == finalState,
    })
  }
}
