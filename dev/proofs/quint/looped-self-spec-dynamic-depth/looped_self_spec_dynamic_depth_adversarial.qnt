// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Suite for Quint Spec #46 (`looped_self_spec_dynamic_depth`):
//   M1: Loading a separate 1.5 GB draft model violates `invZeroExtraDraftRam`
//   M2: Refolding LoRA on T=3 -> T=1 toggle bumps `foldEpoch` (`invZeroRefoldOnFastToggle`)
//   M3: Dropping decoupled SSM slot on cross-block reject violates `invDecoupledSsmPreserved`
//   M4: Leaking COW draft fork SSM slot violates `invDecoupledSsmPreserved`
//   M5: Escalating without syncing watermark to T=3 violates `invEscalationWatermarkExact`

module looped_self_spec_dynamic_depth_adversarial {
  import looped_self_spec_dynamic_depth.* from "./looped_self_spec_dynamic_depth"

  action buggyExternalDraftModel: bool = all {
    activePasses' = activePasses,
    foldedForPasses' = foldedForPasses,
    foldEpoch' = foldEpoch,
    extraDraftWeightMb' = 1536, // BUG: loaded separate draft weights!
    hasMtpHead' = hasMtpHead,
    liveSsmSlots' = liveSsmSlots,
    committedSsmSlotValid' = true,
    lastAccepted' = 1,
    lastDrafted' = 0,
    lastOracleExact' = true,
    lastEscalated' = false,
    passWatermark' = 3
  }

  action buggyRefoldOnFastToggle: bool = all {
    activePasses' = 1,
    foldedForPasses' = 1,
    foldEpoch' = foldEpoch + 1, // BUG: refolded & re-uploaded LoRA on T=1 toggle!
    extraDraftWeightMb' = 0,
    hasMtpHead' = hasMtpHead,
    liveSsmSlots' = liveSsmSlots,
    committedSsmSlotValid' = true,
    lastAccepted' = 1,
    lastDrafted' = 0,
    lastOracleExact' = true,
    lastEscalated' = false,
    passWatermark' = 3
  }

  action buggyDropDecoupledSsmCrossBlock: bool = all {
    activePasses' = 3,
    foldedForPasses' = 3,
    foldEpoch' = foldEpoch,
    extraDraftWeightMb' = 0,
    hasMtpHead' = hasMtpHead,
    liveSsmSlots' = 1,
    committedSsmSlotValid' = false, // BUG: fork_prefix cleared rewound SSM slot to -1!
    lastAccepted' = 1,
    lastDrafted' = 3,
    lastOracleExact' = false,
    lastEscalated' = false,
    passWatermark' = 3
  }

  action buggyLeakDraftSsmSlot: bool = all {
    activePasses' = 3,
    foldedForPasses' = 3,
    foldEpoch' = foldEpoch,
    extraDraftWeightMb' = 0,
    hasMtpHead' = hasMtpHead,
    liveSsmSlots' = 2, // BUG: forgot to release draft_seq COW slot!
    committedSsmSlotValid' = true,
    lastAccepted' = 2,
    lastDrafted' = 3,
    lastOracleExact' = true,
    lastEscalated' = false,
    passWatermark' = 3
  }

  action buggyEscalateStaleWatermark: bool = all {
    activePasses' = 3,
    foldedForPasses' = 3,
    foldEpoch' = foldEpoch,
    extraDraftWeightMb' = 0,
    hasMtpHead' = hasMtpHead,
    liveSsmSlots' = 1,
    committedSsmSlotValid' = true,
    lastAccepted' = 1,
    lastDrafted' = 1,
    lastOracleExact' = true,
    lastEscalated' = true,
    passWatermark' = 1 // BUG: escalated without syncing pass 1..2 watermark to 3!
  }

  run m1ExternalDraftModelTest =
    init.then(buggyExternalDraftModel).expect(not(invZeroExtraDraftRam))

  run m2RefoldOnFastToggleTest =
    init.then(buggyRefoldOnFastToggle).expect(not(invZeroRefoldOnFastToggle))

  run m3DropDecoupledSsmCrossBlockTest =
    init.then(buggyDropDecoupledSsmCrossBlock).expect(not(invDecoupledSsmPreserved))

  run m4LeakDraftSsmSlotTest =
    init.then(buggyLeakDraftSsmSlot).expect(not(invDecoupledSsmPreserved))

  run m5EscalateStaleWatermarkTest =
    init.then(buggyEscalateStaleWatermark).expect(not(invEscalationWatermarkExact))

  run validSelfSpecAndDynamicDepthTest =
    init
      .then(togglePassesFast(1))
      .then(togglePassesFast(3))
      .then(loopedSelfSpecStep(3, 2, true))
      .then(dynamicDepthStep(3000, 2))
      .then(dynamicDepthStep(800, 2))
      .then(drainAll)
      .expect(invAll and liveSsmSlots == 0 and foldEpoch == 1)
}
