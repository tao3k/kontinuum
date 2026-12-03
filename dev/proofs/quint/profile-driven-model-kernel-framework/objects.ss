;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export ProfileDrivenModelKernelFrameworkDescriptor
        ProfileDrivenModelKernelFrameworkFunflow)

(.def ProfileDrivenModelKernelFrameworkDescriptor
  model-id: 'profile-driven-model-kernel-framework
  spec-file: "dev/proofs/quint/profile-driven-model-kernel-framework/profile_driven_model_kernel_framework.qnt"
  adversarial-file: "dev/proofs/quint/profile-driven-model-kernel-framework/profile_driven_model_kernel_framework_adversarial.qnt"
  invariants: '(invModelProfileBindingComplete
                invKernelDispatchCustodyAndSram
                invGovernanceFloorMonotonic
                invRuntimeSsmMemoryBudget
                invBundleDigestAndHotSwapSafety
                invAll))

(def ProfileDrivenModelKernelFrameworkFunflow
  (make-formal-proof-funflow
    identity: 'profile-driven-model-kernel-framework
    scope-paths: '("dev/architecture/runtime/profile-driven-model-kernel-framework.org"
                   "project.sysml"
                   "profiles/inference-profiles/runtime-core.ss"
                   "profiles/inference-profiles/configs.ss"
                   "profiles/inference-profiles/objects.ss"
                   "profiles/inference-profiles/types.ss"
                   "profiles/inference-profiles/interface.ss"
                   "server/runtime-profile.ss"
                   "models/spec/objects.ss"
                   "models/hybrid-ssm/objects.ss"
                   "kernel/tile-pipeline/tile-algebra.ss"
                   "kernel/tile-pipeline/tile-prototypes.ss"
                   "kernel/tile-pipeline/objects.ss"
                   "compiler/graph-ir/plan-bytecode.ss"
                   "csrc/include/kont_plan_bytecode.h"
                   "csrc/core/plan_bytecode.c"
                   "csrc/include/kont_profile_dispatch.h"
                   "csrc/core/profile_dispatch.c"
                   "csrc/include/kont_profile_bundle.h"
                   "csrc/core/profile_bundle.c"
                   "csrc/include/kont_weight_binding.h"
                   "csrc/core/weight_binding.c"
                   "models/profile/binding-core.ss"
                   "models/profile/objects.ss")
    quint-spec: "dev/proofs/quint/profile-driven-model-kernel-framework/profile_driven_model_kernel_framework.qnt"
    quint-adversarial: "dev/proofs/quint/profile-driven-model-kernel-framework/profile_driven_model_kernel_framework_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/ProfileDrivenModelKernelFramework.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/plan-bytecode-provider-c11/harness.c"
                      "dev/proofs/cbmc/plan-vm-c11/harness.c"
                      "dev/proofs/cbmc/profile-bundle-dispatch-c11/harness.c"
                      "dev/proofs/cbmc/profile-bundle-atomic-c11/harness.c"
                      "dev/proofs/cbmc/weight-binding-table-c11/harness.c")))
