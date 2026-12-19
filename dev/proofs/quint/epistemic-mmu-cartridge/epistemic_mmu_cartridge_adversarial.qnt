// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Line B Adversarial Mutant Suite for EMMU Tier-3 Epistemic Cartridge.

module epistemic_mmu_cartridge_adversarial {
  import epistemic_mmu_cartridge.* from "./epistemic_mmu_cartridge"

  // M1: Restoring a CRC-corrupted cartridge violates invNoUnsealedRestore
  run mutantM1RestoreCorruptCrcTest =
    init
    .then(all {
      carts' = carts, lastRestoredId' = 0, lastRestoredDomain' = 1,
      lastRestoredCrcOk' = false, lastRestoredSeamOk' = true,
      lastRestoredCowOk' = true, restoreSucceeded' = true
    })
    .expect(not(invNoUnsealedRestore))

  // M2: Restoring with zero / unbound tenant domain violates invNoUnsealedRestore
  run mutantM2RestoreZeroTenantTest =
    init
    .then(all {
      carts' = carts, lastRestoredId' = 0, lastRestoredDomain' = 0,
      lastRestoredCrcOk' = true, lastRestoredSeamOk' = true,
      lastRestoredCowOk' = true, restoreSucceeded' = true
    })
    .expect(not(invNoUnsealedRestore))

  // M3: Restoring without causal conv1d (k=4) seam violates invNoUnsealedRestore
  run mutantM3RestoreMissingConv1dSeamTest =
    init
    .then(all {
      carts' = carts, lastRestoredId' = 0, lastRestoredDomain' = 1,
      lastRestoredCrcOk' = true, lastRestoredSeamOk' = false,
      lastRestoredCowOk' = true, restoreSucceeded' = true
    })
    .expect(not(invNoUnsealedRestore))

  // M4: Restoring CoW cartridge with unverified parent violates invNoUnsealedRestore
  run mutantM4RestoreUnverifiedCowParentTest =
    init
    .then(all {
      carts' = carts, lastRestoredId' = 1, lastRestoredDomain' = 1,
      lastRestoredCrcOk' = true, lastRestoredSeamOk' = true,
      lastRestoredCowOk' = false, restoreSucceeded' = true
    })
    .expect(not(invNoUnsealedRestore))

  // M5: Cross-tenant CoW parent link violates invCowParentSameDomain
  run mutantM5CrossTenantCowParentTest =
    init
    .then(sealCartridge(0, 1, 10, 0, -1, true))
    .then(all {
      carts' = carts.set(1, {
        sealed: true, magicOk: true, crcOk: true, domain: 2,
        spineId: 20, conv1dSeamOk: true, cowHeads: 128, parentId: 0, parentHashOk: true
      }),
      lastRestoredId' = lastRestoredId, lastRestoredDomain' = lastRestoredDomain,
      lastRestoredCrcOk' = lastRestoredCrcOk, lastRestoredSeamOk' = lastRestoredSeamOk,
      lastRestoredCowOk' = lastRestoredCowOk, restoreSucceeded' = restoreSucceeded
    })
    .expect(not(invCowParentSameDomain))

  // M6: Self-referential CoW parent cycle violates invCowParentSameDomain
  run mutantM6SelfCowCycleTest =
    init
    .then(all {
      carts' = carts.set(0, {
        sealed: true, magicOk: true, crcOk: true, domain: 1,
        spineId: 10, conv1dSeamOk: true, cowHeads: 64, parentId: 0, parentHashOk: true
      }),
      lastRestoredId' = lastRestoredId, lastRestoredDomain' = lastRestoredDomain,
      lastRestoredCrcOk' = lastRestoredCrcOk, lastRestoredSeamOk' = lastRestoredSeamOk,
      lastRestoredCowOk' = lastRestoredCowOk, restoreSucceeded' = restoreSucceeded
    })
    .expect(not(invCowParentSameDomain))

  // Positive witness: seal parent -> seal CoW child -> restore child -> corrupt parent -> fail-closed
  run positiveCowCartridgeLifecycleWitnessTest =
    init
    .then(sealCartridge(0, 1, 10, 0, -1, true))
    .then(sealCartridge(1, 1, 20, 394, 0, true))
    .then(restoreCartridge(1, 1, 20))
    .expect(invAll and restoreSucceeded and lastRestoredId == 1 and lastRestoredCowOk)
}
