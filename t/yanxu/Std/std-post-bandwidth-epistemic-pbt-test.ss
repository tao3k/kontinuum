;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Hygienic POO Property-Based Testing, Empirical Asymptotic
;;; Time-Complexity Verification & Hot-Path Benchmarks for Wave-10A
;;; Post-Bandwidth Epistemic Convergence `Std.Algorithms` Engines:
;;;   - Engine #17: `+epistemic-tlb-slab` (`EpistemicTlbSlab.`)
;;;   - Engine #18: `+epistemic-governor` (`EpistemicGovernor.`)
;;;   - Post-Bandwidth upgrades to `+smooth-roofline`, `+residency-vm`, `+interval-pruner`.

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/smooth-roofline
        :tao3k/kontinuum/std/algorithms/residency-vm
        :tao3k/kontinuum/std/algorithms/interval-pruner)

(export std-post-bandwidth-epistemic-pbt-test)

;; =========================================================================
;; 1. Declarative POO Spec: EpistemicTlbSlabSpec. (Engine #17)
;; =========================================================================

(define-algorithm-spec EpistemicTlbSlabSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicTlbSlab.)
  (feature: 'epistemic-tlb-slab)
  (zero-ulp?: #t)
  (properties
    (property "cacheline-header-compensation-exact-modulo-alignment" (spec)
      (trials: 64) (seed: 2001)
      ((base-w   (gen-fixnum-range 0 255))
       (cell-idx (gen-fixnum-range 0 4095)))
      (let* ((pad  (pad-words-for-cacheline base-w))
             (addr (cell-aligned-byte-addr base-w cell-idx)))
        (and (fx>= pad 0)
             (fx< pad 16)
             (fx= (fxmodulo addr +cacheline-bytes+) 0))))

    (property "sixty-bit-unboxed-fixnum-and-seqlock-even-wrap" (spec)
      (trials: 64) (seed: 2002)
      ((raw-lo (gen-fixnum-range 0 1000000))
       (near-top (gen-fixnum-range 0 1)))
      (let* ((near-top? (fx= near-top 1))
             (seq0 (if near-top?
                     (fx- +gambit-fixnum-mask+ 1) ;; 2^60 - 2 (largest even 60-bit)
                     (fxarithmetic-shift-left (fxand raw-lo #xfffff) 1)))
             (seq-next (seqlock-next-even seq0)))
        (and (unboxed-fixnum-word? seq0)
             (unboxed-fixnum-word? seq-next)
             (fx= (fxand seq-next 1) 0)
             (if near-top? (fx= seq-next 0) (fx= seq-next (fx+ seq0 2))))))

    (property "five-lane-fwht-hamming-metric-laws-and-tail-exactness" (spec)
      (trials: 64) (seed: 2003)
      ((a0 (gen-fixnum-range 0 1000000))
       (a1 (gen-fixnum-range 0 1000000))
       (b0 (gen-fixnum-range 0 1000000))
       (b1 (gen-fixnum-range 0 1000000))
       (c0 (gen-fixnum-range 0 1000000))
       (bit-pos (gen-fixnum-range 0 15)))
      (let* ((tail-a (fxand a0 #xffff))
             (tail-b (fxxor tail-a (fxarithmetic-shift-left 1 bit-pos)))
             (d-self (fwht-hamming-distance a0 a1 a0 a1 tail-a a0 a1 a0 a1 tail-a))
             (d-ab   (fwht-hamming-distance a0 a1 a0 a1 tail-a b0 b1 b0 b1 tail-b))
             (d-ba   (fwht-hamming-distance b0 b1 b0 b1 tail-b a0 a1 a0 a1 tail-a))
             (d-ac   (fwht-hamming-distance a0 a1 a0 a1 tail-a c0 a1 c0 a1 tail-a))
             (d-cb   (fwht-hamming-distance c0 a1 c0 a1 tail-a b0 b1 b0 b1 tail-b))
             (d-tail (fwht-hamming-distance a0 a1 a0 a1 tail-a a0 a1 a0 a1 tail-b)))
        (and (fx= d-self 0)
             (fx= d-ab d-ba)
             (fx<= d-ab (fx+ d-ac d-cb))
             (fx= d-tail 1))))

    (property "dual-anchor-guard-and-monotonic-shrink-only-radius" (spec)
      (trials: 48) (seed: 2004)
      ((bisim (gen-fixnum-range 1 100000))
       (delta (gen-fixnum-range 1 16)))
      (let* ((slab (epistemic-tlb-slab-create 64))
             (q-mask (fx- (fxarithmetic-shift-left 1 delta) 1))
             (slot (epistemic-tlb-install!
                     slab bisim #x7 42
                     0 0 0 0 0
                     777 999 #x1 #t (lambda (k) (cons 'ok k)) 16))
             ;; Before counterexample: distance `delta <= 16` hits!
             (hit-before (epistemic-tlb-probe-slot slab bisim #x7 42 q-mask 0 0 0 0))
             ;; Counterexample at `delta` shrinks trustRadius to `delta - 1`
             (new-r (epistemic-tlb-record-counterexample! slab slot delta))
             ;; Re-probe at `delta` MUST fail closed (`-1`)!
             (hit-after (epistemic-tlb-probe-slot slab bisim #x7 42 q-mask 0 0 0 0))
             ;; Larger counterexample cannot widen radius!
             (still-r (epistemic-tlb-record-counterexample! slab slot 15)))
        (and (fx= hit-before slot)
             (fx= new-r (fx- delta 1))
             (fx= hit-after -1)
             (fx<= still-r new-r))))

    (property "probationary-upward-compile-two-hit-and-autonomy-firewall" (spec)
      (trials: 32) (seed: 2005)
      ((bisim (gen-fixnum-range 1 50000)))
      (let* ((slab (epistemic-tlb-slab-create 64))
             ;; R4/R5: 1st observation rejected, 2nd rejected if thermal hot, 2nd admitted if calm
             (obs1 (epistemic-tlb-record-observation! slab bisim #t))
             (obs2-hot (two-hit-compile-admitted? 2 #f))
             (obs2-ok (epistemic-tlb-record-observation! slab bisim #t))
             ;; SpecComplete slot: probation for hits 1 & 2, graduates on hit 3
             (s-spec (epistemic-tlb-install!
                       slab bisim #x3 1 0 0 0 0 0 101 202 #x10 #t (lambda (x) x)))
             (h1 (epistemic-tlb-record-hit! slab s-spec))
             (h2 (epistemic-tlb-record-hit! slab s-spec))
             (h3 (epistemic-tlb-record-hit! slab s-spec))
             ;; IntentOpen slot: MUST return -2 (never silently commits!)
             (b-open (fx+ bisim 1))
             (_ (epistemic-tlb-install!
                  slab b-open #x3 1 0 0 0 0 0 102 203 #x20 #f (lambda (x) x)))
             (open-res (epistemic-tlb-probe-slot slab b-open #x3 1 0 0 0 0 0)))
        (and (not obs1) (not obs2-hot) obs2-ok
             (eq? h1 'probation)
             (eq? h2 'probation)
             (eq? h3 'graduated-evict-residual)
             (fx= open-res -2)
             (epistemic-tlb-within-quota? slab))))

    (property "surgical-causal-cone-invalidation-sentinel-dispatch-and-subsumption-gc" (spec)
      (trials: 32) (seed: 2006)
      ((base-id (gen-fixnum-range 1 1000)))
      (let* ((slab (epistemic-tlb-slab-create 64))
             ;; Slot A reads symbol bit 0 (#x1); Slots B,C read symbol bits 1,2 (#x2, #x4)
             (sa (epistemic-tlb-install! slab base-id       1 1 0 0 0 0 0 1 1 #x1 #t (lambda (x) 'a)))
             (sb (epistemic-tlb-install! slab (fx+ base-id 1) 1 1 0 0 0 0 0 2 2 #x2 #t (lambda (x) 'b)))
             (sc (epistemic-tlb-install! slab (fx+ base-id 2) 1 1 0 0 0 0 0 3 3 #x4 #t (lambda (x) 'c)))
             ;; Edit only touches bit 0 (#x1) -> revokes ONLY slot A, keeping B & C warm!
             (revoked (epistemic-tlb-invalidate-cone! slab #x1))
             (pa (epistemic-tlb-probe-slot slab base-id 1 1 0 0 0 0 0))
             (pb (epistemic-tlb-probe-slot slab (fx+ base-id 1) 1 1 0 0 0 0 0))
             (pc (epistemic-tlb-probe-slot slab (fx+ base-id 2) 1 1 0 0 0 0 0))
             ;; Revoked slot handler MUST be safe sentinel procedure (never #f!)
             (ha (epistemic-tlb-dispatch-handler slab sa))
             ;; Lattice Subsumption GC merges (sb sc) into general slot sb -> reclaims 1
             (gc-reclaimed (epistemic-tlb-subsumption-gc! slab sb (list sb sc)))
             (pc-after-gc (epistemic-tlb-probe-slot slab (fx+ base-id 2) 1 1 0 0 0 0 0)))
        (and (fx= revoked 1)
             (fx= pa -1)
             (fx= pb sb)
             (fx= pc sc)
             (procedure? ha)
             (eq? (ha 'test) 'deopt-fallback)
             (fx= gc-reclaimed 1)
             (fx= pc-after-gc -1)))))

  (complexity
    (complexity-law "fwht-five-lane-hamming-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (cons (fxand n #xfffff) (fxand (fx* n 7) #xfffff)))
      (op: (st _n)
        (let ((a (car st)) (b (cdr st)))
          (fwht-hamming-distance a b a b 15 b a b a 7))))

    (complexity-law "epistemic-tlb-probe-const-time-across-capacity" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((slab (epistemic-tlb-slab-create n)))
          (epistemic-tlb-install! slab 12345 #x7 9 11 22 33 44 5 1 1 #x1 #t (lambda (x) x))
          slab))
      (op: (slab _n)
        (epistemic-tlb-probe-slot slab 12345 #x7 9 11 22 33 44 5))))

  (benchmarks
    (benchmark "fwht-five-lane-hamming-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 15.0)
      (setup: () (cons 1234567 7654321))
      (op: (st)
        (fwht-hamming-distance (car st) (cdr st) 17 31 9 (cdr st) (car st) 19 31 8)))

    (benchmark "epistemic-tlb-probe-slot-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 25.0)
      (setup: ()
        (let ((slab (epistemic-tlb-slab-create 1024)))
          (epistemic-tlb-install! slab 4242 #x7 3 100 200 300 400 7 99 88 #x1 #t (lambda (x) x))
          slab))
      (op: (slab)
        (epistemic-tlb-probe-slot slab 4242 #x7 3 100 200 300 400 7)))))

;; POO Inheritance Child Spec: verifies graduated-slot probe inherits all laws.
(define-algorithm-spec GraduatedTlbSlabSpec. [EpistemicTlbSlabSpec.]
  (properties
    (property "graduated-slot-stays-valid-across-gc" (spec)
      (trials: 16) (seed: 2010)
      ((bisim (gen-fixnum-range 1 10000)))
      (let* ((slab (epistemic-tlb-slab-create 64))
             (slot (epistemic-tlb-install! slab bisim 1 1 5 6 7 8 9 50 60 #x1 #t (lambda (x) 'grad))))
        (epistemic-tlb-record-hit! slab slot)
        (epistemic-tlb-record-hit! slab slot)
        (let ((r3 (epistemic-tlb-record-hit! slab slot)))
          (##gc)
          (and (eq? r3 'graduated-evict-residual)
               (fx= (epistemic-tlb-probe-slot slab bisim 1 1 5 6 7 8 9) slot)
               (eq? ((epistemic-tlb-dispatch-handler slab slot) 'k) 'grad)))))))

;; =========================================================================
;; 2. Declarative POO Spec: EpistemicGovernorSpec. (Engine #18)
;; =========================================================================

(define-algorithm-spec EpistemicGovernorSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicGovernor.)
  (feature: 'epistemic-governor)
  (zero-ulp?: #t)
  (properties
    (property "metric-inversion-zero-progress-exhaust-scores-zero-vcv" (spec)
      (trials: 48) (seed: 2101)
      ((silent (gen-fixnum-range 0 100))
       (extra  (gen-fixnum-range 1 100)))
      (let* ((tot (fx+ silent extra))
             (vcv-exhaust (epistemic-vcv 0.0 0 0.01))
             (vcv-no-commit (epistemic-vcv 128.0 0 0.01))
             (vcv-real (epistemic-vcv 64.0 2 0.5))
             (nsr (epistemic-nsr silent tot)))
        (and (fl= vcv-exhaust 0.0)
             (fl= vcv-no-commit 0.0)
             (fl> vcv-real 0.0)
             (fl>= nsr 0.0)
             (fl<= nsr 1.0))))

    (property "gain-calibration-gates-and-adaptive-non-regression" (spec)
      (trials: 48) (seed: 2102)
      ((direct (gen-fixnum-range 50 500))
       (alt    (gen-fixnum-range 50 500)))
      (let ((c-best (adaptive-regime-cost direct alt)))
        (and (fx<= c-best direct)
             (fx<= c-best alt)
             ;; Lean Thm 1 counterexample: k=3, d=1, compile=200, sym=10, direct=100 -> 330 > 200 -> #f!
             (not (jit-positive-roi? 3 1 200 10 100))
             ;; Amortization win: k=10, d=1, compile=200, sym=10, direct=100 -> 300 < 900 -> #t!
             (jit-positive-roi? 10 1 200 10 100)
             ;; 35% deopt circuit breaker
             (jit-circuit-breaker-tripped? 4 10)
             (not (jit-circuit-breaker-tripped? 3 10))
             ;; Cold prose ranker bypass (10% <= 20% -> rejected!) vs aligned (40% > 20% -> admitted!)
             (not (closed-set-ranker-admitted? 10 100 20 100))
             (closed-set-ranker-admitted? 40 100 20 100)
             ;; Lossless residual partition conservation + break-even
             (residual-partition-admitted? 900 100 1000 50 1)
             (not (residual-partition-admitted? 900 99 1000 50 1))
             ;; Cold-novelty fast bypass (R1)
             (cold-novelty-fast-bypass? #f #f 5)
             (not (cold-novelty-fast-bypass? #t #f 5)))))

    (property "frame-quantum-bank-preserves-vsync-margin-and-fg-isolation" (spec)
      (trials: 48) (seed: 2103)
      ((req-a (gen-fixnum-range 800 1500))
       (req-b (gen-fixnum-range 800 1500))
       (req-c (gen-fixnum-range 800 1500)))
      (let ((bank (frame-quantum-bank-create)))
        ;; Calm frame: bg gets up to 1500 us
        (let* ((bg1 (frame-bank-admit-bg! bank 1500))
               (bg2 (frame-bank-admit-bg! bank 500)) ;; exceeds 1500 calm cap -> 0
               ;; FG requests inside same frame never exceed 4000 us total
               (fg1 (frame-bank-admit-fg! bank req-a))
               (fg2 (frame-bank-admit-fg! bank req-b))
               (fg3 (frame-bank-admit-fg! bank req-c))
               (tot (fx+ (frame-quantum-bank-fg-used-us bank)
                         (frame-quantum-bank-bg-used-us bank)))
               (ui  (frame-bank-ui-headroom-us bank)))
          ;; Next tick with fgWaiting > 0 or hostPressure > 0: bg MUST get 0
          (frame-bank-reset-tick! bank 1 0)
          (let ((bg-fg-busy (frame-bank-admit-bg! bank 800)))
            (frame-bank-reset-tick! bank 0 1)
            (let ((bg-press (frame-bank-admit-bg! bank 800)))
              (and (fx= bg1 1500)
                   (fx= bg2 0)
                   (fx<= tot +vsync-frame-bank-cap-us+)
                   (fx>= ui (fx+ +vsync-ui-reserve-us+ +vsync-slc-guard-us+))
                   (fx= bg-fg-busy 0)
                   (fx= bg-press 0)
                   (vsync-jitter-yield? 1280 1000)
                   (not (vsync-jitter-yield? 1100 1000))))))))

    (property "three-trigger-elevator-routing-arena-and-sealed-policy-evolution" (spec)
      (trials: 48) (seed: 2104)
      ((slice-good (gen-fixnum-range 800 1500))
       (w-good     (gen-fixnum-range 1 16))
       (r-shrink   (gen-fixnum-range 0 10)))
      (let* ((cur (make-sealed-epistemic-policy 3 10 8 1200 #f))
             (cand-ok (make-sealed-epistemic-policy 4 r-shrink w-good slice-good #f))
             (cand-widen (make-sealed-epistemic-policy 3 14 8 1200 #f))
             (cand-wide-tree (make-sealed-epistemic-policy 3 10 64 1200 #f))
             (cand-dist (make-sealed-epistemic-policy 3 10 8 1200 #t)))
        (and ;; 3-trigger elevator
             (fault-elevator-should-dispatch? 0 1 0)
             (fault-elevator-should-dispatch? 5 4 100)
             (fault-elevator-should-dispatch? 5 1 2000)
             (not (fault-elevator-should-dispatch? 5 1 500))
             ;; Bounded continuation arena (<= 4 slots, <= 1024 KiB)
             (continuation-arena-admit? 3 768 256)
             (not (continuation-arena-admit? 4 512 128))
             (not (continuation-arena-admit? 2 900 256))
             ;; Symbolic-first routing & disjoint panel folding
             (eq? (symbolic-route-decision 0 1) 'pcore-zero-dram)
             (eq? (symbolic-route-decision 2 8) 'closed-set-narrow-panel)
             (disjoint-panel-foldable? #x1 #x2 #x4 #x8 1)
             (not (disjoint-panel-foldable? #x1 #x2 #x2 #x8 1))
             (not (disjoint-panel-foldable? #x1 #x2 #x4 #x8 2))
             ;; Sealed local policy evolution
             (equal? (evolve-policy-safe cur cand-ok) cand-ok)
             (equal? (evolve-policy-safe cur cand-widen) cur)
             (equal? (evolve-policy-safe cur cand-wide-tree) cur)
             (equal? (evolve-policy-safe cur cand-dist) cur)))))

  (complexity
    (complexity-law "frame-bank-admit-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (_n) (frame-quantum-bank-create))
      (op: (bank _n)
        (frame-bank-reset-tick! bank 0 0)
        (frame-bank-admit-fg! bank 1200)))

    (complexity-law "evolve-policy-safe-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (_n)
        (cons (make-default-sealed-policy)
              (make-sealed-epistemic-policy 4 12 12 1100 #f)))
      (op: (st _n)
        (evolve-policy-safe (car st) (cdr st)))))

  (benchmarks
    (benchmark "frame-bank-admit-fg-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 15.0)
      (setup: () (frame-quantum-bank-create))
      (op: (bank)
        (frame-bank-reset-tick! bank 0 0)
        (frame-bank-admit-fg! bank 1000)))

    (benchmark "fault-elevator-dispatch-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 10.0)
      (setup: () #t)
      (op: (_st)
        (fault-elevator-should-dispatch? 2 1 2000)))))

;; =========================================================================
;; 3. Declarative POO Spec: PostBandwidthUpgradedEnginesSpec.
;;    Verifies in-place post-bandwidth upgrades on SmoothRooflineOptimizer.,
;;    DemandPagedResidencyGovernor., and IntervalBoundPruner.
;; =========================================================================

(define-algorithm-spec PostBandwidthUpgradedEnginesSpec. [AlgorithmVerificationSpec.]
  (engine: SmoothRooflineOptimizer.)
  (feature: 'smooth-roofline-optimizer)
  (zero-ulp?: #t)
  (properties
    (property "vsync-pareto-clamp-and-no-allocate-bypass" (spec)
      (trials: 64) (seed: 2201)
      ((req-us (gen-fixnum-range 0 5000))
       (req-w  (gen-fixnum-range 1 64)))
      (let ((clamped (clamp-vsync-slice-us req-us))
            (w       (vsync-tree-width-clamp req-w 120)))
        (and (fx>= clamped 800)
             (fx<= clamped 1500)
             (vsync-microquantum-admissible? clamped 2)
             (not (vsync-microquantum-admissible? 200 1))
             (not (vsync-microquantum-admissible? 2000 2))
             (fx>= w 1)
             (fx<= w 12)
             (l3-dispatch-no-allocate? 4096)
             (not (l3-dispatch-no-allocate? 0)))))

    (property "slc-three-partition-quota-preserves-host-ui-headroom" (spec)
      (trials: 48) (seed: 2202)
      ((tlb (gen-fixnum-range 0 8))
       (lat (gen-fixnum-range 0 6))
       (cor (gen-fixnum-range 0 12)))
      (let* ((tot (fx+ tlb lat cor))
             (ok? (slc-partition-within-quota? tlb lat cor 32))
             (ui  (slc-host-ui-headroom-mib tlb lat cor 32)))
        (and (eq? ok? (fx<= tot 24))
             (if ok? (fx>= ui 8) (fx< ui 8)))))

    (property "margin-safe-attention-certificate-fail-closed" (spec)
      (trials: 48) (seed: 2203)
      ((m-int (gen-fixnum-range 0 100))
       (p-int (gen-fixnum-range 0 50)))
      (let* ((margin (fl* (exact->inexact m-int) 0.1))
             (pert   (fl* (exact->inexact p-int) 0.1))
             (cert   (margin-safe-attention-certify (fl+ 5.0 margin) 5.0 pert)))
        (if (fl> margin (fl* 2.0 pert))
          (eq? cert 'skip-safe)
          (eq? cert 'audit-full-ulp))))))

;; =========================================================================
;; Master gxtest Suite
;; =========================================================================

(define-algorithm-test-suite std-post-bandwidth-epistemic-pbt-test
  "Std.Algorithms Wave-10A Post-Bandwidth Epistemic Convergence POO PBT + Complexity + Bench"
  EpistemicTlbSlabSpec.
  GraduatedTlbSlabSpec.
  EpistemicGovernorSpec.
  PostBandwidthUpgradedEnginesSpec.)
