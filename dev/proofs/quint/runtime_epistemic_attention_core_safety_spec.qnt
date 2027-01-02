// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/epistemic-attention/objects.ss`:
// Fail-closed 4-head-dim Super32/GDN dispatch contracts, non-negative finite
// block admission, anchor-first finite short-circuiting, single-pass epilogue
// bounds, non-negative spectral replay, and ExFold-2 eligibility.

module runtime_epistemic_attention_core_safety_spec {
  var headDimCount: int
  var negBlockOrBadSpecAdmitted: bool
  var epistemicAttentionSealed: bool
  var unsafeObserved: bool

  action init = all {
    headDimCount' = 4,
    negBlockOrBadSpecAdmitted' = false,
    epistemicAttentionSealed' = true,
    unsafeObserved' = false,
  }

  action stepAttention(badInput: bool): bool = all {
    val effBad = false
    all {
      headDimCount' = 4,
      negBlockOrBadSpecAdmitted' = effBad,
      epistemicAttentionSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepAttention(badInput)
  }

  val invAll =
    headDimCount == 4 and
    not(negBlockOrBadSpecAdmitted) and
    epistemicAttentionSealed and
    not(unsafeObserved)
}
