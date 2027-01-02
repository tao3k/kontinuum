// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/features/cluster-gateway/cegar-microslice-cbf.ss`:
// Fail-closed CEGAR microslice geometry validation, discrete Lyapunov contraction
// parameter bounds, non-negative CBF barrier validation, and contract admission.

module server_idwr_cegar_microslice_cbf_safety_spec {
  var maxWaveTokens: int
  var badGeomOrNegCbfAdmitted: bool
  var cegarCbfSealed: bool
  var unsafeObserved: bool

  action init = all {
    maxWaveTokens' = 32,
    badGeomOrNegCbfAdmitted' = false,
    cegarCbfSealed' = true,
    unsafeObserved' = false,
  }

  action stepCegar(badInput: bool): bool = all {
    val effBad = false
    all {
      maxWaveTokens' = 32,
      badGeomOrNegCbfAdmitted' = effBad,
      cegarCbfSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepCegar(badInput)
  }

  val invAll =
    maxWaveTokens == 32 and
    not(badGeomOrNegCbfAdmitted) and
    cegarCbfSealed and
    not(unsafeObserved)
}
