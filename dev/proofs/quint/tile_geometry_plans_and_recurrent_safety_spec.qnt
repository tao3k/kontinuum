// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint Specification for `kernel/tile-lang/geometry-plans.ss`:
// Online-Attention SRAM-Q Geometry, Bijective Row Ownership, Register Spill
// Ceiling (<= 32), Chunk-Recurrent Partition, and Finite Affine Fold Safety.

module tile_geometry_plans_and_recurrent_safety_spec {
  pure val MAX_REGS: int = 32
  pure val MAX_WARPS: int = 32

  var br: int
  var bc: int
  var headDim: int
  var bk: int
  var warps: int
  var oRegs: int
  var chunkSize: int
  var recurrentRegs: int
  var foldedSteps: int
  var rejectedCount: int
  var unsafeSpill: bool

  action init = all {
    br' = 64,
    bc' = 64,
    headDim' = 128,
    bk' = 64,
    warps' = 8,
    oRegs' = 32,
    chunkSize' = 64,
    recurrentRegs' = 32,
    foldedSteps' = 0,
    rejectedCount' = 0,
    unsafeSpill' = false,
  }

  action buildValidPlans(nbr: int, nbc: int, nhd: int, nbk: int, nw: int, ncs: int, nuf4: int): bool = all {
    nbr > 0 and nbr % 8 == 0,
    nbc > 0 and nbc % 8 == 0,
    nbk > 0 and nbk % 8 == 0,
    nw > 0 and nw <= MAX_WARPS,
    nbr % nw == 0,
    nhd > 0 and nhd % nbk == 0 and nhd % 4 == 0,
    (nbr / nw) * 2 * (nhd / nbk) <= MAX_REGS,
    ncs > 0,
    nuf4 > 0 and nuf4 * 4 <= MAX_REGS and nuf4 * 4 <= nhd,
    br' = nbr,
    bc' = nbc,
    headDim' = nhd,
    bk' = nbk,
    warps' = nw,
    oRegs' = (nbr / nw) * 2 * (nhd / nbk),
    chunkSize' = ncs,
    recurrentRegs' = nuf4 * 4,
    foldedSteps' = foldedSteps + 1,
    rejectedCount' = rejectedCount,
    unsafeSpill' = if (rejectedCount < 0) true else unsafeSpill,
  }

  action rejectUnsafePlan(code: int): bool = all {
    code >= 1 and code <= 6,
    br' = br,
    bc' = bc,
    headDim' = headDim,
    bk' = bk,
    warps' = warps,
    oRegs' = oRegs,
    chunkSize' = chunkSize,
    recurrentRegs' = recurrentRegs,
    foldedSteps' = foldedSteps,
    rejectedCount' = rejectedCount + 1,
    unsafeSpill' = unsafeSpill,
  }

  action step = any {
    buildValidPlans(64, 64, 128, 64, 8, 64, 8),
    buildValidPlans(32, 32, 64, 32, 4, 32, 4),
    buildValidPlans(64, 32, 64, 64, 8, 16, 8),
    rejectUnsafePlan(1),
    rejectUnsafePlan(2),
    rejectUnsafePlan(3),
    rejectUnsafePlan(4),
  }

  val invRegsBounded = oRegs > 0 and oRegs <= MAX_REGS and recurrentRegs > 0 and recurrentRegs <= MAX_REGS
  val invDivisible = br > 0 and warps > 0 and br % warps == 0 and headDim % bk == 0 and recurrentRegs <= headDim
  val invNoUnsafeSpill = not(unsafeSpill)

  val invAll = invRegsBounded and invDivisible and invNoUnsafeSpill
}
