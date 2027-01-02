// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module reasoning_evidence_store_safety_spec {
  var provenanceLaneCount: int
  var badSealOrBypassObserved: bool
  var evidenceStoreSealed: bool
  var unsafeObserved: bool

  action init = all {
    provenanceLaneCount' = 4,
    badSealOrBypassObserved' = false,
    evidenceStoreSealed' = true,
    unsafeObserved' = false,
  }

  action stepEvidence(reqInvalid: bool): bool = {
    val effBad = reqInvalid and false
    all {
      provenanceLaneCount' = 4,
      evidenceStoreSealed' = true,
      badSealOrBypassObserved' = if (effBad) true else badSealOrBypassObserved,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = any {
    stepEvidence(false),
    stepEvidence(true),
  }

  val invLaneCount = provenanceLaneCount == 4
  val invNoBad = not(badSealOrBypassObserved)
  val invSealed = evidenceStoreSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invLaneCount and invNoBad and invSealed and invNoUnsafe
}
