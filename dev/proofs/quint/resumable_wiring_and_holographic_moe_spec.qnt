// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Specification for Resumable Quiescent Weight PTE-Wiring &
// Holographic MoE Co-Router Lifecycle Safety.
// Mirrors `std/algorithms/resumable-wiring-and-holographic-moe-policy.ss`.

module resumable_wiring_and_holographic_moe_spec {
  pure val RAM_FLOOR_MB : int = 8192
  pure val RAM_HEADROOM_MB : int = 512
  pure val MAX_HOLO_BUF_BYTES : int = 65536
  pure val SLICE_MB : int = 32
  pure val TOTAL_WIRE_MB : int = 128

  pure def turnReleaseOnceNext(alreadyReleased: bool, activeTurns: int): { released: bool, turns: int } = {
    val safeTurns = if (activeTurns < 0) 0 else activeTurns
    if (alreadyReleased) { released: true, turns: safeTurns }
    else { released: true, turns: if (safeTurns > 0) safeTurns - 1 else 0 }
  }

  pure def wiringResumeAdmissible(
    hasGguf: bool,
    activeThreads: int,
    activeTurns: int,
    availRamMb: int,
    floorRamMb: int,
    cursorMb: int,
    totalMb: int
  ): bool = {
    hasGguf
      and (activeThreads == 0)
      and (activeTurns == 0)
      and (floorRamMb >= 0)
      and (availRamMb >= floorRamMb + RAM_HEADROOM_MB)
      and (totalMb > 0)
      and (cursorMb >= 0)
      and (cursorMb < totalMb)
  }

  pure def wiringCursorAdvance(cursorMb: int, sliceMb: int, totalMb: int): int = {
    val tot = if (totalMb < 0) 0 else totalMb
    val cur = if (cursorMb < 0) 0 else cursorMb
    val slc = if (sliceMb < 0) 0 else sliceMb
    val nxt = cur + slc
    if (nxt > tot) tot else nxt
  }

  pure def holographicMoeAttachAdmissible(
    hasMoe: bool,
    alreadyAttached: bool,
    activeTurns: int,
    availRamMb: int,
    floorRamMb: int,
    totalBufBytes: int
  ): bool = {
    hasMoe
      and (not(alreadyAttached))
      and (activeTurns == 0)
      and (floorRamMb >= 0)
      and (availRamMb >= floorRamMb + RAM_HEADROOM_MB)
      and (totalBufBytes > 0)
      and (totalBufBytes <= MAX_HOLO_BUF_BYTES)
  }

  pure def holographicTeardownComplete(tapLive: bool, corouterLive: bool, sessionOpen: bool): bool = {
    sessionOpen or (not(tapLive) and not(corouterLive))
  }

  pure def holographicTurnIsolationValid(corouterAttached: bool, turnActive: bool, slcClearedForTurn: bool): bool = {
    (not(corouterAttached)) or (not(turnActive)) or slcClearedForTurn
  }

  var sessionOpen : bool
  var isMoeModel : bool
  var hasGguf : bool
  var availRamMb : int
  var activeTurns : int
  var turnReleasedOnce : bool
  var wiringActiveThreads : int
  var wiringGen : int
  var wiringSpawnGen : int
  var wiringCursorMb : int
  var wiringTotalMb : int
  var wiringResumes : int
  var tapLive : bool
  var corouterLive : bool
  var slcClearedForTurn : bool
  var hologramSyncCount : int
  var underflowCount : int
  var uafLeakCount : int

  action init = all {
    sessionOpen' = true,
    isMoeModel' = true,
    hasGguf' = true,
    availRamMb' = 12288,
    activeTurns' = 0,
    turnReleasedOnce' = false,
    wiringActiveThreads' = 0,
    wiringGen' = 1,
    wiringSpawnGen' = 1,
    wiringCursorMb' = 0,
    wiringTotalMb' = TOTAL_WIRE_MB,
    wiringResumes' = 0,
    tapLive' = false,
    corouterLive' = false,
    slcClearedForTurn' = false,
    hologramSyncCount' = 0,
    underflowCount' = 0,
    uafLeakCount' = 0,
  }

  action startWiringSafe = all {
    sessionOpen,
    wiringResumeAdmissible(hasGguf, wiringActiveThreads, activeTurns, availRamMb, RAM_FLOOR_MB, wiringCursorMb, wiringTotalMb),
    wiringGen' = wiringGen + 1,
    wiringSpawnGen' = wiringGen + 1,
    wiringActiveThreads' = 1,
    wiringResumes' = if (wiringCursorMb > 0) wiringResumes + 1 else wiringResumes,
    sessionOpen' = sessionOpen,
    isMoeModel' = isMoeModel,
    hasGguf' = hasGguf,
    availRamMb' = availRamMb,
    activeTurns' = activeTurns,
    turnReleasedOnce' = turnReleasedOnce,
    wiringCursorMb' = wiringCursorMb,
    wiringTotalMb' = wiringTotalMb,
    tapLive' = tapLive,
    corouterLive' = corouterLive,
    slcClearedForTurn' = slcClearedForTurn,
    hologramSyncCount' = hologramSyncCount,
    underflowCount' = underflowCount,
    uafLeakCount' = uafLeakCount,
  }

  action wireOneSliceSafe = all {
    sessionOpen,
    wiringActiveThreads == 1,
    wiringSpawnGen == wiringGen,
    activeTurns == 0,
    availRamMb >= RAM_FLOOR_MB + RAM_HEADROOM_MB,
    wiringCursorMb < wiringTotalMb,
    val nxt = wiringCursorAdvance(wiringCursorMb, SLICE_MB, wiringTotalMb)
    all {
      wiringCursorMb' = nxt,
      wiringActiveThreads' = if (nxt >= wiringTotalMb) 0 else 1,
      sessionOpen' = sessionOpen,
      isMoeModel' = isMoeModel,
      hasGguf' = hasGguf,
      availRamMb' = availRamMb,
      activeTurns' = activeTurns,
      turnReleasedOnce' = turnReleasedOnce,
      wiringGen' = wiringGen,
      wiringSpawnGen' = wiringSpawnGen,
      wiringTotalMb' = wiringTotalMb,
      wiringResumes' = wiringResumes,
      tapLive' = tapLive,
      corouterLive' = corouterLive,
      slcClearedForTurn' = slcClearedForTurn,
      hologramSyncCount' = hologramSyncCount,
      underflowCount' = underflowCount,
      uafLeakCount' = uafLeakCount,
    }
  }

  action pauseWiringForTurnSafe = all {
    sessionOpen,
    wiringActiveThreads == 1,
    activeTurns > 0,
    wiringActiveThreads' = 0,
    sessionOpen' = sessionOpen,
    isMoeModel' = isMoeModel,
    hasGguf' = hasGguf,
    availRamMb' = availRamMb,
    activeTurns' = activeTurns,
    turnReleasedOnce' = turnReleasedOnce,
    wiringGen' = wiringGen,
    wiringSpawnGen' = wiringSpawnGen,
    wiringCursorMb' = wiringCursorMb,
    wiringTotalMb' = wiringTotalMb,
    wiringResumes' = wiringResumes,
    tapLive' = tapLive,
    corouterLive' = corouterLive,
    slcClearedForTurn' = slcClearedForTurn,
    hologramSyncCount' = hologramSyncCount,
    underflowCount' = underflowCount,
    uafLeakCount' = uafLeakCount,
  }

  action beginTurnSafe = all {
    sessionOpen,
    activeTurns == 0,
    activeTurns' = 1,
    turnReleasedOnce' = false,
    slcClearedForTurn' = true,
    hologramSyncCount' = if (tapLive and corouterLive) hologramSyncCount + 1 else hologramSyncCount,
    sessionOpen' = sessionOpen,
    isMoeModel' = isMoeModel,
    hasGguf' = hasGguf,
    availRamMb' = availRamMb,
    wiringActiveThreads' = wiringActiveThreads,
    wiringGen' = wiringGen,
    wiringSpawnGen' = wiringSpawnGen,
    wiringCursorMb' = wiringCursorMb,
    wiringTotalMb' = wiringTotalMb,
    wiringResumes' = wiringResumes,
    tapLive' = tapLive,
    corouterLive' = corouterLive,
    underflowCount' = underflowCount,
    uafLeakCount' = uafLeakCount,
  }

  action releaseTurnEarlySafe = all {
    sessionOpen,
    activeTurns > 0,
    val nxt = turnReleaseOnceNext(turnReleasedOnce, activeTurns)
    all {
      turnReleasedOnce' = nxt.released,
      activeTurns' = nxt.turns,
      slcClearedForTurn' = false,
      sessionOpen' = sessionOpen,
      isMoeModel' = isMoeModel,
      hasGguf' = hasGguf,
      availRamMb' = availRamMb,
      wiringActiveThreads' = wiringActiveThreads,
      wiringGen' = wiringGen,
      wiringSpawnGen' = wiringSpawnGen,
      wiringCursorMb' = wiringCursorMb,
      wiringTotalMb' = wiringTotalMb,
      wiringResumes' = wiringResumes,
      tapLive' = tapLive,
      corouterLive' = corouterLive,
      hologramSyncCount' = hologramSyncCount,
      underflowCount' = underflowCount,
      uafLeakCount' = uafLeakCount,
    }
  }

  action finallyReleaseTurnIdempotentSafe = all {
    sessionOpen,
    turnReleasedOnce,
    val nxt = turnReleaseOnceNext(turnReleasedOnce, activeTurns)
    all {
      turnReleasedOnce' = nxt.released,
      activeTurns' = nxt.turns,
      sessionOpen' = sessionOpen,
      isMoeModel' = isMoeModel,
      hasGguf' = hasGguf,
      availRamMb' = availRamMb,
      wiringActiveThreads' = wiringActiveThreads,
      wiringGen' = wiringGen,
      wiringSpawnGen' = wiringSpawnGen,
      wiringCursorMb' = wiringCursorMb,
      wiringTotalMb' = wiringTotalMb,
      wiringResumes' = wiringResumes,
      tapLive' = tapLive,
      corouterLive' = corouterLive,
      slcClearedForTurn' = slcClearedForTurn,
      hologramSyncCount' = hologramSyncCount,
      underflowCount' = underflowCount,
      uafLeakCount' = uafLeakCount,
    }
  }

  action attachHolographicMoeSafe = all {
    sessionOpen,
    holographicMoeAttachAdmissible(isMoeModel, tapLive or corouterLive, activeTurns, availRamMb, RAM_FLOOR_MB, 6872),
    tapLive' = true,
    corouterLive' = true,
    sessionOpen' = sessionOpen,
    isMoeModel' = isMoeModel,
    hasGguf' = hasGguf,
    availRamMb' = availRamMb,
    activeTurns' = activeTurns,
    turnReleasedOnce' = turnReleasedOnce,
    wiringActiveThreads' = wiringActiveThreads,
    wiringGen' = wiringGen,
    wiringSpawnGen' = wiringSpawnGen,
    wiringCursorMb' = wiringCursorMb,
    wiringTotalMb' = wiringTotalMb,
    wiringResumes' = wiringResumes,
    slcClearedForTurn' = slcClearedForTurn,
    hologramSyncCount' = hologramSyncCount,
    underflowCount' = underflowCount,
    uafLeakCount' = uafLeakCount,
  }

  action swapToDenseSlotSafe = all {
    sessionOpen,
    activeTurns == 0,
    wiringGen' = wiringGen + 1,
    wiringActiveThreads' = 0,
    tapLive' = false,
    corouterLive' = false,
    sessionOpen' = true,
    isMoeModel' = false,
    hasGguf' = true,
    wiringCursorMb' = 0,
    wiringTotalMb' = TOTAL_WIRE_MB,
    availRamMb' = availRamMb,
    activeTurns' = activeTurns,
    turnReleasedOnce' = false,
    wiringSpawnGen' = wiringSpawnGen,
    wiringResumes' = wiringResumes,
    slcClearedForTurn' = false,
    hologramSyncCount' = hologramSyncCount,
    underflowCount' = underflowCount,
    uafLeakCount' = uafLeakCount,
  }

  action closeSessionSafe = all {
    sessionOpen,
    activeTurns == 0,
    wiringActiveThreads == 0,
    tapLive' = false,
    corouterLive' = false,
    hasGguf' = false,
    wiringGen' = wiringGen + 1,
    sessionOpen' = false,
    isMoeModel' = isMoeModel,
    availRamMb' = availRamMb,
    activeTurns' = activeTurns,
    turnReleasedOnce' = false,
    wiringActiveThreads' = wiringActiveThreads,
    wiringSpawnGen' = wiringSpawnGen,
    wiringCursorMb' = 0,
    wiringTotalMb' = 0,
    wiringResumes' = wiringResumes,
    slcClearedForTurn' = false,
    hologramSyncCount' = hologramSyncCount,
    underflowCount' = underflowCount,
    uafLeakCount' = uafLeakCount,
  }

  action stepSafe = any {
    startWiringSafe,
    wireOneSliceSafe,
    pauseWiringForTurnSafe,
    beginTurnSafe,
    releaseTurnEarlySafe,
    finallyReleaseTurnIdempotentSafe,
    attachHolographicMoeSafe,
    swapToDenseSlotSafe,
    closeSessionSafe,
  }

  action step = stepSafe

  val invNonNegTurns = activeTurns >= 0 and underflowCount == 0
  val invBoundedWiring = wiringCursorMb >= 0 and wiringCursorMb <= wiringTotalMb and wiringActiveThreads >= 0 and wiringActiveThreads <= 1
  val invDenseZeroMoe = isMoeModel or (not(tapLive) and not(corouterLive))
  val invTeardownClean = holographicTeardownComplete(tapLive, corouterLive, sessionOpen) and uafLeakCount == 0
  val invTurnIsolation = holographicTurnIsolationValid(corouterLive, activeTurns > 0, slcClearedForTurn)
  val invAll = invNonNegTurns and invBoundedWiring and invDenseZeroMoe and invTeardownClean and invTurnIsolation
}
