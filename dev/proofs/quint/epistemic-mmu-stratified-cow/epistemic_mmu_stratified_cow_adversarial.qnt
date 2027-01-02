// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Line B Adversarial Mutant Suite for EMMU Stratified CoW & NEON Ghost Scan.

module epistemic_mmu_stratified_cow_adversarial {
  import epistemic_mmu_stratified_cow.* from "./epistemic_mmu_stratified_cow"

  // M1: Quantizing slow head to Q4 violates invSlowHeadProtected
  run mutantM1SlowHeadQ4Test =
    init
    .then(all {
      heads' = heads.set(0, {
        rhoMilli: 820, deltaMilli: 100, chunkLen: 256,
        parentImmutable: true, tier: "FAST_Q4", bits: 4, bytes: 9216
      }),
      slots' = slots,
      lastRecallSlot' = lastRecallSlot, lastRecallDomain' = lastRecallDomain,
      lastRecallHamming' = lastRecallHamming, lastRecallSeqVer' = lastRecallSeqVer,
      recallValid' = recallValid
    })
    .expect(not(invSlowHeadProtected))

  // M2: Eliding slow head violates invSlowHeadProtected
  run mutantM2ElideSlowHeadTest =
    init
    .then(all {
      heads' = heads.set(1, {
        rhoMilli: 620, deltaMilli: 120, chunkLen: 512,
        parentImmutable: true, tier: "FAST_ELIDED", bits: 0, bytes: 0
      }),
      slots' = slots,
      lastRecallSlot' = lastRecallSlot, lastRecallDomain' = lastRecallDomain,
      lastRecallHamming' = lastRecallHamming, lastRecallSeqVer' = lastRecallSeqVer,
      recallValid' = recallValid
    })
    .expect(not(invSlowHeadProtected))

  // M3: CoW parent sharing on mutable parent violates invCowRequiresImmutableParent
  run mutantM3CowMutableParentTest =
    init
    .then(all {
      heads' = heads.set(2, {
        rhoMilli: 700, deltaMilli: 1, chunkLen: 256,
        parentImmutable: false, tier: "COW_PARENT", bits: 16, bytes: 0
      }),
      slots' = slots,
      lastRecallSlot' = lastRecallSlot, lastRecallDomain' = lastRecallDomain,
      lastRecallHamming' = lastRecallHamming, lastRecallSeqVer' = lastRecallSeqVer,
      recallValid' = recallValid
    })
    .expect(not(invCowRequiresImmutableParent))

  // M4: Eliding fast head on short chunk (<256) violates invElideRequiresLongChunk
  run mutantM4ElideShortChunkTest =
    init
    .then(all {
      heads' = heads.set(3, {
        rhoMilli: 4, deltaMilli: 50, chunkLen: 64,
        parentImmutable: true, tier: "FAST_ELIDED", bits: 0, bytes: 0
      }),
      slots' = slots,
      lastRecallSlot' = lastRecallSlot, lastRecallDomain' = lastRecallDomain,
      lastRecallHamming' = lastRecallHamming, lastRecallSeqVer' = lastRecallSeqVer,
      recallValid' = recallValid
    })
    .expect(not(invElideRequiresLongChunk))

  // M5: Ghost recall on DRed-dead slot (seqVer=2) violates invGhostRecallSound
  run mutantM5GhostRecallDredDeadTest =
    init
    .then(all {
      heads' = heads, slots' = slots,
      lastRecallSlot' = 0, lastRecallDomain' = 1,
      lastRecallHamming' = 3, lastRecallSeqVer' = 2,
      recallValid' = true
    })
    .expect(not(invGhostRecallSound))

  // M6: Ghost recall exceeding 32-bit Hamming bound violates invGhostRecallSound
  run mutantM6GhostRecallHighHammingTest =
    init
    .then(all {
      heads' = heads, slots' = slots,
      lastRecallSlot' = 0, lastRecallDomain' = 1,
      lastRecallHamming' = 48, lastRecallSeqVer' = 0,
      recallValid' = true
    })
    .expect(not(invGhostRecallSound))

  // Positive round-trip witness: stratified planning + clean tenant ghost recall
  run positiveStratifiedAndGhostRecallWitnessTest =
    init
    .then(planHead(0, 820, 120, 512, true))
    .then(planHead(1, 2, 50, 512, true))
    .then(planHead(2, 820, 2, 512, true))
    .then(publishSlot(1, 1, 3, false, false))
    .then(ghostScanRecall(1, 1, 32))
    .expect(invAll and recallValid and lastRecallSlot == 1 and heads.get(2).tier == "COW_PARENT")
}
