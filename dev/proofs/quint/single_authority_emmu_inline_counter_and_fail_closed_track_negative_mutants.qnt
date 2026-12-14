// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint Model for:
//   1. Single-Authority Typed `ShortCircuitEmmu.` Runtime State (zero shadow hash mirror).
//   2. Cache-Line-Isolated Inline Atomic `recv-slabs` Counter + Dekker Wakeup in `tcp-data-server`.
//   3. Fail-Closed Prefill & OOPP Verify-Track Governance (zero legacy `'auto` bypass).

module single_authority_emmu_inline_counter_and_fail_closed_track_negative_mutants {
  // Plane 1: ShortCircuitEmmu runtime state
  var emmuSlabGen: int
  var shadowStateMirrorExposed: bool

  // Plane 2: tcp-data-server inline recv-slabs + Dekker rx-wake-slot
  var recvSlabsSlotOffset: int
  var paddingEndOffset: int
  var recvSlabsHeapBoxed: bool
  var recvSlabsCount: int
  var rxWakeArmed: bool
  var dekkerWakeMissed: bool

  // Plane 3: Prefill & OOPP verify track governance
  // 0 = flatStrictZeroUlp, 1 = starCausalRoutedTopM, 2 = legacyAuto, 3 = unknownTrack
  var activeTrack: int
  var auditExact: bool
  var capturingSlab: bool
  var autoOrUnknownBypassed: bool
  var failOpenOoppAdmitted: bool

  val InvSafe: bool = and {
    emmuSlabGen >= 0,
    not(shadowStateMirrorExposed),
    recvSlabsSlotOffset >= paddingEndOffset,
    not(recvSlabsHeapBoxed),
    recvSlabsCount >= 0,
    not(dekkerWakeMissed),
    activeTrack >= 0 and activeTrack <= 3,
    not(autoOrUnknownBypassed),
    not(failOpenOoppAdmitted),
  }

  action init = all {
    emmuSlabGen' = 0,
    shadowStateMirrorExposed' = false,
    recvSlabsSlotOffset' = 30,
    paddingEndOffset' = 28,
    recvSlabsHeapBoxed' = false,
    recvSlabsCount' = 0,
    rxWakeArmed' = false,
    dekkerWakeMissed' = false,
    activeTrack' = 1,
    auditExact' = false,
    capturingSlab' = false,
    autoOrUnknownBypassed' = false,
    failOpenOoppAdmitted' = false,
  }

  action posHydrateEmmu = all {
    emmuSlabGen' = emmuSlabGen + 1,
    shadowStateMirrorExposed' = false,
    recvSlabsSlotOffset' = recvSlabsSlotOffset,
    paddingEndOffset' = paddingEndOffset,
    recvSlabsHeapBoxed' = recvSlabsHeapBoxed,
    recvSlabsCount' = recvSlabsCount,
    rxWakeArmed' = rxWakeArmed,
    dekkerWakeMissed' = dekkerWakeMissed,
    activeTrack' = activeTrack,
    auditExact' = auditExact,
    capturingSlab' = capturingSlab,
    autoOrUnknownBypassed' = autoOrUnknownBypassed,
    failOpenOoppAdmitted' = failOpenOoppAdmitted,
  }

  action posArmWaiter = all {
    emmuSlabGen' = emmuSlabGen,
    shadowStateMirrorExposed' = shadowStateMirrorExposed,
    recvSlabsSlotOffset' = recvSlabsSlotOffset,
    paddingEndOffset' = paddingEndOffset,
    recvSlabsHeapBoxed' = recvSlabsHeapBoxed,
    recvSlabsCount' = recvSlabsCount,
    rxWakeArmed' = true,
    dekkerWakeMissed' = dekkerWakeMissed,
    activeTrack' = activeTrack,
    auditExact' = auditExact,
    capturingSlab' = capturingSlab,
    autoOrUnknownBypassed' = autoOrUnknownBypassed,
    failOpenOoppAdmitted' = failOpenOoppAdmitted,
  }

  action posSealSlabInline = all {
    emmuSlabGen' = emmuSlabGen,
    shadowStateMirrorExposed' = shadowStateMirrorExposed,
    recvSlabsSlotOffset' = recvSlabsSlotOffset,
    paddingEndOffset' = paddingEndOffset,
    recvSlabsHeapBoxed' = false,
    recvSlabsCount' = recvSlabsCount + 1,
    rxWakeArmed' = false,
    dekkerWakeMissed' = dekkerWakeMissed,
    activeTrack' = activeTrack,
    auditExact' = auditExact,
    capturingSlab' = capturingSlab,
    autoOrUnknownBypassed' = autoOrUnknownBypassed,
    failOpenOoppAdmitted' = failOpenOoppAdmitted,
  }

  action posSwitchTrack(trk: int, ae: bool, cap: bool): bool = all {
    emmuSlabGen' = emmuSlabGen,
    shadowStateMirrorExposed' = shadowStateMirrorExposed,
    recvSlabsSlotOffset' = recvSlabsSlotOffset,
    paddingEndOffset' = paddingEndOffset,
    recvSlabsHeapBoxed' = recvSlabsHeapBoxed,
    recvSlabsCount' = recvSlabsCount,
    rxWakeArmed' = rxWakeArmed,
    dekkerWakeMissed' = dekkerWakeMissed,
    activeTrack' = trk,
    auditExact' = ae,
    capturingSlab' = cap,
    // Fail-closed: only activeTrack == 1 with !ae && !cap permits routed/OOPP admission
    autoOrUnknownBypassed' = autoOrUnknownBypassed,
    failOpenOoppAdmitted' = failOpenOoppAdmitted,
  }

  action step = any {
    posHydrateEmmu,
    posArmWaiter,
    posSealSlabInline,
    posSwitchTrack(0, false, false),
    posSwitchTrack(1, false, false),
    posSwitchTrack(1, true, false),
    posSwitchTrack(1, false, true),
    posSwitchTrack(2, false, false),
    posSwitchTrack(3, false, false),
  }

  // [NEG-1] Shadow untyped `state` hash-table mirror allocated alongside `rt-state`
  action mutShadowStateTable = all {
    emmuSlabGen' = emmuSlabGen,
    shadowStateMirrorExposed' = true,
    recvSlabsSlotOffset' = recvSlabsSlotOffset,
    paddingEndOffset' = paddingEndOffset,
    recvSlabsHeapBoxed' = recvSlabsHeapBoxed,
    recvSlabsCount' = recvSlabsCount,
    rxWakeArmed' = rxWakeArmed,
    dekkerWakeMissed' = dekkerWakeMissed,
    activeTrack' = activeTrack,
    auditExact' = auditExact,
    capturingSlab' = capturingSlab,
    autoOrUnknownBypassed' = autoOrUnknownBypassed,
    failOpenOoppAdmitted' = failOpenOoppAdmitted,
  }

  // [NEG-2] `recv-slabs` left on cold config cache line as heap `atomic-fxbox`
  action mutColdHeapBoxedRecvSlabs = all {
    emmuSlabGen' = emmuSlabGen,
    shadowStateMirrorExposed' = shadowStateMirrorExposed,
    recvSlabsSlotOffset' = 12,
    paddingEndOffset' = paddingEndOffset,
    recvSlabsHeapBoxed' = true,
    recvSlabsCount' = recvSlabsCount,
    rxWakeArmed' = rxWakeArmed,
    dekkerWakeMissed' = dekkerWakeMissed,
    activeTrack' = activeTrack,
    auditExact' = auditExact,
    capturingSlab' = capturingSlab,
    autoOrUnknownBypassed' = autoOrUnknownBypassed,
    failOpenOoppAdmitted' = failOpenOoppAdmitted,
  }

  // [NEG-3] Relaxed `recv-slabs` update skips Dekker seq_cst wake visibility
  action mutRelaxedDekkerLostWake = all {
    rxWakeArmed,
    emmuSlabGen' = emmuSlabGen,
    shadowStateMirrorExposed' = shadowStateMirrorExposed,
    recvSlabsSlotOffset' = recvSlabsSlotOffset,
    paddingEndOffset' = paddingEndOffset,
    recvSlabsHeapBoxed' = recvSlabsHeapBoxed,
    recvSlabsCount' = recvSlabsCount + 1,
    rxWakeArmed' = true,
    dekkerWakeMissed' = true,
    activeTrack' = activeTrack,
    auditExact' = auditExact,
    capturingSlab' = capturingSlab,
    autoOrUnknownBypassed' = autoOrUnknownBypassed,
    failOpenOoppAdmitted' = failOpenOoppAdmitted,
  }

  // [NEG-4] Legacy `'auto` track bypasses head-role-split / strict-zero-ulp guard
  action mutLegacyAutoBypass = all {
    activeTrack == 2,
    emmuSlabGen' = emmuSlabGen,
    shadowStateMirrorExposed' = shadowStateMirrorExposed,
    recvSlabsSlotOffset' = recvSlabsSlotOffset,
    paddingEndOffset' = paddingEndOffset,
    recvSlabsHeapBoxed' = recvSlabsHeapBoxed,
    recvSlabsCount' = recvSlabsCount,
    rxWakeArmed' = rxWakeArmed,
    dekkerWakeMissed' = dekkerWakeMissed,
    activeTrack' = activeTrack,
    auditExact' = auditExact,
    capturingSlab' = capturingSlab,
    autoOrUnknownBypassed' = true,
    failOpenOoppAdmitted' = failOpenOoppAdmitted,
  }

  // [NEG-5] Fail-open `(not (eq? track flat))` admits OOPP compaction on unknown track
  action mutFailOpenOoppOnUnknownTrack = all {
    activeTrack == 3,
    emmuSlabGen' = emmuSlabGen,
    shadowStateMirrorExposed' = shadowStateMirrorExposed,
    recvSlabsSlotOffset' = recvSlabsSlotOffset,
    paddingEndOffset' = paddingEndOffset,
    recvSlabsHeapBoxed' = recvSlabsHeapBoxed,
    recvSlabsCount' = recvSlabsCount,
    rxWakeArmed' = rxWakeArmed,
    dekkerWakeMissed' = dekkerWakeMissed,
    activeTrack' = activeTrack,
    auditExact' = auditExact,
    capturingSlab' = capturingSlab,
    autoOrUnknownBypassed' = autoOrUnknownBypassed,
    failOpenOoppAdmitted' = true,
  }

  action stepMut1 = any { step, mutShadowStateTable }
  action stepMut2 = any { step, mutColdHeapBoxedRecvSlabs }
  action stepMut3 = any { step, mutRelaxedDekkerLostWake }
  action stepMut4 = any { step, mutLegacyAutoBypass }
  action stepMut5 = any { step, mutFailOpenOoppOnUnknownTrack }
}
