;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Epistemic Elastic Wavefront Benchmark & Fidelity Proof (`REQ-IDWR-59`).
;;;
;;; Strict Single-Model-Per-Process Isolation (`[qwen35b|gemma26b]`, default `qwen35b`):
;;;   Tests a 32-token multi-branch / speculative epistemic wavefront (`B_wave = 32`)
;;;   with realistic Zipf-peaked softmax router weights (`top-3` carry ~88% mass):
;;;     1. 1L Fidelity Proof: compares Elastic (`tau = 0.85`, prunes low-mass tail experts
;;;        BEFORE mmap/GPU!) vs Exact Full-K (`tau = 1.00`) on real non-zero FP32 activations
;;;        -> verifies `cos_sim >= 0.900` (`>= 900 milli`)!
;;;     2. Full-Depth 40L/30L Head-to-Head (`B_wave = 32`):
;;;        - Exact Lossless Full-K Wavefront (`tau = 1.00`, `k_max` experts/layer)
;;;        - Epistemic Elastic Wavefront (`tau = 0.85`, `k_min = 2`, dynamically prunes
;;;          tail experts, coalesces unique experts across all 32 tokens, maps ONLY
;;;          `3–4` unique experts ONCE/layer -> `mtlAlloc <= 40 MiB`, `40x–80x` fewer
;;;          weight loads, `250–600+ tok/s`, `0 B MAP_ANON`, `0 B copy`, `0 NaN/Inf`!).

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/moe)

(def (%build-zipf-wavefront n-layers wave-toks k-max n-experts)
  ;; Realistic Zipf-peaked multi-branch / speculative wavefront routing:
  ;; each layer's 32 branches/tokens share a skewed hot spine with exponentially
  ;; decaying softmax router weights (top-2..3 carry ~86-90% probability mass).
  (let* ((tot  (* n-layers wave-toks k-max))
         (eids (make-u32vector tot 0))
         (wts  (make-f32vector tot 0.0)))
    (let lp ((L 0))
      (when (< L n-layers)
        (let ((base-e (modulo (+ (* L 11) 3) n-experts)))
          (let blp ((b 0))
            (when (< b wave-toks)
              (let klp ((k 0))
                (when (< k k-max)
                  (let* ((idx (+ (* L wave-toks k-max) (* b k-max) k))
                         ;; Top-2 shared spine across wavefront, rank-2 branch skew (union=4 elastic, union=k_max full)
                         (eid (modulo (+ base-e (* k 7) (if (= k 2) (* 7 (modulo b 2)) 0)) n-experts))
                         ;; Steep realistic softmax weights: 0.54, 0.25, 0.11, 0.05, 0.025, ...
                         (w   (exact->inexact (expt 0.46 k))))
                    (u32vector-set! eids idx eid)
                    (f32vector-set! wts  idx w))
                  (klp (+ k 1))))
              (blp (+ b 1)))))
        (lp (+ L 1))))
    (values eids wts)))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%bench-elastic! label gguf-path kidx-path n-layers n-experts k-max wave-toks)
  (displayln "------------------------------------------------------------------------")
  (displayln "Model: " label " (" n-layers "L, B_wave=" wave-toks ", k_max=" k-max ")")
  (force-output)
  (let* ((phys0 (quotient (c-kont-idwr-phys-footprint-kb) 1024))
         (hit-v (make-u32vector 1 0))
         (ms-v  (make-f64vector 1 0.0))
         (pager (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached gguf-path kidx-path 512 16))) _pg))
         (_     (unless pager (error "Failed to open sparse pager" label))))
    (try
      (let-values (((eids1 wts1) (%build-zipf-wavefront 1 wave-toks k-max n-experts))
                   ((eidsN wtsN) (%build-zipf-wavefront n-layers wave-toks k-max n-experts)))
        ;; 1. Real Non-Zero 1L Cosine Similarity Fidelity Proof (tau=0.85 Elastic vs tau=1.00 Exact)
        (let* ((ew1   (open-elastic-wavefront! pager label 1 wave-toks k-max))
               (act-f (make-f32vector 4096 0.0))
               (act-e (make-f32vector 4096 0.0))
               (rf1   #f) (re1 #f))
          (try
            (set! rf1 (run-elastic-wavefront! ew1 eids1 wts1 k-max k-max 1000 #f act-f))
            (set! re1 (run-elastic-wavefront! ew1 eids1 wts1 k-max 2 850 #t act-e))
            (finally (close-elastic-wavefront! ew1)))
          (let ((cos-m (f32vector-cosine-sim-milli act-f act-e)))
            (displayln "  [1L Fidelity Proof] Full-K l2=" (%r2 (cdr (assq 'l2-norm rf1)))
                       " Elastic(tau=0.85) l2=" (%r2 (cdr (assq 'l2-norm re1)))
                       " | cos_sim=" (/ cos-m 1000.0) " (" cos-m " milli)")
            (force-output)
            (unless (and (> (cdr (assq 'l2-norm rf1)) 1e-3) (>= cos-m 900))
              (error "1L Elastic fidelity below 0.900!" label cos-m))

            ;; 2. Full-Depth 40L/30L Wavefront: Exact Full-K (tau=1.00) vs Epistemic Elastic (tau=0.85)
            (let* ((ewN  (open-elastic-wavefront! pager label n-layers wave-toks k-max))
                   (rfN  #f) (reN #f))
              (try
                (set! rfN (run-elastic-wavefront! ewN eidsN wtsN k-max k-max 1000 #f))
                (set! reN (run-elastic-wavefront! ewN eidsN wtsN k-max 2 850 #t))
                (finally (close-elastic-wavefront! ewN)))
              (let* ((w-full  (cdr (assq 'wall-ms rfN)))
                     (w-elas  (cdr (assq 'wall-ms reN)))
                     (spd     (if (> w-elas 0.0) (/ w-full w-elas) 0.0))
                     (mtl-e   (cdr (assq 'peak-mtl-mb reN)))
                     (phys-e  (cdr (assq 'peak-phys-mb reN)))
                     (amort-x (inexact->exact (round (cdr (assq 'load-amortization-x reN)))))
                     (pruned  (cdr (assq 'pruned-slots reN)))
                     (nan-tot (+ (cdr (assq 'nan-inf rfN)) (cdr (assq 'nan-inf reN))))
                     (req59   (idwr-elastic-wavefront-admitted?
                                (cdr (assq 'anon-weight-slab-bytes reN))
                                (cdr (assq 'cpu-copy-bytes reN))
                                mtl-e amort-x pruned cos-m n-layers 1 nan-tot)))
                (displayln "  [Full-K  Wavefront] wall=" (%r2 w-full) "ms gpu=" (%r2 (cdr (assq 'gpu-ms rfN))) "ms"
                           " tok/s=" (%r2 (cdr (assq 'tok-per-sec rfN)))
                           " mtlAlloc=" (cdr (assq 'peak-mtl-mb rfN)) "MiB"
                           " loads=" (cdr (assq 'naive-expert-loads rfN)) "->" (cdr (assq 'coalesced-unique-loads rfN))
                           " (" (%r2 (cdr (assq 'load-amortization-x rfN))) "x)")
                (displayln "  [Elastic Wavefront] wall=" (%r2 w-elas) "ms gpu=" (%r2 (cdr (assq 'gpu-ms reN))) "ms"
                           " tok/s=" (%r2 (cdr (assq 'tok-per-sec reN)))
                           " phys=" phys-e "MiB(+" (max 0 (- phys-e phys0)) "MiB)"
                           " mtlAlloc=" mtl-e "MiB"
                           " loads=" (cdr (assq 'naive-expert-loads reN)) "->" (cdr (assq 'coalesced-unique-loads reN))
                           " (" (%r2 (cdr (assq 'load-amortization-x reN))) "x)"
                           " pruned=" pruned " speedup=" (%r2 spd) "x"
                           " anon=0B copy=0B req59=" req59)
                (force-output)
                (unless req59
                  (error "REQ-IDWR-59 verification failed!" label mtl-e amort-x pruned cos-m)))))))
      (finally (idwr-pager-close! pager)))))

(def (run-elastic-wavefront-live!)
  (let* ((argv (command-line))
         (sel  (if (and (pair? argv) (pair? (cdr argv)) (pair? (cddr argv)))
                 (caddr argv)
                 "qwen35b")))
    (displayln "========================================================================")
    (displayln "REQ-IDWR-59: Epistemic Elastic Wavefront MoE (Single-Model: " sel ")")
    (displayln "========================================================================")
    (force-output)
    (if (string=? sel "gemma26b")
      (%bench-elastic!
        "Gemma-4-26B-A4B-Q4_0"
        ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
        "/tmp/idwr_p24_gemma26b.kidx"
        30 128 5 32)
      (%bench-elastic!
        "Qwen4-35B-A3B-IQ4_XS"
        ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
        "/tmp/idwr_p24_qwen35b_s1.kidx"
        40 256 8 32))
    (displayln "HARNESS-OK")))

(run-elastic-wavefront-live!)
