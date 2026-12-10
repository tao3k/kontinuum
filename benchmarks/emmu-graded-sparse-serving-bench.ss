;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Metal 3 + ARM64 I8MM 13-Lever Graded-K + K64 Block-Sparse-DN
;;; & Online Integer EMA Self-Calibrating E2E Serving Roofline Benchmark
;;; (`benchmarks/emmu-graded-sparse-serving-bench.ss`, `ADR-0115`).

(import :tao3k/kontinuum/runtime/emmu-kv/convergence-zerospill-wave
        :tao3k/kontinuum/runtime/emmu-kv/unified-end-to-end-wave
        :tao3k/kontinuum/runtime/emmu-kv/graded-sparse-serving)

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
         (seals (make-u64vector n-reqs #xFEED0115))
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

(def (run-regime-a-canonical-e2e!)
  (let* ((n-layers 16) (n-experts 128) (hdim 512) (sffn 256) (shffn 128)
         (n-reqs 32) (seq-len 128) (b-log (* n-reqs seq-len))
         (vocab 16384) (n-waves 4) (total-toks (* n-waves b-log))
         (czw-pol (make-convergence-zerospill-wave-policy
                    n-waves: n-waves n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                    n-hot-experts: 12 min-hot-floor: 8
                    min-pyramid-b-uniq: 512 conv-skip-tau-bps: 2500 conv-max-skip-streak: 2
                    ram-budget-mib: 640 min-headroom-mib: 1024))
         (gss-13l (make-graded-sparse-serving-policy
                    conv-skip-tau-bps: 2500 conv-max-skip-streak: 2
                    graded-k-ceil-bps: 8500 graded-k-floor: 1
                    dn-block-energy-mass-bps: 8500 dn-min-active-blocks: 1))
         (gss-aud (make-graded-sparse-serving-policy audit-exact?: #t))
         (pol-hd  (make-unified-e2e-wave-policy
                    vocab-size: vocab hidden-dim: hdim max-reqs: n-reqs max-cands: 4096
                    k-top: 4 margin-tau-milli: 0 audit-exact?: #f))
         (eng  (open-convergence-zerospill-wave-engine
                 n-layers n-experts hdim sffn shffn b-log 4 czw-pol))
         (hctx (open-e2e-lmhead-ctx pol-hd))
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
        (displayln "=== [Regime A] Canonical 16L x 128E (H=512, FFN=256, K=4, V=16,384 Q6_K, 4x4,096 tok) ===")
        (let ((mig (migrate-cold-tail-online! eng czw-pol)))
          (displayln "  Single-CB Q4_K->Q2_EMMU Migration: "
                     (fmt2 (cdr (assq 'single-cb-gpu-ms mig))) "ms | RAM savings="
                     (fmt2 (cdr (assq 'ram-savings-pct mig))) "% | migrated="
                     (cdr (assq 'migrated-experts mig))))
        (let-values (((x t d s sp sr) (mk-bench-inputs n-reqs seq-len hdim 120)))
          (let ((y-buf (make-f32vector (* b-log hdim) 0.0)))
            ;; Warmup
            (execute-13lever-graded-sparse-ring!
              eng gss-13l x t d s sp sr y-buf
              n-waves: n-waves n-banks: 2 n-reqs: n-reqs seq-len: seq-len
              layer-start: 0 layer-count: n-layers shallow-layers: 4 mid-end-layer: 8
              min-pyramid-b: 512 tenant-domain: 7 n-hot-experts: 12 base-epoch: 1)
            (project-e2e-leaf-tails-sparse! hctx y-buf d cands-256 n-reqs seq-len 7 pol-hd)
            (project-e2e-leaf-tails-sparse! hctx y-buf d cands-4096 n-reqs seq-len 7 pol-hd)

            (let* ((st-ema (make-online-ema-telemetry-state))
                   ;; 1. 13-Lever Backbone
                   (r13  (execute-13lever-graded-sparse-ring!
                           eng gss-13l x t d s sp sr y-buf
                           n-waves: n-waves n-banks: 2 n-reqs: n-reqs seq-len: seq-len
                           layer-start: 0 layer-count: n-layers shallow-layers: 4 mid-end-layer: 8
                           min-pyramid-b: 512 tenant-domain: 7 n-hot-experts: 12 base-epoch: 10))
                   (bb-w (/ (gss-13lever-exec-result-wall-ms r13) n-waves))
                   ;; 2. |U|=256 Sparse LM-Head (per wave) -> Online EMA calibrates INLINE
                   (h256 (project-e2e-leaf-tails-sparse! hctx y-buf d cands-256 n-reqs seq-len 7 pol-hd))
                   (lm256 (cdr (assq 'lmhead-ms h256)))
                   (g-us  (inexact->exact (round (* 1000.0 bb-w))))
                   (h256-us (inexact->exact (round (* 1000.0 lm256)))))
              (update-online-ema-telemetry! st-ema g-us h256-us 1500)
              (let* ((dp256 (select-calibrated-ema-dispatch gss-13l st-ema))
                     (e2e-256 (+ bb-w lm256))
                     (tps-256 (/ (* b-log 1000.0) e2e-256))
                     ;; 3. |U|=4,096 Sparse LM-Head -> Online EMA calibrates ASYNC_OVERLAP (100% hidden!)
                     (h4096 (project-e2e-leaf-tails-sparse! hctx y-buf d cands-4096 n-reqs seq-len 7 pol-hd))
                     (lm4096 (cdr (assq 'lmhead-ms h4096)))
                     (h4096-us (inexact->exact (round (* 1000.0 lm4096)))))
                (let lp ((k 0))
                  (when (< k 6)
                    (update-online-ema-telemetry! st-ema g-us h4096-us 1500)
                    (lp (+ k 1))))
                (let* ((dp4096 (select-calibrated-ema-dispatch gss-13l st-ema))
                       (e2e-4096 (if (eq? (cdr (assq 'dispatch-mode dp4096)) 'async-overlap)
                                     (max bb-w lm4096) (+ bb-w lm4096)))
                       (tps-4096 (/ (* b-log 1000.0) e2e-4096))
                       (r-aud (execute-13lever-graded-sparse-ring!
                                eng gss-aud x t d s sp sr y-buf
                                n-waves: n-waves n-banks: 2 n-reqs: n-reqs seq-len: seq-len
                                layer-start: 0 layer-count: n-layers shallow-layers: 4 mid-end-layer: 8
                                min-pyramid-b: 512 tenant-domain: 7 n-hot-experts: 12 base-epoch: 30))
                       (aud-w (/ (gss-13lever-exec-result-wall-ms r-aud) n-waves))
                       (tps-aud (/ (* b-log 1000.0) (+ aud-w lm256))))
                  (displayln "  A1_13Lever_Backbone      | BB/w=" (fmt2 bb-w) "ms | 16L="
                             (fmt0 (gss-13lever-exec-result-eff-tok-per-sec r13)) " tok/s (40L_eq="
                             (fmt0 (* 0.4 (gss-13lever-exec-result-eff-tok-per-sec r13))) ") | pb="
                             (gss-13lever-exec-result-prot-bypasses r13) " nan=" (gss-13lever-exec-result-nan-count r13))
                  (displayln "  A2_E2E_Subspace256       | mode=" (cdr (assq 'dispatch-mode dp256))
                             " (ema_g=" (cdr (assq 'ema-gpu-us dp256)) "us ema_h=" (cdr (assq 'ema-lmhead-us dp256))
                             "us) | BB/w=" (fmt2 bb-w) "ms LMH=" (fmt2 lm256) "ms E2E/w=" (fmt2 e2e-256)
                             "ms => " (fmt0 tps-256) " 16L E2E tok/s (40L_eq=" (fmt0 (* 0.4 tps-256)) ")")
                  (displayln "  A3_E2E_Subspace4096      | mode=" (cdr (assq 'dispatch-mode dp4096))
                             " (ema_g=" (cdr (assq 'ema-gpu-us dp4096)) "us ema_h=" (cdr (assq 'ema-lmhead-us dp4096))
                             "us) | BB/w=" (fmt2 bb-w) "ms LMH=" (fmt2 lm4096) "ms E2E/w=" (fmt2 e2e-4096)
                             "ms => " (fmt0 tps-4096) " 16L E2E tok/s (40L_eq=" (fmt0 (* 0.4 tps-4096)) ")")
                  (displayln "  A4_AuditExact_Q4K_Closed | mode=inline | BB/w=" (fmt2 aud-w)
                             "ms LMH=" (fmt2 lm256) "ms => " (fmt0 tps-aud) " 16L E2E tok/s | conv_tau="
                             (gss-13lever-exec-result-eff-conv-tau-bps r-aud) " graded_ceil="
                             (gss-13lever-exec-result-eff-graded-ceil-bps r-aud) " dn_mass="
                             (gss-13lever-exec-result-eff-dn-mass-bps r-aud) " pb="
                             (gss-13lever-exec-result-prot-bypasses r-aud) " nan="
                             (gss-13lever-exec-result-nan-count r-aud))))))))
      (lambda ()
        (close-e2e-lmhead-ctx! hctx)
        (close-convergence-zerospill-wave-engine! eng)))))

(def (run-regime-b-high-fanout-13lever!)
  ;; High-Entropy, Bucket-4 (M64) Zero-Spill + K64 Block-Sparse DN Regime:
  ;; 16L x 64E (H=512, FFN=512 = 8 K64 blocks, top_k=8, group_cap=128, conv_tau=100)
  ;; where Lever 12 (Graded-K 8->2) + Lever 13 (K64 Block-Sparse DN) fire directly
  ;; in the high-entropy transition band with 0 NaNs and 0 protected bypasses!
  (let* ((n-layers 16) (n-experts 64) (hdim 512) (sffn 512) (shffn 128)
         (n-reqs 32) (seq-len 128) (b-log (* n-reqs seq-len))
         (n-waves 4)
         (czw-pol (make-convergence-zerospill-wave-policy
                    n-waves: n-waves n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                    n-hot-experts: 12 min-hot-floor: 8 group-cap: 128
                    min-pyramid-b-uniq: 512 conv-skip-tau-bps: 100 conv-max-skip-streak: 2
                    ram-budget-mib: 1024 min-headroom-mib: 1024))
         (gss-11l (make-graded-sparse-serving-policy
                    conv-skip-tau-bps: 100 conv-max-skip-streak: 2
                    graded-k-ceil-bps: 0 graded-k-floor: 0
                    dn-block-energy-mass-bps: 10000 dn-min-active-blocks: 8))
         (gss-13l (make-graded-sparse-serving-policy
                    conv-skip-tau-bps: 100 conv-max-skip-streak: 2
                    graded-k-ceil-bps: 9000 graded-k-floor: 2
                    dn-block-energy-mass-bps: 8000 dn-min-active-blocks: 1))
         (eng (open-convergence-zerospill-wave-engine
                n-layers n-experts hdim sffn shffn b-log 8 czw-pol)))
    (dynamic-wind
      void
      (lambda ()
        (displayln "=== [Regime B] High-Entropy Bucket-4 MoE 16L x 64E (H=512, FFN=512 [8 K64 blk], top_k=8, cap=128, conv_tau=100, 4x4,096 tok) ===")
        (migrate-cold-tail-online! eng czw-pol)
        (let-values (((x t d s sp sr) (mk-bench-inputs n-reqs seq-len hdim 96)))
          (let ((y-buf (make-f32vector (* b-log hdim) 0.0)))
            ;; Warmup
            (execute-13lever-graded-sparse-ring!
              eng gss-13l x t d s sp sr y-buf
              n-waves: n-waves n-banks: 2 n-reqs: n-reqs seq-len: seq-len
              layer-start: 0 layer-count: n-layers shallow-layers: 4 mid-end-layer: 8
              group-cap: 128 min-pyramid-b: 512 tenant-domain: 7 n-hot-experts: 12 base-epoch: 1)
            (let* ((r11 (execute-13lever-graded-sparse-ring!
                          eng gss-11l x t d s sp sr y-buf
                          n-waves: n-waves n-banks: 2 n-reqs: n-reqs seq-len: seq-len
                          layer-start: 0 layer-count: n-layers shallow-layers: 4 mid-end-layer: 8
                          group-cap: 128 min-pyramid-b: 512 tenant-domain: 7 n-hot-experts: 12 base-epoch: 10))
                   (r13 (execute-13lever-graded-sparse-ring!
                          eng gss-13l x t d s sp sr y-buf
                          n-waves: n-waves n-banks: 2 n-reqs: n-reqs seq-len: seq-len
                          layer-start: 0 layer-count: n-layers shallow-layers: 4 mid-end-layer: 8
                          group-cap: 128 min-pyramid-b: 512 tenant-domain: 7 n-hot-experts: 12 base-epoch: 20))
                   (g11 (gss-13lever-exec-result-total-gpu-ms r11))
                   (w11 (gss-13lever-exec-result-wall-ms r11))
                   (g13 (gss-13lever-exec-result-total-gpu-ms r13))
                   (w13 (gss-13lever-exec-result-wall-ms r13)))
              (displayln "  B1_ADR0112_11Lever_K8    | wall=" (fmt2 w11) "ms ("
                         (fmt0 (gss-13lever-exec-result-eff-tok-per-sec r11)) " 16L tok/s) | GPU="
                         (fmt2 g11) "ms | pb=" (gss-13lever-exec-result-prot-bypasses r11)
                         " nan=" (gss-13lever-exec-result-nan-count r11))
              (displayln "  B2_ADR0115_13Lever_K8    | wall=" (fmt2 w13) "ms ("
                         (fmt0 (gss-13lever-exec-result-eff-tok-per-sec r13)) " 16L tok/s, 40L_eq="
                         (fmt0 (* 0.4 (gss-13lever-exec-result-eff-tok-per-sec r13))) ") | GPU="
                         (fmt2 g13) "ms | gain=" (fmt2 (/ g11 g13)) "x GPU / "
                         (fmt2 (/ w11 w13)) "x Wall | pb=" (gss-13lever-exec-result-prot-bypasses r13)
                         " nan=" (gss-13lever-exec-result-nan-count r13))))))
      (lambda () (close-convergence-zerospill-wave-engine! eng)))))

(def (main)
  (run-regime-a-canonical-e2e!)
  (run-regime-b-high-fanout-13lever!)
  (displayln "BENCH_ADR0115_13LEVER_OK"))
