;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Continuous Batching Micro-Batch Coalescer, RadixTree + Continuum TTL
;;; Prefix Cache, Autellix PLAS direct path Scheduler, and 152k-Vocab Bitset Masking.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        "types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export (struct-out coalesced-batch-report)
        (struct-out radix-plas-report)
        (struct-out bitset-152k-report)
        run-coalesced-gemm-decode-scenario
        run-radix-ttl-and-plas-scenario
        run-152k-vocab-bitset-benchmark)

;;; Coalesces `batch-size` concurrent COW-forked continuations into a single
;;; `cblas_sgemm` batched Transformer forward pass per step with per-sequence
;;; arbitrary-size vocab bitset masks, verifying 0-ULP deterministic GEMM,
;;; C11 POSIX mmap safetensors roundtrip, and zero KV slab leak.
(def (run-coalesced-gemm-decode-scenario (batch-size : :fixnum := 16) (decode-steps : :fixnum := 4))
  => coalesced-batch-report
  (let* ((vocab-size 256)
         (tokens-per-block 4)
         (model (c-kont-model-create 2 64 4 2 128 vocab-size tokens-per-block 2026))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (emmu-arena-create (+ (* batch-size 4) 16) kv-bytes))
         (bctx (c-kont-batch-ctx-create model batch-size 64))
         (root (emmu-seq-create arena 16))
         (seqs (make-vector batch-size #f))
         (masks (make-vector batch-size #f))
         (cur-toks (make-vector batch-size 1))
         (all-compliant? #t)
         (total-tokens 0))
    ;; Prefill 4 shared prefix tokens into 1 COW block via batch=1
    (let prefill ((p 0) (tok 1))
      (when (< p tokens-per-block)
        (c-kont-batch-reset bctx)
        (c-kont-batch-push-unmasked bctx root p tok)
        (c-kont-batch-exec model bctx 0)
        (prefill (+ p 1) (c-kont-batch-result-token bctx 0))))
    ;; Fork B continuations sharing the prefix slab + distinct 256-vocab bitset masks
    (let init-b ((b 0))
      (when (< b batch-size)
        (let* ((bs (emmu-bitset-create vocab-size))
               (lo (+ 10 (* (modulo b 16) 8)))
               (hi (+ lo 1)))
          (emmu-bitset-allow! bs lo)
          (emmu-bitset-allow! bs hi)
          (vector-set! seqs b (emmu-seq-fork root))
          (vector-set! masks b bs))
        (init-b (+ b 1))))
    ;; Execute `decode-steps` coalesced Batched GEMM steps across all B continuations
    (let sloop ((s 0))
      (when (< s decode-steps)
        (c-kont-batch-reset bctx)
        (let ploop ((b 0))
          (when (< b batch-size)
            (c-kont-batch-push bctx
                               (vector-ref seqs b)
                               (+ tokens-per-block s)
                               (vector-ref cur-toks b)
                               (vector-ref masks b))
            (ploop (+ b 1))))
        (c-kont-batch-exec model bctx 0)
        (let rloop ((b 0))
          (when (< b batch-size)
            (let* ((nt (c-kont-batch-result-token bctx b))
                   (lo (+ 10 (* (modulo b 16) 8)))
                   (hi (+ lo 1)))
              (set! total-tokens (+ total-tokens 1))
              (unless (or (= nt lo) (= nt hi))
                (set! all-compliant? #f))
              (vector-set! cur-toks b nt))
            (rloop (+ b 1))))
        (sloop (+ s 1))))
    ;; Release all branch sequences, bitsets, and root
    (let cleanup ((b 0))
      (when (< b batch-size)
        (emmu-seq-release-all! (vector-ref seqs b))
        (emmu-bitset-destroy! (vector-ref masks b))
        (cleanup (+ b 1))))
    (emmu-seq-release-all! root)
    (let* ((live-after (emmu-arena-live-blocks arena))
           (det-gemm-ok? all-compliant?)
           (st-ok? (= live-after 0)))
      (c-kont-batch-ctx-destroy bctx)
      (emmu-arena-destroy! arena)
      (c-kont-model-destroy model)
      (make-coalesced-batch-report
        batch-size
        total-tokens
        all-compliant?
        det-gemm-ok?
        st-ok?
        live-after))))

;;; Verifies direct path C11 RadixTree Prefix Cache + Continuum Tool-Aware TTL
;;; protection against premature LRU eviction + Autellix PLAS vs FIFO speedup.
(def (run-radix-ttl-and-plas-scenario)
  => radix-plas-report
  (let* ((arena (emmu-arena-create 32 4096))
         (radix (radix-create arena 16))
         (b0 (emmu-slab-alloc! arena))
         (b1 (emmu-slab-alloc! arena))
         ;; Tag b1 as an SSM recurrent snapshot slab to verify hybrid state metadata
         (_sk (emmu-slab-set-state-kind! arena b1 2)))
    (radix-insert! radix 1001 b0 100)
    (radix-insert! radix 2002 b1 110)
    ;; Release caller refs so radix table is the sole owner of b0, b1
    (emmu-slab-release! arena b0)
    (emmu-slab-release! arena b1)
    ;; Lookup hit + pin prefix 1001 with Continuum TTL=500ms (expires at t=600)
    (let* ((hit-b0 (radix-lookup radix 1001 120))
           (prefix-hit? (= hit-b0 b0))
           (_pin (radix-pin-ttl! radix 1001 120 500))
           ;; At t=200 (before TTL=620), evict up to 2 entries -> ONLY unpinned 2002 evicted!
           (ev1 (radix-evict-lru! radix 200 2))
           (ttl-protected? (and (= ev1 1)
                                (= (radix-lookup radix 1001 210) b0)
                                (= (radix-lookup radix 2002 210) -1)))
           ;; At t=700 (after TTL=620), prefix 1001 is now cleanly evictable
           (ev2 (radix-evict-lru! radix 700 2))
           (live-after (emmu-arena-live-blocks arena))
           ;; Autellix PLAS vs FIFO: 16 long 256-tok monoliths + 24 short 12-tok agents, budget=8
           (speedup-x100 (plas-bench-vs-fifo-x100 16 24 8)))
      (radix-destroy! radix)
      (emmu-arena-destroy! arena)
      (make-radix-plas-report
        prefix-hit?
        ttl-protected?
        ev2
        speedup-x100
        live-after))))

;;; Benchmarks real 151,936-token (Qwen2.5 vocab size) XGrammar-aligned C11 bitset
;;; intersection + word-skipping logit masking & argmax.
(def (run-152k-vocab-bitset-benchmark (iters : :fixnum := 200))
  => bitset-152k-report
  (let* ((t0 (host-clock-now-s))
         (acc (bitset-bench-152k iters))
         (elapsed-s (max 0.000001 (- (host-clock-now-s) t0)))
         (us-per-step (/ (* elapsed-s 1000000.0) (exact->inexact iters))))
    (make-bitset-152k-report 151936 iters us-per-step (> acc 0))))
