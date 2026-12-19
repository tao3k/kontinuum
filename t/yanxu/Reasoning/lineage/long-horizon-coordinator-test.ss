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
        (only-in :clan/poo/object .@ .o)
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
      (check (<= miles (fx+ (fxquotient horizon k-max) 2)) => #t)
      (check (> pdrft max-step-drift) => #t)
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
      (verify-horizon-dominance! 10000))

    (test-case "Closed-loop epistemic POO step, seal-and-commit, excise-and-revoke, and fail-closed fences"
      (let* ((c (make-long-horizon-coordinator 2 3 4096 48 1 1000 4096 16))
             (installed '())
             (committed '())
             (emmu-l0 (.o (default-trust-radius := 4)
                          (translate := (lambda (_eva)
                                          (values (.o (level-name := 'l0-morphism-tlb)) 3 (lambda (x) (fx+ x 10)))))
                          (confirm-hit! := (lambda (_slot) #t))
                          (subsumption-gc! := (lambda (slots) (length slots)))
                          (commit-slab! := (lambda (dir seal stage)
                                             (set! committed (list dir seal stage))
                                             #t))))
             (emmu-l1 (.o (default-trust-radius := 4)
                          (translate := (lambda (_eva)
                                          (values (.o (level-name := 'l1-slc-micro-core)) -1 #f)))))
             (emmu-l2 (.o (default-trust-radius := 4)
                          (translate := (lambda (_eva)
                                          (values (.o (level-name := 'l2-epistemic-fault)) -1 #f)))
                          (install-l0! := (lambda (slot eva _proc _p rad rid gid)
                                            (set! installed (list slot eva rad rid gid))
                                            #t))))
             (r0 (lh-coord-epistemic-step! c emmu-l0 'eva-a 5 2 #b0001 #t))
             (r1 (lh-coord-epistemic-step! c emmu-l1 'eva-b 7 2 #b0010 #t))
             ;; Third step exceeds k-max=2 -> fail-closed #f
             (r-over (lh-coord-step! c 1 #b0100 (lh-coord-epoch c) #t))
             ;; Unverified seal refuses to advance epoch
             (s-unver (lh-coord-epistemic-seal-and-commit! c emmu-l0 #f 1024 '(3) "mock-store-dir" "m" "g" "a"))
             ;; Verified seal commits slab, reclaims subsumed slots, and advances epoch
             (s-ver   (lh-coord-epistemic-seal-and-commit! c emmu-l0 #t 2048 '(3 4) "mock-store-dir" "m" "g" "a"))
             ;; L2 fault installs compiled morphism into target-slot=2
             (r2 (lh-coord-epistemic-step! c emmu-l2 'eva-c 9 1 #b0100 #t 2
                                           (lambda (_e x) (values (fx* x 2) (lambda (y) y) 11 22))))
             ;; Dead-branch excision revokes speculative slots and advances epoch
             (ex (lh-coord-epistemic-excise-and-revoke! c emmu-l0 '(2))))
        (check (.@ r0 level) => 'l0-morphism-tlb)
        (check (.@ r0 value) => 15)
        (check (.@ r0 graduated?) => #t)
        (check (.@ r0 gpu-invoked?) => #f)
        (check (.@ r0 step-ok?) => #t)
        (check (.@ r1 level) => 'l1-slc-micro-core)
        (check (.@ r1 value) => 7)
        (check (.@ r1 step-ok?) => #t)
        (check r-over => #f)
        (check (.@ s-unver sealed?) => #f)
        (check (.@ s-unver epoch) => 1)
        (check (.@ s-ver sealed?) => #t)
        (check (.@ s-ver epoch) => 2)
        (check (.@ s-ver reclaimed) => 2)
        (check (.@ s-ver commit) => #t)
        (check (pair? committed) => #t)
        (check (.@ r2 level) => 'l2-epistemic-fault)
        (check (.@ r2 value) => 18)
        (check (.@ r2 gpu-invoked?) => #t)
        (check installed => '(2 eva-c 4 11 22))
        (check (.@ ex epoch) => 3)
        (check (.@ ex revoked) => 1)
        (check (lh-coord-total-steps c) => 3)
        (check (lh-coord-peak-drift c) => 4)
        (check (lh-coord-peak-bytes c) => 2048))
      ;; Pre-saturated segment before `lh-coord-run-workload!` exercises pre-step k-max seal bound
      (let ((c2 (make-long-horizon-coordinator 2 3 4096 48 1 1000 4096 16)))
        (check (lh-coord-step! c2 1 #b0001 1 #t) => #t)
        (check (lh-coord-step! c2 1 #b0010 1 #t) => #t)
        (lh-coord-run-workload! c2 3)
        (check (< (lh-coord-peak-bytes c2) 4096) => #t)))))
