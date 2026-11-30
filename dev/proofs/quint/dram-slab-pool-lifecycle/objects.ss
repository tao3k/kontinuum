;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export DramSlabPoolLifecycleDescriptor)

(.def DramSlabPoolLifecycleDescriptor
  model-id: 'dram-slab-pool-lifecycle
  spec-file: "dev/proofs/quint/dram-slab-pool-lifecycle/dram_slab_pool_lifecycle.qnt"
  adversarial-file: "dev/proofs/quint/dram-slab-pool-lifecycle/dram_slab_pool_lifecycle_adversarial.qnt"
  invariants: '(invDisjointPoolAndLiveDram
                invNoTrimWhileLiveOrCopying
                invFullOverwriteOnPoolReuse
                invExactDramPoolConservation
                invFallbackUnpooledSafe
                invRestore0UlpExact
                invNoHbmOverflow
                invZeroLeakAfterDrainAndTrim))
