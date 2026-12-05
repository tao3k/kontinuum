// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `dtype_traits_quant_safety.qnt` (ADR-0050).
// Verifies all 5 injected dtype-traits & SMP quantization bugs break invariants.

module dtype_traits_quant_safety_adversarial {
  import dtype_traits_quant_safety.* from "./dtype_traits_quant_safety"

  action mutMatrixBytesWrap: bool = all {
    matrixOverflowed' = true,
    awqFalse0Ulp' = awqFalse0Ulp,
    fwhtWrapped' = fwhtWrapped,
    mxfp4SubnormalUb' = mxfp4SubnormalUb,
    smpRowOverlap' = smpRowOverlap,
    stepCount' = stepCount + 1,
  }

  action mutAwqClaims0Ulp: bool = all {
    matrixOverflowed' = matrixOverflowed,
    awqFalse0Ulp' = true,
    fwhtWrapped' = fwhtWrapped,
    mxfp4SubnormalUb' = mxfp4SubnormalUb,
    smpRowOverlap' = smpRowOverlap,
    stepCount' = stepCount + 1,
  }

  action mutFwhtBlockWrap: bool = all {
    matrixOverflowed' = matrixOverflowed,
    awqFalse0Ulp' = awqFalse0Ulp,
    fwhtWrapped' = true,
    mxfp4SubnormalUb' = mxfp4SubnormalUb,
    smpRowOverlap' = smpRowOverlap,
    stepCount' = stepCount + 1,
  }

  action mutMxfp4SubnormalUb: bool = all {
    matrixOverflowed' = matrixOverflowed,
    awqFalse0Ulp' = awqFalse0Ulp,
    fwhtWrapped' = fwhtWrapped,
    mxfp4SubnormalUb' = true,
    smpRowOverlap' = smpRowOverlap,
    stepCount' = stepCount + 1,
  }

  action mutSmpRowCollision: bool = all {
    matrixOverflowed' = matrixOverflowed,
    awqFalse0Ulp' = awqFalse0Ulp,
    fwhtWrapped' = fwhtWrapped,
    mxfp4SubnormalUb' = mxfp4SubnormalUb,
    smpRowOverlap' = true,
    stepCount' = stepCount + 1,
  }

  run catchMatrixBytesWrapTest =
    init.then(mutMatrixBytesWrap).expect(not(invMatrixNoOverflow))

  run catchAwqClaims0UlpTest =
    init.then(mutAwqClaims0Ulp).expect(not(invAwqAudit0UlpSafe))

  run catchFwhtBlockWrapTest =
    init.then(mutFwhtBlockWrap).expect(not(invFwhtNoWrap))

  run catchMxfp4SubnormalUbTest =
    init.then(mutMxfp4SubnormalUb).expect(not(invMxfp4NoSubnormalUb))

  run catchSmpRowCollisionTest =
    init.then(mutSmpRowCollision).expect(not(invSmpRowsDisjoint))
}
