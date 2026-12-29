;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export Q2tMmapAndPreludeSkipDescriptor
        Q2tMmapAndPreludeSkipFunflow)

(.def Q2tMmapAndPreludeSkipDescriptor
  model-id: 'q2t-mmap-and-prelude-skip
  spec-file: "dev/proofs/quint/q2t-mmap-and-prelude-skip/q2t_mmap_and_prelude_skip.qnt"
  adversarial-file: "dev/proofs/quint/q2t-mmap-and-prelude-skip/q2t_mmap_and_prelude_skip_adversarial.qnt"
  invariants: '(invZeroAnonQ2tWeights
                invSidecarFailClosedAndAligned
                invAmxAuditCustodyAndFmaGuard
                invPreludeCore0SlotDisjointness
                invCodaRestoreAndSplitRollbackExact
                invZeroLeakAndBoundedStaging
                invAll))

(def Q2tMmapAndPreludeSkipFunflow
  (make-formal-proof-funflow
    identity: 'q2t-mmap-and-prelude-skip
    scope-paths: '("csrc/backends/metal/metal_q2t_mmap.m"
                   "csrc/backends/metal/metal_q2t.m"
                   "csrc/backends/metal/shaders_q2t.h"
                   "csrc/backends/metal/metal_hybrid_ssm.m"
                   "csrc/backends/metal/metal_exec.m"
                   "csrc/backends/metal/metal_mmap_pool.m"
                   "csrc/core/hybrid_ssm.c"
                   "csrc/core/hybrid_ssm_cpu.c"
                   "csrc/core/looped_self_spec.c"
                   "server/scheduler-plane/features/speculative-cascade/self-spec.ss")
    quint-spec: "dev/proofs/quint/q2t-mmap-and-prelude-skip/q2t_mmap_and_prelude_skip.qnt"
    quint-adversarial: "dev/proofs/quint/q2t-mmap-and-prelude-skip/q2t_mmap_and_prelude_skip_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/Q2tMmapAndPreludeCore0Skip.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/q2t-mmap-prelude-skip-c11/harness.c")))
