;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Unit Tests for `server/wire/hw-calibration.ss` and transparent
;;; re-export parity via `server/scheduler-plane/features/speculative-cascade/mode-selector.ss`:
;;;   - Piecewise-linear `estimate-wave-ms` monotonicity & extrapolation
;;;   - Phase M2 closed-loop prefill EWMA bounds `[0.65, 2.50]` (Lean Thm 59)
;;;   - Phase N1 minimum-envelope ITL self-healing monotonicity & `[55, 220]` bounds (Lean Thm 60)
;;;   - Sub-32 long-context 8-row KV-tile prefill estimation (ADR-0013 Stage 3A)

(import :std/test
        :tao3k/kontinuum/server/wire/hw-calibration
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector)

(export hw-calibration-test)

(def hw-calibration-test
  (test-suite "server/hw-calibration & mode-selector modular split invariants"
    (test-case "Wave curve piecewise-linear monotonicity and KV extra slope"
      (reset-mode-selector-stats!)
      (let ((t1  (estimate-wave-ms 1))
            (t2  (estimate-wave-ms 2))
            (t4  (estimate-wave-ms 4))
            (t12 (estimate-wave-ms 12))
            (t60 (estimate-wave-ms 60))
            (t96 (estimate-wave-ms 96)))
        (check (<= t1 t2) => #t)
        (check (<= t2 t4) => #t)
        (check (<= t4 t12) => #t)
        (check (<= t12 t60) => #t)
        (check (> t96 t60) => #t))
      ;; Sub-32 long-context prefill scaling stays strictly positive and monotonic
      (let ((p4  (estimate-prefill-chunk-ms-raw 4 8192))
            (p16 (estimate-prefill-chunk-ms-raw 16 8192))
            (p32 (estimate-prefill-chunk-ms-raw 32 8192))
            (p64 (estimate-prefill-chunk-ms-raw 64 8192)))
        (check (> p4 0.0) => #t)
        (check (< p4 p16) => #t)
        (check (< p16 p32) => #t)
        (check (< p32 p64) => #t)))

    (test-case "Phase M2 closed-loop prefill EWMA stays bounded in [0.65, 2.50] (Lean Thm 59)"
      (reset-mode-selector-stats!)
      ;; Drive extreme high observations -> must clamp <= 2.50
      (let lp ((i 0))
        (when (< i 40)
          (record-prefill-wave-feedback! 64 2048 4000.0)
          (lp (+ i 1))))
      (let ((m-hi (adaptive-prefill-config-metrics)))
        (check (<= (hash-ref m-hi "pf_scale_ewma") 2.500001) => #t)
        (check (>= (hash-ref m-hi "pf_scale_ewma") 2.0) => #t)
        (check (= (hash-ref m-hi "pf_feedback_updates") 40) => #t))
      ;; Drive extreme low observations -> must clamp >= 0.65
      (let lp ((i 0))
        (when (< i 60)
          (record-prefill-wave-feedback! 64 2048 1.0)
          (lp (+ i 1))))
      (let ((m-lo (adaptive-prefill-config-metrics)))
        (check (>= (hash-ref m-lo "pf_scale_ewma") 0.649999) => #t)
        (check (<= (hash-ref m-lo "pf_scale_ewma") 0.80) => #t)))

    (test-case "Phase N1 min-envelope ITL self-healing & transparent mode-selector re-export"
      (reset-mode-selector-stats!)
      (let ((b0 (current-itl-budget-ms)))
        ;; Small pure-decode wave faster than startup floor monotonically heals budget within [55, 220]
        (record-plain-wave-feedback! 1 8.0 #t)
        (let ((b1 (current-itl-budget-ms))
              (cfg (adaptive-prefill-config-metrics))
              (ms (mode-selector-metrics)))
          (check (<= b1 b0) => #t)
          (check (>= b1 55.0) => #t)
          (check (<= b1 220.0) => #t)
          (check (>= (hash-ref cfg "itl_heal_events") 1) => #t)
          (check (hash-table? (hash-ref ms "calibrated_t_wave_ms")) => #t)
          (check (> (current-active-wave-ms 1) 0.0) => #t))))))
