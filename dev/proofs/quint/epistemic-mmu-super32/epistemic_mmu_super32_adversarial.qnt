// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Line B Adversarial Mutant Suite for EMMU Columnar Super32 & 3-Repo Frame.

module epistemic_mmu_super32_adversarial {
  import epistemic_mmu_super32.* from "./epistemic_mmu_super32"

  // M1: Pruning sink block 0 violates invSinkAndLocalNeverPruned
  run mutantM1PruneSinkBlockTest =
    init
    .then(all {
      blocks' = blocks, lastKept' = Set(), lastPruned' = Set(0),
      lastReqDomain' = 1, lastThreshMilli' = -9210,
      lastFrameDomain' = 0, lastFrameRole' = 0, lastFrameValid' = false
    })
    .expect(not(invSinkAndLocalNeverPruned))

  // M2: Pruning local window block 4 violates invSinkAndLocalNeverPruned
  run mutantM2PruneLocalBlockTest =
    init
    .then(all {
      blocks' = blocks, lastKept' = Set(), lastPruned' = Set(4),
      lastReqDomain' = 1, lastThreshMilli' = -9210,
      lastFrameDomain' = 0, lastFrameRole' = 0, lastFrameValid' = false
    })
    .expect(not(invSinkAndLocalNeverPruned))

  // M3: Pruning hot block (trueMaxMilli = 50 >= -9210) violates invZeroFalseNegativePrune
  run mutantM3FalseNegativePruneTest =
    init
    .then(all {
      blocks' = blocks, lastKept' = Set(), lastPruned' = Set(2),
      lastReqDomain' = 1, lastThreshMilli' = -9210,
      lastFrameDomain' = 0, lastFrameRole' = 0, lastFrameValid' = false
    })
    .expect(not(invZeroFalseNegativePrune))

  // M4: Keeping foreign-tenant block violates invKeptTenantAndDredClean
  run mutantM4CrossTenantKeepTest =
    init
    .then(updateBlock(2, 2, false, false, 500, 10))
    .then(all {
      blocks' = blocks, lastKept' = Set(2), lastPruned' = Set(),
      lastReqDomain' = 1, lastThreshMilli' = -9210,
      lastFrameDomain' = 0, lastFrameRole' = 0, lastFrameValid' = false
    })
    .expect(not(invKeptTenantAndDredClean))

  // M5: Keeping DRed-dead block violates invKeptTenantAndDredClean
  run mutantM5DredDeadKeepTest =
    init
    .then(updateBlock(2, 1, true, false, 500, 10))
    .then(all {
      blocks' = blocks, lastKept' = Set(2), lastPruned' = Set(),
      lastReqDomain' = 1, lastThreshMilli' = -9210,
      lastFrameDomain' = 0, lastFrameRole' = 0, lastFrameValid' = false
    })
    .expect(not(invKeptTenantAndDredClean))

  // M6: Admitting invalid role frame violates invFrameSound
  run mutantM6InvalidFrameRoleTest =
    init
    .then(all {
      blocks' = blocks, lastKept' = Set(), lastPruned' = Set(),
      lastReqDomain' = 1, lastThreshMilli' = -9210,
      lastFrameDomain' = 1, lastFrameRole' = 9, lastFrameValid' = true
    })
    .expect(not(invFrameSound))

  // Positive witness: cold middle block pruned, sink & local kept, frame admitted
  run positiveSuper32PruneAndFrameWitnessTest =
    init
    .then(updateBlock(0, 1, false, false, -15000, 50))
    .then(updateBlock(2, 1, false, false, -15000, 50))
    .then(updateBlock(4, 1, false, false, -15000, 50))
    .then(pruneQuery(1, -9210))
    .then(admitFrame(1, 1, 4, true, true))
    .expect(invAll and lastPruned.contains(2) and lastKept.contains(0) and lastKept.contains(4) and lastFrameValid)
}
