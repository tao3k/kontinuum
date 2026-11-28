;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export native-substrate-test)

(def native-substrate-test
  (test-suite "Kernel.native-substrate"
    (test-case "C11/Accelerate off-heap slab arena, lock-free ring, batch-invariant RMSNorm, and COW Transformer decode"
      (let* ((mod (.get Kernel native-substrate))
             (backend ((.get mod native-backend-symbol)))
             (arena ((.get mod native-arena-create) 64 4096))
             (b0 ((.get mod native-slab-alloc!) arena))
             (ring ((.get mod native-ring-create) 64)))
        (check (pair? (memq backend '(cpu-c11 cpu-accelerate metal cuda-vmm))) => #t)
        (check (>= b0 0) => #t)
        (check ((.get mod native-arena-live-blocks) arena) => 1)
        (check ((.get mod native-slab-retain!) arena b0) => 2)
        (check ((.get mod native-slab-set-tier!) arena b0 1) => 1)
        (check ((.get mod native-slab-get-tier) arena b0) => 1)
        (check ((.get mod native-slab-set-state-kind!) arena b0 2) => 2)
        (check ((.get mod native-slab-get-state-kind) arena b0) => 2)
        (check ((.get mod native-slab-release!) arena b0) => 1)
        (check ((.get mod native-slab-release!) arena b0) => 0)
        (check ((.get mod native-arena-live-blocks) arena) => 0)
        (check ((.get mod native-arena-destroy!) arena) => #t)

        (check ((.get mod native-ring-current-epoch) ring) => 1)
        (check ((.get mod native-ring-enqueue!) ring 1 42 7) => #t)
        (check ((.get mod native-ring-dequeue-checksum!) ring) => 51)
        (check ((.get mod native-ring-dequeue-checksum!) ring) => -1)
        (check ((.get mod native-ring-fence-epoch!) ring) => 2)
        (check ((.get mod native-ring-destroy!) ring) => #t)

        ;; Bit-for-bit identical IEEE-754 FP32 RMSNorm & Fixed-Tile GEMM across batch=1 and batch=N
        (check ((.get mod native-verify-batch-invariance?) 512 64) => #t)
        (check ((.get mod native-verify-batch-gemm-invariance?) 64 16) => #t)
        (check ((.get mod native-verify-safetensors-roundtrip?) "/tmp/kontinuum-native-rt.safetensors") => #t)
        (check (> ((.get mod native-plas-speedup-x100) 16 24 8) 200) => #t)

        ;; End-to-end COW prefix-shared Transformer decode + bitmask masking + zero-leak check
        (check ((.get mod native-verify-cow-tree-decode?) 2 64 64) => #t)

        ;; Direct Scheme-driven COW Transformer decode step
        (let* ((model ((.get mod native-model-create) 2 64 4 2 128 64 4 7))
               (kv-bytes ((.get mod native-model-kv-block-bytes) model))
               (kv-arena ((.get mod native-arena-create) 32 kv-bytes))
               (ctx ((.get mod native-decode-ctx-create) model 32))
               (seq ((.get mod native-seq-create) kv-arena 16))
               (t0 ((.get mod native-model-decode-step!) model ctx seq 0 1 0))
               (child ((.get mod native-seq-fork) seq))
               ;; Constrain child decode to token subset {5, 6} via bitmask
               (t1 ((.get mod native-model-decode-step!) model ctx child 1 t0 (+ 32 64))))
          (check (and (>= t0 0) (< t0 64)) => #t)
          (check (or (= t1 5) (= t1 6)) => #t)
          (check ((.get mod native-seq-block-count) child) => 1)
          (check ((.get mod native-seq-release-all!) child) => 1)
          (check ((.get mod native-seq-release-all!) seq) => 1)
          (check ((.get mod native-arena-live-blocks) kv-arena) => 0)
          (check ((.get mod native-decode-ctx-destroy!) ctx) => #t)
          (check ((.get mod native-arena-destroy!) kv-arena) => #t)
          (check ((.get mod native-model-destroy!) model) => #t))

        (let ((rb ((.get mod native-benchmark-c11-ring) 500000))
              (cb ((.get mod native-benchmark-c11-cow) 500000)))
          (check (cdr (assq 'checksum-positive? rb)) => #t)
          (check (cdr (assq 'zero-leak-verified? cb)) => #t))))))
