;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Oracle for `reasoning/evolution/overclock-pareto.ss`
;;; (`OnlineParetoKdtCalibrationSafety.lean` + `online_pareto_kdt_calibration.qnt`).

(import :std/test
        (only-in :clan/poo/object .+ .o .@)
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto)

(export overclock-pareto-pure-pbt-test)

(def +reserve-4g+ (* 4 1024 1048576))
(def +avail-8g+   (* 8 1024 1048576))
(def +avail-2g+   (* 2 1024 1048576))

(def (mk-strat strat-name tok avail ulp? (lw #f))
  (.+ OverclockStrategyCandidate.
      (.o name: strat-name
          lane-weights: lw
          predicted-tok-s: tok
          predicted-host-avail-bytes: avail
          ulp0-clean?: ulp?)))

(def overclock-pareto-pure-pbt-test
  (test-suite "reasoning/evolution/overclock-pareto pure PBT"

    (test-case "N-lane weight validation, normalization, adjustment, and canonical key"
      (check (lane-weights-valid? '()) => #f)
      (check (lane-weights-valid? '((a . 60) (b . 40))) => #t)
      (check (lane-weights-valid? '((a . 60) (b . 41))) => #f)
      (check (lane-weights-valid? '((a . -1) (b . 50))) => #f)
      (check (normalize-named-lane-weights '()) => '())
      (let* ((norm (normalize-named-lane-weights '((a . 3) (b . 1) (c . 0)) 5))
             (sum  (apply + (map cdr norm))))
        (check (lane-weights-valid? norm) => #t)
        (check sum => 100)
        (check (every (lambda (e) (>= (cdr e) 5)) norm) => #t))
      (let* ((z (normalize-named-lane-weights '((a . 0) (b . 0) (c . 0)) 5))
             (zsum (apply + (map cdr z))))
        (check zsum => 100))
      (let* ((adj (adjust-named-lane-weight '((a . 50) (b . 50)) 'c 20 5))
             (asum (apply + (map cdr adj))))
        (check (length adj) => 3)
        (check asum => 100))
      (check (canonical-lane-weights-key '((z . 20) (a . 50) (m . 30)))
             => "a=50,m=30,z=20"))

    (test-case "Pareto evolution enforces 0-ULP custody, host reserve, and rollback fail-closed"
      (let* ((base   (mk-strat 'incumbent 100 +avail-8g+ #t))
             (nonulp (mk-strat 'fast-dirty 500 +avail-8g+ #f))
             (lowmem (mk-strat 'low-reserve 400 +avail-2g+ #t))
             (badlw  (mk-strat 'bad-lanes 400 +avail-8g+ #t '((a . 80) (b . 30))))
             (d-roll (evolve-overclock-strategy base (list nonulp lowmem badlw) +reserve-4g+)))
        (check (evolution-pareto-decision-promoted? d-roll) => #f)
        (check (evolution-pareto-decision-selected-name d-roll) => 'incumbent)
        (check (evolution-pareto-decision-rejected-unsafe d-roll) => 3)
        (check (evolution-pareto-decision-reason d-roll) => 'fail-closed-rollback))
      (let* ((base (mk-strat 'incumbent 100 +avail-8g+ #t))
             (slow (mk-strat 'slower 90 +avail-8g+ #t))
             (dom  (mk-strat 'pareto-win 140 +avail-8g+ #t))
             (d-keep (evolve-overclock-strategy base (list slow) +reserve-4g+))
             (d-prom (evolve-overclock-strategy base (list slow dom) +reserve-4g+)))
        (check (evolution-pareto-decision-promoted? d-keep) => #f)
        (check (evolution-pareto-decision-reason d-keep) => 'keep-incumbent)
        (check (evolution-pareto-decision-promoted? d-prom) => #t)
        (check (evolution-pareto-decision-selected-name d-prom) => 'pareto-win)
        (check (evolution-pareto-decision-reason d-prom) => 'pareto-promoted))
      ;; JSON serialization and N-lane + 4-key fallback parsing
      (let* ((s  (mk-strat 'json-cand 125 +avail-8g+ #t '((l0 . 60) (l1 . 40))))
             (jh (strategy->json-hash s))
             (lw (parse-json-lane-weights jh))
             (fb (parse-json-lane-weights
                   (hash ("amx_pretrans_pct" 40) ("spec_tree_pct" 20)
                         ("cow_prefix_pct" 25) ("lookahead_ring_pct" 15)))))
        (check (lane-weights-valid? lw) => #t)
        (check (length fb) => 4)
        (check (lane-weights-valid? fb) => #t)))

    (test-case "taboo backoff, EMA utility, Bayesian shrinkage, Sybil LCB, cadence, and SLA"
      (check (compute-taboo-backoff-gens 0 3 64) => 0)
      (check (compute-taboo-backoff-gens 2 1 64) => 2)
      (check (compute-taboo-backoff-gens 2 4 64) => 16)
      (check (compute-taboo-backoff-gens 2 99 64) => 64)
      (let ((u1 (update-empirical-utility-x100 100 150 100 40))
            (u0 (update-empirical-utility-x100 100 150 0 40)))
        (check u1 => 120)
        (check u0 => 100))
      (check (calibrate-predicted-tok-s 100 100) => 100)
      (check (calibrate-predicted-tok-s 100 150) => 150)
      (check (calibrate-predicted-tok-s 0 50) => 1)
      (check (shrink-federated-utility-x100 200 0 4) => 100)
      (check (shrink-federated-utility-x100 200 4 4) => 150)
      (check (project-federated-tok-s 200 50 150 4 4) => 250)
      (check (project-federated-tok-s 200 50 100 4 4) => 50)
      ;; Sybil-capped pooled consensus & dispersion LCB
      (let-values (((u-empty n-empty) (pool-peer-evidence-x100 '() 16))
                   ((u-pool n-pool)   (pool-peer-evidence-x100 '((100 . 16) (100 . 16) (200 . 10000)) 16))
                   ((u-lcb n-lcb mad) (pool-peer-evidence-lcb-x100 '((100 . 16) (100 . 16) (200 . 10000)) 16 50)))
        (check u-empty => 100)
        (check n-empty => 0)
        (check n-pool => 48)
        (check u-pool => 133)
        (check n-lcb => 48)
        (check (> mad 0) => #t)
        (check (< u-lcb u-pool) => #t))
      ;; Unanimous consensus has mad = 0 and zero penalty
      (let-values (((u-lcb _n mad) (pool-peer-evidence-lcb-x100 '((140 . 8) (140 . 8)) 16 50)))
        (check mad => 0)
        (check u-lcb => 140))
      ;; Adaptive cadence & SLA gate
      (check (compute-adaptive-cadence-period 2 0 64) => 2)
      (check (compute-adaptive-cadence-period 2 3 64) => 16)
      (check (compute-adaptive-cadence-period 2 10 20) => 20)
      (check (wave-latency-sla-allow? 0 99999) => #t)
      (check (wave-latency-sla-allow? 500 400) => #t)
      (check (wave-latency-sla-allow? 500 501) => #f))))
