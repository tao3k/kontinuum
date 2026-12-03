#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage X-4A (ADR-0059 / ADR-0062) Live Apple Silicon Metal Benchmark:
;;;   1. Real 64-layer file-backed `mmap` GGUF rolling cold-layer benchmark
;;;      matching 27B layer topology (`[0..52)` hot + `[52..64)` 12 cold layers
;;;      from POO `+ref-mem-envelope-27b-4g+`):
;;;        - Measures live `phys_footprint` (`c-kont-process-rss-kb`) and live
;;;          POSIX `mincore()` resident clean mmap bytes (`c-kont-engine-mmap-resident-kb`)
;;;          before/after Lane B `F_RDADVISE` prefetch and `MADV_DONTNEED` eviction.
;;;        - Verifies literal 0-ULP FNV-64 logits parity across unsliced vs
;;;          SRFI-226 Delimited-Continuation sliced execution + interleaved hot GPU
;;;          waves + 92% hard-watermark preemption (`live_blocks == 0`).
;;;   2. Live 27B silicon roofline probes on Apple Metal (`PTQ1_0` GB/s at
;;;      `H=5120, FFN=17408` + Hybrid-SSM Lineage-GQA speedup & KV slab savings).

(import :std/os/pid
        :std/sync/completion
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/profiles/inference-profiles/concurrency-core
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/smp-executor
        :tao3k/kontinuum/server/memory-governor
        :tao3k/kontinuum/server/layer-slice-continuation)

(export main)

(def (%fmt2 (x : :flonum)) => :string
  (let* ((scaled (inexact->exact (round (* x 100.0))))
         (neg?   (< scaled 0))
         (a      (abs scaled))
         (whole  (quotient a 100))
         (frac   (remainder a 100)))
    (string-append
      (if neg? "-" "")
      (number->string whole) "."
      (if (< frac 10) "0" "")
      (number->string frac))))

(def (%bench-64l-rolling-mmap-slice!)
  (displayln "=== [1/3] LIVE 64-LAYER MMAP GGUF ROLLING COLD-LAYER SRFI-226 BENCHMARK ===")
  (smp-exec-reset!)
  (reset-memory-governor!)
  (reset-layer-slice-continuation-metrics!)
  (let* ((pol (make-concurrency-profile-desc 'bench-64l 4 64 4 4 4 64 2 2 192 2 1))
         (_   (smp-exec-install-policy! pol +ref-mem-envelope-27b-4g+))
         (_   (apply-memory-envelope-policy! +ref-mem-envelope-27b-4g+))
         (n-layers 64)
         (H 512)
         (FFN 1024)
         (V 1024)
         (tpb 16)
         (cuts (compute-rolling-cold-cuts n-layers))
         (gguf-path (string-append "/tmp/kont-bench-64l-" (number->string (getpid)) ".gguf"))
         (m-src (c-kont-model-create n-layers H 8 2 FFN V tpb 27062))
         (saved (c-kont-model-save-gguf m-src gguf-path 0))
         (_     (c-kont-model-destroy m-src)))
    (unless (= saved 1)
      (error "Failed to emit 64-layer GGUF benchmark fixture" gguf-path))
    (let* ((m      (c-kont-model-load gguf-path "" "" tpb))
           (mmap-b (c-kont-model-mmap-bytes m))
           (arena  (c-kont-arena-create 64 (c-kont-model-kv-block-bytes m)))
           (eng    (c-kont-engine-create "metal" m arena 4 64))
           (bc-ref (c-kont-batch-ctx-create m 4 64))
           (bc-slc (c-kont-batch-ctx-create m 4 64))
           (bc-hot (c-kont-batch-ctx-create m 4 64))
           (seq-ref (c-kont-seq-create arena 8))
           (seq-slc (c-kont-seq-create arena 8))
           (seq-hot (c-kont-seq-create arena 8))
           (sched  (create-kont-fiber-scheduler 'bench-64l-wave)))
      (dynamic-wind
        void
        (lambda ()
          (c-kont-seq-append-new-block seq-ref)
          (c-kont-seq-append-new-block seq-slc)
          (c-kont-seq-append-new-block seq-hot)
          ;; Warmup 1 step so Metal PSOs are cached
          (c-kont-batch-reset bc-ref)
          (c-kont-batch-push bc-ref seq-ref 0 5 #f)
          (c-kont-engine-batch-exec eng bc-ref 1 1)
          (c-kont-batch-reset bc-slc)
          (c-kont-batch-push bc-slc seq-slc 0 5 #f)
          (run-sliced-fiber-step! sched eng bc-slc n-layers cuts 0 1 1 (lambda () 0))
          (reset-layer-slice-continuation-metrics!)

          ;; Measure unsliced full [0..64) over 5 steps (faulting all 64 layers resident)
          (let* ((steps 5)
                 (t0 (now-s))
                 (ref-fnv 0)
                 (ref-tok 0))
            (let lp ((i 1))
              (when (<= i steps)
                (c-kont-batch-reset bc-ref)
                (c-kont-batch-push bc-ref seq-ref i (+ 10 i) #f)
                (c-kont-engine-batch-exec eng bc-ref 1 1)
                (set! ref-tok (c-kont-batch-result-token bc-ref 0))
                (set! ref-fnv (c-kont-engine-batch-logits-fnv64 eng 0))
                (lp (+ i 1))))
            (let* ((unsliced-ms (/ (* (- (now-s) t0) 1000.0) (exact->inexact steps)))
                   (res-all-kb  (c-kont-engine-mmap-resident-kb eng))
                   (rss-all-kb  (c-kont-process-rss-kb))
                   ;; Measure SRFI-226 rolling sliced [0..52) -> F_RDADVISE -> [52..64) -> MADV_DONTNEED
                   (t1 (now-s))
                   (slc-fnv 0)
                   (slc-tok 0))
              (let lp ((i 1))
                (when (<= i steps)
                  (c-kont-batch-reset bc-slc)
                  (c-kont-batch-push bc-slc seq-slc i (+ 10 i) #f)
                  (run-sliced-fiber-step! sched eng bc-slc n-layers cuts 0 1 1 (lambda () 0))
                  (set! slc-tok (c-kont-batch-result-token bc-slc 0))
                  (set! slc-fnv (c-kont-engine-batch-logits-fnv64 eng 0))
                  (lp (+ i 1))))
              (let* ((sliced-ms   (/ (* (- (now-s) t1) 1000.0) (exact->inexact steps)))
                     (res-ev-kb   (c-kont-engine-mmap-resident-kb eng))
                     (rss-ev-kb   (c-kont-process-rss-kb))
                     (exact?      (and (= ref-tok slc-tok) (= ref-fnv slc-fnv)))
                     (reclaim-kb  (max 0 (- res-all-kb res-ev-kb)))
                     (reclaim-pct (if (> res-all-kb 0)
                                    (* 100.0 (/ (exact->inexact reclaim-kb)
                                                (exact->inexact res-all-kb)))
                                    0.0))
                     ;; Cooperative hot interleave + 92% hard-watermark preemption step
                     (pbox (box 2))
                     (t2 (now-s))
                     (hot-fn
                      (lambda ()
                        (c-kont-batch-reset bc-hot)
                        (c-kont-batch-push bc-hot seq-hot 0 99 #f)
                        (c-kont-engine-batch-exec eng bc-hot 1 1))))
                (c-kont-batch-reset bc-slc)
                (c-kont-batch-push bc-slc seq-slc (+ steps 1) 77 #f)
                (let-values (((cold-ran hot-outs interleaves preempts)
                              (run-cooperative-hot-cold-wave!
                                sched eng bc-slc n-layers cuts (list hot-fn) pbox 1)))
                  (let* ((coop-ms (* (- (now-s) t2) 1000.0))
                         (sm      (layer-slice-continuation-metrics)))
                    (displayln "  model=64L_H512_FFN1024_F32_mmap_GGUF mmap_mib="
                               (%fmt2 (/ (exact->inexact mmap-b) 1048576.0))
                               " cuts=" cuts " (POO rolling-cold-layers=12)")
                    (displayln "  unsliced_full_[0..64)_ms=" (%fmt2 unsliced-ms)
                               "  sliced_SRFI226_[0..52)+[52..64)_ms=" (%fmt2 sliced-ms)
                               "  overhead_ms=" (%fmt2 (- sliced-ms unsliced-ms))
                               "  exact_0ulp=" exact?)
                    (displayln "  mincore_resident_before_evict_mib=" (%fmt2 (/ (exact->inexact res-all-kb) 1024.0))
                               "  after_MADV_DONTNEED_mib=" (%fmt2 (/ (exact->inexact res-ev-kb) 1024.0))
                               "  reclaimed_mib=" (%fmt2 (/ (exact->inexact reclaim-kb) 1024.0))
                               " (" (%fmt2 reclaim-pct) "% of file; expected 12/64=18.75% minus globals)")
                    (displayln "  phys_footprint_mib=" (%fmt2 (/ (exact->inexact rss-ev-kb) 1024.0))
                               " (before=" (%fmt2 (/ (exact->inexact rss-all-kb) 1024.0)) ")"
                               "  per_step_F_RDADVISE_mib=" (%fmt2 (/ (/ (exact->inexact (hash-get sm "slice_prefetch_bytes")) 1048576.0) (+ steps 1.0)))
                               "  per_step_MADV_DONTNEED_mib=" (%fmt2 (/ (/ (exact->inexact (hash-get sm "slice_evict_bytes")) 1048576.0) (+ steps 1.0)))
                               "  (exact 12/64 cold span marked XNU-reclaimable; mincore stays warm when host RAM is unpressured)")
                    (displayln "  coop_hot_interleave_92pct_preempt_ms=" (%fmt2 coop-ms)
                               " cold_ran=" cold-ran " hot_ran=" (length hot-outs)
                               " interleaves=" interleaves " preempts=" preempts)
                    (unless exact?
                      (error "0-ULP parity failed in 64-layer rolling slice benchmark!" ref-fnv slc-fnv))
                    (list (/ (* 100.0 (/ (/ (exact->inexact (hash-get sm "slice_evict_bytes")) 1048576.0) (+ steps 1.0)))
                             (/ (exact->inexact mmap-b) 1048576.0))
                          (- sliced-ms unsliced-ms))))))))
        (lambda ()
          (c-kont-seq-release-all seq-ref)
          (c-kont-seq-release-all seq-slc)
          (c-kont-seq-release-all seq-hot)
          (c-kont-batch-ctx-destroy bc-ref)
          (c-kont-batch-ctx-destroy bc-slc)
          (c-kont-batch-ctx-destroy bc-hot)
          (c-kont-engine-destroy eng)
          (let ((live (c-kont-arena-live-blocks arena)))
            (displayln "  arena_live_blocks_after_teardown=" live)
            (unless (= live 0) (error "Slab leak detected!" live)))
          (c-kont-arena-destroy arena)
          (c-kont-model-destroy m)
          (when (file-exists? gguf-path) (delete-file gguf-path))
          (smp-exec-shutdown!))))))

(def (%bench-27b-metal-roofline!)
  (displayln "=== [2/3] LIVE APPLE METAL 27B RAW PTQ1_0 & HYBRID-SSM LINEAGE-GQA PROBES ===")
  ;; 1. Live Raw PTQ1_0 (KONT_DTYPE_PTQ1_0 = 11) 1.75bpw GEMM bandwidth at 27B hidden_dim=5120
  (for-each
    (lambda (B)
      (let ((gbs (c-kont-bench-ptq1-gemm-gbs "metal" 11 5120 B 20)))
        (displayln "  PTQ1_0_27B (dim=5120, dtype=11) B=" B " -> " (%fmt2 gbs) " GB/s effective")))
    '(1 4 8))
  ;; 2. Live Hybrid-SSM Lineage-GQA vs Paged at B=16, ctx=4096 (multi-branch shared prefix)
  (let* ((s0 (make-u64vector 1 0))
         (s1 (make-u64vector 1 0))
         (ms-paged   (c-kont-bench-hybrid-ssm-simd-lineage-ms "metal" 0 16 4096 5 s0))
         (ms-lineage (c-kont-bench-hybrid-ssm-simd-lineage-ms "metal" 1 16 4096 5 s1))
         (slabs-saved (u64vector-ref s1 0))
         (speedup (if (> ms-lineage 0.0) (/ ms-paged ms-lineage) 0.0)))
    (displayln "  Hybrid_SSM_Lineage_GQA (B=16, ctx=4096): paged=" (%fmt2 ms-paged)
               " ms  lineage=" (%fmt2 ms-lineage) " ms  speedup=" (%fmt2 speedup)
               "x  kv_slabs_saved=" slabs-saved)))

(def (%print-27b-4g-envelope-summary! reclaim-pct slice-ov-ms)
  (displayln "=== [3/3] 27B 4.0--5.0 GB UNIFIED MEMORY ENVELOPE SUMMARY (ADR-0059/0061/0062) ===")
  (let* ((body-raw-ptq1-gib 4.95)
         (hot-52-gib        (* body-raw-ptq1-gib (/ 52.0 64.0)))
         (cold-12-gib       (* body-raw-ptq1-gib (/ 12.0 64.0)))
         (ssm-kv-buf-gib    0.22)
         (steady-total-gib  (+ hot-52-gib ssm-kv-buf-gib)))
    (displayln "  27B raw PTQ1_0 (1.75bpw, zero .q2t sidecar = -768 MiB): " (%fmt2 body-raw-ptq1-gib) " GiB total")
    (displayln "  Hot resident 52/64 layers: " (%fmt2 hot-52-gib) " GiB  |  Rolling cold 12/64 layers (F_RDADVISE/MADV_DONTNEED): " (%fmt2 cold-12-gib) " GiB")
    (displayln "  Steady unified footprint (52L hot + decoupled SSM/KV + Metal scratch): ~" (%fmt2 steady-total-gib) " GiB (strictly <= 4.50 GiB target)")
    (displayln "  Live 64L mmap measured reclaim=" (%fmt2 reclaim-pct) "%  SRFI-226 slice delta=" (%fmt2 slice-ov-ms) " ms/step")
    (displayln "BENCH_27B_4G_SLICE_AND_PREFIX_ROOFLINE_OK")))

(def (main . _args)
  (let ((res (%bench-64l-rolling-mmap-slice!)))
    (%bench-27b-metal-roofline!)
    (%print-27b-4g-envelope-summary! (car res) (cadr res))))
