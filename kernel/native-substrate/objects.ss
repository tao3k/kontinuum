;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Native C11 Substrate Module (ADR-0002).
;;; Wraps direct Gambit-C <-> C11 off-heap slab arena, lock-free atomic ring
;;; buffer, and bit-exact batch-invariant deterministic FP32 RMSNorm verification.

(import :kontinuum-native/kontinuum-ffi)

(export native-backend-symbol
        native-arena-create
        native-arena-destroy!
        native-slab-alloc!
        native-slab-retain!
        native-slab-release!
        native-slab-set-tier!
        native-slab-get-tier
        native-arena-live-blocks
        native-ring-create
        native-ring-destroy!
        native-ring-enqueue!
        native-ring-dequeue-checksum!
        native-ring-fence-epoch!
        native-ring-current-epoch
        native-verify-batch-invariance?
        native-benchmark-c11-ring
        native-benchmark-c11-cow)

(def (native-backend-symbol)
  (case (c-kont-backend-kind)
    ((0) 'cpu-c11)
    ((1) 'metal)
    ((2) 'cuda-vmm)
    (else 'cpu-c11)))

(def (native-arena-create (max-blocks 256) (bytes-per-block 4096))
  (c-kont-arena-create max-blocks bytes-per-block))

(def (native-arena-destroy! arena)
  (c-kont-arena-destroy arena)
  #t)

(def (native-slab-alloc! arena)
  (c-kont-slab-alloc arena))

(def (native-slab-retain! arena block-id)
  (c-kont-slab-retain arena block-id))

(def (native-slab-release! arena block-id)
  (c-kont-slab-release arena block-id))

(def (native-slab-set-tier! arena block-id tier-code)
  (c-kont-slab-set-tier arena block-id tier-code))

(def (native-slab-get-tier arena block-id)
  (c-kont-slab-get-tier arena block-id))

(def (native-arena-live-blocks arena)
  (c-kont-arena-live-blocks arena))

(def (native-ring-create (capacity 1024))
  (c-kont-ring-create capacity))

(def (native-ring-destroy! ring)
  (c-kont-ring-destroy ring)
  #t)

(def (native-ring-enqueue! ring opcode cont-id block-id)
  (= (c-kont-ring-enqueue ring opcode cont-id block-id) 1))

(def (native-ring-dequeue-checksum! ring)
  (c-kont-ring-dequeue-checksum ring))

(def (native-ring-fence-epoch! ring)
  (c-kont-ring-fence-epoch ring))

(def (native-ring-current-epoch ring)
  (c-kont-ring-current-epoch ring))

(def (native-verify-batch-invariance? (hidden-dim 256) (batch-size 64))
  (= (c-kont-verify-batch-invariance-f32 hidden-dim batch-size) 1))

(def (native-benchmark-c11-ring (ops 5000000))
  (let* ((t0 (time->seconds (current-time)))
         (acc (c-kont-ring-bench-c ops))
         (elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (checksum-positive? . ,(> acc 0)))))

(def (native-benchmark-c11-cow (ops 2000000))
  (let* ((t0 (time->seconds (current-time)))
         (acc (c-kont-arena-bench-cow-ops ops))
         (elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (zero-leak-verified? . ,(> acc 0)))))
