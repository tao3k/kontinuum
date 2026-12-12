// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Regression Suite for `dual_slot_async_pipeline.qnt` (Stage XIX-1).

module dual_slot_async_pipeline_adversarial {
  import dual_slot_async_pipeline.* from "./dual_slot_async_pipeline"

  // Mutant 1: Double-submit BOTH slots into GPU_EXEC simultaneously
  action mutantDoubleGpuSubmit = all {
    s0' = GPU_EXEC,
    s1' = GPU_EXEC,
    gpuSlot' = 1,
    epoch' = epoch + 1,
    aliasObserved' = aliasObserved,
    doubleSubmitObserved' = true,
    tornEpochObserved' = tornEpochObserved,
  }

  // Mutant 2: Lane-B overwrites the active GPU_EXEC slot (slot aliasing!)
  action mutantSlotAliasing = all {
    s0' = PREP,
    s1' = s1,
    gpuSlot' = 0,
    epoch' = epoch,
    aliasObserved' = true,
    doubleSubmitObserved' = doubleSubmitObserved,
    tornEpochObserved' = tornEpochObserved,
  }

  // Mutant 3: Two Lane-B actors enter PREP on both slots simultaneously
  action mutantDoublePrepRace = all {
    s0' = PREP,
    s1' = PREP,
    gpuSlot' = gpuSlot,
    epoch' = epoch,
    aliasObserved' = aliasObserved,
    doubleSubmitObserved' = doubleSubmitObserved,
    tornEpochObserved' = tornEpochObserved,
  }

  // Mutant 4: Torn SRFI-230 epoch rollback (non-monotonic negative epoch)
  action mutantTornEpoch = all {
    s0' = s0,
    s1' = s1,
    gpuSlot' = gpuSlot,
    epoch' = -1,
    aliasObserved' = aliasObserved,
    doubleSubmitObserved' = doubleSubmitObserved,
    tornEpochObserved' = true,
  }

  // Mutant 5: Corrupted out-of-range slot state code
  action mutantInvalidState = all {
    s0' = 7,
    s1' = s1,
    gpuSlot' = gpuSlot,
    epoch' = epoch,
    aliasObserved' = aliasObserved,
    doubleSubmitObserved' = doubleSubmitObserved,
    tornEpochObserved' = tornEpochObserved,
  }

  run mutantDoubleGpuSubmitTest =
    init.then(laneBStartPrep).then(laneBPublishReady).then(laneALaunchGpu).then(mutantDoubleGpuSubmit).expect(not(invAll))

  run mutantSlotAliasingTest =
    init.then(laneBStartPrep).then(laneBPublishReady).then(laneALaunchGpu).then(mutantSlotAliasing).expect(not(invAll))

  run mutantDoublePrepRaceTest =
    init.then(mutantDoublePrepRace).expect(not(invAll))

  run mutantTornEpochTest =
    init.then(mutantTornEpoch).expect(not(invAll))

  run mutantInvalidStateTest =
    init.then(mutantInvalidState).expect(not(invAll))
}
