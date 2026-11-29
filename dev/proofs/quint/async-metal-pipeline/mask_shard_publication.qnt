// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module mask_shard_publication {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import structured_fixture as F from "./structured_fixture"
  import token_piece_wave as P from "./token_piece_wave"
  import mask_notification as M from "./mask_notification"
  import structured_writer as W from "./structured_writer"

  type Lease = { address: int, epoch: int, key: R::Key }
  type Ticket = (int,int,int)
  type Cell = { lease: Lease, owner: bool, workers: Set[int], slices: int -> Set[int],
                flags: int, flight: Set[Ticket] }
  pure def fresh(l: Lease): Cell =
    { lease: l, owner: true, workers: B::shards(l.key.row), slices: Map(), flags: 0, flight: Set() }
  pure def lease(s: B::S,id: int,addr: int,e: int): Lease =
    {address:addr,epoch:e,key:B::binding(s.rows.get(id),id)}
  pure def expected(k: R::Key,i: int): Set[int] =
    P::ids.filter(t => t/R::tokenWidth(k) == i and P::post(k,t) >= 0)
  pure def write(c: Cell,l: Lease,i: int): Cell =
    if (c.lease != l or not(c.workers.contains(i)) or c.slices.keys().contains(i)) c
    else c.with("slices",c.slices.put(i,expected(l.key,i)))
  pure def setBit(flags: int,i: int): int =
    if ((flags/(2^i))%2 == 1) flags else flags+2^i
  // Last physical use of this worker's mask slice and publication word.
  // A later hint attempt charges a worker separately and carries only a key.
  pure def release(c: Cell,l: Lease,i: int): Cell =
    if (c.lease != l or not(c.workers.contains(i)) or not(c.slices.keys().contains(i))) c
    else { ...c, workers:c.workers.exclude(Set(i)), flags:setBit(c.flags,i) }
  pure def complete(c: Cell): bool = c.flags == 2^(B::shards(c.lease.key.row).size())-1
  pure def sealed(c: Cell): Cell = B::shards(c.lease.key.row).fold(c,(s,i) => release(write(s,c.lease,i),c.lease,i))
  pure def readCell(s: B::S,id: int,c: Cell,issued: Lease): B::S = {
    val r = s.rows.get(id)
    if (not(c.owner) or issued != c.lease or issued.key != B::binding(r,id) or
        r.phase != B::Masking or not(complete(c))) s
    else {
      val ids = B::shards(id)
      // Extensional value of the immutable disjoint ranges at acquire.
      val allowed = ids.fold(Set(),(acc,i) => acc.union(c.slices.get(i)))
      B::updateRow(s,id,{ ...r, done:ids, mask:[R::empty(issued.key).with("allowed",allowed)] })
    }
  }
  pure def pin(c: Cell,l: Lease,cmd: B::Command): Cell =
    if (c.owner and complete(c) and c.lease == l and
        cmd.packed.indices().exists(i => cmd.packed[i].key == l.key))
      c.with("flight",c.flight.union(Set(B::commandKey(cmd)))) else c
  pure def retirePin(c: Cell,s: B::S,t: Ticket): Cell =
    if (s.fifo == []) c else {
      val cmd = s.fifo.head()
      if (t == B::commandKey(cmd) and B::retire(s).fifo.length()+1 == s.fifo.length())
        c.with("flight",c.flight.exclude(Set(t))) else c
    }
  pure def detach(c: Cell): Cell = c.with("owner",false)
  pure def reusable(c: Cell): bool = not(c.owner) and c.workers == Set() and c.flight == Set()
  pure def reuse(c: Cell,l: Lease): Cell =
    if (reusable(c) and l.address == c.lease.address and l.epoch > c.lease.epoch) fresh(l) else c

  pure val a = B::a
  pure val b = B::b
  pure val start = M::started.batch
  pure val la = lease(start,a,10,1)
  pure val lb = lease(start,b,11,1)
  pure def prepare(s: B::S,ca: Cell,cb: Cell): B::S =
    readCell(readCell(s,a,ca,ca.lease),b,cb,cb.lease)
  run packedPublicationTest = {
    val ca = sealed(fresh(la))
    val cb = sealed(fresh(lb))
    val joined = prepare(start,ca,cb)
    val scanned = M::visit(M::hole.with("batch",joined),2)
    val ready = scanned.batch
    val issued = B::issuePacked(ready,[b,a],false)
    val cmd = issued.fifo.head()
    val ea = detach(pin(ca,la,cmd))
    val eb = detach(pin(cb,lb,cmd))
    val signaled = B::returnPayload(issued,(1,cmd.slot,cmd.epoch),[193,0])
    val retired = B::retire(signaled)
    val first = P::take(P::take(retired,a),b)
    val aStart = M::startMask(scanned.with("batch",first),a)
    val na = lease(first,a,la.address,2)
    val nb = lease(first,b,lb.address,2)
    val ticket = (1,cmd.slot,cmd.epoch)
    val a2 = reuse(retirePin(ea,signaled,ticket),na)
    val b2 = reuse(retirePin(eb,signaled,ticket),nb)
    val aPublished = M::storeAll(aStart,a)
    val aImage = readCell(aStart.batch,a,sealed(a2),na)
    val bStart = M::startMask(M::attempt(aPublished.with("batch",aImage),na.key),b)
    val bPublished = M::storeAll(bStart,b)
    val bImage = readCell(bStart.batch,b,sealed(b2),nb)
    val scanned2 = M::visit(M::attempt(bPublished.with("batch",bImage),nb.key),10)
    val issued2 = B::issuePacked(scanned2.batch,[a,b],false)
    val cmd2 = issued2.fifo.head()
    val held2 = detach(pin(sealed(b2),nb,cmd2))
    val ticket2 = (1,cmd2.slot,cmd2.epoch)
    val returned2 = B::returnPayload(issued2,ticket2,[4,2])
    val pair = B::retire(returned2)
    val sealedBatch = P::take(P::take(pair,a),b)
    val w = {batch:sealedBatch,writers:Map(a -> W::attachWith(sealedBatch,a,1,10,P::frame),
                                          b -> W::attachWith(sealedBatch,b,1,11,P::frame))}
    val parked = W::issue(W::service(w,a,W::Count(1)),a)
    val sent = P::flush(parked,b)
    assert(and {
      joined == M::stored.batch, ca.flags == 15, cb.flags == 7, ready == P::ready,
      M::load(scanned) == 1, M::startMask(aStart,b) == aStart,
      aPublished.batch == aImage, bPublished.batch == bImage, M::load(scanned2) == 1,
      cmd.packed.length() == 2, cmd.packed[0].key == lb.key, cmd.packed[1].key == la.key,
      signaled.fifo.length() == 1, retired.fifo == [],
      reuse(ea,na) == ea, retirePin(ea,issued,ticket) == ea,
      reuse(retirePin(eb,signaled,(1,cmd.slot,cmd.epoch+1)),nb) == eb,
      a2.lease == na, b2.lease == nb, a2.flags == 0, b2.slices == Map(),
      write(b2,lb,0) == b2, held2.flight == Set(ticket2), ticket2 != ticket,
      retirePin(held2,returned2,ticket) == held2, reusable(retirePin(held2,returned2,ticket2)),
      readCell(bStart.batch,b,cb,lb) == bStart.batch, sealedBatch == P::sealed,
      sent.writers.get(a) == parked.writers.get(a),
      sent.writers.get(b).accepted == [100,97,116,97,58,32,91,49,50,10,10],
    })
  }

  pure def edges(c: Cell): Set[Cell] = B::shards(b).fold(Set(),(out,i) =>
    out.union(Set(write(c,lb,i),release(c,lb,i)))).exclude(Set(c))
  run shardOrdersTest = {
    val base = fresh(lb)
    val states = 1.to(6).fold(Set(base),(front,_) => front.fold(front,(out,c) => out.union(edges(c))))
    assert(states.size() == 27 and states.forall(c => {
      val read = readCell(start,b,c,lb)
      and {
        edges(c).subseteq(states),
        edges(c).forall(d => c.slices.keys().size()-c.workers.size() < d.slices.keys().size()-d.workers.size()),
        complete(c) == (c.workers == Set()), (read != start) == complete(c),
        not(complete(c)) or read.rows.get(b).mask == P::ready.rows.get(b).mask,
        edges(c) != Set() or complete(c),
      }
    }))
  }

  run latePublisherTest = {
    val newCtx = { ...F::regular, incarnation:2, facts:6 }
    val load = B::initialize(newCtx,F::baseline(newCtx))
    val encoded = B::encodeReturn(B::encodeStart(load,b),b)
    val replacement = B::startMask(B::throughGpu(encoded,Set(b),true),b)
    val replacementLease = lease(replacement,b,lb.address,2)
    val old = detach(Set(1,2).fold(fresh(lb),(c,i) => release(write(c,lb,i),lb,i)))
    val spare = replacementLease.with("address",12)
    val current = sealed(fresh(spare))
    val late = write(old,lb,0)
    val drained = release(late,lb,0)
    val recycled = reuse(drained,replacementLease)
    val valid = readCell(replacement,b,current,spare)
    val afterReuse = readCell(replacement,b,sealed(recycled),replacementLease)
    // Invalid allocator: an old worker writes through its captured raw address
    // after the storage was rebound. The reader's *current* key still matches.
    val partial = Set(1,2).fold(fresh(replacementLease),(c,i) => release(write(c,replacementLease,i),replacementLease,i))
    val aliased = { ...partial, slices:partial.slices.put(0,late.slices.get(0)), flags:setBit(partial.flags,0) }
    val mixed = readCell(replacement,b,aliased,replacementLease)
    val correctRow = P::retained(B::scheduledScan(valid,2),[b],Map(b -> 66))
    val wrongRow = P::retained(B::scheduledScan(mixed,2),[b],Map(b -> 66))
    assert(and {
      reuse(old,replacementLease) == old, old.workers == Set(0), readCell(replacement,b,old,lb) == replacement,
      complete(drained), release(drained,lb,0) == drained, recycled.lease == replacementLease, recycled.flags == 0,
      readCell(replacement,b,drained,lb) == replacement,
      afterReuse == valid, valid.rows.get(b).mask.head().allowed == Set(0,1,193),
      mixed.rows.get(b).mask.head().allowed.contains(66), P::post(replacementLease.key,66) < 0,
      correctRow.rows.get(b).result.head().value == 0, wrongRow.rows.get(b).result.head().value == 66,
      P::review(wrongRow,b).rows.get(b).reviewed == [],
    })
  }
}
