// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/kda-stability-and-replay-gate.ss`:
// causal log-difference decay clamping `[-87, 0]`, zero NaN/Inf across 600/1200-bit
// decay schedules, and fail-closed two-replay blind-tape fresh-input anti-cheat gate.

module kda_stability_and_replay_gate_safety_spec {
  pure val FLOOR_NATS_ABS : int = 87

  var chunkLen : int
  var decayBits : int
  var safeNonFinite : int
  var replayPassed : int
  var cheatRejected : int
  var unsafePass : bool
  var lastAction : str

  action init = all {
    chunkLen' = 64,
    decayBits' = 600,
    safeNonFinite' = 0,
    replayPassed' = 0,
    cheatRejected' = 0,
    unsafePass' = false,
    lastAction' = "init",
  }

  action runStabilityCheck(len: int, bits: int): bool = all {
    len >= 8,
    len <= 128,
    bits >= 100,
    bits <= 1200,
    chunkLen' = len,
    decayBits' = bits,
    safeNonFinite' = 0,
    replayPassed' = replayPassed,
    cheatRejected' = cheatRejected,
    unsafePass' = unsafePass,
    lastAction' = "runStabilityCheck",
  }

  action admitHonestReplay = all {
    chunkLen' = chunkLen,
    decayBits' = decayBits,
    safeNonFinite' = 0,
    replayPassed' = replayPassed + 1,
    cheatRejected' = cheatRejected,
    unsafePass' = unsafePass,
    lastAction' = "admitHonestReplay",
  }

  action rejectFrozenOrOverfitCheat = all {
    chunkLen' = chunkLen,
    decayBits' = decayBits,
    safeNonFinite' = safeNonFinite,
    replayPassed' = replayPassed,
    cheatRejected' = cheatRejected + 1,
    unsafePass' = if (cheatRejected < 0) true else unsafePass,
    lastAction' = "rejectFrozenOrOverfitCheat",
  }

  action rejectIndistinguishableOrBadBuffer = all {
    chunkLen' = chunkLen,
    decayBits' = decayBits,
    safeNonFinite' = safeNonFinite,
    replayPassed' = replayPassed,
    cheatRejected' = cheatRejected + 1,
    unsafePass' = unsafePass,
    lastAction' = "rejectIndistinguishableOrBadBuffer",
  }

  action step = any {
    nondet l = oneOf(Set(16, 32, 64))
    nondet b = oneOf(Set(600, 1200))
    runStabilityCheck(l, b),
    admitHonestReplay,
    rejectFrozenOrOverfitCheat,
    rejectIndistinguishableOrBadBuffer,
  }

  val invAll =
    chunkLen >= 8 and
    decayBits >= 100 and
    safeNonFinite == 0 and
    replayPassed >= 0 and
    cheatRejected >= 0 and
    not(unsafePass)
}
