;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool)
        (only-in :clan/poo/number Integer)
        "./objects.ss")
(export RingBenchmarkAlist
        RingBufferScopeType)

(define-type (RingBenchmarkAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'ops v)
                    (assq 'ns-per-op v)
                    (assq 'mops-per-sec v)
                    #t)))

(define-type RingBufferScopeType
  (.cc (Record create-command-ring: [(.cc Function. inputs: [] optional: [Integer] outputs: [CommandRingType])]
               ring-enqueue!: [(.cc Function. inputs: [CommandRingType Integer Integer Integer] outputs: [Bool])]
               ring-dequeue-checksum!: [(.cc Function. inputs: [CommandRingType] outputs: [Integer])]
               ring-epoch-fence!: [(.cc Function. inputs: [CommandRingType] outputs: [Integer])]
               ring-current-epoch: [(.cc Function. inputs: [CommandRingType] outputs: [Integer])]
               benchmark-ring-throughput: [(.cc Function. inputs: [] optional: [Integer] outputs: [RingBenchmarkAlist])])
       identity: 'ring-buffer/scope
       sealed: #t))
