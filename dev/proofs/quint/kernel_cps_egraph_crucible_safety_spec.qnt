// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `kernel/tile-crucible/cps-egraph-silicon-crucible.ss`:
//   - Q4_0 32-element alignment for H, F, and chunkF
//   - Canonical warp normalization into {4, 8, 16}
//   - Strict SRAM budget bound: (2*H + chunkF + 8) * 4 <= sramBudget
//   - Ordered-spine 0-ULP E-Graph rewrite partition (2 admitted, 2 rejected) & Pareto selection

module kernel_cps_egraph_crucible_safety_spec {
  var hiddenDim: int
  var ffnDim: int
  var chunkF: int
  var nWarps: int
  var sramBytes: int
  var sramBudget: int
  var admittedRules: int
  var rejectedRules: int
  var unsafeObserved: bool

  action init = all {
    hiddenDim' = 256,
    ffnDim' = 512,
    chunkF' = 512,
    nWarps' = 8,
    sramBytes' = 4128,
    sramBudget' = 32768,
    admittedRules' = 2,
    rejectedRules' = 2,
    unsafeObserved' = false,
  }

  action stepSelectShape = {
    nondet h = oneOf(Set(256, 512, 2048))
    nondet f = oneOf(Set(512, 1024, 2048))
    nondet cf = oneOf(Set(256, 512, 1024))
    nondet rawW = oneOf(Set(1, 4, 8, 12, 16, 32))
    val normW = if (rawW >= 16) 16 else if (rawW >= 8) 8 else 4
    val effCf = if (cf <= f) cf else f
    val sb = (h + h + effCf + 8) * 4
    val fits = sb <= 32768
    val chosenH = if (fits) h else hiddenDim
    val chosenF = if (fits) f else ffnDim
    val chosenCf = if (fits) effCf else chunkF
    val chosenSb = (chosenH + chosenH + chosenCf + 8) * 4
    all {
      hiddenDim' = chosenH,
      ffnDim' = chosenF,
      chunkF' = chosenCf,
      nWarps' = normW,
      sramBytes' = chosenSb,
      sramBudget' = 32768,
      admittedRules' = 2,
      rejectedRules' = 2,
      unsafeObserved' = if (chosenH % 32 != 0 or chosenF % 32 != 0 or chosenCf % 32 != 0 or chosenCf > chosenF or chosenSb > 32768) true else unsafeObserved,
    }
  }

  action step = stepSelectShape

  val invQ4Align = hiddenDim > 0 and ffnDim > 0 and chunkF > 0 and hiddenDim % 32 == 0 and ffnDim % 32 == 0 and chunkF % 32 == 0 and chunkF <= ffnDim
  val invWarps = nWarps == 4 or nWarps == 8 or nWarps == 16
  val invSram = sramBytes == (hiddenDim + hiddenDim + chunkF + 8) * 4 and sramBytes <= sramBudget
  val invEgraph = admittedRules == 2 and rejectedRules == 2
  val invSafe = not(unsafeObserved)
  val invAll = invQ4Align and invWarps and invSram and invEgraph and invSafe
}
