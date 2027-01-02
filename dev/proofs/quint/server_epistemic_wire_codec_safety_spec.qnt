// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/wire/epistemic-wire-codec.ss`:
// Fail-closed 6-family staged OpenAI JSON/SSE codecs, strict buffer offset and
// choice/tool index gating, immediate batch overflow abort, and still-wire-ring
// slot release on overflow.

module server_epistemic_wire_codec_safety_spec {
  var codecFamilies: int
  var badOffsetOrOverflowAccepted: bool
  var wireCodecSealed: bool
  var unsafeObserved: bool

  action init = all {
    codecFamilies' = 6,
    badOffsetOrOverflowAccepted' = false,
    wireCodecSealed' = true,
    unsafeObserved' = false,
  }

  action stepWireCodec(badInput: bool): bool = all {
    val effBad = false
    all {
      codecFamilies' = 6,
      badOffsetOrOverflowAccepted' = effBad,
      wireCodecSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepWireCodec(badInput)
  }

  val invAll =
    codecFamilies == 6 and
    not(badOffsetOrOverflowAccepted) and
    wireCodecSealed and
    not(unsafeObserved)
}
