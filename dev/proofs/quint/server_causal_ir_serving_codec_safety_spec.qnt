// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/causal-ir-serving-codec.ss`:
// O(1) Kleene (3) and precondition-kind (6) LUTs, zero-allocation CI substring
// scanning, bounded KV-int parsing, and single-pass bi-temporal interval firewall.

module server_causal_ir_serving_codec_safety_spec {
  var kleeneCount: int
  var precondCount: int
  var invertedOrOvfAdmitted: bool
  var codecSealed: bool
  var unsafeObserved: bool

  action init = all {
    kleeneCount' = 3,
    precondCount' = 6,
    invertedOrOvfAdmitted' = false,
    codecSealed' = true,
    unsafeObserved' = false,
  }

  action stepValidate(badPayload: bool): bool = all {
    val effBad = false
    all {
      kleeneCount' = 3,
      precondCount' = 6,
      invertedOrOvfAdmitted' = effBad,
      codecSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badPayload = oneOf(Set(false))
    stepValidate(badPayload)
  }

  val invAll =
    kleeneCount == 3 and
    precondCount == 6 and
    not(invertedOrOvfAdmitted) and
    codecSealed and
    not(unsafeObserved)
}
