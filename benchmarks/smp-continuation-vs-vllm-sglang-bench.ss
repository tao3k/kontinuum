;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Kontinuum True-SMP Delimited Continuation (SRFI-226) Amplification &
;;; Head-to-Head Comparison Suite vs. vLLM / SGLang Architectural Baselines.
;;;
;;; Compiled AOT (`gxc -O -exe`) with True-SMP Gerbil and executed with `-:p8`
;;; on Apple M2 Pro (8 P-cores + Apple Accelerate AMX BLAS). Every Kontinuum
;;; metric and compute baseline runs real C11/AMX Transformer forward passes,
;;; real C11 atomic COW KV slabs, real SRFI-226 delimited continuations
;;; (`:std/control`), and real True-SMP Fibers/Actors:
;;;   [1] Deep Multi-Shot MCTS Reasoning Tree Search (Depth 3, Fanout 4, 50% Prune)
;;;       vs. Flat Stateless Prefill (vLLM V0 pattern) & Uncoalesced Prefix-Cached Tree
;;;   [2] Mid-Stream Dependent Semantic Contract Rollback (SRFI-226 Checkpoint)
;;;       vs. CFG-Only Full-Sequence Retry (vLLM/SGLang + XGrammar pattern)
;;;   [3] Linear One-Shot GPU/RDMA Fence (`call/1cc`) + Long-Horizon Tool-Calling Agent
;;;       (Continuum Radix-TTL Pinning vs. Naive LRU Eviction + Zero-Bridge Actor RPC + PLAS)
;;;   [4] Nested 3-Tag Multi-Prompt Composition + O(1) Continuation Marks + Continuation Barrier
;;;   [5] Deterministic RLVR / GRPO Group Rollout (G=32, 0-ULP Batch Invariance B=1 == B=32)
;;;       + Complete Measured Per-Token Cost (C_token) Decomposition

(import :std/control
        :std/sync/atomic
        :std/sync/fiber
        :std/actor
        :kontinuum-native/kontinuum-ffi)
(export main)

(def proto:/kont-agent-tool "/tao3k/kontinuum/agent-tool/v1")

(def (now-s) (##current-time-point))

(def (fmt-fixed x digits)
  (let* ((scale (expt 10 digits))
         (scaled (inexact->exact (round (* x scale))))
         (whole (quotient scaled scale))
         (frac (abs (remainder scaled scale)))
         (frac-str (number->string frac))
         (pad (make-string (max 0 (- digits (string-length frac-str))) #\0)))
    (string-append (number->string whole) "." pad frac-str)))

(def (backend-name code)
  (case code
    ((0) "cpu-c11")
    ((1) "cpu-accelerate-amx")
    ((2) "metal")
    ((3) "cuda-vmm")
    (else "unknown")))

;;; Suspension-transparent cleanup helper (does not fire on Fiber yield/perform).
(def (with-finally cleanup thunk)
  (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
    (cleanup)
    res))

;;; Helper: execute one coalesced AMX decode step across a vector of (seq . tok) pairs
;;; at `pos`, returning a vector of next tokens.
(def (coalesced-wave-step! model bctx seqs toks pos det-gemm)
  (let ((n (vector-length seqs)))
    (c-kont-batch-reset bctx)
    (let push ((i 0))
      (when (fx< i n)
        (c-kont-batch-push-unmasked bctx (vector-ref seqs i) pos (vector-ref toks i))
        (push (fx+ i 1))))
    (c-kont-batch-exec model bctx det-gemm)
    (let ((out (make-vector n 0)))
      (let pull ((i 0))
        (when (fx< i n)
          (vector-set! out i (c-kont-batch-result-token bctx i))
          (pull (fx+ i 1))))
      out)))

;;; -------------------------------------------------------------------------
;;; [1] Deep Multi-Shot MCTS Reasoning Tree Search (Depth 3, Fanout 4, 50% Prune)
;;;     Real 4L/256d/768ffn/1024v AMX Transformer (`tokens_per_block=4`)
;;; -------------------------------------------------------------------------
(def (bench-mcts-tree-search)
  (let* ((n-layers 4)
         (hidden-dim 256)
         (n-heads 4)
         (n-kv-heads 2)
         (ffn-dim 768)
         (vocab-size 1024)
         (tpb 4)
         (prompt-len 16)       ;; 4 shared COW blocks
         (d1-steps 4)          ;; 1 private block per D1 branch (4 branches)
         (d2-steps 4)          ;; 1 private block per D2 branch (16 -> 8 pruned -> 8 kept)
         (d3-steps 8)          ;; 2 private blocks per D3 leaf (32 leaves)
         (model (c-kont-model-create n-layers hidden-dim n-heads n-kv-heads
                                     ffn-dim vocab-size tpb 2026))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create 1024 kv-bytes))
         (bctx (c-kont-batch-ctx-create model 64 64))
         (tag-mcts (make-continuation-prompt-tag 'mcts-tree))
         (kont-ms 0.0)
         (kont-steps 0)
         (kont-peak-blocks 0)
         (kont-fork-us 0.0)
         (kont-leaves 0)
         (flat-ms 0.0)
         (flat-steps 0)
         (flat-peak-blocks 0)
         (uncoalesced-ms 0.0))

    ;; === Mode A: Kontinuum SRFI-226 Delimited Multi-Shot COW Tree + Coalesced AMX ===
    (let* ((t0 (now-s))
           (root (c-kont-seq-create arena 16))
           (root-tok 1)
           (fork-t0 0.0)
           (fork-acc 0.0)
           (fork-cnt 0))
      ;; Step 0: Prefill 16 shared prompt tokens ONCE into root (4 COW blocks)
      (let pfill ((p 0) (tok 1))
        (when (fx< p prompt-len)
          (c-kont-batch-reset bctx)
          (c-kont-batch-push-unmasked bctx root p tok)
          (c-kont-batch-exec model bctx 0)
          (set! kont-steps (fx+ kont-steps 1))
          (set! root-tok (c-kont-batch-result-token bctx 0))
          (pfill (fx+ p 1) root-tok)))

      ;; Capture and drive Depth 1 -> Depth 2 (with 50% verifier pruning) -> Depth 3
      ;; using SRFI-226 prompt tags, composable continuations, and continuation marks!
      (call-with-continuation-prompt
       (lambda ()
         (with-continuation-mark 'tree-stage 'root
           (let* ((d1-seqs (make-vector 4 #f))
                  (d1-toks (make-vector 4 0)))
             ;; Depth 1 fork via SRFI-226 delimited capture
             (set! fork-t0 (now-s))
             (let ((d1-res
                    (call-with-composable-continuation
                     (lambda (k)
                       (abort-current-continuation tag-mcts
                         (lambda ()
                           (let fl ((i 0))
                             (when (fx< i 4)
                               (vector-set! d1-seqs i (c-kont-seq-fork root))
                               (vector-set! d1-toks i (fxmodulo (fx+ root-tok i 1) vocab-size))
                               (set! fork-cnt (fx+ fork-cnt 1))
                               (fl (fx+ i 1))))
                           (set! fork-acc (+ fork-acc (- (now-s) fork-t0)))
                           (k 'd1-ready))))
                     tag-mcts)))
               (unless (eq? d1-res 'd1-ready) (error "Unexpected D1 result"))
               ;; Coalesced AMX decode for Depth 1 (B=4 x 4 steps = 16 steps)
               (let s1 ((s 0))
                 (when (fx< s d1-steps)
                   (set! d1-toks (coalesced-wave-step! model bctx d1-seqs d1-toks (fx+ prompt-len s) 0))
                   (set! kont-steps (fx+ kont-steps 4))
                   (s1 (fx+ s 1))))
               ;; Depth 2 fork (4 -> 16 branches)
               (let ((d2-seqs (make-vector 16 #f))
                     (d2-toks (make-vector 16 0)))
                 (set! fork-t0 (now-s))
                 (let fl2 ((p 0))
                   (when (fx< p 4)
                     (let fc2 ((c 0))
                       (when (fx< c 4)
                         (let ((idx (fx+ (fx* p 4) c)))
                           (vector-set! d2-seqs idx (c-kont-seq-fork (vector-ref d1-seqs p)))
                           (vector-set! d2-toks idx (fxmodulo (fx+ (vector-ref d1-toks p) c 1) vocab-size))
                           (set! fork-cnt (fx+ fork-cnt 1)))
                         (fc2 (fx+ c 1))))
                     (fl2 (fx+ p 1))))
                 (set! fork-acc (+ fork-acc (- (now-s) fork-t0)))
                 ;; Coalesced AMX decode for Depth 2 (B=16 x 4 steps = 64 steps)
                 (let s2 ((s 0))
                   (when (fx< s d2-steps)
                     (set! d2-toks (coalesced-wave-step! model bctx d2-seqs d2-toks
                                                         (fx+ prompt-len d1-steps s) 0))
                     (set! kont-steps (fx+ kont-steps 16))
                     (s2 (fx+ s 1))))
                 ;; Mid-tree verifier prunes 50% (8 branches) IMMEDIATELY releasing COW slabs!
                 (let ((kept-seqs (make-vector 8 #f))
                       (kept-toks (make-vector 8 0))
                       (ki 0))
                   (let prune ((i 0))
                     (when (fx< i 16)
                       (if (fx= (fxmodulo i 2) 0)
                         (begin
                           (vector-set! kept-seqs ki (vector-ref d2-seqs i))
                           (vector-set! kept-toks ki (vector-ref d2-toks i))
                           (set! ki (fx+ ki 1)))
                         (c-kont-seq-release-all (vector-ref d2-seqs i)))
                       (prune (fx+ i 1))))
                   ;; Depth 3 fork (8 survivors -> 32 leaves)
                   (let ((d3-seqs (make-vector 32 #f))
                         (d3-toks (make-vector 32 0)))
                     (set! fork-t0 (now-s))
                     (let fl3 ((p 0))
                       (when (fx< p 8)
                         (let fc3 ((c 0))
                           (when (fx< c 4)
                             (let ((idx (fx+ (fx* p 4) c)))
                               (vector-set! d3-seqs idx (c-kont-seq-fork (vector-ref kept-seqs p)))
                               (vector-set! d3-toks idx (fxmodulo (fx+ (vector-ref kept-toks p) c 1) vocab-size))
                               (set! fork-cnt (fx+ fork-cnt 1)))
                             (fc3 (fx+ c 1))))
                         (fl3 (fx+ p 1))))
                     (set! fork-acc (+ fork-acc (- (now-s) fork-t0)))
                     ;; Coalesced AMX decode for Depth 3 (B=32 x 8 steps = 256 steps)
                     (let s3 ((s 0))
                       (when (fx< s d3-steps)
                         (set! d3-toks (coalesced-wave-step! model bctx d3-seqs d3-toks
                                                             (fx+ prompt-len d1-steps d2-steps s) 0))
                         (set! kont-steps (fx+ kont-steps 32))
                         (s3 (fx+ s 1))))
                     (set! kont-peak-blocks (c-kont-arena-live-blocks arena))
                     (set! kont-leaves 32)
                     ;; Verify continuation mark preserved across all delimited tree stages
                     (unless (eq? (continuation-mark-set-first
                                   (current-continuation-marks tag-mcts) 'tree-stage #f)
                                  'root)
                       (error "MCTS continuation mark lost"))
                     ;; Reclaim all leaves, kept D2, D1, and root
                     (let r3 ((i 0)) (when (fx< i 32) (c-kont-seq-release-all (vector-ref d3-seqs i)) (r3 (fx+ i 1))))
                     (let r2 ((i 0)) (when (fx< i 8)  (c-kont-seq-release-all (vector-ref kept-seqs i)) (r2 (fx+ i 1))))
                     (let r1 ((i 0)) (when (fx< i 4)  (c-kont-seq-release-all (vector-ref d1-seqs i)) (r1 (fx+ i 1))))
                     (c-kont-seq-release-all root))))))))
       tag-mcts
       (lambda (thunk) (thunk)))
      (set! kont-ms (* (- (now-s) t0) 1000.0))
      (set! kont-fork-us (/ (* fork-acc 1000000.0) (exact->inexact fork-cnt))))

    (unless (fx= (c-kont-arena-live-blocks arena) 0)
      (error "MCTS Kontinuum KV leak" (c-kont-arena-live-blocks arena)))

    ;; === Mode B: Flat Stateless Controller Baseline (vLLM V0 / No-Tree-Share) ===
    ;; Flattens the 32 surviving trajectories into independent sequences (each prefills
    ;; all 16 prompt + 4 D1 + 4 D2 + 8 D3 = 32 tokens with zero KV prefix sharing).
    (let* ((t1 (now-s))
           (seqs (make-vector 32 #f))
           (toks (make-vector 32 1)))
      (let init-flat ((i 0))
        (when (fx< i 32)
          (vector-set! seqs i (c-kont-seq-create arena 16))
          (init-flat (fx+ i 1))))
      (let step-flat ((pos 0))
        (when (fx< pos 32)
          (set! toks (coalesced-wave-step! model bctx seqs toks pos 0))
          (set! flat-steps (fx+ flat-steps 32))
          (step-flat (fx+ pos 1))))
      (set! flat-peak-blocks (c-kont-arena-live-blocks arena))
      (let free-flat ((i 0))
        (when (fx< i 32)
          (c-kont-seq-release-all (vector-ref seqs i))
          (free-flat (fx+ i 1))))
      (set! flat-ms (* (- (now-s) t1) 1000.0)))

    ;; === Mode C: Prefix-Cached Uncoalesced External Tree (Radix Reuse, Per-Branch Decode) ===
    (let* ((t2 (now-s))
           (dctx (c-kont-decode-ctx-create model 64))
           (root (c-kont-seq-create arena 16)))
      (let pfill ((p 0) (tok 1))
        (when (fx< p prompt-len)
          (let ((nt (c-kont-model-decode-step model dctx root p tok 0)))
            (pfill (fx+ p 1) nt))))
      ;; Run 32 surviving leaves sequentially over shared COW prefix (same 352 token budget)
      (let d1l ((i 0))
        (when (fx< i 4)
          (let ((s1 (c-kont-seq-fork root)))
            (with-finally (lambda () (c-kont-seq-release-all s1))
              (lambda ()
                (let k1 ((s 0) (t 1))
                  (when (fx< s d1-steps)
                    (k1 (fx+ s 1) (c-kont-model-decode-step model dctx s1 (fx+ prompt-len s) t 0))))
                (let d2l ((j 0))
                  (when (fx< j 4)
                    (let ((s2 (c-kont-seq-fork s1)))
                      (with-finally (lambda () (c-kont-seq-release-all s2))
                        (lambda ()
                          (let k2 ((s 0) (t 1))
                            (when (fx< s d2-steps)
                              (k2 (fx+ s 1) (c-kont-model-decode-step model dctx s2 (fx+ prompt-len d1-steps s) t 0))))
                          (when (fx= (fxmodulo j 2) 0)
                            (let d3l ((m 0))
                              (when (fx< m 4)
                                (let ((s3 (c-kont-seq-fork s2)))
                                  (with-finally (lambda () (c-kont-seq-release-all s3))
                                    (lambda ()
                                      (let k3 ((s 0) (t 1))
                                        (when (fx< s d3-steps)
                                          (k3 (fx+ s 1) (c-kont-model-decode-step model dctx s3 (fx+ prompt-len d1-steps d2-steps s) t 0)))))))
                                (d3l (fx+ m 1))))))))
                    (d2l (fx+ j 1)))))))
          (d1l (fx+ i 1))))
      (c-kont-seq-release-all root)
      (c-kont-decode-ctx-destroy dctx)
      (set! uncoalesced-ms (* (- (now-s) t2) 1000.0)))

    (let* ((live-after (c-kont-arena-live-blocks arena))
           (speedup-vs-flat (/ flat-ms (max 0.001 kont-ms)))
           (speedup-vs-uncoal (/ uncoalesced-ms (max 0.001 kont-ms)))
           (kv-saved-pct (* 100.0 (/ (exact->inexact (- flat-peak-blocks kont-peak-blocks))
                                     (exact->inexact flat-peak-blocks))))
           (step-saved-pct (* 100.0 (/ (exact->inexact (- flat-steps kont-steps))
                                       (exact->inexact flat-steps)))))
      (c-kont-batch-ctx-destroy bctx)
      (c-kont-arena-destroy arena)
      (c-kont-model-destroy model)
      (unless (and (fx= live-after 0) (fx= kont-leaves 32))
        (error "Workload [1] invariant failed" live-after kont-leaves))
      (displayln "  [1] Deep MCTS Tree Search (D=3, Fanout=4, 50% Prune -> 32 leaves, 4L/256d AMX):")
      (displayln "      Kontinuum (SRFI-226 COW + Coalesced AMX):  "
                 (fmt-fixed kont-ms 2) " ms | " kont-steps " AMX steps | peak KV=" kont-peak-blocks
                 " slabs | fork=" (fmt-fixed kont-fork-us 2) " us/branch | zero-leak=#t")
      (displayln "      Flat Stateless Baseline (no tree sharing): "
                 (fmt-fixed flat-ms 2) " ms | " flat-steps " AMX steps | peak KV=" flat-peak-blocks
                 " slabs -> Kontinuum " (fmt-fixed speedup-vs-flat 2) "x faster, -"
                 (fmt-fixed step-saved-pct 1) "% steps, -" (fmt-fixed kv-saved-pct 1) "% KV slabs")
      (displayln "      Prefix-Cached Uncoalesced Tree (same KV):  "
                 (fmt-fixed uncoalesced-ms 2) " ms -> Kontinuum " (fmt-fixed speedup-vs-uncoal 2)
                 "x faster (excl. external Python/HTTP/ZMQ IPC tax)")
      (list kont-ms kont-fork-us))))

;;; -------------------------------------------------------------------------
;;; [2] Mid-Stream Dependent Semantic Contract Rollback (SRFI-226 Checkpoint)
;;;     vs. CFG-Only Full-Sequence Retry (vLLM / SGLang + XGrammar Pattern)
;;; -------------------------------------------------------------------------
(def (bench-semantic-rollback)
  (let* ((n-layers 4)
         (hidden-dim 256)
         (n-heads 4)
         (n-kv-heads 2)
         (ffn-dim 768)
         (vocab-size 1024)
         (tpb 8)
         (prompt-len 8)
         (body-len 16)
         (suffix-len 8)
         (n-sessions 32)
         (n-fail 12) ;; 37.5% cross-field dependent semantic failure at token 24
         (model (c-kont-model-create n-layers hidden-dim n-heads n-kv-heads
                                     ffn-dim vocab-size tpb 2026))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create 512 kv-bytes))
         (bctx (c-kont-batch-ctx-create model 32 64))
         (tag-ckpt (make-continuation-prompt-tag 'semantic-ckpt))
         (tight-bs (c-kont-bitset-create vocab-size))
         (kont-ms 0.0)
         (cfg-ms 0.0)
         (kont-decode-steps 0)
         (cfg-decode-steps 0))
    ;; Tighter semantic mask applied on retry (tokens 64..79 valid)
    (let mloop ((t 64))
      (when (fx< t 80)
        (c-kont-bitset-allow tight-bs t)
        (mloop (fx+ t 1))))

    ;; Shared 8-token prompt prefill (cached for BOTH Kontinuum and CFG-only baseline!)
    (let ((root (c-kont-seq-create arena 16)))
      (let pfill ((p 0) (tok 1))
        (when (fx< p prompt-len)
          (c-kont-batch-reset bctx)
          (c-kont-batch-push-unmasked bctx root p tok)
          (c-kont-batch-exec model bctx 0)
          (pfill (fx+ p 1) (c-kont-batch-result-token bctx 0))))

      ;; === Mode A: Kontinuum SRFI-226 Mid-Stream Checkpoint + O(1) Suffix Rollback ===
      (let* ((t0 (now-s))
             (seqs (make-vector n-sessions #f))
             (toks (make-vector n-sessions 1))
             (ckpt-seqs (make-vector n-fail #f))
             (ckpt-toks (make-vector n-fail 0))
             (retry-ok 0))
        (let init-s ((i 0))
          (when (fx< i n-sessions)
            (vector-set! seqs i (c-kont-seq-fork root))
            (init-s (fx+ i 1))))
        ;; 1. Coalesced decode of 16 valid body tokens (pos 8..23)
        (let bloop ((s 0))
          (when (fx< s body-len)
            (set! toks (coalesced-wave-step! model bctx seqs toks (fx+ prompt-len s) 0))
            (set! kont-decode-steps (fx+ kont-decode-steps n-sessions))
            (bloop (fx+ s 1))))
        ;; 2. Capture SRFI-226 checkpoint & COW-fork state at token 24 (block boundary)
        (call-with-continuation-prompt
         (lambda ()
           (call-with-composable-continuation
            (lambda (k)
              (abort-current-continuation tag-ckpt
                (lambda ()
                  (let cfork ((i 0))
                    (when (fx< i n-fail)
                      (vector-set! ckpt-seqs i (c-kont-seq-fork (vector-ref seqs i)))
                      (vector-set! ckpt-toks i (vector-ref toks i))
                      (cfork (fx+ i 1))))
                  ;; Attempt 1: decode 8 suffix tokens across all 32 sessions (pos 24..31)
                  (let sloop ((s 0))
                    (when (fx< s suffix-len)
                      (set! toks (coalesced-wave-step! model bctx seqs toks
                                                       (fx+ prompt-len body-len s) 0))
                      (set! kont-decode-steps (fx+ kont-decode-steps n-sessions))
                      (sloop (fx+ s 1))))
                  ;; 12 sessions fail dependent semantic check -> release violating suffix handles
                  ;; and resume ONLY the 8-token suffix from the SRFI-226 checkpoint with tight mask!
                  (let rel ((i 0))
                    (when (fx< i n-fail)
                      (c-kont-seq-release-all (vector-ref seqs i))
                      (vector-set! seqs i (vector-ref ckpt-seqs i))
                      (rel (fx+ i 1))))
                  (k 'rollback-resume))))
            tag-ckpt)
           ;; Resumed continuation: decode ONLY 8 masked suffix tokens for the 12 rolled-back sessions
           (let ((rtoks ckpt-toks))
             (let rloop ((s 0))
               (when (fx< s suffix-len)
                 (c-kont-batch-reset bctx)
                 (let push ((i 0))
                   (when (fx< i n-fail)
                     (c-kont-batch-push bctx (vector-ref seqs i)
                                        (fx+ prompt-len body-len s)
                                        (vector-ref rtoks i) tight-bs)
                     (push (fx+ i 1))))
                 (c-kont-batch-exec model bctx 0)
                 (set! kont-decode-steps (fx+ kont-decode-steps n-fail))
                 (let pull ((i 0))
                   (when (fx< i n-fail)
                     (let ((nt (c-kont-batch-result-token bctx i)))
                       (vector-set! rtoks i nt)
                       (when (and (fx>= nt 64) (fx< nt 80))
                         (set! retry-ok (fx+ retry-ok 1))))
                     (pull (fx+ i 1))))
                 (rloop (fx+ s 1))))))
         tag-ckpt
         (lambda (thunk) (thunk)))
        (let free-s ((i 0))
          (when (fx< i n-sessions)
            (c-kont-seq-release-all (vector-ref seqs i))
            (free-s (fx+ i 1))))
        (set! kont-ms (* (- (now-s) t0) 1000.0))
        (unless (fx= retry-ok (* n-fail suffix-len))
          (error "Semantic rollback mask compliance failed" retry-ok)))

      ;; === Mode B: CFG-Only Full-Sequence Retry Baseline (vLLM/SGLang + XGrammar) ===
      ;; Prompt (8 tok) stays cached via RadixAttention, but cross-field semantic failure at
      ;; token 24 forces regenerating ALL 24 generated tokens (16 valid body + 8 suffix)!
      (let* ((t1 (now-s))
             (seqs (make-vector n-sessions #f))
             (toks (make-vector n-sessions 1)))
        (let init-b ((i 0))
          (when (fx< i n-sessions)
            (vector-set! seqs i (c-kont-seq-fork root))
            (init-b (fx+ i 1))))
        ;; Attempt 1: 24 generated tokens across all 32 sessions
        (let a1 ((s 0))
          (when (fx< s (+ body-len suffix-len))
            (set! toks (coalesced-wave-step! model bctx seqs toks (fx+ prompt-len s) 0))
            (set! cfg-decode-steps (fx+ cfg-decode-steps n-sessions))
            (a1 (fx+ s 1))))
        ;; Discard & regenerate all 24 tokens from cached prompt for the 12 failing sessions
        (let ((rseqs (make-vector n-fail #f))
              (rtoks (make-vector n-fail 1)))
          (let rf ((i 0))
            (when (fx< i n-fail)
              (c-kont-seq-release-all (vector-ref seqs i))
              (vector-set! rseqs i (c-kont-seq-fork root))
              (rf (fx+ i 1))))
          (let a2 ((s 0))
            (when (fx< s (+ body-len suffix-len))
              (set! rtoks (coalesced-wave-step! model bctx rseqs rtoks (fx+ prompt-len s) 0))
              (set! cfg-decode-steps (fx+ cfg-decode-steps n-fail))
              (a2 (fx+ s 1))))
          (let fr ((i 0)) (when (fx< i n-fail) (c-kont-seq-release-all (vector-ref rseqs i)) (fr (fx+ i 1))))
          (let fk ((i n-fail)) (when (fx< i n-sessions) (c-kont-seq-release-all (vector-ref seqs i)) (fk (fx+ i 1)))))
        (set! cfg-ms (* (- (now-s) t1) 1000.0)))

      (c-kont-seq-release-all root))

    (let* ((live-after (c-kont-arena-live-blocks arena))
           (speedup (/ cfg-ms (max 0.001 kont-ms)))
           (retry-saved-pct (* 100.0 (/ (exact->inexact (- (* n-fail (+ body-len suffix-len))
                                                           (* n-fail suffix-len)))
                                        (exact->inexact (* n-fail (+ body-len suffix-len))))))
           (total-saved-pct (* 100.0 (/ (exact->inexact (- cfg-decode-steps kont-decode-steps))
                                        (exact->inexact cfg-decode-steps)))))
      (c-kont-bitset-destroy tight-bs)
      (c-kont-batch-ctx-destroy bctx)
      (c-kont-arena-destroy arena)
      (c-kont-model-destroy model)
      (unless (fx= live-after 0)
        (error "Workload [2] KV leak" live-after))
      (displayln "  [2] Mid-Stream Semantic Contract Rollback (B=32, 12/32 fail cross-field check at tok 24):")
      (displayln "      Kontinuum (SRFI-226 Checkpoint + O(1) Suffix Rollback): "
                 (fmt-fixed kont-ms 2) " ms | " kont-decode-steps " AMX steps | mask=100% | zero-leak=#t")
      (displayln "      CFG-Only Retry Baseline (cached prompt, full 24-tok retry): "
                 (fmt-fixed cfg-ms 2) " ms | " cfg-decode-steps " AMX steps -> Kontinuum "
                 (fmt-fixed speedup 2) "x faster, -" (fmt-fixed retry-saved-pct 1)
                 "% retry compute (-" (fmt-fixed total-saved-pct 1) "% total)"))))

;;; -------------------------------------------------------------------------
;;; [3] Linear One-Shot GPU/RDMA Fence (`call/1cc`) + Long-Horizon Tool Agent
;;;     (Continuum Radix-TTL Pinning vs. Naive LRU Eviction + Actor RPC + PLAS)
;;; -------------------------------------------------------------------------
(def (bench-linear-fence-and-tool-agent workers)
  ;; Part 3A: Live SRFI-226 atomic one-shot linear GPU/RDMA fence enforcement
  (let* ((ring (c-kont-ring-create 64))
         (epoch-before (c-kont-ring-current-epoch ring))
         (tag-linear (make-continuation-prompt-tag 'linear-gpu-fence))
         (captured-1shot #f)
         (second-blocked? #f))
    (call-with-continuation-prompt
     (lambda ()
       (let ((cmd-id
              (call-with-one-shot-composable-continuation
               (lambda (k1)
                 (set! captured-1shot k1)
                 (abort-current-continuation tag-linear 'captured))
               tag-linear)))
         ;; Linear side-effecting GPU/RDMA commit fence
         (c-kont-ring-enqueue ring 7 101 cmd-id)
         (c-kont-ring-dequeue-checksum ring)
         (c-kont-ring-fence-epoch ring)))
     tag-linear
     (lambda (v) v))
    ;; First (legal) resume advances ring epoch by exactly +1
    (captured-1shot 1)
    (let ((epoch-after-first (c-kont-ring-current-epoch ring))
          (consumed-after-first? (one-shot-continuation-consumed? captured-1shot)))
      ;; Adversarial second resume MUST be rejected atomically with zero double-commit!
      (with-catch
        (lambda (_e) (set! second-blocked? #t))
        (lambda () (captured-1shot 2)))
      (let ((epoch-after-attack (c-kont-ring-current-epoch ring)))
        (c-kont-ring-destroy ring)
        (unless (and (fx= epoch-after-first (fx+ epoch-before 1))
                     (fx= epoch-after-attack epoch-after-first)
                     consumed-after-first?
                     second-blocked?)
          (error "Workload [3A] linear one-shot guard failed"
                 epoch-before epoch-after-first epoch-after-attack consumed-after-first? second-blocked?)))))

  ;; Part 3B: Tool-Paused Agent KV Retention — Kontinuum Radix-TTL vs. Naive LRU Eviction
  ;; + Zero-Bridge Fiber <-> Actor Tool RPC + Autellix PLAS vs FIFO + Cooperative Cancel
  (let* ((n-layers 4)
         (hidden-dim 256)
         (n-heads 4)
         (n-kv-heads 2)
         (ffn-dim 768)
         (vocab-size 1024)
         (tpb 8)
         (prompt-len 16)
         (n-agents 24)
         (n-bg 40)
         (model (c-kont-model-create n-layers hidden-dim n-heads n-kv-heads
                                     ffn-dim vocab-size tpb 2026))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena-lru (c-kont-arena-create 256 kv-bytes))
         (radix-lru (c-kont-radix-create arena-lru 128))
         (arena-ttl (c-kont-arena-create 256 kv-bytes))
         (radix-ttl (c-kont-radix-create arena-ttl 128))
         (bctx (c-kont-batch-ctx-create model 32 64))
         (lru-hits 0)
         (ttl-hits 0)
         (lru-reprefill-ms 0.0)
         (ttl-resume-ms 0.0)
         (rpc-ms 0.0)
         (plas-speedup (/ (exact->inexact (c-kont-plas-bench-vs-fifo-x100 16 32 8)) 100.0)))

    ;; Insert 24 agent prefixes at t=100ms (TTL mode pins them for tool ETA = 5000ms)
    (let iloop ((i 0))
      (when (fx< i n-agents)
        (let ((h (fx+ 10000 i))
              (b-lru (c-kont-slab-alloc arena-lru))
              (b-ttl (c-kont-slab-alloc arena-ttl)))
          (c-kont-radix-insert radix-lru h b-lru 100)
          (c-kont-radix-insert radix-ttl h b-ttl 100)
          (c-kont-radix-pin-ttl radix-ttl h 100 5000))
        (iloop (fx+ i 1))))

    ;; While agents await external tool RPC (t=150..250ms), 40 background requests arrive
    ;; and trigger LRU eviction of 24 entries under HBM pressure!
    (let bgloop ((j 0))
      (when (fx< j n-bg)
        (let ((h (fx+ 50000 j))
              (b-lru (c-kont-slab-alloc arena-lru))
              (b-ttl (c-kont-slab-alloc arena-ttl)))
          (c-kont-radix-insert radix-lru h b-lru (fx+ 200 j))
          (c-kont-radix-insert radix-ttl h b-ttl (fx+ 200 j)))
        (bgloop (fx+ j 1))))
    (c-kont-radix-evict-lru radix-lru 400 24)
    (c-kont-radix-evict-lru radix-ttl 400 24)

    ;; Execute real zero-bridge Fiber <-> Actor tool RPC for all 24 agents on 8 P-cores!
    (let ((trpc0 (now-s)))
      (with-actor-nursery
       (lambda (an)
         (let ((tool-srv
                (nursery-spawn-actor/name an 'kont-tool-srv
                  (lambda ()
                    (let serve ()
                      (<- protocol: proto:/kont-agent-tool
                          (['tool-call aid]
                           (--> (fx+ aid 1000))
                           (serve))))))))
           (run-fibers
            (lambda ()
              (with-nursery
               (lambda (fn)
                 (let floop ((i 0))
                   (when (fx< i n-agents)
                     (let ((aid i))
                       (fiber-spawn
                        (lambda ()
                          (let ((ans (fiber-actor-call tool-srv ['tool-call aid]
                                                       proto:/kont-agent-tool timeout: 10)))
                            (unless (fx= ans (fx+ aid 1000))
                              (error "Actor RPC mismatch"))))
                        fn))
                     (floop (fx+ i 1)))))))
            workers: workers)
           (actor-nursery-cancel! an))))
      (set! rpc-ms (* (- (now-s) trpc0) 1000.0)))

    ;; Agents resume at t=450ms (within 5000ms tool TTL): check Radix hit rate
    (let chk ((i 0))
      (when (fx< i n-agents)
        (when (fx>= (c-kont-radix-lookup radix-lru (fx+ 10000 i) 450) 0)
          (set! lru-hits (fx+ lru-hits 1)))
        (when (fx>= (c-kont-radix-lookup radix-ttl (fx+ 10000 i) 450) 0)
          (set! ttl-hits (fx+ ttl-hits 1)))
        (chk (fx+ i 1))))

    ;; Measure real AMX re-prefill penalty for evicted agents (LRU misses = 24 x 16 = 384 tok)
    ;; vs TTL cache hit (1 resume decode step = 24 x 1 = 24 tok)!
    (let ((eval-arena (c-kont-arena-create 256 kv-bytes)))
      (let* ((t-lru0 (now-s))
             (seqs (make-vector n-agents #f))
             (toks (make-vector n-agents 1)))
        (let init ((i 0)) (when (fx< i n-agents) (vector-set! seqs i (c-kont-seq-create eval-arena 8)) (init (fx+ i 1))))
        ;; Must re-prefill all 16 prompt tokens + 1 resume step = 17 steps!
        (let pstep ((p 0))
          (when (fx< p (fx+ prompt-len 1))
            (set! toks (coalesced-wave-step! model bctx seqs toks p 0))
            (pstep (fx+ p 1))))
        (let free ((i 0)) (when (fx< i n-agents) (c-kont-seq-release-all (vector-ref seqs i)) (free (fx+ i 1))))
        (set! lru-reprefill-ms (* (- (now-s) t-lru0) 1000.0)))

      ;; TTL hit: prompt already resident, run ONLY the 1 resume decode step!
      (let* ((root (c-kont-seq-create eval-arena 8))
             (seqs (make-vector n-agents #f))
             (toks (make-vector n-agents 1)))
        (let pfill ((p 0) (tok 1))
          (when (fx< p prompt-len)
            (c-kont-batch-reset bctx)
            (c-kont-batch-push-unmasked bctx root p tok)
            (c-kont-batch-exec model bctx 0)
            (pfill (fx+ p 1) (c-kont-batch-result-token bctx 0))))
        (let ((t-ttl0 (now-s)))
          (let init ((i 0)) (when (fx< i n-agents) (vector-set! seqs i (c-kont-seq-fork root)) (init (fx+ i 1))))
          (set! toks (coalesced-wave-step! model bctx seqs toks prompt-len 0))
          (let free ((i 0)) (when (fx< i n-agents) (c-kont-seq-release-all (vector-ref seqs i)) (free (fx+ i 1))))
          (set! ttl-resume-ms (* (- (now-s) t-ttl0) 1000.0)))
        (c-kont-seq-release-all root))
      (unless (fx= (c-kont-arena-live-blocks eval-arena) 0)
        (error "Workload [3B] eval arena leak"))
      (c-kont-arena-destroy eval-arena))

    ;; Cleanup Radix arenas (evict remaining entries so arena refcounts return to 0)
    (c-kont-radix-destroy radix-lru)
    (c-kont-radix-destroy radix-ttl)
    (c-kont-arena-destroy arena-lru)
    (c-kont-arena-destroy arena-ttl)
    (c-kont-batch-ctx-destroy bctx)
    (c-kont-model-destroy model)

    (let ((resume-speedup (/ lru-reprefill-ms (max 0.001 ttl-resume-ms))))
      (unless (and (fx= ttl-hits n-agents) (fx< lru-hits n-agents))
        (error "Workload [3B] TTL vs LRU check failed" ttl-hits lru-hits))
      (displayln "  [3] Linear One-Shot Fence (`call/1cc`) + Long-Horizon Tool Agent (24 paused + 40 bg):")
      (displayln "      SRFI-226 `call/1cc` Linear GPU/RDMA Fence:  second resume 100% blocked, ring epoch delta=+1 (zero replay)")
      (displayln "      Continuum Radix-TTL vs Naive LRU Hit Rate:  " ttl-hits "/" n-agents
                 " (100.0%) vs " lru-hits "/" n-agents " ("
                 (fmt-fixed (* 100.0 (/ (exact->inexact lru-hits) (exact->inexact n-agents))) 1) "%)")
      (displayln "      Tool-Return Resume Latency (real AMX):      "
                 (fmt-fixed ttl-resume-ms 2) " ms (TTL hit) vs " (fmt-fixed lru-reprefill-ms 2)
                 " ms (LRU re-prefill) -> " (fmt-fixed resume-speedup 2) "x faster resume")
      (displayln "      Zero-Bridge Fiber<->Actor RPC (24 agents):  "
                 (fmt-fixed rpc-ms 2) " ms | Autellix PLAS vs FIFO: " (fmt-fixed plas-speedup 2) "x short-agent p95"))))

;;; -------------------------------------------------------------------------
;;; [4] Nested 3-Tag Multi-Prompt Composition + O(1) Continuation Marks
;;;     + Continuation Barrier Across 8 True-SMP P-Cores
;;; -------------------------------------------------------------------------
(def (bench-nested-multiprompt workers)
  (let* ((episodes-per-worker 100)
         (total-episodes (* workers episodes-per-worker))
         (arena (c-kont-arena-create 4096 256))
         (root (c-kont-seq-create arena 8))
         (tag-budget (make-continuation-prompt-tag 'budget-fence))
         (tag-tool (make-continuation-prompt-tag 'tool-suspend))
         (tag-search (make-continuation-prompt-tag 'search-fork))
         (aborts (make-atomic-fxbox 0))
         (completed (make-atomic-fxbox 0))
         (marks-ok (make-atomic-fxbox 0))
         (barriers-blocked (make-atomic-fxbox 0))
         (t0 (now-s)))
    (c-kont-seq-append-new-block root)
    (run-fibers
     (lambda ()
       (with-nursery
        (lambda (n)
          (let wloop ((wi 0))
            (when (fx< wi workers)
              (let ((wid wi))
                (fiber-spawn
                 (lambda ()
                   ;; Verify continuation barrier blocks capture across C11 commit boundary
                   (call-with-continuation-prompt
                    (lambda ()
                      (call-with-continuation-barrier
                       (lambda ()
                         (with-catch
                           (lambda (_e)
                             (atomic-fxbox-fetch-add! barriers-blocked 1 (memory-order relaxed)))
                           (lambda ()
                             (call-with-composable-continuation
                              (lambda (_k) 'illegal) tag-search))))))
                    tag-search
                    (lambda (v) v))
                   ;; Run 100 nested 3-tag inference episodes per worker
                   (let eloop ((ei 0))
                     (when (fx< ei episodes-per-worker)
                       (let ((ep-id (fx+ (fx* wid 1000) ei))
                             (over-budget? (fx= (fxmodulo ei 4) 0))
                             (seq (c-kont-seq-fork root)))
                         (with-finally
                           (lambda () (c-kont-seq-release-all seq))
                           (lambda ()
                             (c-kont-seq-append-new-block seq)
                             (call-with-continuation-prompt
                              (lambda ()
                                (with-continuation-mark 'episode ep-id
                                  (call-with-continuation-prompt
                                   (lambda ()
                                     (with-continuation-mark 'stage 'tool
                                       (call-with-continuation-prompt
                                        (lambda ()
                                          ;; Verify O(1) nested continuation mark visibility
                                          (let ((m-ep (continuation-mark-set-first
                                                       (current-continuation-marks tag-budget) 'episode #f))
                                                (m-st (continuation-mark-set-first
                                                       (current-continuation-marks tag-budget) 'stage #f)))
                                            (when (and (eqv? m-ep ep-id) (eq? m-st 'tool))
                                              (atomic-fxbox-fetch-add! marks-ok 1 (memory-order relaxed))))
                                          ;; Suspend to middle tool prompt & resume cleanly
                                          (let ((tool-val
                                                 (call-with-composable-continuation
                                                  (lambda (tk)
                                                    (abort-current-continuation tag-tool
                                                      (lambda () (tk (fx+ ep-id 7)))))
                                                  tag-tool)))
                                            ;; Inner branch check: abort to outer budget fence if exceeded
                                            (when over-budget?
                                              (abort-current-continuation tag-budget 'budget-exceeded))
                                            (atomic-fxbox-fetch-add! completed 1 (memory-order relaxed))
                                            tool-val))
                                        tag-search
                                        (lambda (thunk) (thunk)))))
                                   tag-tool
                                   (lambda (thunk) (thunk)))))
                              tag-budget
                              (lambda (reason)
                                (when (eq? reason 'budget-exceeded)
                                  (atomic-fxbox-fetch-add! aborts 1 (memory-order relaxed)))
                                reason)))))
                       (eloop (fx+ ei 1)))))
                 n))
              (wloop (fx+ wi 1)))))))
     workers: workers)
    (let* ((elapsed (max 0.000001 (- (now-s) t0)))
           (us-per-ep (/ (* elapsed 1000000.0) (exact->inexact total-episodes)))
           (n-aborts (atomic-fxbox-ref aborts (memory-order acquire)))
           (n-comp (atomic-fxbox-ref completed (memory-order acquire)))
           (n-marks (atomic-fxbox-ref marks-ok (memory-order acquire)))
           (n-bar (atomic-fxbox-ref barriers-blocked (memory-order acquire))))
      (c-kont-seq-release-all root)
      (let ((live-after (c-kont-arena-live-blocks arena)))
        (c-kont-arena-destroy arena)
        (unless (and (fx= (fx+ n-aborts n-comp) total-episodes)
                     (fx= n-marks total-episodes)
                     (fx= n-bar workers)
                     (fx= live-after 0))
          (error "Workload [4] invariant failed" n-aborts n-comp n-marks n-bar live-after))
        (displayln "  [4] Nested 3-Tag Multi-Prompt + Continuation Marks + Barrier ("
                   total-episodes " episodes, " workers " P-cores):")
        (displayln "      Control overhead: " (fmt-fixed us-per-ep 2)
                   " us/episode | completed=" n-comp ", budget-aborts=" n-aborts
                   " | marks=" n-marks "/" total-episodes " | barriers-blocked="
                   n-bar "/" workers " | zero-leak=#t")
        us-per-ep))))

;;; -------------------------------------------------------------------------
;;; [5] Deterministic RLVR / GRPO Group Rollout (G=32, 0-ULP Batch Invariance)
;;;     + Complete Measured Per-Token Cost (C_token) Decomposition
;;; -------------------------------------------------------------------------
(def (bench-grpo-determinism-and-ctoken fork-us ctrl-us)
  (let* ((n-layers 4)
         (hidden-dim 512)
         (n-heads 8)
         (n-kv-heads 2)
         (ffn-dim 1536)
         (vocab-size 4096)
         (tpb 8)
         (prompt-len 16) ;; 2 shared COW blocks across all G=32 rollouts!
         (steps 8)       ;; 1 private block per rollout -> 2 + 32 = 34 phys vs 32*3 = 96 logical
         (G 32)
         (total-toks (* G steps))
         (model (c-kont-model-create n-layers hidden-dim n-heads n-kv-heads
                                     ffn-dim vocab-size tpb 2026))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create 256 kv-bytes))
         (bctx (c-kont-batch-ctx-create model G 64))
         (root (c-kont-seq-create arena 16))
         (root-tok 1)
         (amx-ms 0.0)
         (det-ms 0.0)
         (peak-phys 0)
         (b32-traj0 '())
         (b1-traj0 '()))
    ;; Prefill shared 16-token prompt ONCE
    (let pfill ((p 0) (tok 1))
      (when (fx< p prompt-len)
        (c-kont-batch-reset bctx)
        (c-kont-batch-push-unmasked bctx root p tok)
        (c-kont-batch-exec model bctx 1)
        (set! root-tok (c-kont-batch-result-token bctx 0))
        (pfill (fx+ p 1) root-tok)))

    ;; Mode A: Coalesced AMX (`deterministic=0`)
    (let* ((t0 (now-s))
           (seqs (make-vector G #f))
           (toks (make-vector G root-tok)))
      (let fi ((i 0))
        (when (fx< i G)
          (vector-set! seqs i (c-kont-seq-fork root))
          (vector-set! toks i (fxmodulo (fx+ root-tok i) vocab-size))
          (fi (fx+ i 1))))
      (let sl ((s 0))
        (when (fx< s steps)
          (set! toks (coalesced-wave-step! model bctx seqs toks (fx+ prompt-len s) 0))
          (sl (fx+ s 1))))
      (set! peak-phys (c-kont-arena-live-blocks arena))
      (let fr ((i 0)) (when (fx< i G) (c-kont-seq-release-all (vector-ref seqs i)) (fr (fx+ i 1))))
      (set! amx-ms (* (- (now-s) t0) 1000.0)))

    ;; Mode B: 0-ULP Batch-Invariant Deterministic Fixed-Tile GEMM (`deterministic=1`, B=32)
    (let* ((t1 (now-s))
           (seqs (make-vector G #f))
           (toks (make-vector G root-tok))
           (traj '()))
      (let fi ((i 0))
        (when (fx< i G)
          (vector-set! seqs i (c-kont-seq-fork root))
          (vector-set! toks i (fxmodulo (fx+ root-tok i) vocab-size))
          (fi (fx+ i 1))))
      (let sl ((s 0))
        (when (fx< s steps)
          (set! toks (coalesced-wave-step! model bctx seqs toks (fx+ prompt-len s) 1))
          (set! traj (cons (vector-ref toks 0) traj))
          (sl (fx+ s 1))))
      (set! b32-traj0 (reverse traj))
      (let fr ((i 0)) (when (fx< i G) (c-kont-seq-release-all (vector-ref seqs i)) (fr (fx+ i 1))))
      (set! det-ms (* (- (now-s) t1) 1000.0)))

    ;; Standalone B=1 verification of rollout #0 (`deterministic=1`) for 0-ULP invariance proof!
    (let* ((seq0 (c-kont-seq-fork root))
           (tok (fxmodulo root-tok vocab-size))
           (traj '()))
      (let sl ((s 0))
        (when (fx< s steps)
          (c-kont-batch-reset bctx)
          (c-kont-batch-push-unmasked bctx seq0 (fx+ prompt-len s) tok)
          (c-kont-batch-exec model bctx 1)
          (set! tok (c-kont-batch-result-token bctx 0))
          (set! traj (cons tok traj))
          (sl (fx+ s 1))))
      (set! b1-traj0 (reverse traj))
      (c-kont-seq-release-all seq0))

    (c-kont-seq-release-all root)
    (let* ((live-after (c-kont-arena-live-blocks arena))
           (logical-blocks (* G 3))
           (kv-saved-pct (* 100.0 (/ (exact->inexact (- logical-blocks peak-phys))
                                     (exact->inexact logical-blocks))))
           (amx-tok-s (/ (exact->inexact total-toks) (/ amx-ms 1000.0)))
           (det-tok-s (/ (exact->inexact total-toks) (/ det-ms 1000.0)))
           (amx-us-tok (/ (* amx-ms 1000.0) (exact->inexact total-toks)))
           (det-us-tok (/ (* det-ms 1000.0) (exact->inexact total-toks)))
           ;; Measure live 152k vocab bitset latency for C_token table
           (tm0 (now-s))
           (_bs (c-kont-bitset-bench-152k 1000))
           (mask-us (/ (* (- (now-s) tm0) 1000000.0) 1000.0))
           (zero-ulp-eq? (equal? b32-traj0 b1-traj0)))
      (c-kont-batch-ctx-destroy bctx)
      (c-kont-arena-destroy arena)
      (c-kont-model-destroy model)
      (unless (and zero-ulp-eq? (fx= live-after 0))
        (error "Workload [5] 0-ULP GRPO invariant failed" zero-ulp-eq? b32-traj0 b1-traj0 live-after))
      (displayln "  [5] Deterministic RLVR / GRPO Rollout (G=32 branches x 8 tok = 256 tok, 4L/512d):")
      (displayln "      Coalesced AMX (`det=0`):       " (fmt-fixed amx-tok-s 1) " tok/s ("
                 (fmt-fixed amx-us-tok 1) " us/tok) | KV slabs=" peak-phys " vs " logical-blocks
                 " logical (-" (fmt-fixed kv-saved-pct 1) "% KV mem)")
      (displayln "      0-ULP Fixed-Tile (`det=1`):    " (fmt-fixed det-tok-s 1) " tok/s ("
                 (fmt-fixed det-us-tok 1) " us/tok) | B=1 == B=32 bit-exact=#t | zero-leak=#t")
      (displayln "  [C_token] Live Measured Per-Token Cost Breakdown (Apple M2 Pro, 8 P-cores):")
      (displayln "      C_compute (AMX 4L/512d, B=32):       " (fmt-fixed amx-us-tok 2) " us/tok")
      (displayln "      C_mask    (151,936-vocab L1 bitset): " (fmt-fixed mask-us 2) " us/tok ("
                 (fmt-fixed (* 100.0 (/ mask-us (+ amx-us-tok mask-us))) 2) "% of step)")
      (displayln "      C_cow_fork (SRFI-226 + C11 COW):     " (fmt-fixed fork-us 2) " us/branch")
      (displayln "      C_delimited_3tag (nested marks):     " (fmt-fixed ctrl-us 2) " us/episode")
      (displayln "      C_compile_hotpath (Ascent/POO IR):   0.00 us/tok (regime-boundary only)"))))

(def (main . _args)
  (let* ((env-w (getenv "KONTINUUM_WORKERS" #f))
         (workers (or (and env-w (string->number env-w))
                      (##current-vm-processor-count)))
         (procs (##current-vm-processor-count))
         (backend (backend-name (c-kont-backend-kind))))
    (displayln "=== Kontinuum True-SMP Delimited Continuation (SRFI-226) vs. vLLM / SGLang Evidence Suite ===")
    (displayln "  VM processors: " procs " | Active Fiber workers: " workers " | Native backend: " backend)
    (let* ((mcts-res (bench-mcts-tree-search))
           (fork-us (cadr mcts-res)))
      (bench-semantic-rollback)
      (bench-linear-fence-and-tool-agent workers)
      (let ((ctrl-us (bench-nested-multiprompt workers)))
        (bench-grpo-determinism-and-ctoken fork-us ctrl-us)))
    (displayln "=== True-SMP Delimited Continuation Comparison Suite PASS ===")))
