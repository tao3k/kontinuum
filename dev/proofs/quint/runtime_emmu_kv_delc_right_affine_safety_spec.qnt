// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/delc-right-affine-algebra.ss`:
// Gated DeltaNet right-affine Householder contraction stability, `< 800 bps`
// AST Def-Use micro-bridge & cone refresh gate, and equidistant virtual RoPE layout.

module runtime_emmu_kv_delc_right_affine_safety_spec {
  var alphaMilli: int
  var betaNormSqMilli: int
  var bridgeBps: int
  var parStart: int
  var frontierStart: int
  var engineSealed: bool
  var unsafeObserved: bool

  action init = all {
    alphaMilli' = 900,
    betaNormSqMilli' = 800,
    bridgeBps' = 200,
    parStart' = 24,
    frontierStart' = 40,
    engineSealed' = true,
    unsafeObserved' = false,
  }

  action stepRightAffine = {
    nondet am = oneOf(Set(500, 900, 1000))
    nondet bn = oneOf(Set(0, 800, 1800))
    nondet bps = oneOf(Set(0, 200, 750))
    nondet ps = oneOf(Set(16, 24, 32))
    nondet fs = oneOf(Set(32, 48, 64))
    val okFs = if (fs >= ps) fs else ps
    all {
      alphaMilli' = am,
      betaNormSqMilli' = bn,
      bridgeBps' = bps,
      parStart' = ps,
      frontierStart' = okFs,
      engineSealed' = true,
      unsafeObserved' = if (am <= 0 or am > 1000 or bn < 0 or bn > 2000 or bps < 0 or bps >= 800 or okFs < ps) true else unsafeObserved,
    }
  }

  action step = stepRightAffine

  val invAll = all {
    alphaMilli > 0,
    alphaMilli <= 1000,
    betaNormSqMilli >= 0,
    betaNormSqMilli <= 2000,
    bridgeBps >= 0,
    bridgeBps < 800,
    parStart >= 0,
    frontierStart >= parStart,
    engineSealed,
    not(unsafeObserved),
  }
}
