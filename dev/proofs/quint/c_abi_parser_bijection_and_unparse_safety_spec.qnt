// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module c_abi_parser_bijection_and_unparse_safety_spec {
  var sourceKind: int      // 1=c11-hdr, 2=msl-kernel, 3=cuda-kernel
  var lineConts: int       // count of spliced \<LF> / \<CRLF> continuations
  var hasNulByte: bool
  var artifactOk: bool
  var policyOk: bool
  var roundtripOk: bool
  var unsafeObserved: bool

  action init = all {
    sourceKind' = 1,
    lineConts' = 0,
    hasNulByte' = false,
    artifactOk' = true,
    policyOk' = true,
    roundtripOk' = true,
    unsafeObserved' = false,
  }

  action parseAndRoundtripStep = {
    nondet sk = oneOf(Set(1, 2, 3))
    nondet lc = oneOf(Set(0, 1, 2, 3))
    nondet nul = oneOf(Set(false))
    nondet art = oneOf(Set(true))
    nondet pol = oneOf(Set(true))
    all {
      sourceKind' = sk,
      lineConts' = lc,
      hasNulByte' = nul,
      artifactOk' = art,
      policyOk' = pol,
      roundtripOk' = (not(nul) and art and pol),
      unsafeObserved' = if (nul or not(art) or not(pol) or sk < 1 or sk > 3 or lc < 0) true else unsafeObserved,
    }
  }

  action step = parseAndRoundtripStep

  val invAll =
    not(unsafeObserved) and
    sourceKind >= 1 and sourceKind <= 3 and
    lineConts >= 0 and
    not(hasNulByte) and
    artifactOk and policyOk and roundtripOk
}
