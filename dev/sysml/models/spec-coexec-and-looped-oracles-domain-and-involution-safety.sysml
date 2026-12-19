// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package SpecCoexecAndLoopedOraclesDomainAndInvolutionSafety {
  requirement def R_SpecCoexecAndLoopedOraclesSafety {
    doc /* models/oracles/spec-and-looped-oracles.ss must enforce NaN-safe
           fail-closed masked argmax, power-of-two divisible FWHT Hadamard
           involution, finite non-empty LoopCD-Hidden RMS preservation, and
           positive-tpb batch-invariant speculative co-execution. */
  }
  part def PureSchemeSpecAndLoopedOracles {
    attribute modulePath = "models/oracles/spec-and-looped-oracles.ss";
    attribute proofFile = "dev/proofs/lean/SingleHostLockFreePoolNeonGqaKvAndRopeSafety.lean";
    attribute quintSpec = "dev/proofs/quint/spec_coexec_and_looped_oracles_domain_and_involution_safety_spec.qnt";
  }
}
