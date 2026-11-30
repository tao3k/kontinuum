// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module tool_prefill_decode {
  // One service opportunity, two live branches, B has one pending input.
  pure val chunks = Set(1, 2, 3)
  type Plan = { compatible: bool, current: bool, mixedCausal: bool, rowOutputs: bool,
                partial: Set[int], finalSizes: Set[int] }
  pure val plan = { compatible: true, current: true, mixedCausal: true, rowOutputs: true,
                    partial: Set(1, 2), finalSizes: Set(3) }
  pure def certified(p: Plan, remaining: int): Set[int] =
    if (p.compatible and p.current and p.mixedCausal and p.rowOutputs)
      chunks.filter(k => k <= remaining and
        (if (k == remaining) p.finalSizes.contains(k) else p.partial.contains(k)))
    else Set()

  // k=-1 means no B command, k=0 is B alone. Eligible and timely are
  // shape-specific sets; membership of 3 says nothing about 1 or 2.
  pure def choose(cap: int, slots: int, writableA: int, eligible: Set[int], timely: Set[int],
                  bReadyAndGranted: bool, singleton: bool): int = {
    val mixed = eligible.intersect(timely).filter(k =>
      slots >= 2 and k > 0 and k <= writableA and k + 1 <= cap)
    if (not(bReadyAndGranted) or slots < 1 or cap < 1) -1
    else mixed.fold(if (singleton) 0 else -1, (best, k) => if (k > best) k else best)
  }
  run allBudgetsTest = assert(0.to(4).forall(cap => 0.to(2).forall(slots =>
    0.to(3).forall(writable => chunks.powerset().forall(eligible => chunks.powerset().forall(timely => {
      val k = choose(cap, slots, writable, eligible, timely, true, true)
      val feasible = chunks.filter(n => n < cap and n <= writable and slots == 2
        and eligible.contains(n) and timely.contains(n))
      if (cap == 0 or slots == 0) k == -1
      else if (feasible == Set()) k == 0
      else feasible.contains(k) and feasible.forall(n => n <= k)
    }))))))
  run capabilityTest = assert(and {
    certified(plan,3) == chunks,
    certified({ ...plan, mixedCausal: false },3) == Set(),
    certified({ ...plan, compatible: false },3) == Set(),
    certified({ ...plan, current: false },3) == Set(),
    certified({ ...plan, rowOutputs: false },3) == Set(),
    certified({ ...plan, partial: Set(), finalSizes: Set(1,3) },3) == Set(3),
    certified(plan,2) == Set(1),
    choose(4,2,3,chunks,chunks,false,true) == -1,
    choose(4,2,3,Set(),chunks,true,false) == -1,
    choose(4,2,3,chunks,chunks,true,false) == 3,
  })

  // Source positions identify results even when two model tokens would be equal.
  type Cell = { root: int, pos: int }
  pure val b = { root: 52, pos: 21 }
  pure def a(i: int): Cell = { root: 41, pos: 12 + i }
  pure def packed(k: int): List[Cell] = List(b, a(0), a(1), a(2)).slice(0,1+k)
  pure def visibleKeys(rows: List[Cell], segmentStart: int, queryIndex: int): Set[Cell] = {
    val first = rows.nth(segmentStart)
    val prefix = 0.to(first.pos-1).map(i => { root: first.root, pos: i })
    prefix.union(segmentStart.to(queryIndex).map(i => rows.nth(i)))
  }
  run causalLayoutTest = {
    val allLayouts = 0.to(3).forall(k => 0.to(k).forall(i => {
      val rows = packed(k)
      val q = rows.nth(i)
      visibleKeys(rows, if (i == 0) 0 else 1, i) == 0.to(q.pos).map(j => { root: q.root, pos: j })
    }))
    // A global triangular mask on the flattened batch would expose B to A.
    assert(allLayouts and visibleKeys(packed(3),0,1).contains(b)
      and not(visibleKeys(packed(3),1,1).contains(b)))
  }
  type State = { stage: str, cap: int, free: int, held: int, k: int, rows: List[Cell],
                 aEnd: int, aLogits: List[Cell], bStream: List[Cell] }
  pure def start(cap: int): State = { stage: "deviceBusy", cap: cap, free: cap, held: 0, k: 0,
    rows: [], aEnd: 12, aLogits: [], bStream: [] }
  pure def openSlot(s: State): State = { ...s, stage: "ready" }
  pure def issue(s: State, k: int): State = { ...s, stage: "flight", held: 1+k,
    free: s.free-1-k, k: k, rows: packed(k) }
  pure def retire(s: State): State = { ...s, stage: "retired", held: 0, free: s.free+s.held }
  pure def deliverA(s: State): State =
    if (s.stage != "retired" or s.aEnd != 12 or s.k == 0) s
    else { ...s, aEnd: 12+s.k, aLogits: if (s.k == 3) [s.rows.nth(s.k)] else [] }
  pure def deliverB(s: State): State =
    if (s.stage != "retired" or s.bStream != []) s
    else { ...s, bStream: [s.rows.nth(0)] }
  pure def bSteps(s: State): Set[State] =
    if (s.stage == "deviceBusy") Set(openSlot(s))
    else if (s.stage == "ready")
      // Vary the writable extent to cover every distinct dispatch outcome.
      0.to(3).map(w => issue(s, choose(s.cap,2,w,certified(plan,3),chunks,true,true)))
    else if (s.stage == "flight") Set(retire(s))
    else Set(deliverB(s))
  pure def successors(s: State): Set[State] = bSteps(s).union(Set(s,deliverA(s)))
  pure def safe(s: State): bool = {
    val submitted = s.stage == "flight" or s.stage == "retired"
    and {
      s.free >= 0, s.held >= 0, s.free + s.held == s.cap,
      if (s.stage == "flight") s.held == s.rows.length() else s.held == 0,
      if (submitted) s.rows.length() == 1+s.k and s.rows.length() <= s.cap
        and s.rows.nth(0) == b and 0.to(s.k-1).forall(i => s.rows.nth(i+1) == a(i))
        else s.rows == [],
      s.aEnd == 12 or (s.stage == "retired" and s.aEnd == 12+s.k),
      s.aLogits == (if (s.aEnd == 15) [a(2)] else []),
      s.bStream == [] or (s.stage == "retired" and s.bStream == [b]),
    }
  }
  pure def rank(s: State): int =
    if (s.bStream != []) 4 else if (s.stage == "retired") 3 else if (s.stage == "flight") 2
    else if (s.stage == "ready") 1 else 0
  pure def advancesB(s: State, choices: Set[State]): bool =
    choices != Set() and choices.forall(t => rank(t) > rank(s))
  pure val reachable = {
    val initial = 1.to(4).map(c => start(c))
    1.to(6).fold(initial,(allStates,_) => allStates.fold(allStates,(acc,s) => acc.union(successors(s))))
  }
  run closureAndProgressTest = assert(reachable.forall(s => {
    val edges = successors(s)
    and {
      safe(s), edges.subseteq(reachable), edges.forall(t => rank(t) >= rank(s)),
      s.bStream != [] or advancesB(s,bSteps(s)),
      // Delivering A or stuttering cannot take B's next transition away.
      rank(deliverA(s)) == rank(s),
    }
  }))
  run splitAndCallbackTest = {
    val ready = openSlot(start(4))
    val full = retire(issue(ready,3))
    val part = deliverA(retire(issue(ready,2)))
    val solo = issue(ready,choose(4,2,3,chunks,Set(),true,true))
    assert(and {
      reachable.contains(full), reachable.contains(part), reachable.contains(solo),
      deliverB(full).bStream == [b], deliverB(full).aEnd == 12,
      deliverB(deliverA(full)) == deliverA(deliverB(full)),
      deliverB(deliverB(full)) == deliverB(full),
      part.aEnd == 14, part.aLogits == [], deliverB(part).bStream == [b],
      solo.k == 0, deliverB(retire(solo)).bStream == [b],
      // Fault injections: spend B's reserved position, publish A's logits to B,
      // or issue a sampled token after a partial prefill.
      not(safe(issue(openSlot(start(3)),3))),
      not(safe({ ...full, bStream: [full.rows.nth(3)] })),
      not(safe({ ...part, aLogits: [a(1)] })),
      // A policy which waits for A's mailbox leaves a retired B at the
      // same rank indefinitely when that independent mailbox is delayed.
      not(advancesB(full,Set(if (full.aEnd == 12) full else deliverB(full)))),
      advancesB(full,Set(deliverB(full))),
    })
  }
}
