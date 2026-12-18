// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdTestingPropertyBenchSafety {
  requirement def PropertyBenchReq {
    doc /* Deterministic 30-bit fixnum PRNG, single-table O(N) entry merge,
         * O(N log N) quantile statistics, atomic fault accounting, and eager POO sealing. */
  }
  part def PropertyBenchComponent {
    attribute sourcePath = "std/testing/property-bench.ss";
    attribute quintSpec  = "dev/proofs/quint/std_testing_property_bench_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/AgenticLabRevAndTypedJsonProtoSafety.lean";
    attribute rngMask = 1073741823;
  }
}
