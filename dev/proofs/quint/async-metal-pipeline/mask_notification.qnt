// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module mask_notification {
  import structured_batch as B from "./structured_batch"
  import token_piece_wave as P from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"
  import structured_row as R from "./structured_row"

  // One open, unpromoted Gerbil channel, one consumer. Positions are
  // decoded from tail_word. Lists of length zero/one denote optional owners.
  type Ring = { head: int, tail: int, seq: int, writer: List[R::Key],
                payload: List[R::Key], reader: List[R::Key] }
  pure val empty: Ring = { head: 0, tail: 0, seq: 0, writer: [], payload: [], reader: [] }
  pure def full(r: Ring): bool = r.seq < 2*r.tail
  pure def readable(r: Ring): bool = r.seq == 2*r.head+1
  pure def reserve(r: Ring,k: R::Key): Ring =
    if (r.seq == 2*r.tail) { ...r, tail: r.tail+1, writer: [k] } else r
  pure def publish(r: Ring,k: R::Key): Ring =
    if (r.writer == [k]) { ...r, writer: [], payload: [k], seq: 2*(r.tail-1)+1 } else r
  pure def claim(r: Ring): Ring =
    if (readable(r)) { ...r, head: r.head+1, reader: r.payload } else r
  pure def recycle(r: Ring): Ring =
    if (r.reader != []) { ...r, seq: 2*r.head, reader: [], payload: [] } else r

  type Work = { batch: B::S, ring: Ring, offering: Set[R::Key], returning: Set[R::Key], nextScan: int }
  pure def load(s: Work): int =
    B::workers(s.batch)+s.offering.size()+s.ring.writer.length()+s.returning.size()
  pure def startMask(s: Work,id: int): Work =
    if (load(s)+B::shards(id).size() <= 7) s.with("batch",B::startMask(s.batch,id)) else s
  pure def store(s: Work,id: int,i: int): Work = {
    val k = B::binding(s.batch.rows.get(id),id)
    val bits = P::ids.filter(t => t/R::tokenWidth(k) == i and P::post(k,t) >= 0)
    val b = B::publishShard(s.batch,id,k,i,bits)
    if (b == s.batch) s else
      { ...s, batch: b, offering: if (b.rows.get(id).done == B::shards(id))
          s.offering.union(Set(k)) else s.offering }
  }
  pure def storeAll(s: Work,id: int): Work = B::shards(id).fold(s,(acc,i) => store(acc,id,i))
  // A full observation returns false. A successful CAS retains the worker
  // through sequence publication and the wrapper's waiter signal/return.
  pure def attempt(s: Work,k: R::Key): Work =
    if (not(s.offering.contains(k)) or s.ring.seq > 2*s.ring.tail) s else
      { ...s, offering: s.offering.exclude(Set(k)), ring: reserve(s.ring,k) }
  pure def post(s: Work,k: R::Key): Work =
    if (s.ring.writer != [k]) s else
      { ...s, ring: publish(s.ring,k), returning: s.returning.union(Set(k)) }
  pure def returned(s: Work,k: R::Key): Work = s.with("returning",s.returning.exclude(Set(k)))
  pure def armed(s: Work): bool = s.nextScan >= 0 and s.nextScan%8 == 2
  pure def visit(s: Work,t: int): Work =
    if (armed(s) and t == s.nextScan) { ...s, batch: B::scheduledScan(s.batch,t), nextScan: t+8 } else s
  pure def take(s: Work): Work = s.with("ring",claim(s.ring))
  pure def finishTake(s: Work): Work =
    if (s.ring.reader == []) s else { ...s, ring: recycle(s.ring), batch: B::collectRows(s.batch) }

  pure val fresh: Work = { batch: B::prefilled, ring: empty, offering: Set(), returning: Set(), nextScan: 2 }
  pure val started = startMask(startMask(fresh,B::a),B::b)
  pure val ka = B::binding(started.batch.rows.get(B::a),B::a)
  pure val kb = B::binding(started.batch.rows.get(B::b),B::b)
  pure val stored = storeAll(storeAll(started,B::a),B::b)
  pure val hole = attempt(attempt(stored,ka),kb)

  pure def ringEdges(s: Work): Set[Work] =
    Set(take(s),finishTake(s),visit(s,2)).union(Set(ka,kb).fold(Set(),(xs,k) =>
      xs.union(Set(attempt(s,k),post(s,k),returned(s,k))))).exclude(Set(s))
  pure def handoffRank(s: Work): int = {
    val published = s.ring.tail-s.ring.writer.length()
    val exited = published-s.returning.size()
    val recycled = s.ring.head-s.ring.reader.length()
    val adopted = B::both.filter(id => s.batch.rows.get(id).phase == B::Ready).size()
    2-s.offering.size()+s.ring.tail+published+exited+s.ring.head+recycled+adopted+
      (if (s.nextScan > 2) 1 else 0)
  }
  run handoffOrdersTest = {
    val domain = 1.to(14).fold(Set(stored),(states,_) =>
      states.fold(states,(acc,s) => acc.union(ringEdges(s))))
    assert(and {
      domain.contains(hole),
      domain.forall(s => and {
        ringEdges(s).subseteq(domain), ringEdges(s).forall(u => handoffRank(s) < handoffRank(u)),
        load(s) <= 7, s.batch.bell == -1,
        B::safeWithScan(s.batch,P::expected,armed(s)),
        B::both.forall(id => visit(s,2).batch.rows.get(id).phase == B::Ready),
        ringEdges(s) != Set() or (load(s) == 0 and s.ring.head == s.ring.tail and
          s.ring.seq == 2*s.ring.head and B::both.forall(id => s.batch.rows.get(id).phase == B::Ready)),
      }),
    })
  }

  pure def runRows(s: Work,pack: List[int], prefer: int -> int): Work = {
    val ret = s.with("batch",P::retained(s.batch,pack,prefer))
    pack.foldl(ret,(acc,id) => if (load(acc) < 7) acc.with("batch",P::take(acc.batch,id)) else acc)
  }
  pure def nextMask(s: Work,id: int,t: int): Work = {
    val k = B::binding(s.batch.rows.get(id),id)
    visit(attempt(storeAll(startMask(s,id),id),k),t)
  }
  run stalledNotifierTest = {
    val early = visit(store(started,B::b,0),2)
    val noTimer = hole.with("nextScan",-1)
    val second = runRows(visit(hole,2),[B::b,B::a],Map(B::a -> 0,B::b -> 193))
    val aStart = startMask(second,B::a)
    val aReady = nextMask(second,B::a,10)
    val bReady = nextMask(aReady,B::b,18)
    val sealed = runRows(bReady,[B::a,B::b],Map(B::a -> 4,B::b -> 2))
    val writers = { batch: sealed.batch, writers: Map(
      B::a -> W::attachWith(sealed.batch,B::a,1,10,P::frame),
      B::b -> W::attachWith(sealed.batch,B::b,1,11,P::frame)) }
    val parked = W::issue(W::service(writers,B::a,W::Count(1)),B::a)
    val firstFlush = P::flush(parked,B::b)
    val saturated = sealed.with("batch",firstFlush.batch)
    val bThird = runRows(nextMask(saturated,B::b,26),[B::b],Map(B::b -> 193))
    val bFourth = runRows(nextMask(bThird,B::b,34),[B::b],Map(B::b -> 3))
    val following = W::nextCutWith(firstFlush.with("batch",bFourth.batch),B::b,P::frame)
    val lastFlush = P::flush(following,B::b)
    val sent = bFourth.with("batch",lastFlush.batch)
    val delayed = post(sent,ka)
    val drained = returned(finishTake(take(delayed)),ka)
    assert(and {
      load(started) == 7, early.batch.rows.get(B::b).phase == B::Masking,
      full(hole.ring), not(readable(hole.ring)), take(hole) == hole, load(hole) == 1,
      visit(hole,1) == hole, B::scan(hole.batch) == hole.batch,
      not(B::safeWithScan(noTimer.batch,P::expected,armed(noTimer))), visit(noTimer,2) == noTimer,
      B::issue(hole.batch,Set(B::b),false) == hole.batch,
      load(aStart) == 5, startMask(aStart,B::b) == aStart,
      sealed.batch == P::sealed, startMask(saturated,B::a) == saturated,
      sent.batch.rows.get(B::a) == saturated.batch.rows.get(B::a),
      lastFlush.writers.get(B::a) == parked.writers.get(B::a),
      firstFlush.writers.get(B::b).accepted == [100,97,116,97,58,32,91,49,50,10,10],
      lastFlush.writers.get(B::b).accepted == [100,97,116,97,58,32,44,49,50,93,10,10],
      Set(started,stored,hole,second,aStart,aReady,bReady,sealed,saturated,bThird,bFourth,sent,drained)
        .forall(s => load(s) <= 7 and B::safeWithScan(s.batch,P::expected,armed(s))),
      sent.batch.rows.get(B::b).sent == 4, B::safeWith(sent.batch,P::expected),
      sent.ring == hole.ring, load(sent) == 1, load(delayed) == 1,
      drained.batch == sent.batch, load(drained) == 0,
      returned(drained,ka) == drained, post(drained,ka) == drained,
    })
  }
  run consumerClaimTest = {
    val offered = attempt(stored,ka)
    val claimed = take(post(offered,ka))
    val missed = attempt(claimed,kb)
    val scanned = finishTake(missed)
    assert(and {
      claimed.ring.head == claimed.ring.tail, full(claimed.ring), not(readable(claimed.ring)),
      missed.ring == claimed.ring, not(missed.offering.contains(kb)),
      scanned.ring.seq == 2*scanned.ring.head, scanned.batch.rows.get(B::b).phase == B::Ready,
    })
  }
}
