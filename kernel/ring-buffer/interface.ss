;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export RingBuffer)

(.def RingBuffer
  identity: 'ring-buffer
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.zero-copy-ring
          kontinuum.cap.persistent-kernel)
  core:
  (.o admissions: (.o)
      scope-contract: RingBufferScopeType
      exports:
      (.o create-command-ring: impl.create-command-ring
          ring-enqueue!: impl.ring-enqueue!
          ring-dequeue-checksum!: impl.ring-dequeue-checksum!
          ring-epoch-fence!: impl.ring-epoch-fence!
          ring-current-epoch: impl.ring-current-epoch
          benchmark-ring-throughput: impl.benchmark-ring-throughput))
  features: (.o))
