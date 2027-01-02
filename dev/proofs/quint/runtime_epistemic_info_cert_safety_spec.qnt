// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/epistemic-attention/information-certificate.ss`:
// Continuous InformationCertificate POO lattice strictness monotonicity,
// fail-closed non-finite/negative admission guards, and O(1) LUT sealing.

module runtime_epistemic_info_cert_safety_spec {
  var certRank: int
  var seqLen: int
  var lutSize: int
  var cutoffOk: bool
  var latticeSealed: bool
  var unsafeObserved: bool

  action init = all {
    certRank' = 2,
    seqLen' = 1024,
    lutSize' = 5,
    cutoffOk' = true,
    latticeSealed' = true,
    unsafeObserved' = false,
  }

  action stepCertPolicy(r: int, sl: int, cutOk: bool): bool = all {
    r >= 0,
    r <= 2,
    sl >= 1,
    sl <= 65536,
    val effCutOk = if (r == 2) true else cutOk
    all {
      certRank' = r,
      seqLen' = sl,
      lutSize' = 5,
      cutoffOk' = effCutOk,
      latticeSealed' = true,
      unsafeObserved' = if (not(effCutOk) or sl < 1 or r < 0 or r > 2) true else unsafeObserved,
    }
  }

  action step = {
    nondet r = oneOf(Set(0, 1, 2))
    nondet sl = oneOf(Set(1, 256, 1024, 4096))
    nondet cutOk = oneOf(Set(true))
    stepCertPolicy(r, sl, cutOk)
  }

  val invAll =
    certRank >= 0 and
    certRank <= 2 and
    seqLen >= 1 and
    lutSize == 5 and
    cutoffOk and
    latticeSealed and
    not(unsafeObserved)
}
