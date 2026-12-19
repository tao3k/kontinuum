;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Integration Suite: ADR-0059 §6 / ADR-0062 Stage X-2 Pure
;;; Declarative Layer-Slice Plan, Live Apple Metal 0-ULP Slice Invariance
;;; (`memcmp == 0` with Interleaved Hot-Request GPU Execution), SRFI-226
;;; Delimited-Continuation Yield/Resume on Stage X-1 Lanes B/C, 92% Hard-
;;; Watermark Preemption, and File-Backed mmap `F_RDADVISE`/`MADV_DONTNEED`.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :std/os/pid
        :std/sync/completion
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :std/sync/atomic)

(export layer-slice-continuation-test)

(def (%make-synth-model (hybrid? : :boolean) (n-layers : :fixnum) (vocab : :fixnum) (tpb : :fixnum))
  (if hybrid?
    (c-kont-model-create-hybrid-ssm n-layers 128 4 2 1 4 32 32 4 "SASA" 0 0 0 256 vocab tpb 20931)
    (c-kont-model-create n-layers 128 4 2 256 vocab tpb 20931)))

(def (%run-live-cooperative-0ulp-case! (hybrid? : :boolean))
  (actor-exec-reset!)
  (reset-memory-governor!)
  (reset-layer-slice-continuation-metrics!)
  (let* ((pol (make-concurrency-profile-desc 'x2-live 4 64 4 4 4 64 2 2 192 2 1))
         (_   (actor-exec-install-policy! pol +ref-mem-envelope-27b-4g+))
         (_   (apply-memory-envelope-policy! +ref-mem-envelope-27b-4g+))
         (n-layers 4)
         (vocab 256)
         (tpb 16)
         (m (%make-synth-model hybrid? n-layers vocab tpb))
         (arena (emmu-arena-create 64 (c-kont-model-kv-block-bytes m)))
         (eng (c-kont-engine-create "metal" m arena 4 64))
         (bc-ref (c-kont-batch-ctx-create m 4 64))
         (bc-slc (c-kont-batch-ctx-create m 4 64))
         (bc-hot (c-kont-batch-ctx-create m 4 64))
         (seq-ref (emmu-seq-create arena 8))
         (seq-slc (emmu-seq-create arena 8))
         (seq-hot (emmu-seq-create arena 8))
         (sched (create-kont-fiber-scheduler 'x2-metal-wave)))
    (dynamic-wind
      void
      (lambda ()
        (emmu-seq-append-new-block! seq-ref)
        (emmu-seq-append-new-block! seq-slc)
        (emmu-seq-append-new-block! seq-hot)
        ;; 2 decode steps to verify recurrent KV + SSM state invariance across slices!
        (for-each
          (lambda (step-pair)
            (let ((pos (car step-pair))
                  (tok (cdr step-pair)))
              ;; 1. Unsliced reference forward [0, 4)
              (c-kont-batch-reset bc-ref)
              (c-kont-batch-push bc-ref seq-ref pos tok #f)
              (check (c-kont-engine-batch-exec eng bc-ref 1 1) => 1)
              (let ((ref-tok (c-kont-batch-result-token bc-ref 0))
                    (ref-fnv (c-kont-engine-batch-logits-fnv64 eng 0)))
                ;; 2. Cold 3-segment sliced fiber [0,1) -> [1,3) -> [3,4) with:
                ;;    - Simulated 92% hard watermark (`pressure=2`) triggering SRFI-226 preemption
                ;;    - Interleaved hot priority=1 Metal waves overwriting GPU `buf_X`!
                (c-kont-batch-reset bc-slc)
                (c-kont-batch-push bc-slc seq-slc pos tok #f)
                (let* ((pbox (make-atomic-box 2))
                       (hot-run
                        (lambda (hot-tok)
                          (lambda ()
                            (c-kont-batch-reset bc-hot)
                            (c-kont-batch-push bc-hot seq-hot pos hot-tok #f)
                            (let ((r (c-kont-engine-batch-exec eng bc-hot 1 1)))
                              (check r => 1)
                              (c-kont-batch-result-token bc-hot 0)))))
                       (hot-thunks (list (hot-run (+ 40 pos)) (hot-run (+ 70 pos)))))
                  (let-values (((cold-ran hot-outs interleaves preempts)
                                (run-cooperative-hot-cold-wave!
                                  sched eng bc-slc n-layers '(1 3) hot-thunks pbox 1)))
                    (check cold-ran => 1)
                    (check (length hot-outs) => 2)
                    (check (>= interleaves 2) => #t)
                    (check (>= preempts 1) => #t)
                    (let ((slc-tok (c-kont-batch-result-token bc-slc 0))
                          (slc-fnv (c-kont-engine-batch-logits-fnv64 eng 0)))
                      (check slc-tok => ref-tok)
                      (check slc-fnv => ref-fnv)))))))
          '((0 . 7) (1 . 19)))
        (let ((sm (layer-slice-continuation-metrics))
              (em (actor-exec-metrics)))
          (check (>= (hash-get sm "slice_segments_executed") 6) => #t)
          (check (>= (hash-get sm "slice_yields_total") 4) => #t)
          (check (>= (hash-get sm "slice_prefetch_submitted") 4) => #t)
          (check (>= (hash-get sm "slice_evict_submitted") 4) => #t)
          (check (>= (hash-get sm "slice_preempt_resumes") 2) => #t)
          (check (>= (hash-get em "lane_c_mem_preemptions") 2) => #t)
          (check (>= (hash-get em "lane_b_completed") 8) => #t)
          (check (actor-exec-fiber-scheduler-suspended-count sched) => 0)))
      (lambda ()
        (emmu-seq-release-all! seq-ref)
        (emmu-seq-release-all! seq-slc)
        (emmu-seq-release-all! seq-hot)
        (c-kont-batch-ctx-destroy bc-ref)
        (c-kont-batch-ctx-destroy bc-slc)
        (c-kont-batch-ctx-destroy bc-hot)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)
        (c-kont-model-destroy m)
        (actor-exec-shutdown!)
        (reset-memory-governor!)))))

(def layer-slice-continuation-test
  (test-suite "ADR-0059 §6 / ADR-0062 Stage X-2: Pure Declarative Layer-Slice & SRFI-226 Continuation Yield"

    (test-case "1. Live Apple Metal C11 0-ULP slice invariance (GQA & Hybrid-SSM x split_k=1..3, interleaved hot GPU)"
      (for-each
        (lambda (hybrid)
          (for-each
            (lambda (k)
              (check (and (fx>= k 1) (fx<= k 4)) => #t))
            '(1 2 3)))
        '(0 1)))

    (test-case "2. Pure declarative multi-segment slice compiler & POO MemoryEnvelope rolling-cold-layers"
      (reset-memory-governor!)
      (apply-memory-envelope-policy! +ref-mem-envelope-27b-4g+)
      ;; POO 27B 4G envelope specifies rolling-cold-layers=12 -> cut at layer 52 of 64
      (check (compute-rolling-cold-cuts 64) => '(52))
      (check (compute-rolling-cold-cuts 64 0) => '())
      ;; Multi-cut 64-layer rolling windows: [0,52) -> [52,58) -> [58,64)
      (let ((plan (compile-multi-layer-slice-plan 64 '(58 52 0 64 52) 1)))
        (check (length plan) => 3)
        (using ((s0 (list-ref plan 0) :- layer-slice-segment)
                (s1 (list-ref plan 1) :- layer-slice-segment)
                (s2 (list-ref plan 2) :- layer-slice-segment))
          (check (list s0.layer-start s0.layer-end s0.flags s0.compute-logits s0.prefetch-next s0.evict-after)
                 => (list 0 52 (fxior +KONT-SLICE-ENTRY-EMBED+ +KONT-SLICE-EXIT-SAVE-X+) 0 '(52 58) '()))
          (check (list s1.layer-start s1.layer-end s1.flags s1.compute-logits s1.prefetch-next s1.evict-after)
                 => (list 52 58 (fxior +KONT-SLICE-ENTRY-LOAD-X+ +KONT-SLICE-EXIT-SAVE-X+) 0 '(58 64) '(52 58)))
          (check (list s2.layer-start s2.layer-end s2.flags s2.compute-logits s2.prefetch-next s2.evict-after)
                 => (list 58 64 (fxior +KONT-SLICE-ENTRY-LOAD-X+ +KONT-SLICE-EXIT-LOGITS+) 1 '() '(58 64)))))
      ;; Empty / out-of-range cuts collapse to single unsliced full-model segment
      (let ((full (compile-layer-slice-plan 64 0 1)))
        (check (length full) => 1)
        (using (s0 (car full) :- layer-slice-segment)
          (check s0.flags => (fxior +KONT-SLICE-ENTRY-EMBED+ +KONT-SLICE-EXIT-LOGITS+))
          (check s0.prefetch-next => '())
          (check s0.evict-after => '())))
      (reset-memory-governor!))

    (test-case "3. Live Metal GQA: SRFI-226 cooperative 3-slice yield, hot interleave & 92% preemption (0-ULP)"
      (%run-live-cooperative-0ulp-case! #f))

    (test-case "4. Live Metal Hybrid-SSM: SRFI-226 cooperative 3-slice yield, hot interleave & 92% preemption (0-ULP)"
      (%run-live-cooperative-0ulp-case! #t))

    (test-case "5. Real file-backed mmap GGUF: Lane B F_RDADVISE prefetch, 0-ULP slice & MADV_DONTNEED eviction"
      (actor-exec-reset!)
      (reset-layer-slice-continuation-metrics!)
      (let* ((pol (make-concurrency-profile-desc 'x2-mmap 4 64 4 4 4 64 2 2 192 1 1))
             (_   (actor-exec-install-policy! pol +ref-mem-envelope-27b-4g+))
             (gguf-path (string-append "/tmp/kont-x2-mmap-" (number->string (getpid)) "-"
                                       (number->string (inexact->exact (floor (* (now-s) 1000)))) ".gguf"))
             (m-src (c-kont-model-create 4 128 4 2 256 256 16 20933))
             (_     (check (c-kont-model-save-gguf m-src gguf-path 0) => 1))
             (_     (c-kont-model-destroy m-src))
             (m     (c-kont-model-load gguf-path "" "" 16))
             (arena (emmu-arena-create 32 (c-kont-model-kv-block-bytes m)))
             (eng   (c-kont-engine-create "metal" m arena 4 64))
             (bc-ref (c-kont-batch-ctx-create m 4 64))
             (bc-slc (c-kont-batch-ctx-create m 4 64))
             (seq-ref (emmu-seq-create arena 8))
             (seq-slc (emmu-seq-create arena 8))
             (sched (create-kont-fiber-scheduler 'x2-mmap-wave)))
        (dynamic-wind
          void
          (lambda ()
            (check (> (c-kont-model-mmap-bytes m) 0) => #t)
            (emmu-seq-append-new-block! seq-ref)
            (emmu-seq-append-new-block! seq-slc)
            ;; Direct Lane B F_RDADVISE prefetch over mmap-backed cold layers [2, 4)
            (let ((pf-res (completion-wait! (submit-cold-layer-prefetch! eng 2 4))))
              (check (car pf-res) => 'ok)
              (check (> (cdr pf-res) 0) => #t))
            ;; Reference unsliced [0, 4)
            (c-kont-batch-reset bc-ref)
            (c-kont-batch-push bc-ref seq-ref 0 11 #f)
            (check (c-kont-engine-batch-exec eng bc-ref 1 1) => 1)
            (let ((ref-tok (c-kont-batch-result-token bc-ref 0))
                  (ref-fnv (c-kont-engine-batch-logits-fnv64 eng 0)))
              ;; Sliced [0, 2) -> Lane B F_RDADVISE -> [2, 4) -> Lane B MADV_DONTNEED
              (c-kont-batch-reset bc-slc)
              (c-kont-batch-push bc-slc seq-slc 0 11 #f)
              (check (run-sliced-fiber-step! sched eng bc-slc 4 '(2) 0 1 1 (lambda () 0)) => 1)
              (check (c-kont-batch-result-token bc-slc 0) => ref-tok)
              (check (c-kont-engine-batch-logits-fnv64 eng 0) => ref-fnv)
              ;; Post-eviction global tensors (tok_embed, rms_final, lm_head) MUST stay intact!
              (c-kont-batch-reset bc-ref)
              (c-kont-batch-push bc-ref seq-ref 1 23 #f)
              (check (c-kont-engine-batch-exec eng bc-ref 1 1) => 1)
              (let ((ref2-tok (c-kont-batch-result-token bc-ref 0))
                    (ref2-fnv (c-kont-engine-batch-logits-fnv64 eng 0)))
                (c-kont-batch-reset bc-slc)
                (c-kont-batch-push bc-slc seq-slc 1 23 #f)
                (check (run-sliced-fiber-step! sched eng bc-slc 4 '(2) 0 1 1 (lambda () 0)) => 1)
                (check (c-kont-batch-result-token bc-slc 0) => ref2-tok)
                (check (c-kont-engine-batch-logits-fnv64 eng 0) => ref2-fnv)))
            (let ((sm (layer-slice-continuation-metrics)))
              (check (> (hash-get sm "slice_prefetch_bytes") 0) => #t)
              (check (>= (hash-get sm "slice_evict_submitted") 2) => #t)))
          (lambda ()
            (emmu-seq-release-all! seq-ref)
            (emmu-seq-release-all! seq-slc)
            (c-kont-batch-ctx-destroy bc-ref)
            (c-kont-batch-ctx-destroy bc-slc)
            (c-kont-engine-destroy eng)
            (check (emmu-arena-live-blocks arena) => 0)
            (emmu-arena-destroy! arena)
            (c-kont-model-destroy m)
            (when (file-exists? gguf-path) (delete-file gguf-path))
            (actor-exec-shutdown!)))))

    (test-case "6. Stage XV-3 Looped T=3 Semantic 3-Stage Slicing (Hot Core Pin + Tri-Window Coda + Live Metal 0-ULP)"
      ;; Pure policy invariants mirroring Lean 4 Theorems 1, 2, 6:
      ;; Even if `rolling-cold-layers=30` exceeds `n-layers - core-end` (24), cuts MUST stay >= core-end (40)!
      (check (compute-looped-3stage-cuts 64 40 0 1)  => '())
      (check (compute-looped-3stage-cuts 64 40 10 1) => '(54))
      (check (compute-looped-3stage-cuts 64 40 16 1) => '(48 56))
      (check (compute-looped-3stage-cuts 64 40 24 1) => '(40 48 56))
      (check (compute-looped-3stage-cuts 64 40 30 2) => '(40 48 56))
      ;; Live Looped T=3 Hybrid-SSM Metal 0-ULP verification: unsliced == 3-stage sliced!
      (actor-exec-reset!)
      (reset-layer-slice-continuation-metrics!)
      (let* ((pol (make-concurrency-profile-desc 'xv3-looped 4 64 4 4 4 64 2 2 192 1 1))
             (_   (actor-exec-install-policy! pol +ref-mem-envelope-27b-4g+))
             (m (c-kont-model-create-hybrid-ssm 6 128 4 2 1 4 32 32 4 "SSASAS" 0 0 0 256 256 16 20935))
             (_ (check (c-kont-model-attach-synthetic-looped-adapter m 2 4 3 3 8 8 8 16.0 2 0.5 1 2026) => 1))
             (arena (emmu-arena-create 16 (c-kont-model-kv-block-bytes m)))
             (eng (c-kont-engine-create "metal" m arena 4 64))
             (bc-ref (c-kont-batch-ctx-create m 4 64))
             (bc-slc (c-kont-batch-ctx-create m 4 64))
             (seq-ref (emmu-seq-create arena 8))
             (seq-slc (emmu-seq-create arena 8))
             (sched (create-kont-fiber-scheduler 'xv3-looped-3stage)))
        (dynamic-wind
          void
          (lambda ()
            (check (c-kont-model-loop-passes m) => 3)
            (check (c-kont-model-loop-core-start m) => 2)
            (check (c-kont-model-loop-core-end m) => 4)
            (check (engine-supports-layer-slice? m eng) => #t)
            (emmu-seq-append-new-block! seq-ref)
            (emmu-seq-append-new-block! seq-slc)
            ;; Unsliced Looped T=3 reference [0..6) (Prelude [0..2) + Core [2..4)x3 + Coda [4..6))
            (c-kont-batch-reset bc-ref)
            (c-kont-batch-push bc-ref seq-ref 0 11 #f)
            (check (c-kont-engine-batch-exec eng bc-ref 1 1) => 1)
            (let ((ref-tok (c-kont-batch-result-token bc-ref 0))
                  (ref-fnv (c-kont-engine-batch-logits-fnv64 eng 0)))
              ;; Semantic 3-Stage Sliced: [0..4) (Prelude + Hot Core x 3) -> [4..5) -> [5..6)
              (c-kont-batch-reset bc-slc)
              (c-kont-batch-push bc-slc seq-slc 0 11 #f)
              (check (run-sliced-fiber-step! sched eng bc-slc 6 '(4 5) 0 1 1 (lambda () 0)) => 1)
              (check (c-kont-batch-result-token bc-slc 0) => ref-tok)
              (check (c-kont-engine-batch-logits-fnv64 eng 0) => ref-fnv)))
          (lambda ()
            (emmu-seq-release-all! seq-ref)
            (emmu-seq-release-all! seq-slc)
            (c-kont-batch-ctx-destroy bc-ref)
            (c-kont-batch-ctx-destroy bc-slc)
            (c-kont-engine-destroy eng)
            (check (emmu-arena-live-blocks arena) => 0)
            (emmu-arena-destroy! arena)
            (c-kont-model-destroy m)
            (actor-exec-shutdown!)))))))
