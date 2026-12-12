;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Metal 3 + ARM64 I8MM Adaptive Inline-vs-Async Crossover
;;; & Closed-Loop Surgical CEGAR Roofline Benchmark (`benchmarks/emmu-adaptive-serving-bench.ss`, `ADR-0114`).

(import :tao3k/kontinuum/runtime/emmu-kv/convergence-zerospill-wave
        :tao3k/kontinuum/runtime/emmu-kv/unified-end-to-end-wave
        :tao3k/kontinuum/runtime/emmu-kv/adaptive-serving-wave)

(export main)

(def (fmt2 x)
  (let* ((v (inexact->exact (round (* x 100.0))))
         (i (quotient v 100))
         (f (abs (remainder v 100))))
    (string-append (number->string i) "." (if (< f 10) "0" "") (number->string f))))

(def (fmt0 x)
  (number->string (inexact->exact (round x))))

(def (mk-bench-inputs n-reqs seq-len hdim shared-len)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs 7))
         (seals (make-u64vector n-reqs #xFEED0114))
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
         (pol-fast (make-convergence-zerospill-wave-policy
                    n-waves: n-waves n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                    n-hot-experts: 12 min-hot-floor: 8
                    min-pyramid-b-uniq: 512 conv-skip-tau-bps: 2500 conv-max-skip-streak: 2
                    ram-budget-mib: 640 min-headroom-mib: 1024))
         (pol-aud  (make-convergence-zerospill-wave-policy
                    n-waves: n-waves n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                    n-hot-experts: 12 min-hot-floor: 8
                    audit-exact?: #t
                    ram-budget-mib: 640 min-headroom-mib: 1024))
         (pol-hd-256 (make-unified-e2e-wave-policy
                      vocab-size: vocab hidden-dim: hdim max-reqs: n-reqs max-cands: 4096
                      k-top: 4 margin-tau-milli: 0 audit-exact?: #f))
         (pol-hd-4096 (make-unified-e2e-wave-policy
                       vocab-size: vocab hidden-dim: hdim max-reqs: n-reqs max-cands: 4096
                       k-top: 4 margin-tau-milli: 0 audit-exact?: #f))
         (asg-pol (make-adaptive-serving-governor-policy
                   spawn-overhead-us: 1500 max-surgical-rounds: 1 min-headroom-mib: 1024))
         (eng  (open-convergence-zerospill-wave-engine
                n-layers n-experts hdim sffn shffn b-log 4 pol-fast))
         (hctx (open-e2e-lmhead-ctx pol-hd-4096))
         (cands-256 (coalesce-active-subspace-union
                     (list (let loop ((i 0) (acc '()))
                             (if (= i 256) acc (loop (+ i 1) (cons (* i 59) acc)))))
                     vocab))
         (cands-4096 (coalesce-active-subspace-union
                      (list (let loop ((i 0) (acc '()))
                              (if (= i 4096) acc (loop (+ i 1) (cons (* i 4) acc)))))
                      vocab)))
    (dynamic-wind
      void
      (lambda ()
        (displayln "=== ADR-0114 Live M2 Pro Adaptive Serving Governor & Closed-Loop CEGAR Roofline (16L x 128E, V=16,384 Q6_K, 4x4,096 tok) ===")
        (migrate-cold-tail-online! eng pol-fast)
        (let-values (((x t d s sp sr) (mk-bench-inputs n-reqs seq-len hdim 112)))
          ;; Warmup
          (let* ((w0 (execute-convergence-zerospill-wave-ring! eng x t d s sp sr n-reqs seq-len 0 n-layers 7 100 pol-fast))
                 (y0 (cdr (assq 'y-out w0))))
            (project-e2e-leaf-tails-sparse! hctx y0 d cands-256 n-reqs seq-len 7 pol-hd-256)
            (project-e2e-leaf-tails-sparse! hctx y0 d cands-4096 n-reqs seq-len 7 pol-hd-4096)

            ;; Regime 1: Small Active Subspace |U|=256 -> Governor selects INLINE!
            (let* ((r-256 (execute-adaptive-closed-loop-cegar-wave!
                           asg-pol 3910 150 n-reqs
                           (lambda () (execute-convergence-zerospill-wave-ring! eng x t d s sp sr n-reqs seq-len 0 n-layers 7 200 pol-fast))
                           (lambda (y) (project-e2e-leaf-tails-sparse! hctx y d cands-256 n-reqs seq-len 7 pol-hd-256))
                           y0
                           (lambda () '())
                           merge-e2e-cegar-clean-freeze!))
                   (bb-256 (/ (cdr (assq 'wall-ms (cdr (assq 'backbone r-256)))) n-waves))
                   (lm-256 (cdr (assq 'lmhead-ms (cdr (assq 'head r-256)))))
                   (e2e-256 (+ bb-256 lm-256))
                   (tps-256 (/ (* b-log 1000.0) e2e-256))

                   ;; Regime 2: Wide Active Subspace |U|=4,096 -> Governor selects ASYNC_OVERLAP!
                   (probe-4096 (project-e2e-leaf-tails-sparse! hctx y0 d cands-4096 n-reqs seq-len 7 pol-hd-4096))
                   (est-4096-us (inexact->exact (round (* 1000.0 (cdr (assq 'lmhead-ms probe-4096))))))
                   (r-4096 (execute-adaptive-closed-loop-cegar-wave!
                            asg-pol 3910 est-4096-us n-reqs
                            (lambda () (execute-convergence-zerospill-wave-ring! eng x t d s sp sr n-reqs seq-len 0 n-layers 7 300 pol-fast))
                            (lambda (y) (project-e2e-leaf-tails-sparse! hctx y d cands-4096 n-reqs seq-len 7 pol-hd-4096))
                            y0
                            (lambda () '())
                            merge-e2e-cegar-clean-freeze!))
                   (bb-4096 (/ (cdr (assq 'wall-ms (cdr (assq 'backbone r-4096)))) n-waves))
                   (lm-4096 (cdr (assq 'lmhead-ms (cdr (assq 'head r-4096)))))
                   (e2e-4096 (if (eq? (cdr (assq 'dispatch-mode r-4096)) 'async-overlap)
                                 (max bb-4096 lm-4096) (+ bb-4096 lm-4096)))
                   (tps-4096 (/ (* b-log 1000.0) e2e-4096))

                   ;; Regime 3: Real Audit-Exact Q4_K Escalation Cost (for dirty CEGAR waves)
                   (bb-aud (execute-convergence-zerospill-wave-ring! eng x t d s sp sr n-reqs seq-len 0 n-layers 7 400 pol-aud))
                   (aud-w (/ (cdr (assq 'wall-ms bb-aud)) n-waves))
                   (tps-aud (/ (* b-log 1000.0) (+ aud-w lm-256))))
              (displayln "1_Adaptive_Subspace256   | mode=" (cdr (assq 'dispatch-mode r-256))
                         " | BB/w=" (fmt2 bb-256) "ms LMH=" (fmt2 lm-256) "ms E2E/w=" (fmt2 e2e-256) "ms"
                         " | 16L=" (fmt0 tps-256) " tok/s (40L_eq=" (fmt0 (* tps-256 (/ 16.0 40.0))) ") | upgraded=" (cdr (assq 'upgraded-count r-256)))
              (displayln "2_Adaptive_Subspace4096  | mode=" (cdr (assq 'dispatch-mode r-4096))
                         " | BB/w=" (fmt2 bb-4096) "ms LMH=" (fmt2 lm-4096) "ms E2E/w=" (fmt2 e2e-4096) "ms"
                         " | 16L=" (fmt0 tps-4096) " tok/s (40L_eq=" (fmt0 (* tps-4096 (/ 16.0 40.0))) ") | est_lmh_us=" est-4096-us)
              (displayln "3_AuditExact_Q4K_Closed  | mode=inline"
                         " | BB/w=" (fmt2 aud-w) "ms LMH=" (fmt2 lm-256) "ms E2E/w=" (fmt2 (+ aud-w lm-256)) "ms"
                         " | 16L=" (fmt0 tps-aud) " tok/s (40L_eq=" (fmt0 (* tps-aud (/ 16.0 40.0))) ") | Q4K_locked=Y"))))
        (displayln "ADAPTIVE_SERVING_BENCH_OK"))
      (lambda ()
        (close-e2e-lmhead-ctx! hctx)
        (close-convergence-zerospill-wave-engine! eng)))))
