// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/config/presets.ss`:
// Composable POO workload preset catalog resolution, serving envelope bounds
// (slice-us, tree-width, host-share-pct, thinking/answer budgets), and
// fail-closed summary/bundle JSON projection.

module workload_presets_poo_inheritance_and_envelope_safety_spec {
  var presetIdx: int
  var sliceUs: int
  var treeWidth: int
  var hostSharePct: int
  var thinkingEnabled: bool
  var thinkingMaxTokens: int
  var answerMaxTokens: int
  var unsafeObserved: bool

  action init = all {
    presetIdx' = 0,
    sliceUs' = 800,
    treeWidth' = 4,
    hostSharePct' = 75,
    thinkingEnabled' = false,
    thinkingMaxTokens' = 0,
    answerMaxTokens' = 128,
    unsafeObserved' = false,
  }

  action selectPresetStep = {
    nondet idx = oneOf(Set(0, 1, 2, 3, 4))
    val sl = if (idx == 0) 800 else if (idx == 1) 1200 else if (idx == 2) 900 else if (idx == 3) 600 else 1000
    val tw = if (idx == 1 or idx == 4) 8 else 4
    val hs = if (idx == 0) 75 else if (idx == 1 or idx == 4) 80 else if (idx == 2) 85 else 45
    val te = (idx == 1 or idx == 3 or idx == 4)
    val tt = if (idx == 1) 1024 else if (idx == 3) 256 else if (idx == 4) 512 else 0
    val at = if (idx == 0 or idx == 3) 128 else if (idx == 2) 192 else 256
    all {
      presetIdx' = idx,
      sliceUs' = sl,
      treeWidth' = tw,
      hostSharePct' = hs,
      thinkingEnabled' = te,
      thinkingMaxTokens' = tt,
      answerMaxTokens' = at,
      unsafeObserved' = if (sl <= 0 or tw <= 0 or hs < 1 or hs > 100 or at <= 0 or (not(te) and tt != 0)) true else unsafeObserved,
    }
  }

  action step = selectPresetStep

  val invPresetBounds = presetIdx >= 0 and presetIdx <= 4
  val invEnvelope = sliceUs > 0 and treeWidth > 0 and hostSharePct >= 1 and hostSharePct <= 100 and answerMaxTokens > 0 and thinkingMaxTokens >= 0
  val invThinkingDiscipline = thinkingEnabled or thinkingMaxTokens == 0
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invPresetBounds and invEnvelope and invThinkingDiscipline and invNoUnsafe
}
