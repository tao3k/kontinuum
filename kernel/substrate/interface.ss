;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Top-Level Domain Declaration for `Kernel.Substrate`.

(import (only-in :clan/poo/object .def .o .@ force-object)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export Substrate
        (import: "types.ss")
        (import: "objects.ss"))

(.def (Substrate self)
  identity: 'substrate
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.c11-substrate
          kontinuum.cap.accelerate-blas
          kontinuum.cap.zero-copy-ring
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: SubstrateScopeType
      exports:
      (export-impl-slots impl.
        backend-symbol
        hardware-topology
        process-rss-kb
        arena-create
        arena-destroy!
        slab-alloc!
        slab-retain!
        slab-release!
        slab-set-tier!
        slab-get-tier
        slab-set-state-kind!
        slab-get-state-kind
        arena-live-blocks
        arena-cow-stats
        seq-create
        seq-fork
        seq-block-count
        seq-release-all!
        ring-create
        ring-destroy!
        ring-enqueue!
        ring-dequeue-checksum!
        ring-fence-epoch!
        ring-current-epoch
        verify-batch-invariance?
        verify-batch-gemm-invariance?
        verify-0ulp-gemm-f16?
        verify-safetensors-roundtrip?
        model-create
        model-destroy!
        model-kv-block-bytes
        decode-ctx-create
        decode-ctx-destroy!
        model-decode-step!
        verify-cow-tree-decode?
        verify-partial-block-cow-isolation?
        plas-speedup-x100
        benchmark-c11-ring
        benchmark-c11-cow))
  features: (.o)
  tag-set:
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (tag) (hash-put! t tag #t)) (.@ self tags))
    t)
  export-lut:
  (let ((t (make-hash-table-eq)))
    (for-each
      (lambda (kv) (hash-put! t (car kv) (cdr kv)))
      `((backend-symbol                      . ,impl.backend-symbol)
        (hardware-topology                   . ,impl.hardware-topology)
        (process-rss-kb                      . ,impl.process-rss-kb)
        (arena-create                        . ,impl.arena-create)
        (arena-destroy!                      . ,impl.arena-destroy!)
        (slab-alloc!                         . ,impl.slab-alloc!)
        (slab-retain!                        . ,impl.slab-retain!)
        (slab-release!                       . ,impl.slab-release!)
        (slab-set-tier!                      . ,impl.slab-set-tier!)
        (slab-get-tier                       . ,impl.slab-get-tier)
        (slab-set-state-kind!                . ,impl.slab-set-state-kind!)
        (slab-get-state-kind                 . ,impl.slab-get-state-kind)
        (arena-live-blocks                   . ,impl.arena-live-blocks)
        (arena-cow-stats                     . ,impl.arena-cow-stats)
        (seq-create                          . ,impl.seq-create)
        (seq-fork                            . ,impl.seq-fork)
        (seq-block-count                     . ,impl.seq-block-count)
        (seq-release-all!                    . ,impl.seq-release-all!)
        (ring-create                         . ,impl.ring-create)
        (ring-destroy!                       . ,impl.ring-destroy!)
        (ring-enqueue!                       . ,impl.ring-enqueue!)
        (ring-dequeue-checksum!              . ,impl.ring-dequeue-checksum!)
        (ring-fence-epoch!                   . ,impl.ring-fence-epoch!)
        (ring-current-epoch                  . ,impl.ring-current-epoch)
        (verify-batch-invariance?            . ,impl.verify-batch-invariance?)
        (verify-batch-gemm-invariance?       . ,impl.verify-batch-gemm-invariance?)
        (verify-0ulp-gemm-f16?               . ,impl.verify-0ulp-gemm-f16?)
        (verify-safetensors-roundtrip?       . ,impl.verify-safetensors-roundtrip?)
        (model-create                        . ,impl.model-create)
        (model-destroy!                      . ,impl.model-destroy!)
        (model-kv-block-bytes                . ,impl.model-kv-block-bytes)
        (decode-ctx-create                   . ,impl.decode-ctx-create)
        (decode-ctx-destroy!                 . ,impl.decode-ctx-destroy!)
        (model-decode-step!                  . ,impl.model-decode-step!)
        (verify-cow-tree-decode?             . ,impl.verify-cow-tree-decode?)
        (verify-partial-block-cow-isolation? . ,impl.verify-partial-block-cow-isolation?)
        (plas-speedup-x100                   . ,impl.plas-speedup-x100)
        (benchmark-c11-ring                  . ,impl.benchmark-c11-ring)
        (benchmark-c11-cow                   . ,impl.benchmark-c11-cow)))
    t)
  export-count: (hash-length (.@ self export-lut))
  tag-known?:
  (lambda (tag)
    (and (symbol? tag) (hash-key? (.@ self tag-set) tag)))
  export-known?:
  (lambda (name)
    (and (symbol? name) (hash-key? (.@ self export-lut) name)))
  export-get:
  (lambda (name)
    (and (symbol? name) (hash-get (.@ self export-lut) name)))
  export-ref:
  (lambda (name)
    (if (and (symbol? name) (hash-key? (.@ self export-lut) name))
      (hash-ref (.@ self export-lut) name)
      (error "substrate-export-ref: unknown substrate export" name)))
  interface-sealed?:
  (lambda ()
    (let* ((core    (.@ self core))
           (adms    (.@ core admissions))
           (exports (.@ core exports))
           (feats   (.@ self features)))
      (for-each force-object (list self core adms exports feats))
      (and (eq? (.@ self identity) 'substrate)
           (fx= (hash-length (.@ self tag-set)) 6)
           (fx= (.@ self export-count) 39)))))
