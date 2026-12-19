;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine #19: Pure-Gambit Zero-FFI
;;; Epistemic Frontier Kernels (`std/algorithms/epistemic-frontier-kernels.ss`).
;;;
;;; Formal Feature Name:        'epistemic-frontier-kernels
;;; Formal Implementation Name: 'pure-gambit-zero-ffi-ceilings-7-to-15-kernels
;;;
;;; Directly implements the machine-verified contracts of Ceilings VII-XV:
;;;   - VII  `NonAutoregressiveGraphDiffMorphismSafety.lean`
;;;   - VIII `CrossRepoProofCarryingCartridgeSafety.lean`
;;;   - IX   `MarginCertifiedDepthAdaptiveExitSafety.lean`
;;;   - X    `CounterfactualCausalRefutationSafety.lean` (incl. Defect M1)
;;;   - XI   `ByzantineProofCarryingEpistemicMeshSafety.lean`
;;;   - XII  `SelfEvolvingOracleGodelBoundarySafety.lean`
;;;   - XIII `EpistemicToSiliconJointSynthesisSafety.lean` (incl. Defect M2)
;;;   - XIV  `ReversibleEpistemicContinuationSafety.lean`
;;;   - XV   `SemanticResidualCompressionTransportSafety.lean` (incl. Defect M3)
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward runtime imports.
;;;   - 100% unboxed fixnum arithmetic + preallocated `s64vector` reversible store.
;;;   - Strictly `0.00 B/op` on compiled hot-path admission, merge, rewind & codec ops.

(import (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +frontier-max-wave-ops+
  +frontier-max-wave-retries+
  +frontier-vsync-max-us+
  +frontier-slc-max-mib+
  +frontier-ecore-antidos-max-us+
  +frontier-ui-headroom-min-us+
  ;; Ceiling VII: Non-Autoregressive Confluent Graph-Diff Waves
  graph-diff-cones-disjoint?
  graph-diff-wave-admit
  ;; Ceiling VIII: Cross-Repo Proof-Carrying Skill Cartridges
  cartridge-capability-confined?
  cartridge-seal-valid?
  cartridge-admission-decision
  ;; Ceiling IX: Margin-Certified Depth-Adaptive Early-Exit
  depth-adaptive-exit-safe?
  ;; Ceiling X: Counterfactual Causal Refutation & Defect M1 Defense
  unsat-core-clause-admissible?
  counterfactual-refute-decision
  ;; Ceiling XI: Super-Byzantine Proof-Carrying CRDT Mesh
  crdt-semilattice-merge-mask
  byzantine-packet-admit-decision
  ;; Ceiling XII: Inductively Sound Verifier Evolution & Godelian Boundary
  verifier-refines-root?
  verifier-tactic-admit-decision
  godelian-epoch-advance
  ;; Ceiling XIII: Proof-Carrying Epistemic-to-Silicon Joint Synthesis (Defect M2)
  affine-op-eval
  affine-op-compose-scale
  affine-op-compose-bias
  silicon-tile-bounds-safe?
  silicon-tile-alias-disjoint?
  silicon-tile-certified?
  ;; Ceiling XIV: Reversible Epistemic Continuation & Zero-Recompute Time-Travel
  (struct-out reversible-cone-store)
  reversible-cone-store-create
  reversible-cone-ref
  reversible-apply-delta!
  reversible-rewind-cone!
  ;; Ceiling XV: Bijective Semantic Residual Compression & Transport (Defect M3)
  semantic-residual-encode
  semantic-residual-decode
  semantic-residual-bit-cost
  semantic-residual-transport-admit?
  ;; Yuanxu POO Engine Descriptor
  EpistemicFrontierKernels.)

(def +frontier-max-wave-ops+ 16)
(def +frontier-max-wave-retries+ 2)
(def +frontier-vsync-max-us+ 1500)
(def +frontier-slc-max-mib+ 24)
(def +frontier-ecore-antidos-max-us+ 500)
(def +frontier-ui-headroom-min-us+ 4333)

;; =========================================================================
;; Ceiling VII: Non-Autoregressive Confluent Graph-Diff Wave Gate
;; =========================================================================

(def (graph-diff-cones-disjoint? (mask-a : :fixnum) (mask-b : :fixnum)) => :boolean
  (fx= (fxand mask-a mask-b) 0))

(def (graph-diff-wave-admit (op-count : :fixnum)
                            (retry-count : :fixnum)
                            (wave-epoch : :fixnum)
                            (live-epoch : :fixnum)
                            (cones-disjoint? : :boolean)
                            (staged-proof-ok? : :boolean)) => :symbol
  (cond
    ((not (fx= wave-epoch live-epoch)) 'reject-stale-epoch)
    ((or (fx<= op-count 0) (fx> op-count +frontier-max-wave-ops+)) 'reject-wave-cap)
    ((fx> retry-count +frontier-max-wave-retries+) 'reject-retry-cap)
    ((not cones-disjoint?) 'reject-overlapping-cone)
    ((not staged-proof-ok?) 'reject-unstaged-or-unproved)
    (else 'commit-atomic-wave)))

;; =========================================================================
;; Ceiling VIII: Cross-Repo Proof-Carrying Skill Cartridge Gate
;; =========================================================================

(def (cartridge-capability-confined? (req-cap-mask : :fixnum)
                                     (host-cap-ceiling : :fixnum)) => :boolean
  (fx= (fxand req-cap-mask (fxnot host-cap-ceiling)) 0))

(def (cartridge-seal-valid? (sig-ok? : :boolean)
                            (schema-epoch-match? : :boolean)
                            (iface-digest-match? : :boolean)
                            (grammar-digest-match? : :boolean)) => :boolean
  (and sig-ok? schema-epoch-match? iface-digest-match? grammar-digest-match?))

(def (cartridge-admission-decision (seal-ok? : :boolean)
                                   (req-cap : :fixnum)
                                   (host-cap : :fixnum)
                                   (revoked? : :boolean)
                                   (local-proof-passes : :fixnum)) => :symbol
  (cond
    (revoked? 'reject-revoked-namespace)
    ((not seal-ok?) 'reject-invalid-seal)
    ((not (cartridge-capability-confined? req-cap host-cap)) 'reject-capability-escalation)
    ((fx>= local-proof-passes 1) 'admit-l0-active)
    (else 'admit-imported-probation)))

;; =========================================================================
;; Ceiling IX: Margin-Certified Depth-Adaptive Early-Exit Gate
;; =========================================================================

;; Exact integer Lipschitz margin criterion (`MarginCertifiedDepthAdaptiveExitSafety.lean`):
;; z1 - z2 > 2 * rem-bound guarantees z1 + d1 > z2 + d2 for all |d1|, |d2| <= rem-bound.
(def (depth-adaptive-exit-safe? (z1 : :fixnum)
                                (z2 : :fixnum)
                                (rem-perturb-bound : :fixnum)
                                (recurrent-synced? : :boolean)
                                (slice-us : :fixnum)) => :boolean
  (and recurrent-synced?
       (fx>= rem-perturb-bound 0)
       (fx<= slice-us +frontier-vsync-max-us+)
       (fx> (fx- z1 z2) (fxarithmetic-shift-left rem-perturb-bound 1))))

;; =========================================================================
;; Ceiling X: Counterfactual Causal Refutation & Defect M1 Defense
;; =========================================================================

;; Closes Cross-Plane Defect M1: peer-supplied Unsat-Core clauses MUST carry
;; a locally verified proof witness before entering the refutation store.
(def (unsat-core-clause-admissible? (witness-verified? : :boolean)
                                    (clause-non-empty? : :boolean)) => :boolean
  (and witness-verified? clause-non-empty?))

(def (counterfactual-refute-decision (overapprox-sound? : :boolean)
                                     (violates-invariant? : :boolean)
                                     (matches-verified-unsat-core? : :boolean)) => :symbol
  (cond
    (matches-verified-unsat-core? 'refute-cached-unsat-core)
    ((and overapprox-sound? violates-invariant?) 'refute-pre-execution)
    (else 'pass-to-execution)))

;; =========================================================================
;; Ceiling XI: Super-Byzantine Proof-Carrying CRDT Mesh & Anti-DoS Gate
;; =========================================================================

(def (crdt-semilattice-merge-mask (local-mask : :fixnum)
                                  (peer-mask : :fixnum)) => :fixnum
  (fxior local-mask peer-mask))

(def (byzantine-packet-admit-decision (local-proof-ok? : :boolean)
                                      (req-cap : :fixnum)
                                      (host-cap : :fixnum)
                                      (ecore-verify-us : :fixnum)) => :symbol
  (cond
    ((fx> ecore-verify-us +frontier-ecore-antidos-max-us+) 'drop-antidos-budget)
    ((not local-proof-ok?) 'reject-byzantine-unproved)
    ((not (cartridge-capability-confined? req-cap host-cap)) 'reject-capability-escalation)
    (else 'merge-crdt-verified)))

;; =========================================================================
;; Ceiling XII: Inductively Sound Verifier Evolution & Godelian Boundary
;; =========================================================================

;; Conservative refinement: every state accepted by `cand-mask` must be
;; accepted by `root-tcb-mask` (`cand subset root`).
(def (verifier-refines-root? (cand-mask : :fixnum)
                             (root-tcb-mask : :fixnum)) => :boolean
  (fx= (fxand cand-mask (fxnot root-tcb-mask)) 0))

(def (verifier-tactic-admit-decision (fast-mask : :fixnum)
                                     (tactic-mask : :fixnum)
                                     (root-tcb-mask : :fixnum)
                                     (refinement-proved? : :boolean)) => :fixnum
  (if (and refinement-proved?
           (verifier-refines-root? tactic-mask root-tcb-mask))
    (fxior fast-mask tactic-mask)
    fast-mask))

(def (godelian-epoch-advance (cur-epoch : :fixnum)
                             (human-signed? : :boolean)) => :fixnum
  (if human-signed?
    (fx+ cur-epoch 1)
    cur-epoch))

;; =========================================================================
;; Ceiling XIII: Proof-Carrying Epistemic-to-Silicon Joint Synthesis (M2)
;; =========================================================================

(def (affine-op-eval (scale : :fixnum) (bias : :fixnum) (x : :fixnum)) => :fixnum
  (fx+ (fx* scale x) bias))

(def (affine-op-compose-scale (s2 : :fixnum) (s1 : :fixnum)) => :fixnum
  (fx* s2 s1))

(def (affine-op-compose-bias (s2 : :fixnum) (b1 : :fixnum) (b2 : :fixnum)) => :fixnum
  (fx+ (fx* s2 b1) b2))

(def (silicon-tile-bounds-safe? (buf-cap : :fixnum)
                                (r-start : :fixnum) (r-len : :fixnum)
                                (w-start : :fixnum) (w-len : :fixnum)) => :boolean
  (and (fx>= r-start 0) (fx> r-len 0)
       (fx>= w-start 0) (fx> w-len 0)
       (fx<= (fx+ r-start r-len) buf-cap)
       (fx<= (fx+ w-start w-len) buf-cap)))

(def (silicon-tile-alias-disjoint? (r-start : :fixnum) (r-len : :fixnum)
                                   (w-start : :fixnum) (w-len : :fixnum)) => :boolean
  (or (fx<= (fx+ w-start w-len) r-start)
      (fx<= (fx+ r-start r-len) w-start)))

;; Closes Cross-Plane Defect M2 via `(not mutates-past-fence?)`.
(def (silicon-tile-certified? (stages : :fixnum)
                              (semantic-witness-ok? : :boolean)
                              (buf-cap : :fixnum)
                              (r-start : :fixnum) (r-len : :fixnum)
                              (w-start : :fixnum) (w-len : :fixnum)
                              (exec-us : :fixnum)
                              (slc-mib : :fixnum)
                              (streams-exceed-slc? : :boolean)
                              (no-allocate-bypass? : :boolean)
                              (mutates-past-fence? : :boolean)) => :boolean
  (and (fx>= stages 2)
       semantic-witness-ok?
       (silicon-tile-bounds-safe? buf-cap r-start r-len w-start w-len)
       (silicon-tile-alias-disjoint? r-start r-len w-start w-len)
       (fx>= exec-us 0) (fx<= exec-us +frontier-vsync-max-us+)
       (fx>= slc-mib 0) (fx<= slc-mib +frontier-slc-max-mib+)
       (or (not streams-exceed-slc?) no-allocate-bypass?)
       (not mutates-past-fence?)))

;; =========================================================================
;; Ceiling XIV: Reversible Epistemic Continuation Causal-Cone Store
;; =========================================================================
;; Zero-allocation hot path: preallocated `s64vector` state + preallocated
;; per-cone undo stacks (`log-locs`, `log-diffs`, `log-len`) + monotonic epoch.

(defstruct reversible-cone-store
  ((vals        :- :s64vector)
   (cone-cap    :- :fixnum)
   (log-cap     :- :fixnum)
   (log-diffs   :- :s64vector) ;; flat [cone * log-cap + idx]
   (log-lens    :- :s64vector) ;; per-cone undo stack depth
   (causal-epoch :- :fixnum))
  final: #t)

(def (reversible-cone-store-create (n-cones : :fixnum) (log-cap : :fixnum))
  (make-reversible-cone-store
    (make-s64vector n-cones 0)
    n-cones
    log-cap
    (make-s64vector (fx* n-cones log-cap) 0)
    (make-s64vector n-cones 0)
    1))

(def (reversible-cone-ref (st : reversible-cone-store) (cone : :fixnum)) => :fixnum
  (s64vector-ref (reversible-cone-store-vals st) cone))

(def (reversible-apply-delta! (st : reversible-cone-store)
                              (cone : :fixnum)
                              (diff : :fixnum)) => :boolean
  (let* ((cap (reversible-cone-store-log-cap st))
         (lens (reversible-cone-store-log-lens st))
         (depth (s64vector-ref lens cone)))
    (if (fx>= depth cap)
      #f
      (let ((vals (reversible-cone-store-vals st))
            (diffs (reversible-cone-store-log-diffs st)))
        (s64vector-set! diffs (fx+ (fx* cone cap) depth) diff)
        (s64vector-set! lens cone (fx+ depth 1))
        (s64vector-set! vals cone (fx+ (s64vector-ref vals cone) diff))
        (set! (reversible-cone-store-causal-epoch st)
          (fx+ (reversible-cone-store-causal-epoch st) 1))
        #t))))

;; Surgical single-cone rewind: inverts strictly `cone` deltas in reverse order,
;; leaves every disjoint cone untouched (`0` recomputes), and strictly bumps
;; `causal-epoch` by `+1` to defeat ABA header replay.
(def (reversible-rewind-cone! (st : reversible-cone-store)
                              (cone : :fixnum)) => :fixnum
  (let* ((cap (reversible-cone-store-log-cap st))
         (lens (reversible-cone-store-log-lens st))
         (depth (s64vector-ref lens cone)))
    (if (fx<= depth 0)
      0
      (let ((vals (reversible-cone-store-vals st))
            (diffs (reversible-cone-store-log-diffs st))
            (base (fx* cone cap)))
        (let loop ((i (fx- depth 1))
                   (acc (s64vector-ref vals cone)))
          (if (fx< i 0)
            (begin
              (s64vector-set! vals cone acc)
              (s64vector-set! lens cone 0)
              (set! (reversible-cone-store-causal-epoch st)
                (fx+ (reversible-cone-store-causal-epoch st) 1))
              depth)
            (loop (fx- i 1)
                  (fx- acc (s64vector-ref diffs (fx+ base i))))))))))

;; =========================================================================
;; Ceiling XV: Bijective Semantic Residual Compression & Transport (M3)
;; =========================================================================

(def (semantic-residual-encode (sym-pred : :fixnum) (raw-val : :fixnum)) => :fixnum
  (fx- raw-val sym-pred))

(def (semantic-residual-decode (sym-pred : :fixnum) (residual : :fixnum)) => :fixnum
  (fx+ sym-pred residual))

(def (semantic-residual-bit-cost (residual : :fixnum)
                                 (residual-bit-width : :fixnum)) => :fixnum
  (if (fx= residual 0) 0 residual-bit-width))

;; Closes Cross-Plane Defect M3: rejects unwitnessed lossy packets whose
;; decoded value fails exact round-trip equivalence or exceeds raw bit budget.
(def (semantic-residual-transport-admit? (sym-pred : :fixnum)
                                         (raw-val : :fixnum)
                                         (sent-residual : :fixnum)
                                         (proof-bits : :fixnum)
                                         (residual-bit-width : :fixnum)
                                         (raw-tensor-bits : :fixnum)) => :boolean
  (let ((decoded (semantic-residual-decode sym-pred sent-residual))
        (sem-bits (fx+ proof-bits (semantic-residual-bit-cost sent-residual residual-bit-width))))
    (and (fx= decoded raw-val)
         (fx< sem-bits raw-tensor-bits))))

;; =========================================================================
;; Yuanxu POO Engine Descriptor
;; =========================================================================

(.def (EpistemicFrontierKernels. self [AlgorithmEngineBase.])
  feature-name: 'epistemic-frontier-kernels
  implementation-name: 'pure-gambit-zero-ffi-ceilings-7-to-15-kernels
  zero-ulp-exact?: #t
  (graph-diff-cones-disjoint? := graph-diff-cones-disjoint?)
  (graph-diff-wave-admit := graph-diff-wave-admit)
  (cartridge-capability-confined? := cartridge-capability-confined?)
  (cartridge-admission-decision := cartridge-admission-decision)
  (depth-adaptive-exit-safe? := depth-adaptive-exit-safe?)
  (unsat-core-clause-admissible? := unsat-core-clause-admissible?)
  (counterfactual-refute-decision := counterfactual-refute-decision)
  (crdt-semilattice-merge-mask := crdt-semilattice-merge-mask)
  (byzantine-packet-admit-decision := byzantine-packet-admit-decision)
  (verifier-refines-root? := verifier-refines-root?)
  (verifier-tactic-admit-decision := verifier-tactic-admit-decision)
  (godelian-epoch-advance := godelian-epoch-advance)
  (affine-op-eval := affine-op-eval)
  (affine-op-compose-scale := affine-op-compose-scale)
  (affine-op-compose-bias := affine-op-compose-bias)
  (silicon-tile-certified? := silicon-tile-certified?)
  (reversible-cone-store-create := reversible-cone-store-create)
  (reversible-apply-delta! := reversible-apply-delta!)
  (reversible-rewind-cone! := reversible-rewind-cone!)
  (semantic-residual-encode := semantic-residual-encode)
  (semantic-residual-decode := semantic-residual-decode)
  (semantic-residual-transport-admit? := semantic-residual-transport-admit?))

(force-object EpistemicFrontierKernels.)
