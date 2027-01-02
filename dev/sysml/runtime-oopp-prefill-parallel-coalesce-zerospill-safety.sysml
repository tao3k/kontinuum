// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeOoppPrefillParallelCoalesceZerospillSafety {
  requirement def ParallelCoalesceZerospillReq {
    doc /* 3-phase parallel epistemic coalescer DAG, bitwise 64-aligned zero-spill
         * paired compute tile SRAM cap, context ceiling governor, and eager POO
         * contract sealing. */
  }
  part def ParallelCoalesceZerospillComponent {
    attribute sourcePath = "runtime/oopp-prefill/parallel-coalesce-zerospill.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_oopp_prefill_parallel_coalesce_zerospill_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/CudaBoundedSmemFlashAttn.lean";
    attribute pairedKAlign = 64;
  }
}
