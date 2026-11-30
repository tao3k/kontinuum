// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// One logical branch may be replaced once while either ticket is in flight.
// Event handlers below are atomic owner decisions. Device completion and
// publication are independent events. Invalid/duplicate deliveries stutter.
module clause_checkpoint_handoff {
  type State = {
    generation: int,
    cancelled: bool,
    phase: int -> str,
    pins: Set[int],
    resumes: List[int],
    output: List[int],
  }
  pure val generations = Set(0, 1)
  pure def initialFor(ids: Set[int]): State = {
    generation: 0, cancelled: false, phase: ids.mapBy(_ => "fresh"),
    pins: Set(), resumes: [], output: [],
  }
  pure val initial = initialFor(generations)
  pure def current(s: State, g: int): bool = not(s.cancelled) and s.generation == g

  pure def submit(s: State, g: int): State =
    if (current(s, g) and s.phase.get(g) == "fresh")
      { ...s, phase: s.phase.set(g, "inFlight"), pins: s.pins.union(Set(g)) }
    else s

  pure def finish(s: State, g: int): State =
    if (s.phase.get(g) == "inFlight")
      { ...s, pins: s.pins.exclude(Set(g)),
        phase: s.phase.set(g, if (current(s, g)) "ready" else "retired") }
    else s

  pure def resumeOwner(s: State, g: int): State =
    if (current(s, g) and s.phase.get(g) == "ready")
      { ...s, phase: s.phase.set(g, "consumed"), resumes: s.resumes.append(g) }
    else s

  pure def publish(s: State, g: int): State =
    if (current(s, g) and s.phase.get(g) == "consumed")
      { ...s, phase: s.phase.set(g, "published"), output: s.output.append(g) }
    else s

  pure def invalidate(s: State): State =
    if (not(s.cancelled) and s.phase.keys().contains(s.generation + 1))
      { ...s, generation: s.generation + 1 }
    else s
  pure def cancel(s: State): State = { ...s, cancelled: true }

  pure def successors(s: State): Set[State] =
    generations.fold(Set(s, cancel(s), invalidate(s)), (acc, g) =>
      acc.union(Set(submit(s, g), finish(s, g), resumeOwner(s, g), publish(s, g))))
  pure def expand(states: Set[State]): Set[State] =
    states.fold(states, (acc, s) => acc.union(successors(s)))
  // Each ticket advances at most four phases. Replacement and cancellation
  // contribute at most two more moves. Check closure independently below.
  pure val reachable = 1.to(10).fold(Set(initial), (states, _) => expand(states))

  pure def pinsMatch(s: State): bool =
    s.pins == generations.filter(g => s.phase.get(g) == "inFlight")
  pure def legalEdge(s: State, t: State): bool = and {
    t.resumes == s.resumes or
      (current(s, s.generation) and s.phase.get(s.generation) == "ready" and
       t.resumes == s.resumes.append(s.generation)),
    t.output == s.output or
      (current(s, s.generation) and s.phase.get(s.generation) == "consumed" and
       t.output == s.output.append(s.generation)),
    generations.forall(g =>
      t.resumes.select(i => i == g).length() <= 1 and
      t.output.select(i => i == g).length() <= 1),
    pinsMatch(t),
  }

  run closedStateSpaceTest = assert(reachable == expand(reachable))
  run handoffSafetyTest =
    assert(reachable.forall(s => successors(s).forall(t => legalEdge(s, t))))
  run meaningfulSchedulesTest = assert(and {
    reachable.exists(s => s.output == [0, 1]),
    reachable.exists(s => s.cancelled and s.pins == generations),
    reachable.exists(s => s.output == [1] and s.phase.get(0) == "inFlight"),
    reachable.exists(s => s.phase.get(0) == "retired" and s.pins == Set()),
  })
  run rejectedEdgesTest = {
    val submitted = submit(initial, 0)
    val consumed = resumeOwner(finish(submitted, 0), 0)
    val replaced = invalidate(consumed)
    assert(and {
      not(legalEdge(submitted, { ...cancel(submitted), pins: Set() })),
      not(legalEdge(consumed, { ...consumed, resumes: [0, 0] })),
      not(legalEdge(replaced, { ...replaced, output: [0] })),
    })
  }
}
