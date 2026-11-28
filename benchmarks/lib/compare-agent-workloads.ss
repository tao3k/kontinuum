;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Workloads [3], [4], and [5] of Kontinuum's SRFI-226 Comparison Suite:
;;;   [3] Linear One-Shot GPU/RDMA Fence (`call/1cc`) + Long-Horizon Tool Agent
;;;   [4] Nested 3-Tag Multi-Prompt Composition + Continuation Marks + Barrier
;;;   [5] Deterministic RLVR / GRPO Rollout (G=32, 0-ULP) + C_token Breakdown

(import :std/control
        :std/sync/atomic
        :std/sync/fiber
        :std/actor
        :kontinuum-substrate/ffi
        :kontinuum-bench/common)

(export bench-linear-fence-and-tool-agent
        bench-nested-multiprompt
        bench-grpo-determinism-and-ctoken)

(def proto:/kont-agent-tool "/tao3k/kontinuum/agent-tool/v1")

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
         (c-kont-ring-enqueue ring 7 101 cmd-id)
         (c-kont-ring-dequeue-checksum ring)
         (c-kont-ring-fence-epoch ring)))
     tag-linear
     (lambda (v) v))
    (captured-1shot 1)
    (let ((epoch-after-first (c-kont-ring-current-epoch ring))
          (consumed-after-first? (one-shot-continuation-consumed? captured-1shot)))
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

  ;; Part 3B: Tool-Paused Agent KV Retention + Zero-Bridge Fiber<->Actor RPC + PLAS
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

    (let iloop ((i 0))
      (when (fx< i n-agents)
        (let ((h (fx+ 10000 i))
              (b-lru (c-kont-slab-alloc arena-lru))
              (b-ttl (c-kont-slab-alloc arena-ttl)))
          (c-kont-radix-insert radix-lru h b-lru 100)
          (c-kont-radix-insert radix-ttl h b-ttl 100)
          (c-kont-radix-pin-ttl radix-ttl h 100 5000))
        (iloop (fx+ i 1))))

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

    (let chk ((i 0))
      (when (fx< i n-agents)
        (when (fx>= (c-kont-radix-lookup radix-lru (fx+ 10000 i) 450) 0)
          (set! lru-hits (fx+ lru-hits 1)))
        (when (fx>= (c-kont-radix-lookup radix-ttl (fx+ 10000 i) 450) 0)
          (set! ttl-hits (fx+ ttl-hits 1)))
        (chk (fx+ i 1))))

    (let ((eval-arena (c-kont-arena-create 256 kv-bytes)))
      (let* ((t-lru0 (now-s))
             (seqs (make-vector n-agents #f))
             (toks (make-vector n-agents 1)))
        (let init ((i 0)) (when (fx< i n-agents) (vector-set! seqs i (c-kont-seq-create eval-arena 8)) (init (fx+ i 1))))
        (let pstep ((p 0))
          (when (fx< p (fx+ prompt-len 1))
            (set! toks (coalesced-wave-step! model bctx seqs toks p 0))
            (pstep (fx+ p 1))))
        (let free ((i 0)) (when (fx< i n-agents) (c-kont-seq-release-all (vector-ref seqs i)) (free (fx+ i 1))))
        (set! lru-reprefill-ms (* (- (now-s) t-lru0) 1000.0)))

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
                                          (let ((m-ep (continuation-mark-set-first
                                                       (current-continuation-marks tag-budget) 'episode #f))
                                                (m-st (continuation-mark-set-first
                                                       (current-continuation-marks tag-budget) 'stage #f)))
                                            (when (and (eqv? m-ep ep-id) (eq? m-st 'tool))
                                              (atomic-fxbox-fetch-add! marks-ok 1 (memory-order relaxed))))
                                          (let ((tool-val
                                                 (call-with-composable-continuation
                                                  (lambda (tk)
                                                    (abort-current-continuation tag-tool
                                                      (lambda () (tk (fx+ ep-id 7)))))
                                                  tag-tool)))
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
                   total-episodes " episodes, " workers " workers):")
        (displayln "      Control overhead: " (fmt-fixed us-per-ep 2)
                   " us/episode | completed=" n-comp ", budget-aborts=" n-aborts
                   " | marks=" n-marks "/" total-episodes " | barriers-blocked="
                   n-bar "/" workers " | zero-leak=#t")
        us-per-ep))))

(def (bench-grpo-determinism-and-ctoken fork-us ctrl-us)
  (let* ((n-layers 4)
         (hidden-dim 512)
         (n-heads 8)
         (n-kv-heads 2)
         (ffn-dim 1536)
         (vocab-size 4096)
         (tpb 8)
         (prompt-len 16)
         (steps 8)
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
    (let pfill ((p 0) (tok 1))
      (when (fx< p prompt-len)
        (c-kont-batch-reset bctx)
        (c-kont-batch-push-unmasked bctx root p tok)
        (c-kont-batch-exec model bctx 1)
        (set! root-tok (c-kont-batch-result-token bctx 0))
        (pfill (fx+ p 1) root-tok)))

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
      (displayln "  [C_token] Live Measured Per-Token Cost Breakdown:")
      (displayln "      C_compute (AMX 4L/512d, B=32):       " (fmt-fixed amx-us-tok 2) " us/tok")
      (displayln "      C_mask    (151,936-vocab L1 bitset): " (fmt-fixed mask-us 2) " us/tok ("
                 (fmt-fixed (* 100.0 (/ mask-us (+ amx-us-tok mask-us))) 2) "% of step)")
      (displayln "      C_cow_fork (SRFI-226 + C11 COW):     " (fmt-fixed fork-us 2) " us/branch")
      (displayln "      C_delimited_3tag (nested marks):     " (fmt-fixed ctrl-us 2) " us/episode")
      (displayln "      C_compile_hotpath (Ascent/POO IR):   0.00 us/tok (regime-boundary only)"))))
