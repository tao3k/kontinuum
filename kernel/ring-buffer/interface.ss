;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export RingBuffer
        (import: "types.ss")
        (import: "objects.ss"))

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
      (export-impl-slots impl.
        create-command-ring
        ring-enqueue!
        ring-dequeue-checksum!
        ring-epoch-fence!
        ring-current-epoch
        benchmark-ring-throughput))
  features: '(staging-arena))
