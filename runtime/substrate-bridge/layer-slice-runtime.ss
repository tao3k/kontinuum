;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0194 (Wave-11): Pure-Scheme Layer-Slice Cold-Tail Index & Page-Span
;;; Prefetch/Evict Runtime Bridge (`runtime/substrate-bridge/layer-slice-runtime.ss`).
;;;
;;; Replaces `csrc/core/layer_slice.c` & `csrc/core/layer_slice_bounds.h` and
;;; 4 explicit FFI bindings in `csrc/ffi-looped.ss` by indexing GGUF layer
;;; extents at `c-kont-model-load` time (before callers can unlink temp files)
;;; and executing page-aligned cold-tail queries & eviction via Scheme + OS hooks.

(import :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/csrc/ffi-shm
        :tao3k/kontinuum/runtime/emmu-kv/layer-slice-extents)

(export model-cold-tail-bytes
        model-min-cold-tail-layers
        engine-prefetch-layer-range
        engine-evict-layer-range)

(def *layer-extents-mu*  (make-mutex 'layer-extents-registry))
(def *layer-extents-map* (make-hash-table-eq))

(def (%index-model-on-load! model path)
  (when (and model (string? path))
    (let* ((nl  (with-catch (lambda (_e) 0) (lambda () (c-kont-model-n-layers model))))
           (tbl (and (fx> nl 0) (build-layer-slice-extents path nl))))
      (when tbl
        (mutex-lock! *layer-extents-mu*)
        (hash-put! *layer-extents-map* model tbl)
        (mutex-unlock! *layer-extents-mu*)))))

(def (%evict-model-on-destroy! model)
  (when model
    (mutex-lock! *layer-extents-mu*)
    (hash-remove! *layer-extents-map* model)
    (mutex-unlock! *layer-extents-mu*)))

(def (%lookup-layer-extents model)
  (if (not model)
    #f
    (begin
      (mutex-lock! *layer-extents-mu*)
      (let ((tbl (hash-ref *layer-extents-map* model #f)))
        (mutex-unlock! *layer-extents-mu*)
        (or tbl
            (let ((path (c-kont-model-loaded-path model)))
              (and path
                   (begin
                     (%index-model-on-load! model path)
                     (mutex-lock! *layer-extents-mu*)
                     (let ((t2 (hash-ref *layer-extents-map* model #f)))
                       (mutex-unlock! *layer-extents-mu*)
                       t2)))))))))

(register-model-load-hook! %index-model-on-load!)
(register-model-destroy-hook! %evict-model-on-destroy!)

(def (model-cold-tail-bytes model (tail-layers : :fixnum))
  (layer-extents-cold-tail-bytes (%lookup-layer-extents model) tail-layers))

(def (model-min-cold-tail-layers model deficit-bytes (max-tail-layers : :fixnum))
  (layer-extents-min-cold-tail-layers (%lookup-layer-extents model) deficit-bytes max-tail-layers))

(def (engine-prefetch-layer-range eng (layer-start : :fixnum) (layer-end : :fixnum))
  (let* ((m   (c-kont-engine-model eng))
         (tbl (%lookup-layer-extents m)))
    (if (not tbl)
      0
      (layer-extents-prefetch-bytes tbl layer-start layer-end))))

(def (engine-evict-layer-range eng (layer-start : :fixnum) (layer-end : :fixnum))
  (let* ((m   (c-kont-engine-model eng))
         (tbl (%lookup-layer-extents m)))
    (if (not tbl)
      0
      (let ((bytes (layer-extents-evict-bytes tbl layer-start layer-end)))
        (when (> bytes 0)
          ;; Trigger OS/GPU idle cold-weight reclamation without stalling active slots
          (with-catch (lambda (_e) (void))
            (lambda () (c-kont-engine-advise-cold-weights eng 1))))
        bytes))))
