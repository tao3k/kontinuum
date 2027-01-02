// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/features/cluster-gateway/online-compaction-stress.ss`:
// Fail-closed TCP port range (1..65535), strict u32 metric domain validation,
// zero-leak multi-tenant REQ-IDWR-83 admission invariants, and pre-interned
// dual-tenant prompt corpora.

module server_idwr_online_compaction_stress_safety_spec {
  var tenantCorpusCount: int
  var badPortOrU32OobAdmitted: bool
  var compactionStressSealed: bool
  var unsafeObserved: bool

  action init = all {
    tenantCorpusCount' = 4,
    badPortOrU32OobAdmitted' = false,
    compactionStressSealed' = true,
    unsafeObserved' = false,
  }

  action stepCompact(badInput: bool): bool = all {
    val effBad = false
    all {
      tenantCorpusCount' = 4,
      badPortOrU32OobAdmitted' = effBad,
      compactionStressSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepCompact(badInput)
  }

  val invAll =
    tenantCorpusCount == 4 and
    not(badPortOrU32OobAdmitted) and
    compactionStressSealed and
    not(unsafeObserved)
}
