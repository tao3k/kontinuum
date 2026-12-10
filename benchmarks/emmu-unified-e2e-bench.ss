;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Metal 3 + ARM64 I8MM End-to-End Token-In -> Token-Out
;;; Roofline Benchmark (`benchmarks/emmu-unified-e2e-bench.ss`, `ADR-0113`):
;;;   Proves Amdahl's Law annihilation across the COMPLETE stack:
;;;     16L x 128E Metal 3 11-Lever MoE Ring (4x4,096 tok, N=2 Banks)
;;;     + Causal Leaf-Tail Extraction (4,096 -> 32, 128x exact cut)
;;;     + ARM64 I8MM Active-Subspace Q6_K Sparse LM-Head (V=16,384 -> |U|=256, 64x cut)
;;;     + Async CPU||GPU Wave Overlap + Surgical CEGAR Margin Gate.

(import :tao3k/kontinuum/runtime/emmu-kv/convergence-zerospill-wave
        :tao3k/kontinuum/runtime/emmu-kv/unified-end-to-end-wave)

(export main)

(def (fmt2 x)
  (let* ((v (inexact->exact (round (* x 100.0))))
         (i (quotient v 100))
         (f (abs (remainder v 100))))
    (string-append (number->string i) "." (if (< f 10) "0" "") (number->string f))))

(def (fmt0 x)
  (number->string (inexact->exact (round x))))

(def (mk-e2e-bench-wave n-reqs seq-len hdim shared-len)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs 7))
         (seals (make-u64vector n-reqs #xFEED0113))
         (words (quotient (+ b-log 31) 32))
         (spine (make-u32vector words 0))
         (surp  (make-f32vector b-log 0.08)))
    (let loop-r ((r 0))
      (when (< r n-reqs)
        (let loop-t ((t 0))
          (when (< t seq-len)
            (let* ((idx (+ (* r seq-len) t))
                   (tid (if (< t shared-len) (+ 10 t) (+ 20000 (* r 512) t)))
                   (is-prot (or (< t 4) (= (modulo t 64) 0))))
              (u32vector-set! toks idx tid)
              (when is-prot
                (let ((w (arithmetic-shift idx -5))
                      (b (bitwise-and idx 31)))
                  (u32vector-set! spine w
                    (bitwise-ior (u32vector-ref spine w) (arithmetic-shift 1 b)))))
              (f32vector-set! surp idx (if is-prot 0.95 0.05))
              (let loop-d ((d 0))
                (when (< d hdim)
                  (f32vector-set! x (+ (* idx hdim) d)
                    (* 0.05 (sin (+ (* 0.11 tid) (* 0.05 d)))))
                  (loop-d (+ d 1)))))
            (loop-t (+ t 1))))
        (loop-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def (main)
  (let* ((n-layers 16) (n-experts 128) (hdim 512) (sffn 256) (shffn 128)
         (n-reqs 32) (seq-len 128) (b-log (* n-reqs seq-len))
         (vocab 16384) (n-waves 4)
         (pol-bb (make-convergence-zerospill-wave-policy
                  n-waves: n-waves n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                  n-hot-experts: 12 min-hot-floor: 8
                  min-pyramid-b-uniq: 512 conv-skip-tau-bps: 2500 conv-max-skip-streak: 2
                  ram-budget-mib: 640 min-headroom-mib: 1024))
         (pol-hd (make-unified-e2e-wave-policy
                  vocab-size: vocab hidden-dim: hdim max-reqs: n-reqs max-cands: 256
                  k-top: 4 margin-tau-milli: 250 audit-exact?: #f))
         (eng  (open-convergence-zerospill-wave-engine
                n-layers n-experts hdim sffn shffn b-log 4 pol-bb))
         (hctx (open-e2e-lmhead-ctx pol-hd))
         (cands (coalesce-active-subspace-union
                 (list (let loop ((i 0) (acc '()))
                         (if (= i 256) acc (loop (+ i 1) (cons (* i 59) acc)))))
                 vocab)))
    (dynamic-wind
      void
      (lambda ()
        (displayln "=== ADR-0113 Live M2 Pro End-to-End Token-In -> Token-Out Roofline (16L x 128E, H=512, F=256, V=16,384 Q6_K, 4x4,096 tok) ===")
        (migrate-cold-tail-online! eng pol-bb)
        (let-values (((x t d s sp sr) (mk-e2e-bench-wave n-reqs seq-len hdim 112)))
          ;; Warmup backbone + head
          (let* ((w0 (execute-convergence-zerospill-wave-ring! eng x t d s sp sr n-reqs seq-len 0 n-layers 7 100 pol-bb))
                 (y0 (cdr (assq 'y-out w0))))
            (project-e2e-leaf-tails-sparse! hctx y0 d cands n-reqs seq-len 7 pol-hd)

            ;; 1. Backbone-Only (ADR-0112 11-Lever Metal 3 MoE Ring)
            (let* ((bb (execute-convergence-zerospill-wave-ring! eng x t d s sp sr n-reqs seq-len 0 n-layers 7 200 pol-bb))
                   (bb-wall-w (/ (cdr (assq 'wall-ms bb)) n-waves))
                   (bb-gpu-w  (/ (cdr (assq 'total-gpu-ms bb)) n-waves))
                   (y-out     (cdr (assq 'y-out bb)))

                   ;; 2. Naive Amdahl Killer: Dense Full-Vocab Q6_K on ALL 4,096 tokens
                   (d-all (project-e2e-leaf-tails-dense-ref! hctx y-out b-log pol-hd))
                   (d-all-ms (cdr (assq 'lmhead-ms d-all)))
                   (e2e-naive-w (+ bb-wall-w d-all-ms))

                   ;; 3. Leaf-Tail Only + Dense Full-Vocab Q6_K (32 leaf tails, V=16,384)
                   (d-leaf (project-e2e-leaf-tails-dense-ref! hctx y-out n-reqs pol-hd))
                   (d-leaf-ms (cdr (assq 'lmhead-ms d-leaf)))
                   (e2e-dleaf-w (+ bb-wall-w d-leaf-ms))

                   ;; 4. ADR-0113 Leaf-Tail + Active-Subspace Q6_K Sparse LM-Head (32 tails, |U|=256)
                   (s-leaf (project-e2e-leaf-tails-sparse! hctx y-out d cands n-reqs seq-len 7 pol-hd))
                   (s-leaf-ms (cdr (assq 'lmhead-ms s-leaf)))
                   (e2e-ser-w (+ bb-wall-w s-leaf-ms))

                   ;; 5. ADR-0113 Full Overlapped E2E (Metal 3 MoE Ring || ARM64 I8MM Sparse LM-Head)
                   (ov (execute-unified-e2e-overlapped!
                        hctx
                        (lambda ()
                          (execute-convergence-zerospill-wave-ring! eng x t d s sp sr n-reqs seq-len 0 n-layers 7 300 pol-bb))
                        y-out d cands n-reqs seq-len 7 pol-hd))
                   (ov-bb (cdr (assq 'backbone ov)))
                   (ov-h  (cdr (assq 'head ov)))
                   (ov-bb-w (/ (cdr (assq 'wall-ms ov-bb)) n-waves))
                   (ov-lm-w (cdr (assq 'lmhead-ms ov-h)))
                   (ov-wall-w (max ov-bb-w ov-lm-w))
                   (tps-naive (/ (* b-log 1000.0) e2e-naive-w))
                   (tps-dleaf (/ (* b-log 1000.0) e2e-dleaf-w))
                   (tps-ser   (/ (* b-log 1000.0) e2e-ser-w))
                   (tps-ov    (/ (* b-log 1000.0) ov-wall-w)))
              (displayln "1_Backbone_Only_ADR0112        | Wall/w=" (fmt2 bb-wall-w) "ms GPU/w=" (fmt2 bb-gpu-w) "ms | 16L=" (fmt0 (/ (* b-log 1000.0) bb-wall-w)) " tok/s")
              (displayln "2_E2E_Naive_DenseAll4096_Q6K   | LMH=" (fmt2 d-all-ms) "ms E2E/w=" (fmt2 e2e-naive-w) "ms | 16L=" (fmt0 tps-naive) " tok/s (Amdahl killer!)")
              (displayln "3_E2E_DenseLeaf32_Q6K          | LMH=" (fmt2 d-leaf-ms) "ms E2E/w=" (fmt2 e2e-dleaf-w) "ms | 16L=" (fmt0 tps-dleaf) " tok/s (" (fmt2 (/ d-all-ms d-leaf-ms)) "x LMH cut)")
              (displayln "4_E2E_ADR0113_SparseLeaf_Ser   | LMH=" (fmt2 s-leaf-ms) "ms E2E/w=" (fmt2 e2e-ser-w) "ms | 16L=" (fmt0 tps-ser) " tok/s (" (fmt0 (/ d-all-ms s-leaf-ms)) "x LMH cut! bwCut=" (fmt2 (cdr (assq 'bw-cut-x s-leaf))) "x)")
              (displayln "5_E2E_ADR0113_Overlapped_LIVE  | LMH=" (fmt2 (cdr (assq 'lmhead-ms ov-h))) "ms (HIDDEN!) E2E/w=" (fmt2 ov-wall-w) "ms | 16L=" (fmt0 tps-ov) " tok/s (40L_eq=" (fmt0 (* tps-ov (/ 16.0 40.0))) ") | E2E_Speedup=" (fmt2 (/ e2e-naive-w ov-wall-w)) "x | dirty=" (cdr (assq 'dirty-count ov-h)) " clean=" (cdr (assq 'clean-count ov-h)) " nan=" (cdr (assq 'nan-count ov-h))))))
        (displayln "UNIFIED_E2E_WAVE_BENCH_OK"))
      (lambda ()
        (close-e2e-lmhead-ctx! hctx)
        (close-convergence-zerospill-wave-engine! eng)))))
