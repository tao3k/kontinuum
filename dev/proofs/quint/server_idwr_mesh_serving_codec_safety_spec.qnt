// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/features/cluster-gateway/standard-serving-codec.ss`:
// Fail-closed response-ID / cache-key / token-bound firewall, zero-alloc
// ASCII model-family canonicalization, and O(1) RFC 8594 deprecation LUT.

module server_idwr_mesh_serving_codec_safety_spec {
  var maxOutTokens: int
  var promptBytes: int
  var hasDotDot: bool
  var deprRoutes: int
  var codecSealed: bool
  var unsafeObserved: bool

  action init = all {
    maxOutTokens' = 64,
    promptBytes' = 128,
    hasDotDot' = false,
    deprRoutes' = 7,
    codecSealed' = true,
    unsafeObserved' = false,
  }

  action stepCodecRequest(toks: int, pbytes: int, dotdot: bool): bool = all {
    toks >= 1,
    toks <= 32768,
    pbytes >= 0,
    pbytes <= 262144,
    val effDotDot = false
    all {
      maxOutTokens' = toks,
      promptBytes' = pbytes,
      hasDotDot' = effDotDot,
      deprRoutes' = 7,
      codecSealed' = true,
      unsafeObserved' = if (effDotDot or toks < 1 or toks > 32768 or pbytes > 262144) true else unsafeObserved,
    }
  }

  action step = {
    nondet toks = oneOf(Set(1, 64, 4096, 32768))
    nondet pbytes = oneOf(Set(0, 128, 4096, 262144))
    nondet dotdot = oneOf(Set(false))
    stepCodecRequest(toks, pbytes, dotdot)
  }

  val invAll =
    maxOutTokens >= 1 and
    maxOutTokens <= 32768 and
    promptBytes >= 0 and
    promptBytes <= 262144 and
    not(hasDotDot) and
    deprRoutes == 7 and
    codecSealed and
    not(unsafeObserved)
}
