;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon M2 Pro Benchmark for ADR-0116:
;;;   Context-Governed Active-Shared & Spine-Pure Mega-Wave Engine
;;;   x Live Native Mach UMA Pressure Sensor x ARM64 I8MM Sparse LM-Head.

(import :tao3k/kontinuum/csrc/ffi-convergence-zerospill-wave
        :tao3k/kontinuum/csrc/ffi-unified-end-to-end-wave
        :tao3k/kontinuum/runtime/emmu/convergence-zerospill-wave
        :tao3k/kontinuum/runtime/emmu/ctx-governed-wave)

(export main)

(def (mk-bench-inputs n-reqs seq-len hdim shared-prefix-len)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs 7))
         (seals (make-u64vector n-reqs 9001))
         (sw    (quotient (+ b-log 31) 32))
         (spine (make-u32vector sw 0))
         (surp  (make-f32vector b-log 0.12)))
    (let lp-r ((r 0))
      (when (< r n-reqs)
        (let ((base (* r seq-len)))
          (let lp-t ((t 0))
            (when (< t seq-len)
              (let ((idx (+ base t)))
                (u32vector-set! toks idx (if (< t shared-prefix-len) (+ 100 t) (+ 10000 idx)))
                (when (< t 4)
                  (let ((w (quotient idx 32))
                        (bit (bitwise-and idx 31)))
                    (u32vector-set! spine w (bitwise-ior (u32vector-ref spine w)
                                                         (arithmetic-shift 1 bit)))
                    (f32vector-set! surp idx 0.92)))
                (let lp-d ((d 0))
                  (when (< d hdim)
                    (f32vector-set! x (+ (* idx hdim) d)
                                    (* 0.004 (exact->inexact (+ 1 (modulo (+ idx d) 19)))))
                    (lp-d (+ d 1)))))
              (lp-t (+ t 1)))))
        (lp-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def (fmt-num x)
  (let ((n (inexact->exact (round (* x 100.0)))))
    (string-append (number->string (quotient n 100)) "."
                   (let ((r (abs (remainder n 100))))
                     (if (< r 10) (string-append "0" (number->string r)) (number->string r))))))

(def (bench-regime-shared-heavy)
  (let* ((n-layers 16)
         (n-experts 64)
         (hdim 512)
         (sffn 512)
         (shffn 512)
         (n-reqs 32)
         (seq-len 128)
         (b-log (* n-reqs seq-len))
         (top-k 8)
         (n-waves 4)
         (vocab 16384)
         (czw-pol (make-convergence-zerospill-wave-policy
                    n-waves: n-waves n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                    n-hot-experts: 12 min-hot-floor: 8 group-cap: 128
                    min-pyramid-b-uniq: 512 conv-skip-tau-bps: 150 conv-max-skip-streak: 3
                    ram-budget-mib: 1024 min-headroom-mib: 1024))
         (pol-base (make-ctx-governed-wave-policy
                     zero-penalty-ctx-tokens: 32768 hard-ceiling-ctx-tokens: 131072
                     min-router-mass-bps: 10000 min-dn-energy-mass-bps: 10000
                     enable-active-shared?: #f enable-spine-pure?: #f req-k-min: 8
                     conv-skip-tau-bps: 150 conv-max-skip-streak: 3
                     graded-k-ceil-bps: 0 graded-k-floor: 8
                     dn-block-energy-mass-bps: 10000 dn-min-active-blocks: 8))
         (pol-gov  (make-ctx-governed-wave-policy
                     zero-penalty-ctx-tokens: 32768 hard-ceiling-ctx-tokens: 131072
                     min-router-mass-bps: 7000 min-dn-energy-mass-bps: 7500
                     enable-active-shared?: #t enable-spine-pure?: #t req-k-min: 2
                     conv-skip-tau-bps: 150 conv-max-skip-streak: 3
                     graded-k-ceil-bps: 9000 graded-k-floor: 2
                     dn-block-energy-mass-bps: 8000 dn-min-active-blocks: 1))
         (pol-aud  (make-ctx-governed-wave-policy
                     min-router-mass-bps: 7000 min-dn-energy-mass-bps: 7500
                     audit-exact?: #t))
         (eng (open-convergence-zerospill-wave-engine
                n-layers n-experts hdim sffn shffn b-log top-k czw-pol))
         (eng-h eng)
         (hd (c-kont-e2e-head-open vocab hdim n-reqs 512)))
    (dynamic-wind
      void
      (lambda ()
        (displayln "=== [Regime A] Shared-Heavy High-Context MoE 16L x 64E (H=512, SFFN=512, ShFFN=512, K=8, 4x4,096 tok, L_ctx=98,304) ===")
        (migrate-cold-tail-online! eng czw-pol)
        (let-values (((x t d s sp sr) (mk-bench-inputs n-reqs seq-len hdim 96)))
          (let* ((y-buf (make-f32vector (* b-log hdim) 0.0))
                 (cands (let ((v (make-u32vector 256 0)))
                          (let lp ((i 0))
                            (when (< i 256) (u32vector-set! v i (* i 53)) (lp (+ i 1))))
                          v)))
            ;; Warmup
            (execute-ctx-governed-ring!
              eng-h x t d s sp sr pol-gov n-waves 2 n-reqs seq-len 0 n-layers y-buf
              tenant-domain: 7 shallow-layers: 4 mid-end-layer: 8 min-pyramid-b-uniq: 512
              l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 1)
            (let* ((rb (execute-ctx-governed-ring!
                         eng-h x t d s sp sr pol-base n-waves 2 n-reqs seq-len 0 n-layers y-buf
                         tenant-domain: 7 shallow-layers: 4 mid-end-layer: 8 min-pyramid-b-uniq: 512
                         l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 10))
                   (rg (execute-ctx-governed-ring!
                         eng-h x t d s sp sr pol-gov n-waves 2 n-reqs seq-len 0 n-layers y-buf
                         tenant-domain: 7 shallow-layers: 4 mid-end-layer: 8 min-pyramid-b-uniq: 512
                         l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 20))
                   (re (execute-ctx-governed-full-wave!
                         eng-h hd x t d s sp sr cands pol-gov n-waves 2 n-reqs seq-len 0 n-layers hdim y-buf
                         tenant-domain: 7 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 30))
                   (ra (execute-ctx-governed-full-wave!
                         eng-h hd x t d s sp sr cands pol-aud n-waves 2 n-reqs seq-len 0 n-layers hdim y-buf
                         tenant-domain: 7 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 40))
                   (gb (cdr (assq 'gpu-ms rb)))
                   (wb (cdr (assq 'wall-ms rb)))
                   (tb (cdr (assq 'eff-tok-per-sec rb)))
                   (gg (cdr (assq 'gpu-ms rg)))
                   (wg (cdr (assq 'wall-ms rg)))
                   (tg (cdr (assq 'eff-tok-per-sec rg)))
                   (speedup-gpu (if (> gg 1e-6) (/ gb gg) 1.0))
                   (speedup-wall (if (> wg 1e-6) (/ wb wg) 1.0)))
              (displayln "  Baseline (no active-shared/spine-pure/joint-mass): gpu=" (fmt-num gb) " ms  wall=" (fmt-num wb) " ms  16L_tps=" (inexact->exact (round tb)) "  nan=" (cdr (assq 'nan-inf-count rb)))
              (displayln "  Governed (active-sh + spine-pure + joint-mass + blk-sparse): gpu=" (fmt-num gg) " ms  wall=" (fmt-num wg) " ms  16L_tps=" (inexact->exact (round tg))
                         "  gpu_speedup=" (fmt-num speedup-gpu) "x  wall_speedup=" (fmt-num speedup-wall) "x"
                         "  ash=" (cdr (assq 'use-active-shared? rg)) "  spp=" (cdr (assq 'use-spine-pure? rg))
                         "  rmass=" (cdr (assq 'eff-router-mass-bps rg)) "  kmin=" (cdr (assq 'eff-k-min rg))
                         "  pb=" (cdr (assq 'protected-bypassed rg)) "  nan=" (cdr (assq 'nan-inf-count rg)))
              (displayln "  Full E2E (Governed Backbone + I8MM Q6_K |U|=256): e2e_ms=" (fmt-num (cdr (assq 'e2e-wall-ms re)))
                         "  head_ms=" (fmt-num (cdr (assq 'head-ms re)))
                         "  e2e_16L_tps=" (inexact->exact (round (cdr (assq 'e2e-tok-per-sec re))))
                         "  nan=" (cdr (assq 'nan-inf-count re)) "/" (cdr (assq 'head-nan-count re)))
              (displayln "  Audit-Exact E2E (Full Q4_K Lossless Closure): e2e_ms=" (fmt-num (cdr (assq 'e2e-wall-ms ra)))
                         "  e2e_16L_tps=" (inexact->exact (round (cdr (assq 'e2e-tok-per-sec ra))))
                         "  ash=" (cdr (assq 'use-active-shared? ra))
                         "  rmass=" (cdr (assq 'eff-router-mass-bps ra))
                         "  kmin=" (cdr (assq 'eff-k-min ra))
                         "  pb=" (cdr (assq 'protected-bypassed ra)) "  nan=" (cdr (assq 'nan-inf-count ra)))))))
      (lambda ()
        (c-kont-e2e-head-close hd)
        (close-convergence-zerospill-wave-engine! eng)))))

(def (bench-regime-compact-pyramid)
  (let* ((n-layers 16)
         (n-experts 128)
         (hdim 512)
         (sffn 256)
         (shffn 256)
         (n-reqs 32)
         (seq-len 128)
         (b-log (* n-reqs seq-len))
         (top-k 4)
         (n-waves 4)
         (vocab 16384)
         (czw-pol (make-convergence-zerospill-wave-policy
                    n-waves: n-waves n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                    n-hot-experts: 12 min-hot-floor: 8 group-cap: 128
                    min-pyramid-b-uniq: 768 conv-skip-tau-bps: 200 conv-max-skip-streak: 3
                    ram-budget-mib: 1024 min-headroom-mib: 1024))
         (pol-gov (make-ctx-governed-wave-policy
                    zero-penalty-ctx-tokens: 32768 hard-ceiling-ctx-tokens: 131072
                    min-router-mass-bps: 7500 min-dn-energy-mass-bps: 7500
                    enable-active-shared?: #t enable-spine-pure?: #t req-k-min: 2
                    conv-skip-tau-bps: 200 conv-max-skip-streak: 3
                    graded-k-ceil-bps: 8500 graded-k-floor: 2
                    dn-block-energy-mass-bps: 8500 dn-min-active-blocks: 1))
         (eng (open-convergence-zerospill-wave-engine
                n-layers n-experts hdim sffn shffn b-log top-k czw-pol))
         (eng-h eng)
         (hd (c-kont-e2e-head-open vocab hdim n-reqs 512)))
    (dynamic-wind
      void
      (lambda ()
        (displayln "=== [Regime B] High-Sharing Pyramidal MoE 16L x 128E (H=512, SFFN=256, ShFFN=256, K=4, 4x4,096 tok, L_ctx=98,304) ===")
        (migrate-cold-tail-online! eng czw-pol)
        (let-values (((x t d s sp sr) (mk-bench-inputs n-reqs seq-len hdim 112)))
          (let* ((y-buf (make-f32vector (* b-log hdim) 0.0))
                 (cands (let ((v (make-u32vector 256 0)))
                          (let lp ((i 0))
                            (when (< i 256) (u32vector-set! v i (* i 53)) (lp (+ i 1))))
                          v)))
            ;; Warmup
            (execute-ctx-governed-full-wave!
              eng-h hd x t d s sp sr cands pol-gov n-waves 2 n-reqs seq-len 0 n-layers hdim y-buf
              tenant-domain: 7 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 1)
            (let ((re (execute-ctx-governed-full-wave!
                        eng-h hd x t d s sp sr cands pol-gov n-waves 2 n-reqs seq-len 0 n-layers hdim y-buf
                        tenant-domain: 7 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 10)))
              (displayln "  Governed Pyramidal Full E2E (|U|=256): bb_ms=" (fmt-num (cdr (assq 'wall-ms re)))
                         "  head_ms=" (fmt-num (cdr (assq 'head-ms re)))
                         "  e2e_ms=" (fmt-num (cdr (assq 'e2e-wall-ms re)))
                         "  bb_16L_tps=" (inexact->exact (round (cdr (assq 'eff-tok-per-sec re))))
                         "  e2e_16L_tps=" (inexact->exact (round (cdr (assq 'e2e-tok-per-sec re))))
                         "  ash=" (cdr (assq 'use-active-shared? re)) "  spp=" (cdr (assq 'use-spine-pure? re))
                         "  rmass=" (cdr (assq 'eff-router-mass-bps re)) "  kmin=" (cdr (assq 'eff-k-min re))
                         "  pb=" (cdr (assq 'protected-bypassed re)) "  nan=" (cdr (assq 'nan-inf-count re)))))))
      (lambda ()
        (c-kont-e2e-head-close hd)
        (close-convergence-zerospill-wave-engine! eng)))))

(def (main . args)
  (let ((uma (probe-live-uma-headroom)))
    (displayln "=== Live Native Mach VM UMA Headroom Probe ===")
    (displayln "  ok=" (cdr (assq 'ok? uma))
               "  live_avail_mib=" (cdr (assq 'live-avail-mib uma))
               "  total_ram_mib=" (cdr (assq 'total-ram-mib uma))
               "  os_pressure_level=" (cdr (assq 'os-pressure-level uma))
               "  caps=" (ctx-governed-wave-caps)))
  (bench-regime-shared-heavy)
  (bench-regime-compact-pyramid)
  (displayln "BENCH_ADR0116_CTX_GOVERNED_WAVE_OK"))
