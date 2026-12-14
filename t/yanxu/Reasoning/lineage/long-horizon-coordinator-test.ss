;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Long-Horizon Runtime Coordinator Integration & Stress Test
;;; (`t/yanxu/Runtime/runtime-long-horizon-coordinator-test.ss`):
;;;
;;; Verifies coupled Lineage + ASCENT + Evolution lock-step execution across
;;; H = 100, 1,000, and 10,000 adversarial steps (backtracking storms,
;;; Defect M6 stale-epoch injections, and Defect M7 Goodhart proxy-gaming
;;; candidates) against a flat unverified ReAct/autoregressive baseline.

(import :std/test
        :tao3k/kontinuum/std/algorithms/long-horizon-lineage-ascent-evolution
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator)

(export runtime-long-horizon-coordinator-test)

(def (verify-horizon-dominance! horizon)
  (let* ((k-max 8)
         (max-step-drift 3)
         (max-active-bytes 4096)
         (coord (make-long-horizon-coordinator
                  k-max max-step-drift max-active-bytes 48 1 1000 4096 16))
         (flat  (lh-coord-run-flat-baseline horizon)))
    (lh-coord-run-workload! coord horizon)
    (let* ((sum   (lh-coord-summary coord))
           (lin   (lh-coord-lineage coord))
           (asc   (lh-coord-ascent coord))
           (evo   (lh-coord-evolution coord))
           (steps (s64vector-ref sum 0))
           (miles (s64vector-ref sum 1))
           (pdrft (s64vector-ref sum 2))
           (pbyte (s64vector-ref sum 3))
           (dread (s64vector-ref sum 4))
           (excis (s64vector-ref sum 5))
           (phant (s64vector-ref sum 6))
           (redun (s64vector-ref sum 7))
           (m6blk (s64vector-ref sum 8))
           (m7rej (s64vector-ref sum 9))
           (goodh (s64vector-ref sum 10))
           (promo (s64vector-ref sum 11))
           (f-drift (s64vector-ref flat 0))
           (f-bytes (s64vector-ref flat 1))
           (f-dread (s64vector-ref flat 2))
           (f-phant (s64vector-ref flat 3))
           (f-goodh (s64vector-ref flat 4)))
      ;; 1. Exact epoch lock-step across all 3 planes
      (check (lineage-horizon-epoch lin) => (ascent-fixpoint-epoch asc))
      (check (lineage-horizon-epoch lin) => (evolution-governor-epoch evo))
      ;; 2. Horizon completed with constant-bounded drift & RAM (independent of H)
      (check steps => horizon)
      (check (<= pdrft (* k-max max-step-drift)) => #t)
      (check (<= pbyte max-active-bytes) => #t)
      (check (> miles 0) => #t)
      ;; 3. Zero dead reads, zero phantoms, zero redundant derivations, zero Goodhart
      (check dread => 0)
      (check phant => 0)
      (check redun => 0)
      (check goodh => 0)
      ;; 4. Adversarial Defect M6 and M7 attacks actively intercepted & neutralized
      (check (> excis 0) => #t)
      (check (> m6blk 0) => #t)
      (check (> m7rej 0) => #t)
      (check (> promo 0) => #t)
      ;; 5. Strict empirical dominance over flat unverified baseline
      (check (< pdrft f-drift) => #t)
      (check (< pbyte f-bytes) => #t)
      (check (> f-dread 0) => #t)
      (check (> f-phant 0) => #t)
      (check (> f-goodh 0) => #t)
      (displayln
        "[LH-DOMINANCE H=" horizon "]"
        " drift=" pdrft "/" f-drift
        " bytes=" pbyte "/" f-bytes
        " milestones=" miles
        " dead_reads=" dread "/" f-dread
        " phantoms=" phant "/" f-phant
        " goodhart=" goodh "/" f-goodh
        " m6_blocked=" m6blk
        " m7_rejected=" m7rej
        " promotions=" promo))))

(def runtime-long-horizon-coordinator-test
  (test-suite "Runtime.evolution Long-Horizon Closed-Loop Coordinator"
    (test-case "Epoch lock-step across step, seal, and dead-branch excision"
      (let ((c (make-long-horizon-coordinator 4 3 4096 48 1 1000 4096 16)))
        (check (lh-coord-epoch c) => 1)
        (check (lh-coord-step! c 2 #b0011 1 #t) => #t)
        (check (lh-coord-seal-milestone! c #t 1536) => #t)
        (check (lh-coord-epoch c) => 2)
        (check (ascent-fixpoint-epoch (lh-coord-ascent c)) => 2)
        (check (evolution-governor-epoch (lh-coord-evolution c)) => 2)
        ;; Add dirty fact on speculative branch at epoch 2, then excise dead branch
        (check (lh-coord-step! c 2 #b1100 2 #t) => #t)
        (check (ascent-fixpoint-known-mask (lh-coord-ascent c)) => #b1111)
        (check (lh-coord-excise-dead-branch! c) => #t)
        ;; Dirty facts #b1100 retracted cleanly back to sealed snapshot #b0011
        (check (ascent-fixpoint-known-mask (lh-coord-ascent c)) => #b0011)
        (check (lh-coord-epoch c) => 3)
        (check (ascent-fixpoint-epoch (lh-coord-ascent c)) => 3)
        (check (evolution-governor-epoch (lh-coord-evolution c)) => 3)
        ;; Stale epoch-2 fact is blocked by Defect M6 fence
        (check (lh-coord-admit-fact! c #b10000 2 #t) => #f)
        (check (lh-coord-m6-blocked c) => 1)
        ;; Goodhart candidate (regressed milestones = 1) is rejected by Defect M7 firewall
        (check (lh-coord-evaluate-policy! c 1 #t 3 #t 5 1 500 4096) => #f)
        (check (lh-coord-m7-rejected c) => 1)
        (check (evolution-governor-goodhart-accepted (lh-coord-evolution c)) => 0)))

    (test-case "Long-horizon empirical dominance at H = 100, 1,000, and 10,000"
      (verify-horizon-dominance! 100)
      (verify-horizon-dominance! 1000)
      (verify-horizon-dominance! 10000))))
