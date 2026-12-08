;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Kontinuum True-SMP Continuous Batching Coalescer, Autellix PLAS,
;;; Continuum Radix-TTL, 151,936-Vocab Bitset, and C11 safetensors mmap Benchmark.
;;;
;;; Compiled AOT (`gxc -O -exe`) with true-SMP Gerbil and executed with `-:p8`:
;;;   1. Real Continuous Batching Coalescer (B=1, 8, 16, 32, 64 concurrent threads
;;;      marshaling decode steps via lock-free Vyukov `:std/sync/channel` -> single
;;;      Apple Accelerate AMX `cblas_sgemm` batched forward pass vs `cblas_sgemv`)
;;;   2. 0-ULP Batch-Invariant Deterministic RMSNorm + Fixed-Tile GEMM Verification
;;;   3. C11 POSIX `mmap` `safetensors` v1 Save/Load Bit-Exact Roundtrip Verification
;;;   4. 151,936-Token (Qwen2.5 Production Vocab) XGrammar-Aligned Bitset Masking Latency
;;;   5. Fast-Path C11 RadixTree + Continuum TTL Pinning & Autellix PLAS vs FIFO Speedup

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :std/control
        :std/sync/atomic
        :std/sync/channel
        :std/sync/nursery
        :tao3k/kontinuum/csrc/ffi)
(export main)

(def (now-s) (##current-time-point))

(def (fmt-fixed x digits)
  (let* ((scale (expt 10 digits))
         (scaled (inexact->exact (round (* x scale))))
         (whole (quotient scaled scale))
         (frac (abs (remainder scaled scale)))
         (frac-str (number->string frac))
         (pad (make-string (max 0 (- digits (string-length frac-str))) #\0)))
    (string-append (number->string whole) "." pad frac-str)))

(def (with-finally cleanup thunk)
  (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
    (cleanup)
    res))

;;; -------------------------------------------------------------------------
;;; 1. Fiber Micro-Batch Coalescer (`cblas_sgemm` AMX) vs Individual `sgemv`
;;;    Model: 4 layers, hidden=512, heads=8, kv_heads=2, ffn=1536, vocab=4096
;;;    (realistic weight footprint ~22 MB so AMX GEMM weight-reuse shines!)
;;; -------------------------------------------------------------------------
(def (run-coalescer-sweep workers)
  (let* ((n-layers 4)
         (hidden-dim 512)
         (n-heads 8)
         (n-kv-heads 2)
         (ffn-dim 1536)
         (vocab-size 4096)
         (tokens-per-block 8)
         (prefix-len 8)
         (decode-steps 8)
         (model (c-kont-model-create n-layers hidden-dim n-heads n-kv-heads
                                     ffn-dim vocab-size tokens-per-block 2026))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (emmu-arena-create 512 kv-bytes))
         (root (emmu-seq-create arena 16))
         (prefill-bctx (c-kont-batch-ctx-create model 1 64)))
    ;; Shared prompt prefill (8 tokens -> 1 COW block shared across all B fibers)
    (let pfill ((p 0) (tok 1))
      (when (fx< p prefix-len)
        (c-kont-batch-reset prefill-bctx)
        (c-kont-batch-push-unmasked prefill-bctx root p tok)
        (c-kont-batch-exec model prefill-bctx 0)
        (pfill (fx+ p 1) (c-kont-batch-result-token prefill-bctx 0))))
    (c-kont-batch-ctx-destroy prefill-bctx)

    (displayln "  [1] Fiber Micro-Batch Coalescer Sweep (4L/512d/1536ffn/4096v, Apple Accelerate AMX):")
    (for-each
      (lambda (batch-size)
        (let* ((bctx (c-kont-batch-ctx-create model batch-size 64))
               (req-ch (make-channel (* batch-size 2)))
               (total-tokens (* batch-size decode-steps))
               (mask-ok (make-atomic-fxbox 0))
               (t0 (now-s)))
          (with-nursery
           (lambda (n)
             ;; Spawn Batch Coalescer Executor Thread: gathers B requests per step
             ;; over Vyukov lock-free Channel and executes ONE fused `cblas_sgemm`!
             (nursery-spawn n
               (lambda ()
                 (let sloop ((step 0))
                   (when (fx< step decode-steps)
                     (let ((replies (make-vector batch-size #f)))
                       (c-kont-batch-reset bctx)
                       (let collect ((i 0))
                         (when (fx< i batch-size)
                           (let ((req (channel-get req-ch)))
                             ;; req = (vector seq pos tok mask reply-ch)
                             (c-kont-batch-push bctx
                                                (vector-ref req 0)
                                                (vector-ref req 1)
                                                (vector-ref req 2)
                                                (vector-ref req 3))
                             (vector-set! replies i (vector-ref req 4))
                             (collect (fx+ i 1)))))
                       (c-kont-batch-exec model bctx 0)
                       (let wake ((i 0))
                         (when (fx< i batch-size)
                           (channel-put (vector-ref replies i)
                                        (c-kont-batch-result-token bctx i))
                           (wake (fx+ i 1)))))
                     (sloop (fx+ step 1))))))
             ;; Spawn B concurrent Inference Threads sharing the COW prefix slab
             (let floop ((b 0))
               (when (fx< b batch-size)
                 (let* ((bid b)
                        (lo (fx+ 16 (fx* (fxmodulo bid 32) 8)))
                        (hi (fx+ lo 1)))
                   (nursery-spawn n
                     (lambda ()
                       (let ((seq (emmu-seq-fork root))
                             (bs (emmu-bitset-create vocab-size))
                             (reply-ch (make-channel 1)))
                         (emmu-bitset-allow! bs lo)
                         (emmu-bitset-allow! bs hi)
                         (with-finally
                           (lambda ()
                             (emmu-seq-release-all! seq)
                             (emmu-bitset-destroy! bs))
                           (lambda ()
                             (let dloop ((s 0) (tok 1) (ok? #t))
                               (if (fx< s decode-steps)
                                 (begin
                                   (channel-put req-ch (vector seq (fx+ prefix-len s) tok bs reply-ch))
                                   (let ((nt (channel-get reply-ch)))
                                     (dloop (fx+ s 1) nt (and ok? (or (fx= nt lo) (fx= nt hi))))))
                                 (when ok?
                                   (atomic-fxbox-fetch-add! mask-ok 1 (memory-order relaxed)))))))))))
                 (floop (fx+ b 1))))))
          (let* ((elapsed (max 0.000001 (- (now-s) t0)))
                 (tok-s (/ (exact->inexact total-tokens) elapsed))
                 (ms-step (/ (* elapsed 1000.0) (exact->inexact decode-steps)))
                 (ok-cnt (atomic-fxbox-ref mask-ok (memory-order acquire))))
            (c-kont-batch-ctx-destroy bctx)
            (unless (fx= ok-cnt batch-size)
              (error "Coalescer mask compliance failed" batch-size ok-cnt))
            (displayln "      B=" batch-size
                       " (" total-tokens " tok): "
                       (fmt-fixed tok-s 1) " tok/sec | "
                       (fmt-fixed ms-step 2) " ms/step | mask-compliant=#t | live-slabs="
                       (emmu-arena-live-blocks arena)))))
      '(1 8 16 32 64))

    (emmu-seq-release-all! root)
    (let ((live-after (emmu-arena-live-blocks arena)))
      (emmu-arena-destroy! arena)
      (c-kont-model-destroy model)
      (unless (fx= live-after 0)
        (error "Coalescer zero-leak invariant failed" live-after))
      (displayln "      -> Coalescer zero-leak verified: live-blocks-after=" live-after))))

;;; -------------------------------------------------------------------------
;;; 2. 0-ULP RMSNorm + Fixed-Tile GEMM & C11 POSIX mmap safetensors Roundtrip
;;; -------------------------------------------------------------------------
(def (run-determinism-and-safetensors)
  (let* ((rms-ok? (= (c-kont-verify-batch-invariance-f32 1024 64) 1))
         (gemm-ok? (= (c-kont-verify-batch-gemm-invariance-f32 128 32) 1))
         (st-ok? (= (c-kont-verify-safetensors-roundtrip "/tmp/kontinuum-smp-roundtrip.safetensors") 1)))
    (unless (and rms-ok? gemm-ok? st-ok?)
      (error "Determinism/safetensors check failed" rms-ok? gemm-ok? st-ok?))
    (displayln "  [2] 0-ULP Batch-Invariance (RMSNorm 1024d/B=64 + Fixed-Tile GEMM 128d/B=32): #t")
    (displayln "  [3] C11 POSIX mmap safetensors v1 Roundtrip (bit-exact logits & tokens):    #t")))

;;; -------------------------------------------------------------------------
;;; 3. 151,936-Vocab (Qwen2.5) XGrammar-Aligned Bitset Masking Latency
;;; -------------------------------------------------------------------------
(def (run-152k-bitset-bench)
  (let* ((iters 2000)
         (t0 (now-s))
         (acc (bitset-bench-152k iters))
         (elapsed (max 0.000001 (- (now-s) t0)))
         (us-step (/ (* elapsed 1000000.0) (exact->inexact iters))))
    (unless (> acc 0) (error "152k bitset bench failed"))
    (displayln "  [4] 151,936-Vocab Bitset Intersect + Mask + Argmax (" iters " iters): "
               (fmt-fixed us-step 2) " us/step (L1-resident 19 KB bitset)")))

;;; -------------------------------------------------------------------------
;;; 4. Autellix PLAS vs FIFO Short-Agent p95 Latency Speedup
;;; -------------------------------------------------------------------------
(def (run-plas-bench)
  (let* ((sp-x100 (plas-bench-vs-fifo-x100 16 32 8))
         (sp (/ (exact->inexact sp-x100) 100.0)))
    (unless (> sp-x100 200) (error "PLAS speedup check failed" sp-x100))
    (displayln "  [5] Fast-Path C11 Autellix PLAS vs FIFO (16 monoliths + 32 short agents, budget=8): "
               (fmt-fixed sp 2) "x short-agent p95 speedup")))

(def (main . _args)
  (let* ((env-w (getenv "KONTINUUM_WORKERS" #f))
         (workers (or (and env-w (string->number env-w))
                      (##current-vm-processor-count))))
    (displayln "=== Kontinuum True-SMP Coalesced Batching, PLAS, 152k Bitset & safetensors Benchmark ===")
    (displayln "  VM processors: " (##current-vm-processor-count) " | Active SMP workers: " workers)
    (run-coalescer-sweep workers)
    (run-determinism-and-safetensors)
    (run-152k-bitset-bench)
    (run-plas-bench)
    (displayln "=== True-SMP Coalesced Batching Benchmark PASS ===")))
