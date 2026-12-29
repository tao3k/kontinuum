;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export ComposableContinuationProgramAndPlanIrDescriptor
        ComposableContinuationProgramAndPlanIrFunflow)

(.def ComposableContinuationProgramAndPlanIrDescriptor
  model-id: 'composable-continuation-program-and-plan-ir
  spec-file: "dev/proofs/quint/composable-continuation-program-and-plan-ir/composable_continuation_program_and_plan_ir.qnt"
  adversarial-file: "dev/proofs/quint/composable-continuation-program-and-plan-ir/composable_continuation_program_and_plan_ir_adversarial.qnt"
  invariants: '(invAtomicBranchStateCoherence
                invProgramBudgetAndLinearEffectSafety
                invPlanBytecodeCustodyAndScratchSafety
                invC4SpineAndZeroUlpRollout
                invAll))

(def ComposableContinuationProgramAndPlanIrFunflow
  (make-formal-proof-funflow
    identity: 'composable-continuation-program-and-plan-ir
    scope-paths: '("docs/architecture/runtime/composable-continuation-program-and-plan-ir.org"
                   "project.sysml"
                   "compiler/stratum-graph-kv/core.ss"
                   "compiler/stratum-graph-kv/ascent-engine.ss"
                   "compiler/abi/interface-macro.ss"
                   "compiler/program-ir/core.ss"
                   "server/scheduler-plane/features/continuation-session/continuation-vm.ss"
                   "csrc/include/kont_program_budget.h"
                   "csrc/core/program_budget.c"
                   "runtime/emmu-kv/features/graph-kv-session/session.ss"
                   "runtime/residency/features/kv-disk-store/store.ss"
                   "runtime/residency/features/checkpoint-protocol/protocol.ss"
                   "server/wire/route-contract.ss"
                   "server/scheduler-plane/features/speculative-cascade/spec-verify.ss"
                   "compiler/graph-ir/dag-lowerer.ss"
                   "compiler/graph-ir/plan-bytecode.ss"
                   "kernel/tile-pipeline/features/msl-staging/msl-staging.ss"
                   "kernel/tile-pipeline/features/msl-staging/tile-algebra.ss"
                   "profiles/platforms/tile-prototypes.ss"
                   "runtime/residency/features/kernel-staging/staging.ss"
                   "csrc/include/kont_plan_bytecode.h"
                   "csrc/core/plan_bytecode.c"
                   "csrc/include/kont_provider_plugin.h"
                   "csrc/backends/linear/kontinuum_linear_registry.c"
                   "csrc/backends/linear/kontinuum_cuda_providers.c")
    quint-spec: "dev/proofs/quint/composable-continuation-program-and-plan-ir/composable_continuation_program_and_plan_ir.qnt"
    quint-adversarial: "dev/proofs/quint/composable-continuation-program-and-plan-ir/composable_continuation_program_and_plan_ir_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/ComposableContinuationProgramAndPlanIr.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/plan-bytecode-provider-c11/harness.c"
                      "dev/proofs/cbmc/program-ir-budget-and-rollout-c11/harness.c"
                      "dev/proofs/cbmc/provider-plugin-abi-c11/harness.c")))
