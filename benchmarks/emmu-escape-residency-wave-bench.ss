;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon M2 Pro Benchmark for ADR-0117:
;;;   Escape-Velocity Residual Compaction x Autonomous Cold-Tail VPT Residency
;;;   x Anti-Trap Causal Firewall Closed-Loop Mega-Wave Engine.

(import :tao3k/kontinuum/csrc/ffi-convergence-zerospill-wave
        :tao3k/kontinuum/csrc/ffi-unified-end-to-end-wave
        :tao3k/kontinuum/runtime/emmu/ctx-governed-wave
        :tao3k/kontinuum/runtime/emmu/escape-residency-wave)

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

(def (main . _args)
  (let ((uma (probe-live-uma-headroom)))
    (displayln "===================================================================================")
    (displayln " ADR-0117 LIVE APPLE SILICON M2 PRO ESCAPE-RESIDENCY-FIREWALL CLOSED-LOOP BENCHMARK")
    (displayln "===================================================================================")
    (displayln "  Live Mach VM UMA Probe: ok=" (cdr (assq 'ok? uma))
               " avail_mib=" (cdr (assq 'live-avail-mib uma))
               " total_ram_mib=" (cdr (assq 'total-ram-mib uma))
               " os_pressure=" (cdr (assq 'os-pressure-level uma))
               " erw_caps=" (escape-residency-wave-caps)))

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
         (pol-base (make-escape-residency-policy
                     allow-plane-b?: #f allow-plane-a?: #f
                     auto-tier-requested?: #f min-hot-floor: 8
                     min-router-mass-bps: 10000 min-dn-energy-mass-bps: 10000
                     enable-active-shared?: #f enable-spine-pure?: #f req-k-min: 4))
         (pol-tier (make-escape-residency-policy
                     allow-plane-b?: #f allow-plane-a?: #f
                     auto-tier-requested?: #t min-hot-floor: 8
                     min-router-mass-bps: 7000 min-dn-energy-mass-bps: 7500
                     enable-active-shared?: #t enable-spine-pure?: #t req-k-min: 2))
         (pol-full (make-escape-residency-policy
                     allow-plane-b?: #t allow-plane-a?: #t draft-window: 16
                     auto-tier-requested?: #t min-hot-floor: 8
                     min-router-mass-bps: 7000 min-dn-energy-mass-bps: 7500
                     enable-active-shared?: #t enable-spine-pure?: #t req-k-min: 2))
         (eng (c-kont-czw-open n-layers n-experts hdim sffn shffn b-log top-k 2 1024 1024))
         (hd  (c-kont-e2e-head-open vocab hdim n-reqs 256)))
    (dynamic-wind
      void
      (lambda ()
        (let-values (((x toks doms seals spine surp) (mk-bench-inputs n-reqs seq-len hdim 112)))
          (let* ((y-buf (make-f32vector (* b-log hdim) 0.0))
                 (cands (let ((v (make-u32vector 256 0)))
                          (let lp ((i 0))
                            (when (< i 256) (u32vector-set! v i (* i 31)) (lp (+ i 1))))
                          v)))
            ;; Warmup
            (execute-escape-residency-full-wave!
              eng hd x toks doms seals spine surp cands
              2 2 n-reqs seq-len 0 n-layers 7 pol-base y-buf
              total-task-tokens: 256 cand-think-elide: 0 cand-jump-fwd: 0
              n-hot-experts: 16 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 1)

            (let* (;; 1. Full Q4_K Non-Governed Baseline (E = 1.0x)
                   (r-base (execute-escape-residency-full-wave!
                             eng hd x toks doms seals spine surp cands
                             n-waves 2 n-reqs seq-len 0 n-layers 7 pol-base y-buf
                             total-task-tokens: 256 cand-think-elide: 0 cand-jump-fwd: 0
                             n-hot-experts: 16 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 10))
                   ;; 2. Autonomous Single-CB Cold-Tail Q2 Migration + Governed E2E (E = 1.0x raw neural)
                   (r-mig  (execute-escape-residency-full-wave!
                             eng hd x toks doms seals spine surp cands
                             n-waves 2 n-reqs seq-len 0 n-layers 7 pol-tier y-buf
                             total-task-tokens: 256 cand-think-elide: 0 cand-jump-fwd: 0
                             n-hot-experts: 16 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 20))
                   ;; 3. Steady Tiered Q2 + Governed E2E + Full Verified Escape Velocity (Plane B + Plane A)
                   (r-esc  (execute-escape-residency-full-wave!
                             eng hd x toks doms seals spine surp cands
                             n-waves 2 n-reqs seq-len 0 n-layers 7 pol-full y-buf
                             total-task-tokens: 256 cand-think-elide: 144 cand-jump-fwd: 64
                             n-hot-experts: 16 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 30))
                   ;; 4. Anti-Trap Causal Firewall Quarantine Drill (Auto 0-ULP Full Q4_K Rollback, E = 1.0x)
                   (r-fwq  (execute-escape-residency-full-wave!
                             eng hd x toks doms seals spine surp cands
                             n-waves 2 n-reqs seq-len 0 n-layers 7 pol-full y-buf
                             total-task-tokens: 256 cand-think-elide: 144 cand-jump-fwd: 64
                             firewall-quarantined?: #t
                             n-hot-experts: 16 l-ctx-tokens: 98304 wave-surprisal-bps: 1000 base-epoch: 40)))
              (displayln "")
              (displayln "=== [16L x 128E, H=512, SFFN=256, ShFFN=256, K=4, 4x4,096 tok, L_ctx=98,304] ===")
              (displayln "  [1] Full-Q4_K Baseline      : action=" (cdr (assq 'residency-action r-base))
                         " raw_e2e=" (inexact->exact (round (cdr (assq 'full-raw-e2e-tok-s r-base)))) " tok/s"
                         " eff_task=" (inexact->exact (round (cdr (assq 'full-effective-task-tok-s r-base)))) " tok/s"
                         " wall=" (fmt-num (cdr (assq 'full-wall-ms r-base))) " ms"
                         " pb=" (cdr (assq 'prot-bypass r-base)) " nan=" (cdr (assq 'nan-count r-base)))
              (displayln "  [2] Auto-Migrate Tiered Q2  : action=" (cdr (assq 'residency-action r-mig))
                         " mig_gpu=" (fmt-num (cdr (assq 'migration-gpu-ms r-mig))) " ms"
                         " ram_saved=" (fmt-num (cdr (assq 'ram-savings-pct r-mig))) "%"
                         " raw_e2e=" (inexact->exact (round (cdr (assq 'full-raw-e2e-tok-s r-mig)))) " tok/s"
                         " wall=" (fmt-num (cdr (assq 'full-wall-ms r-mig))) " ms"
                         " pb=" (cdr (assq 'prot-bypass r-mig)) " nan=" (cdr (assq 'nan-count r-mig)))
              (displayln "  [3] Closed-Loop Escape+Tier : action=" (cdr (assq 'residency-action r-esc))
                         " raw_e2e=" (inexact->exact (round (cdr (assq 'full-raw-e2e-tok-s r-esc)))) " tok/s"
                         " esc_mult=" (fmt-num (cdr (assq 'escape-multiplier-x r-esc))) "x"
                         " eff_task=" (inexact->exact (round (cdr (assq 'full-effective-task-tok-s r-esc)))) " tok/s"
                         " resid=" (cdr (assq 'residual-tokens r-esc)) "/256"
                         " wall=" (fmt-num (cdr (assq 'full-wall-ms r-esc))) " ms"
                         " lmhead=" (fmt-num (cdr (assq 'lmhead-ms r-esc))) " ms"
                         " pb=" (cdr (assq 'prot-bypass r-esc)) " nan=" (cdr (assq 'nan-count r-esc)))
              (displayln "  [4] Firewall Quarantine 0ULP: action=" (cdr (assq 'residency-action r-fwq))
                         " q2_after=" (cdr (assq 'q2-active-after? r-fwq))
                         " eff_audit=" (cdr (assq 'effective-audit-exact? r-fwq))
                         " esc_mult=" (fmt-num (cdr (assq 'escape-multiplier-x r-fwq))) "x"
                         " raw_e2e=" (inexact->exact (round (cdr (assq 'full-raw-e2e-tok-s r-fwq)))) " tok/s"
                         " eff_task=" (inexact->exact (round (cdr (assq 'full-effective-task-tok-s r-fwq)))) " tok/s"
                         " pb=" (cdr (assq 'prot-bypass r-fwq)) " nan=" (cdr (assq 'nan-count r-fwq)))
              (displayln "")
              (displayln "  Multiplier vs Full-Q4_K Baseline (Effective Task-Tok/s): "
                         (fmt-num (/ (cdr (assq 'full-effective-task-tok-s r-esc))
                                     (max 1.0 (cdr (assq 'full-raw-e2e-tok-s r-base))))) "x")
              (displayln "BENCH_ADR0117_ESCAPE_RESIDENCY_WAVE_OK")))))
      (lambda ()
        (c-kont-e2e-head-close hd)
        (c-kont-czw-close eng)))))
