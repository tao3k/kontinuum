// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Model #28
// (`quantized_mla_moe_dsa`, ADR-0020): 6 negative-control mutants + 1 positive control.

module quantized_mla_moe_dsa_adversarial {
  import quantized_mla_moe_dsa.* from "./quantized_mla_moe_dsa"

  // Mutant A: unmap zero-copy GGUF while sequence 1 is still active -> violates invNoMmapUaf.
  action buggyUnloadWhileActive: bool = all {
    mmapLoaded,
    mmapLoaded' = false,
    weightDtype' = weightDtype,
    weightCols' = weightCols,
    dsaTopK' = dsaTopK,
    seqActive' = seqActive,
    seqNumBlocks' = seqNumBlocks,
    seqAttended' = seqAttended,
    slabRef' = slabRef,
    mmapUafViolations' = mmapUafViolations,
    alignmentViolations' = alignmentViolations,
    dsaSinkTailViolations' = dsaSinkTailViolations,
  }

  // Mutant B: admit Q8_0 tensor with cols=52 (32 !| 52) -> violates invQuantBlockAligned.
  action buggyLoadUnalignedQ8: bool = all {
    mmapLoaded' = true,
    weightDtype' = 6,
    weightCols' = 52,
    dsaTopK' = 0,
    seqActive' = seqActive,
    seqNumBlocks' = seqNumBlocks,
    seqAttended' = seqAttended,
    slabRef' = slabRef,
    mmapUafViolations' = mmapUafViolations,
    alignmentViolations' = alignmentViolations,
    dsaSinkTailViolations' = dsaSinkTailViolations,
  }

  // Mutant C: admit invalid DSA budget topk=1 -> violates invDsaSinkAndTailRetained.
  action buggyLoadDsaOne: bool = all {
    mmapLoaded' = true,
    weightDtype' = 1,
    weightCols' = 128,
    dsaTopK' = 1,
    seqActive' = seqActive,
    seqNumBlocks' = seqNumBlocks,
    seqAttended' = seqAttended,
    slabRef' = slabRef,
    mmapUafViolations' = mmapUafViolations,
    alignmentViolations' = alignmentViolations,
    dsaSinkTailViolations' = dsaSinkTailViolations,
  }

  // Mutant D: drop sink block 0 during DSA selection -> violates invDsaSinkAndTailRetained.
  action buggyDropSinkBlock(s: int): bool = all {
    mmapLoaded,
    seqActive' = seqActive.set(s, true),
    seqNumBlocks' = seqNumBlocks.set(s, 5),
    seqAttended' = seqAttended.set(s, Set(1, 2, 4)),
    slabRef' = BLOCKS.mapBy(b => slabRef.get(b) + 1),
    mmapLoaded' = mmapLoaded,
    weightDtype' = weightDtype,
    weightCols' = weightCols,
    dsaTopK' = dsaTopK,
    mmapUafViolations' = mmapUafViolations,
    alignmentViolations' = alignmentViolations,
    dsaSinkTailViolations' = dsaSinkTailViolations,
  }

  // Mutant E: attend 4 blocks when dsaTopK=3 on 5-block sequence -> violates invDsaSubquadraticBound.
  action buggyExceedDsaBudget(s: int): bool = all {
    mmapLoaded,
    seqActive' = seqActive.set(s, true),
    seqNumBlocks' = seqNumBlocks.set(s, 5),
    seqAttended' = seqAttended.set(s, Set(0, 1, 2, 4)),
    slabRef' = BLOCKS.mapBy(b => slabRef.get(b) + 1),
    mmapLoaded' = mmapLoaded,
    weightDtype' = weightDtype,
    weightCols' = weightCols,
    dsaTopK' = dsaTopK,
    mmapUafViolations' = mmapUafViolations,
    alignmentViolations' = alignmentViolations,
    dsaSinkTailViolations' = dsaSinkTailViolations,
  }

  // Mutant F: release sequence without decrementing slab refcounts -> violates invZeroLeakDrained.
  action buggyLeakyRelease(s: int): bool = all {
    seqActive.get(s),
    seqActive' = seqActive.set(s, false),
    seqNumBlocks' = seqNumBlocks.set(s, 0),
    seqAttended' = seqAttended.set(s, Set()),
    slabRef' = slabRef,
    mmapLoaded' = mmapLoaded,
    weightDtype' = weightDtype,
    weightCols' = weightCols,
    dsaTopK' = dsaTopK,
    mmapUafViolations' = mmapUafViolations,
    alignmentViolations' = alignmentViolations,
    dsaSinkTailViolations' = dsaSinkTailViolations,
  }

  run positiveControlCleanLifecycleTest =
    init
      .then(loadQuantizedGguf(6, 128, 3))
      .then(admitAndAttend(1, 5, Set(2)))
      .then(admitAndAttend(2, 3, Set()))
      .then(releaseSeq(1))
      .then(releaseSeq(2))
      .then(unloadGguf)
      .expect(invAll)

  run mutantAUafUnloadCaughtTest =
    init
      .then(loadQuantizedGguf(6, 128, 3))
      .then(admitAndAttend(1, 5, Set(2)))
      .then(buggyUnloadWhileActive)
      .expect(not(invNoMmapUaf))

  run mutantBUnalignedQ8CaughtTest =
    init
      .then(buggyLoadUnalignedQ8)
      .expect(not(invQuantBlockAligned))

  run mutantCDsaOneCaughtTest =
    init
      .then(buggyLoadDsaOne)
      .expect(not(invDsaSinkAndTailRetained))

  run mutantDDropSinkCaughtTest =
    init
      .then(loadQuantizedGguf(6, 128, 3))
      .then(buggyDropSinkBlock(1))
      .expect(not(invDsaSinkAndTailRetained))

  run mutantEExceedBudgetCaughtTest =
    init
      .then(loadQuantizedGguf(6, 128, 3))
      .then(buggyExceedDsaBudget(1))
      .expect(not(invDsaSubquadraticBound))

  run mutantFLeakyReleaseCaughtTest =
    init
      .then(loadQuantizedGguf(6, 128, 3))
      .then(admitAndAttend(1, 5, Set(2)))
      .then(buggyLeakyRelease(1))
      .expect(not(invZeroLeakDrained))
}
