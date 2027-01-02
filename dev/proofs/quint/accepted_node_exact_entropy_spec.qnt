// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for Accepted-Node-Exact Silicon Entropy & Logit-Margin
// Reduction (`accepted_node_exact_entropy_spec.qnt`).

module accepted_node_exact_entropy_spec {

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def entAt(idx: int, accEnt: int, rejEnt: int): int =
    if (idx == 2) rejEnt else accEnt

  pure def mrgAt(idx: int, accMrg: int, rejMrg: int): int =
    if (idx == 2) rejMrg else accMrg

  // Accepted path on a forked tree: nodes [0, 1, 3, 4] (node 2 is a rejected fork)
  pure def acceptedMaxEnt(accEnt: int, rejEnt: int): int =
    maxInt(maxInt(entAt(0, accEnt, rejEnt), entAt(1, accEnt, rejEnt)),
           maxInt(entAt(3, accEnt, rejEnt), entAt(4, accEnt, rejEnt)))

  pure def acceptedMinMrg(accMrg: int, rejMrg: int): int =
    minInt(minInt(mrgAt(0, accMrg, rejMrg), mrgAt(1, accMrg, rejMrg)),
           minInt(mrgAt(3, accMrg, rejMrg), mrgAt(4, accMrg, rejMrg)))

  var waveIdx: int
  var lastAccEnt: int
  var lastRejEnt: int
  var lastAccMrg: int
  var lastRejMrg: int
  var lastPolledEnt: int
  var lastPolledMrg: int
  var lastCertSnap: bool

  action init = all {
    waveIdx' = 0,
    lastAccEnt' = 400,
    lastRejEnt' = 400,
    lastAccMrg' = 3500,
    lastRejMrg' = 3500,
    lastPolledEnt' = 400,
    lastPolledMrg' = 3500,
    lastCertSnap' = false,
  }

  action stepWave = {
    nondet accEnt = oneOf(Set(200, 500, 900, 1400))
    nondet rejEnt = oneOf(Set(500, 4000, 16000))
    nondet accMrg = oneOf(Set(2000, 3500, 8000))
    nondet rejMrg = oneOf(Set(10, 100, 3500))
    val pe = acceptedMaxEnt(accEnt, rejEnt)
    val pm = acceptedMinMrg(accMrg, rejMrg)
    val snap = pe > 3500 or pm < 500
    all {
      waveIdx' = waveIdx + 1,
      lastAccEnt' = accEnt,
      lastRejEnt' = rejEnt,
      lastAccMrg' = accMrg,
      lastRejMrg' = rejMrg,
      lastPolledEnt' = pe,
      lastPolledMrg' = pm,
      lastCertSnap' = snap,
    }
  }

  action step = stepWave

  val invPolledEntMatchesAccepted =
    lastPolledEnt == lastAccEnt and lastPolledEnt <= 1400

  val invPolledMrgMatchesAccepted =
    lastPolledMrg == lastAccMrg and lastPolledMrg >= 2000

  val invNoSpuriousCertSnapFromRejectedFork =
    not(lastCertSnap)

  val invAll = all {
    invPolledEntMatchesAccepted,
    invPolledMrgMatchesAccepted,
    invNoSpuriousCertSnapFromRejectedFork,
  }
}
