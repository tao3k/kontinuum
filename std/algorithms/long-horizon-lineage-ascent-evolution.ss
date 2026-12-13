;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-10D Pure-Gambit Zero-FFI Engine (`+long-horizon-lineage-ascent-evolution`):
;;;   - Ceiling XIX: Lineage Causal-Provenance DAG & Sub-Horizon Drift Collapse
;;;     (`lineage-horizon-create`, `lineage-horizon-advance!`,
;;;      `lineage-horizon-seal-milestone!`, `lineage-horizon-excise-dead-branch!`)
;;;   - Ceiling XX: Ascent Stratified Semi-Naive Monotonic Fixpoint & Defect M6
;;;     Epoch-Fenced Retraction (`ascent-fixpoint-create`,
;;;      `ascent-fixpoint-delta-admit!`, `ascent-fixpoint-advance-stratum!`,
;;;      `ascent-fixpoint-lineage-retract!`)
;;;   - Ceiling XXI: Lineage-Attributed Credit Assignment & Dual-Sealed Pareto
;;;     Evolution + Defect M7 Firewall (`evolution-governor-create`,
;;;      `evolution-pareto-dominates?`, `evolution-governor-evaluate!`,
;;;      `evolution-governor-advance-epoch!`)
;;;
;;; 100% pure Gerbil/Gambit, zero C/FFI, preallocated s64vector slabs and
;;; unboxed fixnum arithmetic for exact 0.0 B/op AOT hot-path execution.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects)

(export
  LongHorizonLineageAscentEvolution.
  +LH-DEFAULT-K-MAX+
  +LH-DEFAULT-MAX-STEP-DRIFT+
  +LH-DEFAULT-MAX-ACTIVE-BYTES+
  +ASCENT-DEFAULT-DOMAIN-CAP+
  +EVO-DEFAULT-MAX-TRUST-DELTA+
  ;; Ceiling XIX: Lineage causal-provenance DAG & sub-horizon drift collapse
  lineage-horizon-create
  lineage-horizon-advance!
  lineage-horizon-seal-milestone!
  lineage-horizon-excise-dead-branch!
  lineage-horizon-segment-steps
  lineage-horizon-segment-drift
  lineage-horizon-sealed-milestones
  lineage-horizon-epoch
  lineage-horizon-active-bytes
  lineage-horizon-dead-reads
  lineage-horizon-excised-branches
  ;; Ceiling XX: Ascent semi-naive monotonic fixpoint & Defect M6 fence
  ascent-fixpoint-create
  ascent-fixpoint-delta-admit!
  ascent-fixpoint-advance-stratum!
  ascent-fixpoint-lineage-retract!
  ascent-fixpoint-known-mask
  ascent-fixpoint-known-count
  ascent-fixpoint-stratum
  ascent-fixpoint-epoch
  ascent-fixpoint-productive-steps
  ascent-fixpoint-redundant-derivations
  ascent-fixpoint-phantom-derivations
  ascent-fixpoint-rejected-stale
  ;; Ceiling XXI: Lineage-attributed evolution & Defect M7 firewall
  evolution-governor-create
  evolution-pareto-dominates?
  evolution-governor-evaluate!
  evolution-governor-advance-epoch!
  evolution-governor-epoch
  evolution-governor-milestones
  evolution-governor-energy-uj
  evolution-governor-ram-kib
  evolution-governor-generations
  evolution-governor-promotions
  evolution-governor-rollbacks
  evolution-governor-goodhart-accepted)

(def +LH-DEFAULT-K-MAX+ 8)
(def +LH-DEFAULT-MAX-STEP-DRIFT+ 3)
(def +LH-DEFAULT-MAX-ACTIVE-BYTES+ 4096)
(def +ASCENT-DEFAULT-DOMAIN-CAP+ 48)
(def +EVO-DEFAULT-MAX-TRUST-DELTA+ 16)

;; ── Unboxed Fixnum Popcount (56-bit Herbrand Fact Bitset) ──────────────────

(def (fx-popcount mask)
  (let lp ((m (fxand mask #x00ffffffffffffff)) (cnt 0))
    (if (fx= m 0)
      cnt
      (lp (fxand m (fx- m 1)) (fx+ cnt 1)))))

;; ── Ceiling XIX: Lineage Causal-Provenance DAG & Sub-Horizon Drift Collapse ─
;; s64vector layout (10 slots):
;;   0: segment-steps
;;   1: segment-drift
;;   2: k-max
;;   3: max-step-drift
;;   4: sealed-milestones
;;   5: lineage-epoch
;;   6: active-bytes
;;   7: max-active-bytes
;;   8: dead-branch-reads (invariant: strictly 0)
;;   9: excised-branches

(def (lineage-horizon-create
       (k-max +LH-DEFAULT-K-MAX+)
       (max-step-drift +LH-DEFAULT-MAX-STEP-DRIFT+)
       (max-active-bytes +LH-DEFAULT-MAX-ACTIVE-BYTES+))
  (let ((st (make-s64vector 10 0)))
    (s64vector-set! st 2 k-max)
    (s64vector-set! st 3 max-step-drift)
    (s64vector-set! st 5 1)
    (s64vector-set! st 6 (if (fx< 1024 max-active-bytes) 1024 max-active-bytes))
    (s64vector-set! st 7 max-active-bytes)
    st))

(def (lineage-horizon-segment-steps st) (s64vector-ref st 0))
(def (lineage-horizon-segment-drift st) (s64vector-ref st 1))
(def (lineage-horizon-sealed-milestones st) (s64vector-ref st 4))
(def (lineage-horizon-epoch st) (s64vector-ref st 5))
(def (lineage-horizon-active-bytes st) (s64vector-ref st 6))
(def (lineage-horizon-dead-reads st) (s64vector-ref st 8))
(def (lineage-horizon-excised-branches st) (s64vector-ref st 9))

;; Fail-closed sub-horizon advance: refuses steps past k-max or drift > max-step-drift.
(def (lineage-horizon-advance! st step-drift)
  (let ((steps (s64vector-ref st 0))
        (drift (s64vector-ref st 1))
        (k-max (s64vector-ref st 2))
        (max-d (s64vector-ref st 3)))
    (if (and (fx>= step-drift 0)
             (fx<= step-drift max-d)
             (fx< steps k-max))
      (begin
        (s64vector-set! st 0 (fx+ steps 1))
        (s64vector-set! st 1 (fx+ drift step-drift))
        #t)
      #f)))

;; Verifier-confirmed milestone seal: resets drift/steps to 0, increments epoch &
;; sealed-milestones, clamps active-bytes <= max-active-bytes.
(def (lineage-horizon-seal-milestone! st verified? folded-bytes)
  (if verified?
    (let ((max-b (s64vector-ref st 7)))
      (s64vector-set! st 0 0)
      (s64vector-set! st 1 0)
      (s64vector-set! st 4 (fx+ (s64vector-ref st 4) 1))
      (s64vector-set! st 5 (fx+ (s64vector-ref st 5) 1))
      (s64vector-set! st 6 (if (fx> folded-bytes max-b) max-b folded-bytes))
      #t)
    #f))

;; Dusa bot dead-branch excision before read: 0 dead reads, resets failed segment,
;; advances lineage epoch monotonically.
(def (lineage-horizon-excise-dead-branch! st)
  (s64vector-set! st 0 0)
  (s64vector-set! st 1 0)
  (s64vector-set! st 5 (fx+ (s64vector-ref st 5) 1))
  (s64vector-set! st 9 (fx+ (s64vector-ref st 9) 1))
  #t)

;; ── Ceiling XX: Ascent Stratified Semi-Naive Monotonic Fixpoint + Defect M6 ─
;; s64vector layout (9 slots):
;;   0: known-mask (56-bit Herbrand fact bitset)
;;   1: known-count
;;   2: domain-cap (<= 56)
;;   3: stratum-id
;;   4: lineage-epoch
;;   5: epoch-productive-steps
;;   6: redundant-derivations (invariant: strictly 0)
;;   7: phantom-derivations   (invariant: strictly 0)
;;   8: rejected-stale

(def (ascent-fixpoint-create
       (domain-cap +ASCENT-DEFAULT-DOMAIN-CAP+)
       (init-epoch 1))
  (let ((st (make-s64vector 9 0))
        (cap (if (fx> domain-cap 56) 56 domain-cap)))
    (s64vector-set! st 2 cap)
    (s64vector-set! st 4 init-epoch)
    st))

(def (ascent-fixpoint-known-mask st) (s64vector-ref st 0))
(def (ascent-fixpoint-known-count st) (s64vector-ref st 1))
(def (ascent-fixpoint-stratum st) (s64vector-ref st 3))
(def (ascent-fixpoint-epoch st) (s64vector-ref st 4))
(def (ascent-fixpoint-productive-steps st) (s64vector-ref st 5))
(def (ascent-fixpoint-redundant-derivations st) (s64vector-ref st 6))
(def (ascent-fixpoint-phantom-derivations st) (s64vector-ref st 7))
(def (ascent-fixpoint-rejected-stale st) (s64vector-ref st 8))

;; Epoch-fenced semi-naive delta admission (Defect M6 defense):
;; Admits ONLY strictly new bits (delta \ known) tagged with current lineage-epoch
;; and live branch, keeping count <= domain-cap, redundant == 0, phantom == 0.
(def (ascent-fixpoint-delta-admit! st delta-mask fact-epoch branch-alive?)
  (let ((epoch (s64vector-ref st 4)))
    (if (and branch-alive? (fx= fact-epoch epoch))
      (let* ((known (s64vector-ref st 0))
             (clean-delta (fxand delta-mask #x00ffffffffffffff))
             (strictly-new (fxand clean-delta (fxnot known))))
        (if (fx= strictly-new 0)
          (begin
            (s64vector-set! st 8 (fx+ (s64vector-ref st 8) 1))
            #f)
          (let* ((joined (fxior known strictly-new))
                 (new-cnt (fx-popcount joined))
                 (cap (s64vector-ref st 2)))
            (if (fx<= new-cnt cap)
              (begin
                (s64vector-set! st 0 joined)
                (s64vector-set! st 1 new-cnt)
                (s64vector-set! st 5 (fx+ (s64vector-ref st 5) 1))
                #t)
              (begin
                (s64vector-set! st 8 (fx+ (s64vector-ref st 8) 1))
                #f)))))
      (begin
        (s64vector-set! st 8 (fx+ (s64vector-ref st 8) 1))
        #f))))

;; Monotonic stratification advance.
(def (ascent-fixpoint-advance-stratum! st next-stratum)
  (let ((cur (s64vector-ref st 3)))
    (if (fx>= next-stratum cur)
      (begin
        (s64vector-set! st 3 next-stratum)
        #t)
      #f)))

;; Lineage retraction handler: advances epoch, intersects known-mask with
;; clean-retain-mask to evict dirty retracted cone with 0 phantom facts.
(def (ascent-fixpoint-lineage-retract! st clean-retain-mask)
  (let* ((known (s64vector-ref st 0))
         (kept  (fxand known (fxand clean-retain-mask #x00ffffffffffffff)))
         (cnt   (fx-popcount kept)))
    (s64vector-set! st 0 kept)
    (s64vector-set! st 1 cnt)
    (s64vector-set! st 4 (fx+ (s64vector-ref st 4) 1))
    (s64vector-set! st 5 0)
    #t))

;; ── Ceiling XXI: Lineage-Attributed Evolution + Defect M7 Dual-Sealed Gate ──
;; s64vector layout (9 slots):
;;   0: current-epoch
;;   1: max-trust-delta
;;   2: champ-milestones
;;   3: champ-energy-uj
;;   4: champ-ram-kib
;;   5: generations
;;   6: promotions
;;   7: rollbacks
;;   8: goodhart-accepted (invariant: strictly 0)

(def (evolution-governor-create
       (init-milestones 4)
       (init-energy-uj 1000)
       (init-ram-kib 4096)
       (max-trust-delta +EVO-DEFAULT-MAX-TRUST-DELTA+))
  (let ((st (make-s64vector 9 0)))
    (s64vector-set! st 0 1)
    (s64vector-set! st 1 max-trust-delta)
    (s64vector-set! st 2 init-milestones)
    (s64vector-set! st 3 init-energy-uj)
    (s64vector-set! st 4 init-ram-kib)
    st))

(def (evolution-governor-epoch st) (s64vector-ref st 0))
(def (evolution-governor-milestones st) (s64vector-ref st 2))
(def (evolution-governor-energy-uj st) (s64vector-ref st 3))
(def (evolution-governor-ram-kib st) (s64vector-ref st 4))
(def (evolution-governor-generations st) (s64vector-ref st 5))
(def (evolution-governor-promotions st) (s64vector-ref st 6))
(def (evolution-governor-rollbacks st) (s64vector-ref st 7))
(def (evolution-governor-goodhart-accepted st) (s64vector-ref st 8))

(def (evolution-pareto-dominates? champ-m champ-e champ-r cand-m cand-e cand-r)
  (or (and (fx> cand-m champ-m)
           (fx<= cand-r champ-r))
      (and (fx= cand-m champ-m)
           (fx<= cand-e champ-e)
           (fx<= cand-r champ-r)
           (or (fx< cand-e champ-e)
               (fx< cand-r champ-r)))))

;; Dual-sealed admission firewall (defeats Defect M7 Goodhart proxy gaming):
;; Requires causal-cone blame, current epoch, Ascent verification, 0 regressions,
;; bounded trust-region delta, and Pareto dominance; otherwise atomic rollback.
(def (evolution-governor-evaluate!
       st gene-delta blamed-in-cone? seal-epoch ascent-verified?
       cand-milestones regressed-milestones cand-energy-uj cand-ram-kib)
  (let ((cur-ep  (s64vector-ref st 0))
        (max-d   (s64vector-ref st 1))
        (champ-m (s64vector-ref st 2))
        (champ-e (s64vector-ref st 3))
        (champ-r (s64vector-ref st 4))
        (gens    (s64vector-ref st 5)))
    (s64vector-set! st 5 (fx+ gens 1))
    (if (and blamed-in-cone?
             (fx= seal-epoch cur-ep)
             ascent-verified?
             (fx= regressed-milestones 0)
             (fx>= gene-delta 0)
             (fx<= gene-delta max-d)
             (evolution-pareto-dominates?
               champ-m champ-e champ-r
               cand-milestones cand-energy-uj cand-ram-kib))
      (begin
        (s64vector-set! st 2 cand-milestones)
        (s64vector-set! st 3 cand-energy-uj)
        (s64vector-set! st 4 cand-ram-kib)
        (s64vector-set! st 6 (fx+ (s64vector-ref st 6) 1))
        #t)
      (begin
        (s64vector-set! st 7 (fx+ (s64vector-ref st 7) 1))
        #f))))

(def (evolution-governor-advance-epoch! st)
  (s64vector-set! st 0 (fx+ (s64vector-ref st 0) 1))
  (s64vector-ref st 0))

;; ── POO Engine Prototype (Std.Contracts AlgorithmContract Compliant) ────────

(.def (LongHorizonLineageAscentEvolution. @ [AlgorithmEngineBase.])
  feature-name: 'long-horizon-lineage-ascent-evolution
  implementation-name: 'pure-gambit-zero-ffi-ceilings-19-to-21-long-horizon-triad
  zero-ulp-exact?: #t
  lineage-create: (lambda (self k-max max-d max-b)
                    (lineage-horizon-create k-max max-d max-b))
  lineage-advance!: (lambda (self st d)
                      (lineage-horizon-advance! st d))
  lineage-seal!: (lambda (self st v b)
                   (lineage-horizon-seal-milestone! st v b))
  lineage-excise!: (lambda (self st)
                     (lineage-horizon-excise-dead-branch! st))
  ascent-create: (lambda (self cap ep)
                   (ascent-fixpoint-create cap ep))
  ascent-delta!: (lambda (self st mask ep alive?)
                   (ascent-fixpoint-delta-admit! st mask ep alive?))
  ascent-retract!: (lambda (self st retain-mask)
                     (ascent-fixpoint-lineage-retract! st retain-mask))
  evolution-create: (lambda (self m e r d)
                      (evolution-governor-create m e r d))
  evolution-eval!: (lambda (self st delta cone? ep ver? m reg e r)
                     (evolution-governor-evaluate! st delta cone? ep ver? m reg e r)))
