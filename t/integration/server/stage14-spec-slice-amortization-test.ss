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

(import :std/test
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/profiles/inference-profiles/concurrency-core
        :tao3k/kontinuum/server/memory-governor
        :tao3k/kontinuum/server/smp-executor
        :tao3k/kontinuum/server/layer-slice-continuation
        :tao3k/kontinuum/server/smp-spec-verify)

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
         (a (c-kont-arena-create 128 bpb))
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
            (let ((su (c-kont-seq-create a 8))
                  (ss (c-kont-seq-create a 8)))
              (c-kont-seq-append-new-block su)
              (c-kont-seq-append-new-block ss)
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
                (check (smp-exec-spec-wave-core!
                         eng m bctx #f 32 64 #f u-descs eos 1 #t stride
                         utoks ucnts ueffw uhash uclps utcnt utids utlps 2)
                       => R)
                ;; 2) Sliced SRFI-226 rolling cold-layer wave (`rolling_cold_layers = 2`)
                (reset-layer-slice-continuation-metrics!)
                (apply-memory-envelope-policy!
                  (make-memory-envelope-desc 'test-slice-2 4608 80 92 98 150 #t 2))
                (check (smp-exec-spec-wave-core!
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
            (when (vector-ref u-seqs r) (c-kont-seq-release-all (vector-ref u-seqs r)))
            (when (vector-ref s-seqs r) (c-kont-seq-release-all (vector-ref s-seqs r)))
            (rel (+ r 1))))
        (check (c-kont-arena-live-blocks a) => 0)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (c-kont-arena-destroy a)
        (c-kont-model-destroy m)))))

(def stage14-spec-slice-amortization-test
  (test-suite "Stage XIV-1: Speculative Verification (w=4) x SRFI-226 Rolling Layer-Slice 0-ULP"
    (test-case "Apple Metal GQA, Hybrid-SSM & MLA-MoE sliced spec == unsliced spec (0-ULP)"
      (smp-exec-reset!)
      (%verify-spec-slice-parity! "metal" 'gqa)
      (%verify-spec-slice-parity! "metal" 'hybrid-ssm)
      (%verify-spec-slice-parity! "metal" 'mla-moe))
    (test-case "CPU SIMD GQA, Hybrid-SSM & MLA-MoE sliced spec == unsliced spec (0-ULP)"
      (%verify-spec-slice-parity! "cpu" 'gqa)
      (%verify-spec-slice-parity! "cpu" 'hybrid-ssm)
      (%verify-spec-slice-parity! "cpu" 'mla-moe)
      (smp-exec-shutdown!))))
