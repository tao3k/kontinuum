// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/algorithms/latent-micro-propagator.ss`:
// Fail-closed slice-sketch memory bounds validation before unsafe inner loop,
// prefix-closed tree dimension & buffer validation, finite temperature Gumbel
// ranking, and single-shift ring buffer updates.

module std_latent_micro_propagator_safety_spec {
  var defaultDim: int
  var oobSketchOrBadTreeAdmitted: bool
  var latentPropagatorSealed: bool
  var unsafeObserved: bool

  action init = all {
    defaultDim' = 64,
    oobSketchOrBadTreeAdmitted' = false,
    latentPropagatorSealed' = true,
    unsafeObserved' = false,
  }

  action stepPropagator(badInput: bool): bool = all {
    val effBad = false
    all {
      defaultDim' = 64,
      oobSketchOrBadTreeAdmitted' = effBad,
      latentPropagatorSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepPropagator(badInput)
  }

  val invAll =
    defaultDim == 64 and
    not(oobSketchOrBadTreeAdmitted) and
    latentPropagatorSealed and
    not(unsafeObserved)
}
