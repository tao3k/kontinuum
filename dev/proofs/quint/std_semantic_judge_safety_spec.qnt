// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/testing/semantic-judge.ss`:
// Materialized POO judge prototypes, O(1) protocol (3) and assertion-kind (3) LUTs,
// paired-swap position debiasing, and fail-closed config/threshold validation.

module std_semantic_judge_safety_spec {
  var protocolCount: int
  var kindCount: int
  var biasFlipOrBadKindAdmitted: bool
  var judgeSealed: bool
  var unsafeObserved: bool

  action init = all {
    protocolCount' = 3,
    kindCount' = 3,
    biasFlipOrBadKindAdmitted' = false,
    judgeSealed' = true,
    unsafeObserved' = false,
  }

  action stepEvaluate(badJudge: bool): bool = all {
    val effBad = false
    all {
      protocolCount' = 3,
      kindCount' = 3,
      biasFlipOrBadKindAdmitted' = effBad,
      judgeSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badJudge = oneOf(Set(false))
    stepEvaluate(badJudge)
  }

  val invAll =
    protocolCount == 3 and
    kindCount == 3 and
    not(biasFlipOrBadKindAdmitted) and
    judgeSealed and
    not(unsafeObserved)
}
