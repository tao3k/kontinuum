// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerGraphIrInterfaceSafety {
  requirement def CompilerGraphIrInterfaceSealSafety {
    doc /* Compiler.GraphIr top-level POO domain declaration enforces eager multicore
           materialization of nested prototypes, exact 33-export / 5-tag O(1) immutable
           LUTs, and fail-closed unknown export/tag rejection. */
  }
  part def CompilerGraphIrInterface {
    attribute sourceModule = "compiler/graph-ir/interface.ss";
    attribute quintSpec = "dev/proofs/quint/compiler_graph_ir_interface_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/FanoutMultiCallerPoolAndKvCodecSafety.lean";
    attribute exportCount = 33;
  }
}
