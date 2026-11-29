// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module continuous_decode {
  import tool_prefill_decode as M from "./tool_prefill_decode"

  // One edge is an accepted service round. Parity flips exactly once per
  // B publication. Absolute token IDs are immaterial to recurring service.
  type State = { remaining: int, skipped: int, misses: int, parity: bool }
  type Offer = { mixed: int, solo: bool }
  type Grant = { a: int, b: int }
  pure val initial = { remaining: 3, skipped: 0, misses: 0, parity: false }
  pure val noOffer = { mixed: 0, solo: false }
  pure val soloOnly = { mixed: 0, solo: true }
  pure val allFinals = { ...M::plan, finalSizes: M::chunks }
  pure def offers(s: State): Set[Offer] = 0.to(3).fold(Set(), (acc, capA) => {
    val k = M::choose(1+capA,2,capA,M::certified(allFinals,s.remaining),M::chunks,true,true)
    acc.union(Set({ mixed: k, solo: false },{ mixed: k, solo: s.remaining > 0 }))
  })
  pure def available(o: Offer): bool = o.mixed > 0 or o.solo
  pure def choose(s: State, d: int, o: Offer): Grant =
    if (o.mixed > 0) { a: o.mixed, b: 1 }
    else if (s.remaining > 0 and s.skipped >= d and o.solo) { a: 1, b: 0 }
    else { a: 0, b: 1 }
  pure def accept(s: State, d: int, w: int, o: Offer, g: Grant): State = {
    remaining: s.remaining-g.a,
    skipped: if (s.remaining == 0 or g.a > 0) 0 else if (s.skipped < d) s.skipped+1 else d,
    misses: if (s.remaining == 0 or available(o)) 0 else if (s.misses < w) s.misses+1 else w,
    parity: if (g.b == 1) not(s.parity) else s.parity,
  }
  // The environment constraint is on legal offers BEFORE the scheduler
  // chooses. A due reservation cannot turn an unsafe offer into a legal one.
  pure def successors(s: State, d: int, w: int): Set[State] =
    offers(s).filter(o => s.remaining == 0 or available(o) or s.misses+1 < w)
      .map(o => accept(s,d,w,o,choose(s,d,o)))

  pure def checkWindow(d: int, w: int): bool = {
    val domain = tuples(0.to(3),0.to(d),0.to(w-1),Set(false,true))
      .map(((r,age,gap,p)) => { remaining:r, skipped:age, misses:gap, parity:p })
    // Backwards universal reachability: within each additional round, keep a
    // state only if ALL successor choices are already known to finish.
    val finish = 1.to(3*(d+w)).fold(domain.filter(s => s.remaining == 0),(won,_) =>
      won.union(domain.filter(s => successors(s,d,w).subseteq(won))))
    finish == domain and domain.forall(s => {
      val edges = successors(s,d,w)
      edges != Set() and edges.subseteq(domain) and edges.forall(t =>
        t.remaining <= s.remaining and (t.parity != s.parity or
          (t.remaining == s.remaining-1 and successors(t,d,w).forall(u => u.parity != t.parity))))
    })
  }
  run recurrentServiceTest = assert(1.to(3).forall(d => 1.to(3).forall(w => checkWindow(d,w))))

  run starvationCycleTest = {
    // Compare the old policy under a legal A singleton in EVERY round.
    // After saturation, two B-only publications return to the same state.
    val old = { a: 0, b: 1 }
    val due = accept(accept(initial,2,1,soloOnly,old),2,1,soloOnly,old)
    val first = accept(due,2,1,soloOnly,old)
    val second = accept(first,2,1,soloOnly,old)
    val good = accept(due,2,1,soloOnly,choose(due,2,soloOnly))
    // Without any feasible opportunity the new policy also admits this
    // genuine starvation cycle. Saturate the unconstrained miss counter.
    val dry = accept(accept(initial,2,1,noOffer,old),2,1,noOffer,old)
    val lap = accept(dry,2,1,noOffer,choose(dry,2,noOffer))
    assert(due.skipped == 2 and second == due and first.parity != due.parity and good.remaining == 2 and
      choose(good,2,soloOnly).b == 1 and lap.parity != dry.parity and
      accept(lap,2,1,noOffer,choose(lap,2,noOffer)) == dry)
  }
  run nineRoundsTest = {
    val result = 1.to(9).fold((initial,0), (pair,_) => {
      val s = pair._1
      val g = choose(s,2,soloOnly)
      (accept(s,2,1,soloOnly,g), pair._2+g.b)
    })
    assert(result._1.remaining == 0 and result._2 == 6 and choose(result._1,2,noOffer).b == 1)
  }
}
