;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :kontinuum-native/kontinuum-ffi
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

        ;; Bit-for-bit identical IEEE-754 FP32 RMSNorm, Fixed-Tile GEMM & Metal FP16 0-ULP GEMV
        (check ((.get mod native-verify-batch-invariance?) 512 64) => #t)
        (check ((.get mod native-verify-batch-gemm-invariance?) 64 16) => #t)
        (check ((.get mod native-verify-metal-0ulp-f16?) 896 64) => #t)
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
          (check (cdr (assq 'zero-leak-verified? cb)) => #t))))

    (test-case "MVP-1 & MVP-2A 151,936-vocab bitset, Q4_0 Metal 0-ULP GPU & C11 BPE tokenizer parity"
      (when (= (c-kont-metal-available) 1)
        (check (= (c-kont-metal-verify-0ulp-gemm-q4 2048 64) 1) => #t))
      (let ((bs (c-kont-bitset-create 151936)))
        (c-kont-bitset-set-all bs)
        (c-kont-bitset-ban bs 42)
        (c-kont-bitset-ban bs 151645)
        (check (c-kont-bitset-popcount bs) => 151934)
        (c-kont-bitset-destroy bs))
      (let ((tok-path ".cache/models/Qwen2.5-0.5B-Instruct/tokenizer.json"))
        (when (file-exists? tok-path)
          (let* ((tok (c-kont-tok-load tok-path))
                 (prompt (string-append
                           "<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n"
                           "<|im_start|>user\nWhat is the capital of France? Answer in one short sentence.<|im_end|>\n"
                           "<|im_start|>assistant\n"))
                 (plen (c-kont-tok-encode-buf-len tok prompt))
                 (bs (c-kont-bitset-create 151936)))
            (check plen => 32)
            (check (c-kont-tok-encode-buf-at tok 0) => 151644)
            (check (c-kont-tok-decode-piece tok 785) => "The")
            (c-kont-bitset-set-all bs)
            (let ((banned (+ (c-kont-tok-filter-bitset-ban-substr tok bs "price")
                             (c-kont-tok-filter-bitset-ban-substr tok bs "Price")
                             (c-kont-tok-filter-bitset-ban-substr tok bs "PRICE"))))
              (check banned => 26))
            (c-kont-bitset-destroy bs)
            (c-kont-tok-destroy tok)))))))
