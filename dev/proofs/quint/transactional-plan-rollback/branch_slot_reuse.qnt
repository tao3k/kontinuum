// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module branch_slot_reuse {
  import graph_clause_handoff as G from "./graph_clause_handoff"

  type Branch = { branchId: int, incarnation: int }
  type Submission = { queueInstance: int, slotId: int, submitEpoch: int }
  type Row = { branch: Branch, submission: Submission, ticketId: int, cutId: int, generation: int, value: int }
  pure val oldBranch = { branchId: 7, incarnation: 1 }
  pure val newBranch = { ...oldBranch, incarnation: 2 }
  pure val oldKey = { queueInstance: 3, slotId: 0, submitEpoch: 41 }
  pure val newKey = { ...oldKey, submitEpoch: 42 }
  pure val clause = "literal"
  pure val w = G::workload([G::base, G::edited], Set(clause))
  pure val oldRow = { branch: oldBranch, submission: oldKey, ticketId: 0, cutId: 0,
    generation: 0, value: w.cold.get((0, clause)) }
  pure val newRow = { ...oldRow, branch: newBranch, submission: newKey, value: w.cold.get((1, clause)) }

  // A genuine R0 result has already retired and won its one-shot claim.
  // R1 publication and cancellation overtake its pending append and CPU ack.
  pure val submitted = G::initial(w)
  pure val oldClaimed = G::claim(G::fence(submitted, clause, 0), clause)
  pure val pendingVerdict = G::selectAtHead(w, G::advance(w, oldClaimed), clause)
  pure val revoked = G::cancelBranch(pendingVerdict, clause)
  pure def lane(r: G::System): G::Lane = r.lanes.get(clause)
  pure def canRebind(r: G::System): bool =
    lane(r).dev.cancelled and lane(r).dev.pins == Set()

  type State = {
    records: Branch -> G::System, borrowers: Branch -> Set[int], gpuDone: bool, visible: List[Row],
  }
  // Allocate the replacement directly at the published head. Cut, generation
  // and row ID all repeat. The old record remains addressable for CPU cleanup.
  pure def rebind(r: G::System): Set[State] = {
    val freshLane = { ...lane(submitted), certified: r.head,
      issued: [{ rev: r.head, gen: 0, value: w.cold.get((r.head, clause)) }] }
    val fresh = G::withLane({ ...submitted, head: r.head }, clause, freshLane)
    if (canRebind(r)) Set({ records: Map(oldBranch -> r, newBranch -> fresh),
      // Borrow ID 0 repeats across incarnations. The new branch also has a second reader.
      borrowers: Map(oldBranch -> Set(0), newBranch -> Set(0, 1)), gpuDone: false, visible: [] }) else Set()
  }
  pure val initial = rebind(revoked).getOnlyElement()
  pure def update(s: State, key: Branch, r: G::System): State =
    { ...s, records: s.records.set(key, r) }
  // A return models the end of final KV access, including unwind. Replay is harmless.
  pure def returnBorrow(s: State, key: Branch, id: int): State =
    if (s.borrowers.keys().contains(key))
      { ...s, borrowers: s.borrowers.set(key, s.borrowers.get(key).exclude(Set(id))) } else s
  pure def canAcknowledge(s: State, key: Branch): bool =
    s.records.keys().contains(key) and lane(s.records.get(key)).dev.cancelled and s.borrowers.get(key) == Set()
  // Closed admission makes this predicate stable across arbitrary delivery delays.
  pure def receiveAck(s: State, source: Branch, key: Branch): State =
    if (source == key and canAcknowledge(s, key))
      update(s, key, G::acknowledgeSafePoint(s.records.get(key), clause)) else s
  pure def deliverAck(s: State, source: Branch): State =
    receiveAck(s, source, source)
  pure def drain(s: State, key: Branch): State =
    update(s, key, G::drainHost(s.records.get(key), clause))

  // There is one physical slot, now occupied by newKey. Both the notification
  // and a delayed retirement request carry their independently captured key.
  pure def callback(s: State, key: Submission): State =
    if (key == newKey) update(s, newBranch, G::signalFence(s.records.get(newBranch), clause, 0)) else s
  pure def awaitTicket(s: State, key: Submission): State =
    if (key == newKey) update(s, newBranch, G::retireTicket(s.records.get(newBranch), clause, 0)) else s
  pure def claim(s: State): State = update(s, newBranch, G::claim(s.records.get(newBranch), clause))
  pure def cancel(s: State): State = {
    val r = s.records.get(newBranch)
    if (lane(r).committed == []) update(s, newBranch, G::cancelBranch(r, clause)) else s
  }

  // The output bytes and row binding arrive together. This body also permits
  // exercising an unchecked append while the replacement has a valid claim.
  pure def appendRow(s: State, row: Row): State = {
    val r = s.records.get(newBranch)
    val committed = G::commit(r, clause)
    if (r == committed) s else { ...update(s, newBranch, committed), visible: s.visible.append(row) }
  }
  pure def publish(s: State, row: Row): State =
    if (row.branch == newBranch and row.submission == newKey and row.cutId == newRow.cutId
        and row.generation == newRow.generation and row.ticketId == newRow.ticketId)
      appendRow(s, row) else s

  pure def successors(s: State): Set[State] = {
    val local = Set(s, cancel(s), returnBorrow(s, oldBranch, 0),
      returnBorrow(s, newBranch, 0), returnBorrow(s, newBranch, 1),
      drain(s, oldBranch), drain(s, newBranch), { ...s, gpuDone: true }, claim(s),
      publish(s, oldRow), publish(s, newRow), callback(s, oldKey),
      awaitTicket(s, oldKey), awaitTicket(s, newKey))
    local.union(s.records.keys().map(source => deliverAck(s, source)))
      .union(if (s.gpuDone) Set(callback(s, newKey)) else Set())
  }
  pure def safe(s: State): bool = {
    val old = lane(s.records.get(oldBranch))
    val fresh = lane(s.records.get(newBranch))
    and {
      s.records.keys().forall(b => G::safeState(w, s.records.get(b))
        and (not(lane(s.records.get(b)).cpuQuiescent) or canAcknowledge(s, b))),
      old.dev.cancelled, old.committed == [], old.drops.get(("ticket", 0)) == 1,
      s.gpuDone or (fresh.signalled == Set() and fresh.dev.pins == Set(0)),
      s.visible.length() == fresh.committed.length(), s.visible.indices().forall(i => s.visible[i] == newRow),
    }
  }
  pure def settled(s: State): bool = {
    val old = lane(s.records.get(oldBranch))
    val fresh = lane(s.records.get(newBranch))
    old.hostDrained and old.drops.get(("result", 0)) == 1 and fresh.dev.pins == Set()
      and (if (fresh.dev.cancelled) fresh.hostDrained else s.visible == [newRow])
  }
  pure val states = {
    val start = rebind(revoked)
    1.to(16).fold((start, start), (layers, _) => {
      val nextLayer = layers._2.fold(Set(), (acc, s) => acc.union(successors(s))).exclude(layers._1)
      (layers._1.union(nextLayer), nextLayer)
    })._1
  }
  pure val coverage = (states.size(),
    states.fold(0, (n, s) => n + successors(s).exclude(Set(s)).size()),
    states.filter(s => successors(s) == Set(s)).size())

  run reuseClosureTest = assert(states.forall(s => {
    val edges = successors(s)
    safe(s) and edges.subseteq(states) and (edges != Set(s) or settled(s))
      and callback(s, oldKey) == s and awaitTicket(s, oldKey) == s and publish(s, oldRow) == s
      and G::commit(s.records.get(oldBranch), clause) == s.records.get(oldBranch)
      and lane(pendingVerdict).offers.forall(d =>
        G::install(s.records.get(oldBranch), clause, d) == s.records.get(oldBranch))
      and deliverAck(s, oldBranch).records.get(newBranch) == s.records.get(newBranch)
  }))

  run reuseWitnessTest = {
    val stoppedOld = returnBorrow(initial, oldBranch, 0)
    val afterAck = drain(deliverAck(stoppedOld, oldBranch), oldBranch)
    val afterGpu = claim(awaitTicket(callback({ ...afterAck, gpuDone: true }, newKey), newKey))
    val done = publish(afterGpu, newRow)
    assert(and {
      rebind(G::cancelBranch(G::advance(w, submitted), clause)) == Set(),
      oldBranch.branchId == newBranch.branchId, oldKey.slotId == newKey.slotId,
      lane(revoked).dev.resumes == [0], not(lane(revoked).hostDrained),
      lane(afterAck.records.get(oldBranch)).hostDrained,
      lane(afterAck.records.get(newBranch)).dev.pins == Set(0),
      drain(deliverAck(afterAck, oldBranch), oldBranch) == afterAck,
      publish(afterGpu, oldRow) == afterGpu, done.visible == [newRow],
      states.contains(done), safe(done), settled(done),
    })
  }

  run reuseCancelledBorrowersTest = {
    val bothRevoked = cancel(initial)
    val oldReturned = returnBorrow(bothRevoked, oldBranch, 0)
    val oldDrained = drain(deliverAck(oldReturned, oldBranch), oldBranch)
    val replay = drain(deliverAck(returnBorrow(oldDrained, oldBranch, 0), oldBranch), oldBranch)
    val oneLeft = returnBorrow(replay, newBranch, 0)
    val lastReturned = returnBorrow(oneLeft, newBranch, 1)
    val newDrained = drain(deliverAck(lastReturned, newBranch), newBranch)
    val done = awaitTicket(callback({ ...newDrained, gpuDone: true }, newKey), newKey)
    assert(and {
      states.contains(bothRevoked), not(canAcknowledge(bothRevoked, oldBranch)),
      lane(oldDrained.records.get(oldBranch)).hostDrained,
      G::ownerLeases.union(Set(("result", 0))).forall(id => lane(oldDrained.records.get(oldBranch)).drops.get(id) == 1),
      oldDrained.records.get(newBranch) == bothRevoked.records.get(newBranch),
      oldDrained.borrowers.get(newBranch) == Set(0, 1), replay == oldDrained,
      returnBorrow(oneLeft, newBranch, 0) == oneLeft,
      drain(deliverAck(oneLeft, newBranch), newBranch) == oneLeft,
      canAcknowledge(lastReturned, newBranch), drain(lastReturned, newBranch) == lastReturned,
      receiveAck(lastReturned, oldBranch, newBranch) == lastReturned,
      G::ownerLeases.forall(id => lane(newDrained.records.get(newBranch)).drops.get(id) == 1),
      drain(deliverAck(newDrained, newBranch), newBranch) == newDrained,
      lane(newDrained.records.get(newBranch)).dev.pins == Set(0),
      publish(done, oldRow) == done, done.visible == [], states.contains(done), safe(done), settled(done),
    })
  }

  run reuseRejectAliasingTest = {
    // Drop incarnation: deliver the old final ack to a canceled replacement
    // whose worker is still borrowing KV. The ordinary revoked guard passes.
    val busy = returnBorrow(cancel(initial), oldBranch, 0)
    val byNumber = Map(newBranch.branchId -> newBranch)
    val wrongOwner = byNumber.get(oldBranch.branchId)
    val aliasDrain = drain(update(busy, wrongOwner, G::acknowledgeSafePoint(busy.records.get(wrongOwner), clause)), wrongOwner)
    // Drop epoch: a duplicate old signal and await retire a still-running GPU job.
    val bySlot = Map(newKey.slotId -> newKey)
    val wrongSubmission = bySlot.get(oldKey.slotId)
    val aliasFence = awaitTicket(callback(initial, wrongSubmission), wrongSubmission)
    val signalled = callback({ ...initial, gpuDone: true }, newKey)
    val ready = claim(awaitTicket(signalled, newKey))
    assert(and {
      states.contains(busy), not(safe(aliasDrain)), lane(aliasDrain.records.get(newBranch)).hostDrained,
      not(safe(aliasFence)), lane(aliasFence.records.get(newBranch)).dev.pins == Set(),
      awaitTicket(signalled, oldKey) == signalled, awaitTicket(signalled, newKey) != signalled,
      states.contains(ready), not(safe(appendRow(ready, oldRow))),
      not(safe(appendRow(ready, { ...oldRow, value: newRow.value }))),
      publish(ready, { ...oldRow, submission: newKey }) == ready,
      publish(ready, { ...oldRow, branch: newBranch }) == ready,
      callback(initial, { ...newKey, queueInstance: 4 }) == initial,
      callback(initial, { ...newKey, slotId: 1 }) == initial,
      deliverAck(busy, { ...newBranch, branchId: 8 }) == busy,
    })
  }
}
