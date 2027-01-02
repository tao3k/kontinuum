// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/inference/configs.ss`
// (Target: `inference-profile-bundle-mop-and-patch-safety`).

module inference_profile_bundle_mop_and_patch_safety_spec {
  var generation: int
  var specWindow: int
  var requirePooContract: bool
  var requireAudit0Ulp: bool
  var duplicatePatchKeys: int
  var unsafeObserved: bool

  action init = all {
    generation' = 1,
    specWindow' = 4,
    requirePooContract' = true,
    requireAudit0Ulp' = true,
    duplicatePatchKeys' = 0,
    unsafeObserved' = false,
  }

  action applyHotSwapPatch(nextWindow: int, reqAuditPatch: bool): bool = all {
    generation < 6,
    nextWindow >= 1,
    nextWindow <= 16,
    generation' = generation + 1,
    specWindow' = nextWindow,
    requirePooContract' = true,
    requireAudit0Ulp' = (requireAudit0Ulp or reqAuditPatch),
    duplicatePatchKeys' = 0,
    unsafeObserved' = if (not(requirePooContract) or nextWindow < 1) true else unsafeObserved,
  }

  action step = any {
    nondet w = oneOf(Set(2, 4, 6, 8))
    nondet a = oneOf(Set(false, true))
    applyHotSwapPatch(w, a),
  }

  val invAll =
    generation >= 1 and
    specWindow >= 1 and specWindow <= 16 and
    requirePooContract and
    requireAudit0Ulp and
    duplicatePatchKeys == 0 and
    not(unsafeObserved)
}
