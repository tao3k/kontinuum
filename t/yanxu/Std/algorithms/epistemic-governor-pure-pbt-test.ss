;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Algebraic Property-Based Tests for Epistemic Gain Calibration,
;;; Negative-ROI / Double-Tax Refutation, 120Hz FrameQuantumBank & Sealed
;;; Policy Evolution (`std/algorithms/epistemic-governor.ss`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/epistemic-governor)

(export epistemic-governor-pure-pbt-test)

(def epistemic-governor-pure-pbt-test
  (test-suite "Epistemic Gain Calibration & Regime Optimality Governor Pure PBT"
    (test-case "VCV & NSR metric inversion invariants"
      (check (fl= (epistemic-vcv 0.0 5 1.0) 0.0) => #t)
      (check (fl= (epistemic-vcv 10.0 0 1.0) 0.0) => #t)
      (check (fl= (epistemic-vcv 10.0 2 0.0) 0.0) => #t)
      (check (fl= (epistemic-vcv 12.0 3 2.0) 6.0) => #t)
      (check (fl= (epistemic-nsr 0 0) 1.0) => #t)
      (check (fl= (epistemic-nsr 3 4) 0.75) => #t)
      (check (fl= (epistemic-nsr 9 4) 1.0) => #t)
      (check (fl= (epistemic-nsr -2 4) 0.0) => #t))

    (test-case "Guarded-JIT break-even, 35% deopt breaker, SLC bypass & residual conservation"
      ;; Exact negative-ROI counterexample (`k=3, d=1, cCompile=200, cSym=10, cDirect=100` -> `330 > 300`)
      (check (jit-positive-roi? 3 1 200 10 100) => #f)
      ;; Cold one-off task (`k=2 < 3`) rejected
      (check (jit-positive-roi? 2 0 10 1 100) => #f)
      ;; Hot positive-ROI task (`k=5, d=0`: `200 + 50 = 250 < 500`) admitted
      (check (jit-positive-roi? 5 0 200 10 100) => #t)
      ;; 35% deopt circuit breaker
      (check (jit-circuit-breaker-tripped? 2 4) => #t)
      (check (jit-circuit-breaker-tripped? 1 4) => #f)
      (check (jit-circuit-breaker-tripped? 1 0) => #f)
      ;; Exact SLC double-tax counterexample (`hits=1, tries=10, cSlcVer=20, cL3=100` -> `100 <= 200`)
      (check (closed-set-ranker-admitted? 1 10 20 100) => #f)
      (check (closed-set-ranker-admitted? 5 10 20 100) => #t)
      (check (closed-set-ranker-admitted? 1 0 20 100) => #f)
      ;; Orthogonal residual partition conservation & break-even
      (check (residual-partition-admitted? 10 20 30 50 10) => #t)
      (check (residual-partition-admitted? 10 19 30 50 10) => #f)
      (check (residual-partition-admitted? 10 20 30 100 10) => #f)
      ;; Cold-novelty bypass & adaptive regime non-regression
      (check (cold-novelty-fast-bypass? #f #f 10) => #t)
      (check (cold-novelty-fast-bypass? #t #f 10) => #f)
      (check (cold-novelty-fast-bypass? #f #t 10) => #f)
      (check (cold-novelty-fast-bypass? #f #f 15) => #f)
      (check (adaptive-regime-cost 100 80) => 80)
      (check (adaptive-regime-cost 100 140) => 100)
      ;; Host co-existence >15% jitter yield
      (check (vsync-jitter-yield? 1200 1000) => #t)
      (check (vsync-jitter-yield? 1150 1000) => #f)
      (check (vsync-jitter-yield? 1200 0) => #f))

    (test-case "Disjoint panel folding, symbolic routing, fault elevator & continuation arena"
      ;; Disjoint bitmasks with depth <= 1 foldable; RAW/WAR/WAW or depth > 1 rejected
      (check (disjoint-panel-foldable? #b001 #b010 #b100 #b1000 1) => #t)
      (check (disjoint-panel-foldable? #b001 #b010 #b010 #b1000 1) => #f)
      (check (disjoint-panel-foldable? #b001 #b010 #b100 #b0001 1) => #f)
      (check (disjoint-panel-foldable? #b001 #b010 #b100 #b0010 1) => #f)
      (check (disjoint-panel-foldable? #b001 #b010 #b100 #b1000 2) => #f)
      ;; Symbolic-first routing
      (check (symbolic-route-decision 0 64) => 'pcore-zero-dram)
      (check (symbolic-route-decision 1 4) => 'closed-set-narrow-panel)
      (check (symbolic-route-decision 1 64) => 'l3-decision-panel)
      ;; 3-trigger fault elevator
      (check (fault-elevator-should-dispatch? 0 0 0) => #f)
      (check (fault-elevator-should-dispatch? 0 1 0) => #t)
      (check (fault-elevator-should-dispatch? 2 4 0) => #t)
      (check (fault-elevator-should-dispatch? 2 1 2000) => #t)
      (check (fault-elevator-should-dispatch? 2 1 100) => #f)
      ;; Bounded continuation arena (<= 4 slots, <= 1024 KiB)
      (check (continuation-arena-admit? 3 512 512) => #t)
      (check (continuation-arena-admit? 4 0 64) => #f)
      (check (continuation-arena-admit? 1 900 200) => #f)
      (check (continuation-arena-admit? 1 100 -1) => #f))

    (test-case "120Hz FrameQuantumBank isolation and Sealed Policy Evolution envelope"
      (let ((bank (frame-quantum-bank-create)))
        (check (frame-bank-remaining-us bank) => 4000)
        (check (frame-bank-ui-headroom-us bank) => 8333)
        ;; Foreground clamped to 1500 us per micro-quantum
        (check (frame-bank-admit-fg! bank 2000) => 1500)
        (check (frame-bank-admit-fg! bank 1500) => 1500)
        ;; Third 1500 us exceeds remaining 1000 us -> deferred (0)
        (check (frame-bank-admit-fg! bank 1500) => 0)
        (check (frame-quantum-bank-fg-deferred bank) => 1)
        ;; Calm background capped by min(1500, remaining=1000) = 1000 us
        (check (frame-bank-admit-bg! bank 1500) => 1000)
        (check (frame-bank-remaining-us bank) => 0)
        (check (frame-bank-ui-headroom-us bank) => 4333)
        ;; Reset with fg-waiting > 0 or host-pressure > 0 forces strictly 0 us background
        (frame-bank-reset-tick! bank 1 0)
        (check (frame-quantum-bank-frame-epoch bank) => 1)
        (check (frame-bank-admit-bg! bank 800) => 0)
        (frame-bank-reset-tick! bank 0 1)
        (check (frame-bank-admit-bg! bank 800) => 0)
        (check (fx>= (frame-quantum-bank-bg-denied-cnt bank) 2) => #t))
      ;; Two-sided Pareto micro-quantum window [800, 1500] us & monotonic trust-radius seal
      (let* ((base (make-default-sealed-policy))
             (good (make-sealed-epistemic-policy 3 12 8 1200 #f))
             (low  (make-sealed-epistemic-policy 3 12 8 200 #f))
             (high (make-sealed-epistemic-policy 3 12 8 2000 #f))
             (dist (make-sealed-epistemic-policy 3 12 8 1200 #t))
             (wide (make-sealed-epistemic-policy 3 16 8 1200 #f)))
        (check (policy-within-envelope? base) => #t)
        (check (policy-within-envelope? low) => #f)
        (check (policy-within-envelope? high) => #f)
        (check (policy-within-envelope? dist) => #f)
        ;; Valid tightening admitted
        (let ((p1 (evolve-policy-safe base good)))
          (check (sealed-epistemic-policy-trust-radius p1) => 12)
          ;; Widening trust-radius back to 16 rejected; out-of-envelope slices rejected
          (check (sealed-epistemic-policy-trust-radius (evolve-policy-safe p1 wide)) => 12)
          (check (sealed-epistemic-policy-slice-us (evolve-policy-safe p1 low)) => 1200)
          (check (sealed-epistemic-policy-slice-us (evolve-policy-safe p1 high)) => 1200)
          (check (sealed-epistemic-policy-distributed-active (evolve-policy-safe p1 dist)) => #f))))))
