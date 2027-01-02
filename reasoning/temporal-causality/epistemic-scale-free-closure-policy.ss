;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
;;;
;;; Constitutional Law 17 — Pure Algebraic Policy & CLOS-MOP Engines for:
;;;   1. Scale-Free `O(|CausalCut|)` Selective Cold-Boot Materialization (`SC-1a..1c`),
;;;   2. Autonomous Dual-Sensor Entropy Continuum Governance & `L_global <= 5`
;;;      Union-Bound Floor (`SC-2a..2c`),
;;;   3. Defeat-Fenced Multi-Wave `Org/GQL` Causal DAG & `CertifiedSuper32`
;;;      Surviving-Anchor Projection (`SC-3a..3c`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `ScaleFreeAutonomousClosureSafety.lean`
;;;     (Theorems `SC-1a..3c` & `[RED-NEG-SC-1..6]`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsScaleFreeAutonomousClosureSpec.lean`
;;;     (`82/82` Lean, `84` artifacts `0`-byte drift, `8/8` Quint incl. 6/6 delta mutants).
;;;
;;; Strictly inside `Reasoning.temporal-causality`: ZERO `runtime/*` imports,
;;; ZERO Org syntax, ZERO raw I/O, ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +entropy-cert-rank-bounded-kl+
  +entropy-cert-rank-argmax-invariant+
  +entropy-cert-rank-zero-ulp-exact+
  +global-layer-union-bound-threshold+
  (struct-out scale-free-cold-cut-verdict)
  (struct-out dual-sensor-entropy-decision)
  (struct-out defeat-fenced-org-dag-plan)
  ScaleFreeColdCutPolicy.
  DualSensorEntropyFloorPolicy.
  DefeatFencedOrgDagGate.
  scale-free-evaluate-cold-cut      scale-free-evaluate-cold-cut$clos-generic
  entropy-floor-resolve-wave        entropy-floor-resolve-wave$clos-generic
  org-dag-filter-defeated-sections  org-dag-filter-defeated-sections$clos-generic
  model-global-union-bound-floor-rank
  effective-entropy-floor-rank
  scale-free-check-cold-cut
  dual-sensor-compute-entropy-decision
  defeat-fenced-org-dag-filter)

(def +entropy-cert-rank-bounded-kl+       0)
(def +entropy-cert-rank-argmax-invariant+ 1)
(def +entropy-cert-rank-zero-ulp-exact+   2)
(def +global-layer-union-bound-threshold+ 5)

;; ============================================================================
;; 1. Scale-Free `O(|CausalCut|)` Selective Cold-Boot Policy (`SC-1a..1c`)
;; ============================================================================

(defstruct scale-free-cold-cut-verdict
  ((admitted?          : :boolean)
   (reason             : :symbol)
   (total-vertices     : :fixnum)
   (cut-vertices       : :fixnum)
   (total-cold-bytes   : :fixnum)
   (cut-cold-bytes     : :fixnum)
   (cold-skip-pct      : :flonum)
   (full-manifest-reads : :fixnum)
   (zombies-in-cut     : :fixnum)
   (summary-loss-toks  : :fixnum)
   (drafter-seeded-n   : :fixnum)
   (scale-free-100x?   : :boolean))
  transparent: #t
  final: #t)

(def (scale-free-check-cold-cut
       (total-vertices : :fixnum)
       (total-cold-bytes : :fixnum)
       (cut-vertices : :fixnum)
       (cut-cold-bytes : :fixnum)
       (full-manifest-reads : :fixnum)
       (zombies-in-cut : :fixnum)
       (summary-loss-toks : :fixnum)
       (drafter-seeded-n : :fixnum)
       require-zero-full-manifest?: (req-zero-full? : :boolean := #t))
  => scale-free-cold-cut-verdict
  (let* ((skip-pct (if (fx> total-cold-bytes 0)
                     (fl* 100.0
                          (fl/ (exact->inexact (fxmax 0 (fx- total-cold-bytes cut-cold-bytes)))
                               (exact->inexact total-cold-bytes)))
                     0.0))
         (sf100?   (and (fx> total-cold-bytes 0)
                        (<= (* cut-cold-bytes 100) total-cold-bytes)))
         (reason
           (cond
             ((and req-zero-full? (fx> full-manifest-reads 0)) 'full-manifest-deser-rejected)
             ((fx> zombies-in-cut 0)                           'defeated-zombie-in-cut-rejected)
             ((fx> summary-loss-toks 0)                        'summary-loss-rejected)
             ((fx> cut-vertices total-vertices)                'cut-exceeds-total-vertices)
             ((fx> cut-cold-bytes total-cold-bytes)            'cut-exceeds-total-cold-bytes)
             ((fx< drafter-seeded-n cut-vertices)              'unseeded-drafter-cut-mismatch)
             (else                                             'scale-free-cold-cut-admitted))))
    (make-scale-free-cold-cut-verdict
      (eq? reason 'scale-free-cold-cut-admitted)
      reason
      total-vertices cut-vertices
      total-cold-bytes cut-cold-bytes
      skip-pct
      full-manifest-reads zombies-in-cut summary-loss-toks drafter-seeded-n
      sf100?)))

;; ============================================================================
;; 2. Autonomous Dual-Sensor Entropy Continuum & `L_global <= 5` Floor (`SC-2a..2c`)
;; ============================================================================

(defstruct dual-sensor-entropy-decision
  ((model-floor-rank    : :fixnum)
   (caller-floor-rank   : :fixnum)
   (effective-floor-rank : :fixnum)
   (next-gov-rank       : :fixnum)
   (effective-rank      : :fixnum)
   (zero-wave-spike?    : :boolean)
   (dwell-held?         : :boolean)
   (floor-clamped?      : :boolean)
   (reason              : :symbol))
  transparent: #t
  final: #t)

;; Exact Scheme mirror of Lean 4 `modelGlobalUnionBoundFloor`:
;; architectures with `1 <= num-global-layers <= 5` (e.g., 25 SWA + 5 Global MoE)
;; automatically enforce `ArgmaxInvariantCert.` (`rank >= 1`, `spike_cut >= 7.60 nats`)
;; so calm entropy can never drop them into the `0/24` single-needle collapse regime!
(def (model-global-union-bound-floor-rank (num-global-layers : :fixnum)) => :fixnum
  (if (and (fx> num-global-layers 0)
           (fx<= num-global-layers +global-layer-union-bound-threshold+))
    +entropy-cert-rank-argmax-invariant+
    +entropy-cert-rank-bounded-kl+))

(def (effective-entropy-floor-rank
       (caller-floor-rank : :fixnum)
       (num-global-layers : :fixnum)) => :fixnum
  (fxmax (fxmax 0 (fxmin 2 caller-floor-rank))
         (model-global-union-bound-floor-rank num-global-layers)))

(def (dual-sensor-compute-entropy-decision
       (h-eff-bits : :flonum)
       (h-lo-bits : :flonum)
       (h-hi-bits : :flonum)
       (hyst-bits : :flonum)
       (calm-dwell : :fixnum)
       (min-dwell : :fixnum)
       (cur-gov-rank : :fixnum)
       (caller-floor-rank : :fixnum)
       (num-global-layers : :fixnum))
  => dual-sensor-entropy-decision
  (let* ((m-flr (model-global-union-bound-floor-rank num-global-layers))
         (c-flr (fxmax 0 (fxmin 2 caller-floor-rank)))
         (e-flr (fxmax c-flr m-flr))
         (spike? (or (not (flfinite? h-eff-bits)) (fl> h-eff-bits h-hi-bits)))
         (mid?   (and (not spike?) (fl> h-eff-bits h-lo-bits)))
         (dwell-ok? (fx>= calm-dwell min-dwell))
         (nxt-g
           (cond
             (spike? +entropy-cert-rank-zero-ulp-exact+)
             (mid?
              (cond
                ((fx< cur-gov-rank 1) 1)
                ((and (fx= cur-gov-rank 2)
                      (fl<= (fl+ h-eff-bits hyst-bits) h-hi-bits)
                      dwell-ok?)
                 1)
                (else cur-gov-rank)))
             (else
              (cond
                ((and (fx= cur-gov-rank 2)
                      (fl<= (fl+ h-eff-bits hyst-bits) h-hi-bits)
                      dwell-ok?)
                 1)
                ((and (fx= cur-gov-rank 1)
                      (fl<= (fl+ h-eff-bits hyst-bits) h-lo-bits)
                      dwell-ok?)
                 0)
                (else cur-gov-rank)))))
         (eff-r   (fxmax e-flr nxt-g))
         (clamped? (fx> e-flr nxt-g))
         (held?   (and (not spike?) (not dwell-ok?) (fx= nxt-g cur-gov-rank) (fx> cur-gov-rank 0)))
         (rsn     (cond
                    (spike?   'zero-wave-bifurcation-tighten)
                    (clamped? 'floor-clamped-strict)
                    (held?    'anti-thrash-dwell-held)
                    ((fx< nxt-g cur-gov-rank) 'calm-hysteresis-relaxed)
                    ((fx> nxt-g cur-gov-rank) 'mid-entropy-tightened)
                    (else     'steady-state))))
    (make-dual-sensor-entropy-decision
      m-flr c-flr e-flr nxt-g eff-r spike? held? clamped? rsn)))

;; ============================================================================
;; 3. Defeat-Fenced Multi-Wave `Org/GQL` Causal DAG Gate (`SC-3a..3c`)
;; ============================================================================

(defstruct defeat-fenced-org-dag-plan
  ((admitted?                 : :boolean)
   (reason                    : :symbol)
   (surviving-section-ids     : :list)
   (stripped-defeated-ids     : :list)
   (surviving-anchor-ids      : :list)
   (stripped-defeated-anchors : :list)
   (surviving-edges           : :list)
   (has-cycle?                : :boolean))
  transparent: #t
  final: #t)

;; Kahn topological check (`SCC = 0` fail-closed, `Theorem SC-3b`) over surviving `(src . dst)` edges.
(def (%dag-has-cycle? (ids : :list) (edges : :list)) => :boolean
  (let ((indeg (make-hash-table))
        (ch    (make-hash-table))
        (self? #f))
    (for-each (lambda (id)
                (hash-put! indeg id 0)
                (hash-put! ch id '()))
              ids)
    (for-each
      (lambda (e)
        (let ((u (car e)) (v (cdr e)))
          (cond
            ((equal? u v) (set! self? #t))
            ((and (hash-key? indeg u) (hash-key? indeg v))
             (hash-put! indeg v (fx+ (hash-ref indeg v 0) 1))
             (hash-put! ch u (cons v (hash-ref ch u '())))))))
      edges)
    (if self?
      #t
      (let lp ((rem ids))
        (if (null? rem)
          #f
          (let ((ready (filter (lambda (id) (fx= (hash-ref indeg id 0) 0)) rem)))
            (if (null? ready)
              #t
              (let ((rset (make-hash-table)))
                (for-each
                  (lambda (u)
                    (hash-put! rset u #t)
                    (for-each
                      (lambda (v)
                        (hash-put! indeg v (fx- (hash-ref indeg v 0) 1)))
                      (hash-ref ch u '())))
                  ready)
                (lp (filter (lambda (id) (not (hash-key? rset id))) rem))))))))))

;; Pre-stratification defeat fence (`Theorems SC-3a/3b` & `[RED-NEG-SC-5..6]`):
;;   - Strips 100% of defeated IDs from candidate Org sections & `Super32` anchor IDs,
;;   - Filters causal `:AFTER:` / `:DEPENDS_ON:` edges strictly to surviving endpoints,
;;   - Rejects cyclic surviving subgraphs (`SCC != 0`) or empty surviving sets fail-closed!
(def (defeat-fenced-org-dag-filter
       (section-ids : :list)
       (anchor-ids : :list)
       (causal-edges : :list)
       (defeated-ids : :list))
  => defeat-fenced-org-dag-plan
  (let ((def-ht (make-hash-table))
        (surv-s '()) (strip-s '())
        (surv-a '()) (strip-a '())
        (surv-ht (make-hash-table)))
    (for-each (lambda (id) (when (string? id) (hash-put! def-ht id #t))) defeated-ids)
    (for-each
      (lambda (sid)
        (if (hash-key? def-ht sid)
          (set! strip-s (cons sid strip-s))
          (unless (hash-key? surv-ht sid)
            (hash-put! surv-ht sid #t)
            (set! surv-s (cons sid surv-s)))))
      section-ids)
    (for-each
      (lambda (aid)
        (if (hash-key? def-ht aid)
          (set! strip-a (cons aid strip-a))
          (set! surv-a (cons aid surv-a))))
      anchor-ids)
    (let* ((s-ids  (reverse surv-s))
           (st-s   (reverse strip-s))
           (s-ancs (reverse surv-a))
           (st-a   (reverse strip-a))
           (s-eds  (filter (lambda (e)
                             (and (pair? e)
                                  (hash-key? surv-ht (car e))
                                  (hash-key? surv-ht (cdr e))))
                           causal-edges))
           (cyc?   (and (pair? s-ids) (%dag-has-cycle? s-ids s-eds)))
           (rsn    (cond
                     ((null? s-ids) 'no-surviving-org-sections)
                     (cyc?          'cyclic-org-dag-rejected)
                     (else          'defeat-fenced-org-dag-admitted))))
      (make-defeat-fenced-org-dag-plan
        (eq? rsn 'defeat-fenced-org-dag-admitted)
        rsn s-ids st-s s-ancs st-a s-eds cyc?))))

;; ============================================================================
;; 4. Native POO + CLOS-MOP Prototypes & Generic Dispatch
;; ============================================================================

(.def (ScaleFreeColdCutPolicy. self [AlgorithmEngineBase.])
  feature-name:               'law17-scale-free-selective-cold-cut-policy
  implementation-name:        'zero-full-manifest-selective-cold-cut-gate
  zero-summary-loss?:         #t
  zero-full-manifest-deser?:  #t
  zero-defeated-zombies?:     #t
  evaluate:                   scale-free-check-cold-cut)

(.def (DualSensorEntropyFloorPolicy. self [AlgorithmEngineBase.])
  feature-name:               'law17-dual-sensor-entropy-continuum-floor-policy
  implementation-name:        'union-bound-global-layer-and-immutable-caller-floor
  zero-wave-spike-tighten?:   #t
  zero-tape-recompile-morph?: #t
  global-layer-threshold:     +global-layer-union-bound-threshold+
  resolve-wave:               dual-sensor-compute-entropy-decision)

(.def (DefeatFencedOrgDagGate. self [AlgorithmEngineBase.])
  feature-name:               'law17-defeat-fenced-org-dag-mcone-gate
  implementation-name:        'pre-stratification-defeat-fence-and-acyclic-anchor-gate
  zero-defeated-mcone-holes?: #t
  zero-defeated-super32-pin?: #t
  fail-closed-on-cycle?:      #t
  filter-dag:                 defeat-fenced-org-dag-filter)

(.defgeneric scale-free-evaluate-cold-cut
  (policy total-v total-b cut-v cut-b full-r zomb sloss seed-n))
(.defgeneric entropy-floor-resolve-wave
  (policy h-eff h-lo h-hi hyst dwell min-d cur-r cal-flr n-glob))
(.defgeneric org-dag-filter-defeated-sections
  (gate sec-ids anc-ids edges def-ids))

(without-observation
  (lambda ()
    (.defmethod (scale-free-evaluate-cold-cut (p (prototype ScaleFreeColdCutPolicy.))
                                              total-v total-b cut-v cut-b full-r zomb sloss seed-n)
      (scale-free-check-cold-cut total-v total-b cut-v cut-b full-r zomb sloss seed-n))

    (.defmethod (entropy-floor-resolve-wave (p (prototype DualSensorEntropyFloorPolicy.))
                                            h-eff h-lo h-hi hyst dwell min-d cur-r cal-flr n-glob)
      (dual-sensor-compute-entropy-decision h-eff h-lo h-hi hyst dwell min-d cur-r cal-flr n-glob))

    (.defmethod (org-dag-filter-defeated-sections (g (prototype DefeatFencedOrgDagGate.))
                                                  sec-ids anc-ids edges def-ids)
      (defeat-fenced-org-dag-filter sec-ids anc-ids edges def-ids))))
