;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Hygienic POO Property-Based Testing, Empirical Asymptotic
;;; Complexity Verification & Zero-Allocation Hot-Path Benchmarks for Wave-10B
;;; Engine #19: `+epistemic-frontier-kernels` (Ceilings VII-XV + Defects M1-M3).

(import :std/test
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-frontier-kernels)

(export std-epistemic-frontier-pbt-test)

(define-algorithm-spec EpistemicFrontierKernelsSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicFrontierKernels.)
  (feature: 'epistemic-frontier-kernels)
  (zero-ulp?: #t)
  (properties
    ;; Ceiling VII: Disjoint-cone confluent graph-diff wave bounds
    (property "graph-diff-wave-enforces-disjointness-and-bounds" (spec)
      (trials: 64) (seed: 3001)
      ((ma (gen-fixnum-range 0 255))
       (mb (gen-fixnum-range 0 255))
       (ops (gen-fixnum-range 1 24)))
      (let* ((disj? (graph-diff-cones-disjoint? ma mb))
             (dec   (graph-diff-wave-admit ops 1 7 7 disj? #t)))
        (and (eq? (graph-diff-wave-admit 4 0 6 7 #t #t) 'reject-stale-epoch)
             (eq? (graph-diff-wave-admit 4 3 7 7 #t #t) 'reject-retry-cap)
             (if (and (fx<= ops 16) disj?)
               (eq? dec 'commit-atomic-wave)
               (not (eq? dec 'commit-atomic-wave))))))

    ;; Ceiling VIII: Cross-repo capability confinement & probation gate
    (property "cartridge-zero-trust-capability-and-probation" (spec)
      (trials: 64) (seed: 3002)
      ((req (gen-fixnum-range 0 255))
       (cap (gen-fixnum-range 0 255))
       (passes (gen-fixnum-range 0 3)))
      (let* ((conf? (cartridge-capability-confined? req cap))
             (dec   (cartridge-admission-decision #t req cap #f passes)))
        (and (eq? (cartridge-admission-decision #t req cap #t 5) 'reject-revoked-namespace)
             (eq? (cartridge-admission-decision #f req cap #f 5) 'reject-invalid-seal)
             (cond
               ((not conf?) (eq? dec 'reject-capability-escalation))
               ((fx>= passes 1) (eq? dec 'admit-l0-active))
               (else (eq? dec 'admit-imported-probation))))))

    ;; Ceiling IX: Margin-certified depth-adaptive early-exit argmax preservation
    (property "depth-adaptive-exit-preserves-argmax-under-worst-case-perturbation" (spec)
      (trials: 64) (seed: 3003)
      ((z2 (gen-fixnum-range -500 500))
       (gap (gen-fixnum-range 0 200))
       (rem (gen-fixnum-range 0 100)))
      (let* ((z1 (fx+ z2 gap))
             (ok? (depth-adaptive-exit-safe? z1 z2 rem #t 900)))
        (and (not (depth-adaptive-exit-safe? z1 z2 rem #f 900))
             (not (depth-adaptive-exit-safe? z1 z2 rem #t 1600))
             (if ok?
               (fx> (fx- z1 rem) (fx+ z2 rem))
               (fx<= gap (fx* 2 rem))))))

    ;; Ceiling X + Defect M1: Witness-verified Unsat-Core & pre-exec refutation
    (property "counterfactual-refutation-blocks-unverified-peer-clauses-m1" (spec)
      (trials: 32) (seed: 3004)
      ((verified-flag (gen-fixnum-range 0 1))
       (nonempty-flag (gen-fixnum-range 0 1)))
      (let* ((ver? (fx= verified-flag 1))
             (ne?  (fx= nonempty-flag 1)))
        (and (eq? (unsat-core-clause-admissible? ver? ne?) (and ver? ne?))
             (not (unsat-core-clause-admissible? #f #t))
             (eq? (counterfactual-refute-decision #t #t #f) 'refute-pre-execution)
             (eq? (counterfactual-refute-decision #t #f #t) 'refute-cached-unsat-core)
             (eq? (counterfactual-refute-decision #t #f #f) 'pass-to-execution))))

    ;; Ceiling XI: Super-Byzantine CRDT semilattice laws & E-core anti-DoS cap
    (property "byzantine-crdt-semilattice-laws-and-antidos-cap" (spec)
      (trials: 64) (seed: 3005)
      ((a (gen-fixnum-range 0 1023))
       (b (gen-fixnum-range 0 1023))
       (c (gen-fixnum-range 0 1023))
       (us (gen-fixnum-range 0 800)))
      (and (fx= (crdt-semilattice-merge-mask a b) (crdt-semilattice-merge-mask b a))
           (fx= (crdt-semilattice-merge-mask (crdt-semilattice-merge-mask a b) c)
                (crdt-semilattice-merge-mask a (crdt-semilattice-merge-mask b c)))
           (fx= (crdt-semilattice-merge-mask a a) a)
           (if (fx> us 500)
             (eq? (byzantine-packet-admit-decision #t 1 7 us) 'drop-antidos-budget)
             (and (eq? (byzantine-packet-admit-decision #f 1 7 us) 'reject-byzantine-unproved)
                  (eq? (byzantine-packet-admit-decision #t 1 7 us) 'merge-crdt-verified)))))

    ;; Ceiling XII: Conservative verifier refinement & sovereign Godelian epoch
    (property "verifier-tactic-anchors-root-tcb-and-godelian-epoch-sovereignty" (spec)
      (trials: 64) (seed: 3006)
      ((root (gen-fixnum-range 1 255))
       (tactic (gen-fixnum-range 0 255)))
      (let* ((base (fxand root 1))
             (next (verifier-tactic-admit-decision base tactic root #t)))
        (and (verifier-refines-root? next root)
             (fx= (fxand next base) base)
             (fx= (godelian-epoch-advance 10 #f) 10)
             (fx= (godelian-epoch-advance 10 #t) 11))))

    ;; Ceiling XIII + Defect M2: Compositional affine fusion + bounds + effect fence
    (property "silicon-joint-synthesis-compositional-fusion-and-defect-m2" (spec)
      (trials: 64) (seed: 3007)
      ((s1 (gen-fixnum-range -16 16))
       (b1 (gen-fixnum-range -64 64))
       (s2 (gen-fixnum-range -16 16))
       (b2 (gen-fixnum-range -64 64))
       (x  (gen-fixnum-range -64 64)))
      (let ((fs (affine-op-compose-scale s2 s1))
            (fb (affine-op-compose-bias s2 b1 b2)))
        (and (fx= (affine-op-eval fs fb x)
                  (affine-op-eval s2 b2 (affine-op-eval s1 b1 x)))
             ;; Valid certified tile admitted
             (silicon-tile-certified? 3 #t 256 0 64 128 64 900 16 #f #f #f)
             ;; Defect M2: mutating past reversible fence strictly rejected
             (not (silicon-tile-certified? 3 #t 256 0 64 128 64 900 16 #f #f #t))
             ;; OOB, alias overlap, VSync overrun, missing No-Allocate strictly rejected
             (not (silicon-tile-certified? 3 #t 256 220 64 0 32 900 16 #f #f #f))
             (not (silicon-tile-certified? 2 #t 256 0 64 32 64 900 16 #f #f #f))
             (not (silicon-tile-certified? 3 #t 256 0 64 128 64 1600 16 #f #f #f))
             (not (silicon-tile-certified? 3 #t 256 0 64 128 64 900 16 #t #f #f)))))

    ;; Ceiling XIV: Exact reversible k-step cone rewind, disjoint isolation & monotonic epoch
    (property "reversible-cone-store-exact-rewind-and-disjoint-frame-independence" (spec)
      (trials: 64) (seed: 3008)
      ((d1 (gen-fixnum-range -100 100))
       (d2 (gen-fixnum-range -100 100))
       (db (gen-fixnum-range -100 100)))
      (let ((st (reversible-cone-store-create 4 16)))
        (reversible-apply-delta! st 0 d1)
        (reversible-apply-delta! st 1 db)
        (reversible-apply-delta! st 0 d2)
        (let* ((ep-before (reversible-cone-store-causal-epoch st))
               (rewound (reversible-rewind-cone! st 0))
               (ep-after (reversible-cone-store-causal-epoch st)))
          (and (fx= rewound 2)
               (fx= (reversible-cone-ref st 0) 0)
               (fx= (reversible-cone-ref st 1) db)
               (fx> ep-after ep-before)))))

    ;; Ceiling XV + Defect M3: Exact two-sided bijection, 0-bit entailment & lossy gate
    (property "semantic-residual-bijection-entailment-and-defect-m3-gate" (spec)
      (trials: 64) (seed: 3009)
      ((sym (gen-fixnum-range -5000 5000))
       (raw (gen-fixnum-range -5000 5000)))
      (let* ((res (semantic-residual-encode sym raw))
             (dec (semantic-residual-decode sym res)))
        (and (fx= dec raw)
             (fx= (semantic-residual-bit-cost (semantic-residual-encode sym sym) 256) 0)
             (semantic-residual-transport-admit? sym raw res 128 256 4096)
             (if (fx= sym raw)
               (semantic-residual-transport-admit? sym raw 0 128 256 4096)
               ;; Defect M3: dropping non-zero residual MUST be rejected
               (not (semantic-residual-transport-admit? sym raw 0 128 256 4096)))))))

  (complexity
    (complexity-law "silicon-tile-certification-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) n)
      (op: (n _sz)
        (silicon-tile-certified? 3 #t (fx+ 256 n) 0 64 128 64 900 16 #t #t #f)))

    (complexity-law "semantic-residual-bijection-gate-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) n)
      (op: (n _sz)
        (let ((r (semantic-residual-encode n (fx+ n 17))))
          (semantic-residual-transport-admit? n (fx+ n 17) r 128 256 4096)))))

  (benchmarks
    (benchmark "reversible-cone-apply-and-rewind-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 15.0)
      (setup: () (reversible-cone-store-create 4 8))
      (op: (st)
        (reversible-apply-delta! st 0 7)
        (reversible-apply-delta! st 0 -3)
        (reversible-rewind-cone! st 0)))

    (benchmark "silicon-tile-certify-and-residual-gate-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 15.0)
      (setup: () 42)
      (op: (sym)
        (let ((r (semantic-residual-encode sym 59)))
          (and (silicon-tile-certified? 3 #t 256 0 64 128 64 900 16 #t #t #f)
               (semantic-residual-transport-admit? sym 59 r 128 256 4096)))))))

(define-algorithm-test-suite std-epistemic-frontier-pbt-test
  "Std.Algorithms Wave-10B Epistemic Frontier Kernels (Ceilings VII-XV) POO PBT + Complexity + Bench"
  EpistemicFrontierKernelsSpec.)
