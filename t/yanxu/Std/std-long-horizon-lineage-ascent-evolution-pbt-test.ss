;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Hygienic POO Property-Based Testing, Empirical Asymptotic
;;; Complexity Verification & Zero-Allocation Hot-Path Benchmarks for Wave-10D
;;; Engine #22: `+long-horizon-lineage-ascent-evolution` (Ceilings XIX-XXI + M6/M7).

(import :std/test
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/long-horizon-lineage-ascent-evolution)

(export std-long-horizon-lineage-ascent-evolution-pbt-test)

(define-algorithm-spec LongHorizonTriadSpec. [AlgorithmVerificationSpec.]
  (engine: LongHorizonLineageAscentEvolution.)
  (feature: 'long-horizon-lineage-ascent-evolution)
  (zero-ulp?: #t)
  (properties
    ;; Ceiling XIX-A: Arbitrary long horizon stays fenced & drift resets at every seal
    (property "lineage-subhorizon-fence-and-milestone-drift-reset" (spec)
      (trials: 48) (seed: 5001)
      ((milestones (gen-fixnum-range 1 16))
       (drift      (gen-fixnum-range 1 3)))
      (let ((st (lineage-horizon-create 8 3 4096)))
        (let lp-m ((m 0) (ok? #t))
          (if (fx>= m milestones)
            (and ok?
                 (fx= (lineage-horizon-sealed-milestones st) milestones)
                 (fx= (lineage-horizon-segment-drift st) 0)
                 (fx= (lineage-horizon-dead-reads st) 0)
                 (fx<= (lineage-horizon-active-bytes st) 4096))
            (let ((a1 (lineage-horizon-advance! st drift))
                  (a2 (lineage-horizon-advance! st drift))
                  (s1 (lineage-horizon-seal-milestone! st #t 2048)))
              (lp-m (fx+ m 1) (and ok? a1 a2 s1)))))))

    ;; Ceiling XIX-B: Fail-closed past K_MAX fence and unverified seal does not clear drift
    (property "lineage-fail-closed-at-kmax-and-unverified-seal" (spec)
      (trials: 48) (seed: 5002)
      ((drift (gen-fixnum-range 1 3)))
      (let ((st (lineage-horizon-create 8 3 4096)))
        (let lp ((i 0))
          (when (fx< i 8)
            (lineage-horizon-advance! st drift)
            (lp (fx+ i 1))))
        (let ((over?  (lineage-horizon-advance! st drift))
              (unver? (lineage-horizon-seal-milestone! st #f 1024)))
          (and (not over?)
               (not unver?)
               (fx= (lineage-horizon-segment-steps st) 8)
               (fx= (lineage-horizon-segment-drift st) (fx* 8 drift))
               (fx= (lineage-horizon-sealed-milestones st) 0)))))

    ;; Ceiling XIX-C: Dusa bot dead-branch excision incurs 0 dead reads & advances epoch
    (property "lineage-dead-branch-excision-zero-contamination" (spec)
      (trials: 48) (seed: 5003)
      ((fails (gen-fixnum-range 1 24)))
      (let ((st (lineage-horizon-create 8 3 4096)))
        (let lp ((i 0))
          (when (fx< i fails)
            (lineage-horizon-advance! st 2)
            (lineage-horizon-excise-dead-branch! st)
            (lp (fx+ i 1))))
        (and (fx= (lineage-horizon-dead-reads st) 0)
             (fx= (lineage-horizon-segment-drift st) 0)
             (fx= (lineage-horizon-excised-branches st) fails)
             (fx= (lineage-horizon-epoch st) (fx+ 1 fails)))))

    ;; Ceiling XX-A: Semi-naive monotonic fixpoint saturates <= domain-cap with 0 redundant
    (property "ascent-semi-naive-finite-termination-and-zero-redundant" (spec)
      (trials: 48) (seed: 5004)
      ((bits-count (gen-fixnum-range 1 24)))
      (let ((st (ascent-fixpoint-create 32 1)))
        (let lp ((i 0))
          (when (fx< i bits-count)
            (ascent-fixpoint-delta-admit! st (fxarithmetic-shift-left 1 i) 1 #t)
            (lp (fx+ i 1))))
        ;; Re-feeding already known mask must be rejected with 0 redundant derivations
        (let ((dup? (ascent-fixpoint-delta-admit! st 1 1 #t)))
          (and (not dup?)
               (fx= (ascent-fixpoint-known-count st) bits-count)
               (fx<= (ascent-fixpoint-productive-steps st) 32)
               (fx= (ascent-fixpoint-redundant-derivations st) 0)
               (fx= (ascent-fixpoint-phantom-derivations st) 0)))))

    ;; Ceiling XX-B: Defect M6 defense rejects stale epoch & dead-branch facts cleanly
    (property "ascent-defect-m6-epoch-fence-and-retraction" (spec)
      (trials: 48) (seed: 5005)
      ((base-mask (gen-fixnum-range 1 15))
       (stale-bit (gen-fixnum-range 4 10)))
      (let ((st (ascent-fixpoint-create 48 1)))
        (ascent-fixpoint-delta-admit! st base-mask 1 #t)
        (ascent-fixpoint-lineage-retract! st (fxand base-mask 3))
        (let* ((stale-mask (fxarithmetic-shift-left 1 stale-bit))
               (r-stale (ascent-fixpoint-delta-admit! st stale-mask 1 #t))
               (r-dead  (ascent-fixpoint-delta-admit! st stale-mask 2 #f))
               (r-fresh (ascent-fixpoint-delta-admit! st stale-mask 2 #t)))
          (and (not r-stale)
               (not r-dead)
               r-fresh
               (fx= (ascent-fixpoint-epoch st) 2)
               (fx= (ascent-fixpoint-phantom-derivations st) 0)))))

    ;; Ceiling XX-C: Lattice join order-independence (confluence) & monotonic strata
    (property "ascent-lattice-join-confluent-and-stratum-monotonic" (spec)
      (trials: 48) (seed: 5006)
      ((m1 (gen-fixnum-range 1 255))
       (m2 (gen-fixnum-range 1 255))
       (s1 (gen-fixnum-range 1 6)))
      (let ((a (ascent-fixpoint-create 48 1))
            (b (ascent-fixpoint-create 48 1)))
        (ascent-fixpoint-delta-admit! a m1 1 #t)
        (ascent-fixpoint-delta-admit! a m2 1 #t)
        (ascent-fixpoint-delta-admit! b m2 1 #t)
        (ascent-fixpoint-delta-admit! b m1 1 #t)
        (ascent-fixpoint-advance-stratum! a s1)
        (let ((regress? (ascent-fixpoint-advance-stratum! a (fx- s1 1))))
          (and (fx= (ascent-fixpoint-known-mask a) (ascent-fixpoint-known-mask b))
               (not regress?)
               (fx= (ascent-fixpoint-stratum a) s1)))))

    ;; Ceiling XXI-A: Defect M7 firewall rejects Goodhart/stale/out-of-cone/over-delta
    (property "evolution-defect-m7-goodhart-firewall-atomic-rollback" (spec)
      (trials: 48) (seed: 5007)
      ((cand-e (gen-fixnum-range 100 900)))
      (let ((st (evolution-governor-create 6 1000 4096 16)))
        (let ((r1 (evolution-governor-evaluate! st 8 #t 0 #f 3 3 cand-e 2048))
              (r2 (evolution-governor-evaluate! st 8 #f 1 #t 9 0 cand-e 2048))
              (r3 (evolution-governor-evaluate! st 24 #t 1 #t 9 0 cand-e 2048))
              (r4 (evolution-governor-evaluate! st 8 #t 1 #t 9 1 cand-e 2048)))
          (and (not r1) (not r2) (not r3) (not r4)
               (fx= (evolution-governor-milestones st) 6)
               (fx= (evolution-governor-rollbacks st) 4)
               (fx= (evolution-governor-goodhart-accepted st) 0)))))

    ;; Ceiling XXI-B: Dual-sealed Pareto promotion monotonically improves milestones/energy
    (property "evolution-monotonic-pareto-promotion-and-accounting" (spec)
      (trials: 48) (seed: 5008)
      ((e-drop (gen-fixnum-range 10 200))
       (r-drop (gen-fixnum-range 64 512)))
      (let ((st (evolution-governor-create 4 1000 4096 16)))
        (let ((p1 (evolution-governor-evaluate! st 8 #t 1 #t 4 0 (fx- 1000 e-drop) (fx- 4096 r-drop)))
              (p2 (evolution-governor-evaluate! st 8 #t 1 #t 6 0 950 (fx- 4096 r-drop))))
          (and p1 p2
               (fx= (evolution-governor-milestones st) 6)
               (fx<= (evolution-governor-ram-kib st) (fx- 4096 r-drop))
               (fx= (fx+ (evolution-governor-promotions st)
                         (evolution-governor-rollbacks st))
                    (evolution-governor-generations st))
               (fx= (evolution-governor-goodhart-accepted st) 0)))))

    ;; Tri-Plane Coupled Dominance: Lineage + Ascent + Evolution end-to-end cycle
    (property "triplane-lineage-ascent-evolution-coupled-cycle" (spec)
      (trials: 48) (seed: 5009)
      ((drift (gen-fixnum-range 1 3))
       (delta (gen-fixnum-range 1 16)))
      (let ((lin (lineage-horizon-create 8 3 4096))
            (asc (ascent-fixpoint-create 48 1))
            (evo (evolution-governor-create 4 1000 4096 16)))
        (lineage-horizon-advance! lin drift)
        (ascent-fixpoint-delta-admit! asc #b1111 (lineage-horizon-epoch lin) #t)
        (lineage-horizon-seal-milestone! lin #t 2048)
        (evolution-governor-advance-epoch! evo)
        (let ((promoted? (evolution-governor-evaluate!
                           evo delta #t (evolution-governor-epoch evo) #t
                           5 0 900 3584)))
          (and promoted?
               (fx= (lineage-horizon-segment-drift lin) 0)
               (fx= (lineage-horizon-dead-reads lin) 0)
               (fx= (ascent-fixpoint-phantom-derivations asc) 0)
               (fx= (evolution-governor-milestones evo) 5)
               (fx= (evolution-governor-goodhart-accepted evo) 0)))))

    ;; Initial active bytes clamp: min(1024, max-active-bytes)
    (property "lineage-horizon-initial-active-bytes-clamped-to-cap" (spec)
      (trials: 16) (seed: 5010)
      ((small-cap (gen-fixnum-range 64 512))
       (large-cap (gen-fixnum-range 2048 8192)))
      (let ((s-small (lineage-horizon-create 8 3 small-cap))
            (s-large (lineage-horizon-create 8 3 large-cap)))
        (let ((ok-init (and (fx= (lineage-horizon-active-bytes s-small) small-cap)
                            (fx= (lineage-horizon-active-bytes s-large) 1024))))
          (lineage-horizon-seal-milestone! s-large #t (fx+ large-cap 4096))
          (let ((clamped-hi (lineage-horizon-active-bytes s-large)))
            (lineage-horizon-seal-milestone! s-large #t 512)
            (and ok-init
                 (fx= clamped-hi large-cap)
                 (fx= (lineage-horizon-active-bytes s-large) 512))))))

    ;; Ascent domain-cap clamp (<= 56) and Pareto energy tie-break (cand-e < champ-e)
    (property "ascent-cap-clamp-and-pareto-energy-tiebreak" (spec)
      (trials: 8) (seed: 5011)
      ((over-cap  (gen-fixnum-range 57 128))
       (small-cap (gen-fixnum-range 4 55)))
      (let ((st-over  (ascent-fixpoint-create over-cap 1))
            (st-small (ascent-fixpoint-create small-cap 1)))
        (and (fx= (s64vector-ref st-over 2) 56)
             (fx= (s64vector-ref st-small 2) small-cap)
             (evolution-pareto-dominates? 5 100 100 5 80 100)
             (not (evolution-pareto-dominates? 5 100 100 5 120 100))))))

  (complexity
    (complexity-law "ascent-semi-naive-delta-and-m6-fence-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (ascent-fixpoint-create 48 1))
      (op: (st _sz)
        (ascent-fixpoint-delta-admit! st #b10101 (ascent-fixpoint-epoch st) #t)
        (ascent-fixpoint-lineage-retract! st #b00001)
        (ascent-fixpoint-delta-admit! st #b10100 (ascent-fixpoint-epoch st) #t)))
    (complexity-law "evolution-dual-sealed-pareto-gate-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (evolution-governor-create 4 1000 4096 16))
      (op: (st _sz)
        (evolution-governor-evaluate! st 8 #t 0 #f 2 2 500 2048)
        (evolution-governor-evaluate! st 8 #t 1 #t 4 0 1000 4096)))))

(define-algorithm-test-suite
  std-long-horizon-lineage-ascent-evolution-pbt-test
  "Wave-10D +long-horizon-lineage-ascent-evolution (Ceilings XIX-XXI + M6/M7)"
  LongHorizonTriadSpec.)
