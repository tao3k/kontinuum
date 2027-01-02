// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumCoreSpecSamplerOraclesSafety {
  private import ScalarValues::*;

  part def CoreSpecSamplerOracleBoundary {
    attribute sourceModule : String = "models/oracles/core-spec-sampler-oracles.ss";
    attribute maxTreeBranches : Integer = 4;
    attribute maxTopNLogprobs : Integer = 20;
    attribute requireFiniteSplitK : Boolean = true;
    attribute requireValidAllowedMaskLen : Boolean = true;
    attribute requireFiniteSamplingParams : Boolean = true;
  }

  requirement def CoreSpecSamplerOraclesSafetyReq {
    doc /* Pure-Scheme prefix Merkle hash, speculative N-gram/tree proposer,
           Split-K online softmax combine, DFA bitset intersection, and
           deterministic SplitMix64 sampler oracles must fail closed on jagged
           or non-finite Split-K inputs, short masks, and invalid hyperparameters. */
  }
}
