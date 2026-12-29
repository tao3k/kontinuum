;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XIV-1 (ADR-0059 Lever 1 x Lever 3): Speculative Verification (w=4)
;;; Amortized Across Declarative SRFI-226 Rolling Layer-Slice Continuations.
;;;
;;; Verifies literal 0-ULP equivalence (`w=4 sliced == w=4 unsliced`) across:
;;;   - Apple Metal AND CPU SIMD backends
;;;   - GQA, Hybrid DeltaNet SSM (with `spec_ssm_capture=1` across slice boundaries),
;;;     and MLA-MoE architectures
;;;   - Both multi-step sequential continuation (verifying committed KV/SSM state
;;;     after speculative accept/rewind) and zero COW slab leaks (`live_blocks == 0`).

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify
        :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/cache
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec-coalesced)

(export stage14-spec-slice-amortization-test)

(def (%make-test-model kind)
  (cond
    ((eq? kind 'gqa)
     (c-kont-model-create 4 64 4 2 128 64 8 14001))
    ((eq? kind 'hybrid-ssm)
     (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 64 8 14002))
    ((eq? kind 'mla-moe)
     (c-kont-model-create-mla-moe 4 128 4 48 32 16 8 2 96 64 64 8 14003))
    (else (error "Unknown test model kind" kind))))

(def (%verify-spec-slice-parity! backend kind)
  (let* ((m (%make-test-model kind))
         (bpb (c-kont-model-kv-block-bytes m))
         (a (emmu-arena-create 128 bpb))
         (eng (c-kont-engine-create backend m a 32 64))
         (bctx (c-kont-batch-ctx-create m 32 64))
         (R 2)
         (W 4)
         (stride (+ W 1))
         (eos 0)
         (u-seqs (make-vector R #f))
         (s-seqs (make-vector R #f))
         (drafts (make-s32vector (* R W) 0)))
    (dynamic-wind
      void
      (lambda ()
        ;; Prepare identical initial prefixes (4 prompt tokens) for unsliced vs sliced.
        (let init-lp ((r 0))
          (when (< r R)
            (let ((su (emmu-seq-create a 8))
                  (ss (emmu-seq-create a 8)))
              (emmu-seq-append-new-block! su)
              (emmu-seq-append-new-block! ss)
              (vector-set! u-seqs r su)
              (vector-set! s-seqs r ss)
              ;; Prefill positions 0..3 identically
              (c-kont-batch-reset bctx)
              (let pf ((p 0))
                (when (< p 4)
                  (let ((tok (+ 3 (* r 7) p)))
                    (c-kont-batch-push-unmasked bctx su p tok)
                    (c-kont-batch-push-unmasked bctx ss p tok))
                  (pf (+ p 1))))
              (check (c-kont-engine-batch-exec eng bctx 1 0) => 8)
              ;; Draft tokens (deliberately include both likely misses and valid ids)
              (let dlp ((k 0))
                (when (< k W)
                  (s32vector-set! drafts (+ (* r W) k) (+ 5 (modulo (+ r (* k 3)) 50)))
                  (dlp (+ k 1)))))
            (init-lp (+ r 1))))

        ;; Run 2 consecutive speculative verification waves on BOTH unsliced and sliced
        ;; to prove committed KV + Hybrid-SSM rewind state stays 0-ULP identical!
        (let* ((u-pos (make-s32vector R 4))
               (s-pos (make-s32vector R 4))
               (u-last (make-s32vector R 9))
               (s-last (make-s32vector R 9)))
          (let wave-lp ((step 0))
            (when (< step 2)
              (let ((utoks (make-s32vector (* R stride) 0))
                    (ucnts (make-u32vector R 0))
                    (ueffw (make-u32vector R 0))
                    (uhash (make-u64vector (* R stride) 0))
                    (uclps (make-f64vector (* R stride) 0.0))
                    (utcnt (make-s32vector (* R stride) 0))
                    (utids (make-s32vector (* R stride 20) 0))
                    (utlps (make-f64vector (* R stride 20) 0.0))
                    (stoks (make-s32vector (* R stride) 0))
                    (scnts (make-u32vector R 0))
                    (seffw (make-u32vector R 0))
                    (shash (make-u64vector (* R stride) 0))
                    (sclps (make-f64vector (* R stride) 0.0))
                    (stcnt (make-s32vector (* R stride) 0))
                    (stids (make-s32vector (* R stride 20) 0))
                    (stlps (make-f64vector (* R stride 20) 0.0))
                    (u-descs (make-vector R #f))
                    (s-descs (make-vector R #f)))
                (let mk ((r 0))
                  (when (< r R)
                    (vector-set! u-descs r
                      (vector (vector-ref u-seqs r) (s32vector-ref u-pos r)
                              (s32vector-ref u-last r) drafts (* r W) W
                              #f #f -1 '() #f #f step))
                    (vector-set! s-descs r
                      (vector (vector-ref s-seqs r) (s32vector-ref s-pos r)
                              (s32vector-ref s-last r) drafts (* r W) W
                              #f #f -1 '() #f #f step))
                    (mk (+ r 1))))
                ;; 1) Unsliced reference (`rolling_cold_layers = 0`)
                (reset-memory-governor!)
                (check (actor-exec-spec-wave-core!
                         eng m bctx #f 32 64 #f u-descs eos 1 #t stride
                         utoks ucnts ueffw uhash uclps utcnt utids utlps 2)
                       => R)
                ;; 2) Sliced SRFI-226 rolling cold-layer wave (`rolling_cold_layers = 2`)
                (reset-layer-slice-continuation-metrics!)
                (apply-memory-envelope-policy!
                  (make-memory-envelope-desc 'test-slice-2 4608 80 92 98 150 #t 2))
                (check (actor-exec-spec-wave-core!
                         eng m bctx #f 32 64 #f s-descs eos 1 #t stride
                         stoks scnts seffw shash sclps stcnt stids stlps 2)
                       => R)
                (let ((sm (layer-slice-continuation-metrics)))
                  (check (hash-get sm "live_sliced_spec_waves") => 1)
                  (check (hash-get sm "live_sliced_spec_rows") => (* R (+ W 1)))
                  (check (>= (hash-get sm "slice_segments_executed") 2) => #t)
                  (check (>= (hash-get sm "slice_yields_total") 1) => #t))
                ;; Assert literal 0-ULP token + FNV-64 logits hash equality!
                (let cmp ((r 0))
                  (when (< r R)
                    (let ((acc-u (u32vector-ref ucnts r))
                          (acc-s (u32vector-ref scnts r)))
                      (check acc-s => acc-u)
                      (check (u32vector-ref seffw r) => (u32vector-ref ueffw r))
                      (let tlp ((i 0))
                        (when (< i acc-u)
                          (let ((slot (+ (* r stride) i)))
                            (check (s32vector-ref stoks slot) => (s32vector-ref utoks slot))
                            (check (u64vector-ref shash slot) => (u64vector-ref uhash slot)))
                          (tlp (+ i 1))))
                      (let ((last-slot (+ (* r stride) (- acc-u 1))))
                        (s32vector-set! u-pos r (+ (s32vector-ref u-pos r) acc-u))
                        (s32vector-set! s-pos r (+ (s32vector-ref s-pos r) acc-s))
                        (s32vector-set! u-last r (s32vector-ref utoks last-slot))
                        (s32vector-set! s-last r (s32vector-ref stoks last-slot))))
                    (cmp (+ r 1)))))
              (wave-lp (+ step 1))))))
      (lambda ()
        (reset-memory-governor!)
        (let rel ((r 0))
          (when (< r R)
            (when (vector-ref u-seqs r) (emmu-seq-release-all! (vector-ref u-seqs r)))
            (when (vector-ref s-seqs r) (emmu-seq-release-all! (vector-ref s-seqs r)))
            (rel (+ r 1))))
        (check (emmu-arena-live-blocks a) => 0)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! a)
        (c-kont-model-destroy m)))))

(def (%verify-keep-gpu-x-0ulp! kind)
  (let* ((m (%make-test-model kind))
         (bpb (c-kont-model-kv-block-bytes m))
         (a (emmu-arena-create 64 bpb))
         (eng (c-kont-engine-create "metal" m a 8 64))
         (bctx (c-kont-batch-ctx-create m 8 64))
         (su (emmu-seq-create a 8))
         (sk (emmu-seq-create a 8)))
    (dynamic-wind
      void
      (lambda ()
        (emmu-seq-append-new-block! su)
        (emmu-seq-append-new-block! sk)
        (c-kont-batch-reset bctx)
        (c-kont-batch-push-unmasked bctx su 0 7)
        (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
        (let ((tok-ref (c-kont-batch-result-token bctx 0))
              (h-ref   (c-kont-engine-batch-logits-fnv64 eng 0)))
          (reset-layer-slice-continuation-metrics!)
          (c-kont-batch-reset bctx)
          (c-kont-batch-push-unmasked bctx sk 0 7)
          (check (execute-sliced-wave! eng bctx 4 '(2) 1 1 'decode) => 1)
          (let ((tok-k (c-kont-batch-result-token bctx 0))
                (h-k   (c-kont-engine-batch-logits-fnv64 eng 0))
                (sm    (layer-slice-continuation-metrics)))
            (check tok-k => tok-ref)
            (check h-k => h-ref)
            (check (>= (hash-get sm "slice_gpu_resident_skips") 2) => #t))))
      (lambda ()
        (emmu-seq-release-all! su)
        (emmu-seq-release-all! sk)
        (check (emmu-arena-live-blocks a) => 0)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! a)
        (c-kont-model-destroy m)))))

(def stage14-spec-slice-amortization-test
  (test-suite "Stage XIV-1 & XVI-1: Spec-Slice 0-ULP, KONT_SLICE_KEEP_GPU_X & Actor-Fanout Spec Actors"
    (test-case "Apple Metal GQA, Hybrid-SSM & MLA-MoE sliced spec == unsliced spec (0-ULP)"
      (actor-exec-reset!)
      (%verify-spec-slice-parity! "metal" 'gqa)
      (%verify-spec-slice-parity! "metal" 'hybrid-ssm)
      (%verify-spec-slice-parity! "metal" 'mla-moe))
    (test-case "Stage XVI-1: KONT_SLICE_KEEP_GPU_X zero-memcpy GPU-resident slice continuity (0-ULP)"
      (%verify-keep-gpu-x-0ulp! 'gqa)
      (%verify-keep-gpu-x-0ulp! 'hybrid-ssm))
    (test-case "Stage XVI-1: Parallel Actor-Fanout `:std/actor` Spec-Slice Workers (isolated ctx, clean shutdown)"
      (let* ((n 4)
             (peers (make-vector n #f))
             (ths   (make-vector n #f))
             (ids   (make-hash-table)))
        (dynamic-wind
          void
          (lambda ()
            (let lp ((i 0))
              (when (< i n)
                (let-values (((p th) (start-spec-actor! 'kont-test-spec-actor)))
                  (vector-set! peers i p)
                  (vector-set! ths i th))
                (lp (+ i 1))))
            (let lp ((i 0))
              (when (< i n)
                (let* ((st (spec-actor-call-stats (vector-ref peers i)))
                       (aid (hash-get st "actor_id")))
                  (check (fixnum? aid) => #t)
                  (check (hash-get ids aid) => #f)
                  (hash-put! ids aid #t)
                  (check (hash-get st "waves") => 0))
                (lp (+ i 1))))
            (check (hash-length ids) => n))
          (lambda ()
            (let lp ((i 0))
              (when (< i n)
                (when (vector-ref peers i)
                  (stop-spec-actor! (vector-ref peers i) (vector-ref ths i)))
                (lp (+ i 1))))))))
    (test-case "Stage XVI-1: Cooperative SRFI-226 Hot+Spec-Slice Fiber Non-Starvation"
      (reset-self-spec-metrics!)
      (let* ((sched (create-kont-actor-scheduler 'kont-test-spec-actor-prompt))
             (order '())
             (spec-thunk
              (lambda ()
                (set! order (cons 'spec-draft-prep order))
                (perform! 'spec-slice-yield (vector 1 'looped-pre-verify 4 4 #f))
                (set! order (cons 'spec-verify-done order))
                'spec-ok))
             (hot1 (lambda () (set! order (cons 'hot-1-done order)) 'h1))
             (hot2 (lambda () (set! order (cons 'hot-2-done order)) 'h2)))
        (let-values (((sres hres interleaves)
                      (run-cooperative-spec-actor-wave! sched spec-thunk (list hot1 hot2))))
          (check sres => 'spec-ok)
          (check hres => '(h1 h2))
          (check (>= interleaves 2) => #t)
          ;; Hot-1 MUST complete strictly BEFORE `spec-verify-done` (zero starvation!)
          (let ((seq (reverse order)))
            (check (car seq) => 'spec-draft-prep)
            (check (cadr seq) => 'hot-1-done)
            (check (caddr seq) => 'spec-verify-done)
            (check (cadddr seq) => 'hot-2-done))
          (let ((sm (self-spec-metrics)))
            (check (>= (hash-get sm "actor_yields") 1) => #t)))))
    (test-case "Stage XVI-3: Supervised Actor-Fanout `:std/actor` Spec-Actor Pool Lifecycle & Telemetry"
      (reset-self-spec-metrics!)
      (dynamic-wind
        void
        (lambda ()
          (let* ((peers (ensure-spec-actor-pool! 4))
                 (ids   (make-hash-table)))
            (check (vector-length peers) => 4)
            (let lp ((i 0))
              (when (< i 4)
                (let* ((st  (spec-actor-call-stats (vector-ref peers i)))
                       (aid (hash-get st "actor_id")))
                  (check (fixnum? aid) => #t)
                  (check (hash-get ids aid) => #f)
                  (hash-put! ids aid #t))
                (lp (+ i 1))))
            (check (hash-length ids) => 4)
            (let ((sm (self-spec-metrics)))
              (check (hash-get sm "actor_pool_size") => 4)
              (check (hash-get sm "lineage_zero_ms_waves") => 0)
              (check (hash-get sm "multi_actor_batches") => 0))))
        (lambda ()
          (shutdown-spec-actor-pool!)
          (check (hash-get (self-spec-metrics) "actor_pool_size") => 0))))
    (test-case "Stage XVII-1: Coalesced Multi-Actor Chunk Cap & Telemetry Contracts"
      (reset-self-spec-metrics!)
      ;; Strict 4.5 GB (4608 MiB), W=4 -> row cap 12 -> 2 reqs (10 rows) coalesce in 1 pass!
      (let-values (((k1 r1) (compute-coalesced-chunk-limit 4 4 #t #t 5 4608 256)))
        (check k1 => 2)
        (check r1 => 12))
      ;; Strict 5.0 GB (5120 MiB), W=4 -> row cap 16 -> raw max 3 reqs (15 rows);
      ;; Stage XVIII balanced splitting (Lean Thm 4b) splits n=4 symmetrically as 2+2 (2x B=10),
      ;; while n=3 stays full 3 reqs (15 rows) in 1 pass!
      (let-values (((k2 r2) (compute-coalesced-chunk-limit 4 4 #t #t 5 5120 256))
                   ((k2b r2b) (compute-coalesced-chunk-limit 3 4 #t #t 5 5120 256)))
        (check k2 => 2)
        (check r2 => 16)
        (check k2b => 3)
        (check r2b => 16))
      ;; Decoupled SSM free-slot bottleneck (only 1 free slot) clamps chunk to 1 safely!
      (let-values (((k3 _r3) (compute-coalesced-chunk-limit 4 4 #t #t 1 5120 256)))
        (check k3 => 1))
      (record-coalesced-self-spec-wave! 10)
      (record-coalesced-t1-draft-step!)
      (let ((sm (self-spec-metrics)))
        (check (hash-get sm "coalesced_multi_actor_waves") => 1)
        (check (hash-get sm "coalesced_multi_actor_rows") => 10)
        (check (hash-get sm "coalesced_t1_draft_steps") => 1)))
    (test-case "Stage XVII-2: Sub-Block Prompt Prefix Cache Telemetry & Zero-Leak Sweep"
      (reset-subblock-prompt-cache-metrics!)
      (sweep-subblock-prompt-cache! #t 0)
      (let ((m (subblock-prompt-cache-metrics)))
        (check (hash-get m "entries") => 0)
        (check (hash-get m "hits") => 0)
        (check (hash-get m "stores") => 0)
        (check (hash-get m "saved_prefill_tokens") => 0)))
    (test-case "CPU SIMD GQA, Hybrid-SSM & MLA-MoE sliced spec == unsliced spec (0-ULP)"
      (%verify-spec-slice-parity! "cpu" 'gqa)
      (%verify-spec-slice-parity! "cpu" 'hybrid-ssm)
      (%verify-spec-slice-parity! "cpu" 'mla-moe)
      (actor-exec-shutdown!))))
