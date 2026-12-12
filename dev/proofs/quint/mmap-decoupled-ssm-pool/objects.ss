;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export MmapDecoupledSsmPoolDescriptor
        MmapDecoupledSsmPoolFunflow)

(.def MmapDecoupledSsmPoolDescriptor
  model-id: 'mmap-decoupled-ssm-pool
  spec-file: "dev/proofs/quint/mmap-decoupled-ssm-pool/mmap_decoupled_ssm_pool.qnt"
  adversarial-file: "dev/proofs/quint/mmap-decoupled-ssm-pool/mmap_decoupled_ssm_pool_adversarial.qnt"
  invariants: '(invZeroAnonWeightRam
                invAuditCustodyNoShrunkSsm
                invBoundPrefixTight
                invZeroSpuriousSoloCow
                invPartialForkNoStaleSsm
                invRaceFreeMadvise
                invTotalUnifiedRamBounded
                invAll))

(def MmapDecoupledSsmPoolFunflow
  (make-formal-proof-funflow
    identity: 'mmap-decoupled-ssm-pool
    scope-paths: '("csrc/backends/metal/metal_mmap_pool.m"
                   "csrc/backends/metal/metal_quant_dispatch.m"
                   "csrc/backends/metal/metal_hybrid_ssm.m"
                   "csrc/backends/metal/metal_mla_moe.m"
                   "csrc/core/arena.c"
                   "csrc/core/hybrid_ssm.c"
                   "csrc/core/model.c"
                   "csrc/include/kont_dag_desc.h"
                   "compiler/graph-ir/dag-lowerer.ss")
    quint-spec: "dev/proofs/quint/mmap-decoupled-ssm-pool/mmap_decoupled_ssm_pool.qnt"
    quint-adversarial: "dev/proofs/quint/mmap-decoupled-ssm-pool/mmap_decoupled_ssm_pool_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/MmapZeroCopyAndDecoupledSsmPool.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/mmap-decoupled-ssm-c11/harness.c")))
