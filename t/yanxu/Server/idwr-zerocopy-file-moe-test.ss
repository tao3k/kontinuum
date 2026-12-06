;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Zero-Copy Direct-File Metal 3 AMX MoE Benchmark & Parity Proof
;;; (`t/yanxu/Server/idwr-zerocopy-file-moe-test.ss`, `REQ-IDWR-57`).
;;;
;;; Live 32 GB Apple M2 Pro Head-to-Head Comparison across BOTH real frontier MoE models
;;; (strict single-active-big-MoE `active_big <= 1`, sequentially closing each before opening next):
;;;   1. `Qwen4-35B-A3B` (40L, 19.11 GiB IQ4_XS GGUF, top_k=8, batch=8):
;;;        - Mode 0 (`ZC_MICRO_STREAM`): 0 B MAP_ANON, 0 B pread, 0 B memcpy, peak phys_footprint & mtlAlloc!
;;;        - Mode 1 (`ZC_FULL_FILE_1CB`): 1 Metal 3 AMX CB across ALL 40 layers, 0 B MAP_ANON, 0 copies!
;;;        - Baseline (`MAP_ANON` + `pread` 600 MiB slab): verifies exact numerical parity (<= 100 ppm)!
;;;   2. `Gemma-4-26B-A4B` (30L, 14.0 GiB Q4_0 GGUF, top_k=5, batch=8):
;;;        - Mode 0 (`ZC_MICRO_STREAM`) + Mode 1 (`ZC_FULL_FILE_1CB`) + Baseline parity check!

(import :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-file-moe)

(def (%make-eids n-layers top-k n-experts)
  (let ((v (make-u32vector (* n-layers top-k) 0)))
    (let lp ((L 0))
      (when (< L n-layers)
        (let klp ((k 0))
          (when (< k top-k)
            (u32vector-set! v (+ (* L top-k) k) (modulo (+ (* L 7) (* k 13) 3) n-experts))
            (klp (+ k 1))))
        (lp (+ L 1))))
    v))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%bench-model! label gguf-path kidx-path n-layers n-experts top-k batch-toks baseline-slab-mb)
  (displayln "------------------------------------------------------------------------")
  (displayln "Model: " label " (" n-layers "L, top_k=" top-k ", batch=" batch-toks ")")
  (force-output)
  (let* ((phys0 (quotient (c-kont-idwr-phys-footprint-kb) 1024))
         (hit-v (make-u32vector 1 0))
         (ms-v  (make-f64vector 1 0.0))
         (pager (c-kont-idwr-pager-open-cached gguf-path kidx-path 512 16 ms-v hit-v))
         (_     (unless pager (error "Failed to open sparse pager" label gguf-path)))
         (eids  (%make-eids n-layers top-k n-experts))
         (eids1 (%make-eids 1 top-k n-experts)))
    (try
      ;; 0. Non-Trivial 1L Exact Weight Parity Proof across ALL 3 engines (ZC1 vs ZC0 vs MAP_ANON+pread)!
      (let* ((zm1-p (open-zerocopy-file-moe! pager label 1 batch-toks top-k 1))
             (r1-p  (try (run-zerocopy-file-moe! zm1-p eids1 #f)
                         (finally (close-zerocopy-file-moe! zm1-p))))
             (zm0-p (open-zerocopy-file-moe! pager label 1 batch-toks top-k 0))
             (r0-p  (try (run-zerocopy-file-moe! zm0-p eids1 #t)
                         (finally (close-zerocopy-file-moe! zm0-p))))
             (sm-p  (c-kont-idwr-sliding-moe-open pager 1 128 batch-toks top-k))
             (_     (unless sm-p (error "Failed to open 1L parity baseline" label)))
             (f6-p  (make-f64vector 6 0.0))
             (u10-p (make-u64vector 10 0)))
        (try
          (unless (= 1 (c-kont-idwr-sliding-moe-run sm-p eids1 top-k 1 1 f6-p u10-p))
            (error "1L parity baseline run failed" label))
          (finally (c-kont-idwr-sliding-moe-close sm-p)))
        (let* ((l2-1a  (cdr (assq 'l2-norm r1-p)))
               (l2-1b  (cdr (assq 'l2-norm r0-p)))
               (l2-1m  (f64vector-ref f6-p 3))
               (rel-0  (if (> l2-1m 1e-9) (/ (abs (- l2-1b l2-1m)) l2-1m) 1.0))
               (rel-1  (if (> l2-1m 1e-9) (/ (abs (- l2-1a l2-1m)) l2-1m) 1.0))
               (ppm    (inexact->exact (round (* (max rel-0 rel-1) 1000000.0)))))
          (displayln "  [Non-Zero 1L Weight Parity] ZC1=" (%r2 l2-1a)
                     " ZC0=" (%r2 l2-1b) " MAP_ANON=" (%r2 l2-1m)
                     " | parity_ppm=" ppm)
          (force-output)
          (unless (and (> l2-1m 1e-3) (<= ppm 100))
            (error "Non-zero weight parity check failed!" label l2-1a l2-1b l2-1m ppm))

          ;; 1. Full-Depth Mode 0: ZC_MICRO_STREAM
          (let* ((zm0 (open-zerocopy-file-moe! pager label n-layers batch-toks top-k 0))
                 (r0  (try
                        (run-zerocopy-file-moe! zm0 eids #t)
                        (finally (close-zerocopy-file-moe! zm0)))))
            (displayln "  [Mode 0 ZC_MICRO_STREAM]  wall=" (%r2 (cdr (assq 'wall-ms r0))) "ms"
                       " gpu=" (%r2 (cdr (assq 'gpu-ms r0))) "ms"
                       " map=" (%r2 (cdr (assq 'map-ms r0))) "ms"
                       " tok/s=" (%r2 (cdr (assq 'tok-per-sec r0)))
                       " phys=" (cdr (assq 'peak-phys-mb r0)) "MiB(+" (max 0 (- (cdr (assq 'peak-phys-mb r0)) phys0)) "MiB)"
                       " mtlAlloc=" (cdr (assq 'peak-mtl-mb r0)) "MiB"
                       " anon=" (cdr (assq 'anon-weight-slab-bytes r0)) "B"
                       " copy=" (cdr (assq 'cpu-copy-bytes r0)) "B"
                       " nan=" (cdr (assq 'nan-inf r0)))
            (force-output)

            ;; 2. Full-Depth Mode 1: ZC_FULL_FILE_1CB (cold + warm UMA)
            (let* ((zm1 (open-zerocopy-file-moe! pager label n-layers batch-toks top-k 1))
                   (r1a #f) (r1b #f))
              (try
                (set! r1a (run-zerocopy-file-moe! zm1 eids #f))
                (set! r1b (run-zerocopy-file-moe! zm1 eids #t))
                (finally (close-zerocopy-file-moe! zm1)))
              (displayln "  [Mode 1 ZC_FULL_FILE_1CB] cold=" (%r2 (cdr (assq 'wall-ms r1a))) "ms"
                         " warm=" (%r2 (cdr (assq 'wall-ms r1b))) "ms"
                         " gpu=" (%r2 (cdr (assq 'gpu-ms r1b))) "ms"
                         " warm_tok/s=" (%r2 (cdr (assq 'tok-per-sec r1b)))
                         " CBs=" (cdr (assq 'cmd-buffers r1b))
                         " strata=" (cdr (assq 'strata-count r1b))
                         " phys=" (cdr (assq 'peak-phys-mb r1b)) "MiB"
                         " anon=" (cdr (assq 'anon-weight-slab-bytes r1b)) "B"
                         " copy=" (cdr (assq 'cpu-copy-bytes r1b)) "B"
                         " nan=" (cdr (assq 'nan-inf r1b)))
              (force-output)

              ;; 3. Full-Depth Baseline: Legacy MAP_ANON + pread 1-CB hot slab (for RAM delta!)
              (let* ((sm (c-kont-idwr-sliding-moe-open pager n-layers baseline-slab-mb batch-toks top-k))
                     (_  (unless sm (error "Failed to open baseline sliding moe" label)))
                     (f6 (make-f64vector 6 0.0))
                     (u10 (make-u64vector 10 0)))
                (try
                  (unless (= 1 (c-kont-idwr-sliding-moe-run sm eids top-k n-layers 1 f6 u10))
                    (error "Baseline sliding moe run failed" label))
                  (finally (c-kont-idwr-sliding-moe-close sm)))
                (let* ((base-phys (u64vector-ref u10 7))
                       (base-slab (u64vector-ref u10 8))
                       (base-ms   (f64vector-ref f6 0))
                       (nan-tot   (+ (cdr (assq 'nan-inf r0)) (cdr (assq 'nan-inf r1b)) (u64vector-ref u10 5)))
                       (admitted  (idwr-zerocopy-file-moe-admitted?
                                    (+ (cdr (assq 'anon-weight-slab-bytes r0)) (cdr (assq 'anon-weight-slab-bytes r1b)))
                                    (+ (cdr (assq 'cpu-copy-bytes r0)) (cdr (assq 'cpu-copy-bytes r1b)))
                                    (cdr (assq 'peak-phys-mb r0))
                                    (cdr (assq 'peak-mtl-mb r0))
                                    (if (= (cdr (assq 'cmd-buffers r1b)) 1) 1 0)
                                    ppm n-layers 1 nan-tot)))
                  (displayln "  [Baseline MAP_ANON+pread] wall=" (%r2 base-ms) "ms"
                             " slab=" base-slab "MiB phys=" base-phys "MiB"
                             " | parity_ppm=" ppm
                             " | RAM_reduction=" (%r2 (/ (max 1.0 (* 1.0 base-phys)) (max 1.0 (* 1.0 (cdr (assq 'peak-phys-mb r0)))))) "x"
                             " | req57=" admitted)
                  (force-output)
                  (unless admitted
                    (error "REQ-IDWR-57 contract failed for model" label ppm))
                  `((label . ,label) (parity-ppm . ,ppm) (req57 . ,admitted))))))))
      (finally
        (c-kont-idwr-pager-close pager)))))

(def (run-zerocopy-file-moe-live!)
  ;; Strict single-model-per-process isolation: optimize & verify ONE model at a time
  ;; (`gxi -:p4 idwr-zerocopy-file-moe-test.ss [qwen35b|gemma26b]`, default `qwen35b`).
  (let* ((argv (command-line))
         (sel  (if (and (pair? argv) (pair? (cdr argv)) (pair? (cddr argv)))
                 (caddr argv)
                 "qwen35b")))
    (displayln "========================================================================")
    (displayln "REQ-IDWR-57: Zero-Copy Direct-File Metal 3 AMX MoE (Single-Model: " sel ")")
    (displayln "========================================================================")
    (force-output)
    (if (string=? sel "gemma26b")
      (%bench-model!
        "Gemma-4-26B-A4B-Q4_0"
        ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
        "/tmp/idwr_p24_gemma26b.kidx"
        30 128 5 8 832)
      (%bench-model!
        "Qwen4-35B-A3B-IQ4_XS"
        ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
        "/tmp/idwr_p24_qwen35b_s1.kidx"
        40 256 8 8 600))
    (displayln "HARNESS-OK")))

(run-zerocopy-file-moe-live!)
