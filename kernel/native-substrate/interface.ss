;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export NativeSubstrate)

(.def NativeSubstrate
  identity: 'native-substrate
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.native-c11
          kontinuum.cap.zero-copy-ring
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: NativeSubstrateScopeType
      exports:
      (.o native-backend-symbol: impl.native-backend-symbol
          native-arena-create: impl.native-arena-create
          native-arena-destroy!: impl.native-arena-destroy!
          native-slab-alloc!: impl.native-slab-alloc!
          native-slab-retain!: impl.native-slab-retain!
          native-slab-release!: impl.native-slab-release!
          native-slab-set-tier!: impl.native-slab-set-tier!
          native-slab-get-tier: impl.native-slab-get-tier
          native-arena-live-blocks: impl.native-arena-live-blocks
          native-ring-create: impl.native-ring-create
          native-ring-destroy!: impl.native-ring-destroy!
          native-ring-enqueue!: impl.native-ring-enqueue!
          native-ring-dequeue-checksum!: impl.native-ring-dequeue-checksum!
          native-ring-fence-epoch!: impl.native-ring-fence-epoch!
          native-ring-current-epoch: impl.native-ring-current-epoch
          native-verify-batch-invariance?: impl.native-verify-batch-invariance?
          native-benchmark-c11-ring: impl.native-benchmark-c11-ring
          native-benchmark-c11-cow: impl.native-benchmark-c11-cow))
  features: (.o))
