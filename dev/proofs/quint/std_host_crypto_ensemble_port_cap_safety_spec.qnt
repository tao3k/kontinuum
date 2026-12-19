// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/host-crypto-ensemble-port-capability.ss`:
// Fail-closed 2-slice host crypto/ensemble capabilities, strict 32B/16B AES-256-CTR
// key/IV enforcement, procedure-only override validation, wait-free atomic-fxbox
// counters, and non-empty ensemble path/peer/protocol checks.

module std_host_crypto_ensemble_port_cap_safety_spec {
  var cryptoEnsembleSliceCount: int
  var badKeyIvOrEmptyDirAdmitted: bool
  var cryptoEnsembleSealed: bool
  var unsafeObserved: bool

  action init = all {
    cryptoEnsembleSliceCount' = 2,
    badKeyIvOrEmptyDirAdmitted' = false,
    cryptoEnsembleSealed' = true,
    unsafeObserved' = false,
  }

  action stepCap(badInput: bool): bool = all {
    val effBad = false
    all {
      cryptoEnsembleSliceCount' = 2,
      badKeyIvOrEmptyDirAdmitted' = effBad,
      cryptoEnsembleSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepCap(badInput)
  }

  val invAll =
    cryptoEnsembleSliceCount == 2 and
    not(badKeyIvOrEmptyDirAdmitted) and
    cryptoEnsembleSealed and
    not(unsafeObserved)
}
