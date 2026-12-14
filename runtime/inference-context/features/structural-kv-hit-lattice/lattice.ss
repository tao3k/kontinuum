;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.InferenceContext.Features.StructuralKvHitLattice
;;; Module:    `runtime/inference-context/features/structural-kv-hit-lattice/lattice.ss`
;;;
;;; 5-Mode Non-Prefix StructuralKvHitLattice (F1, F3, F4), Hybrid Frequency-Split
;;; Pyramidal Envelopes (F2), Associative Non-Commutative GDN Affine Monoid (F3),
;;; Sealed-Epoch Canonical C4 Distributed Reduction (F5) & Six-Guard Numerical
;;; EMUU-KV Admission Witness (F10). Pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        "../../types.ss")

(export
  pyramidal-envelope-merge
  pyramidal-envelope-upper-bound
  gdn-monoid-compose
  gdn-monoid-apply
  distributed-reduce-canonical-c4
  classify-structural-kv-hit
  org-gql-certify-kv-witness
  StructuralKvHitLattice.)

(declare (block) (standard-bindings) (extended-bindings))

(def (%l2-dist (a : :list) (b : :list))
  => :real
  (let lp ((xs a) (ys b) (acc 0.0))
    (if (or (null? xs) (null? ys))
      (sqrt acc)
      (let ((d (- (car xs) (car ys))))
        (lp (cdr xs) (cdr ys) (+ acc (* d d)))))))

(def (%l2-norm (a : :list))
  => :real
  (let lp ((xs a) (acc 0.0))
    (if (null? xs)
      (sqrt acc)
      (let ((x (car xs)))
        (lp (cdr xs) (+ acc (* x x)))))))

(def (%dot (a : :list) (b : :list))
  => :real
  (let lp ((xs a) (ys b) (acc 0.0))
    (if (or (null? xs) (null? ys))
      acc
      (lp (cdr xs) (cdr ys) (+ acc (* (car xs) (car ys)))))))

;; F2 (Theorem ICS-1 & ICS-6): exact min/max + Hierarchical Centroid-Ball + 2D radial max.
(def (pyramidal-envelope-merge (a : pyramidal-envelope) (b : pyramidal-envelope))
  => pyramidal-envelope
  (using ((ea a :- pyramidal-envelope)
          (eb b :- pyramidal-envelope))
    (let* ((mn (map min ea.k-min eb.k-min))
           (mx (map max ea.k-max eb.k-max))
           (mu (map (lambda (x y) (* 0.5 (+ x y))) ea.centroid eb.centroid))
           (rho (max (+ (%l2-dist ea.centroid mu) ea.radius)
                     (+ (%l2-dist eb.centroid mu) eb.radius)))
           (rmax (max ea.radial-max eb.radial-max)))
      (pyramidal-envelope mn mx mu rho rmax))))

(def (pyramidal-envelope-upper-bound (env : pyramidal-envelope)
                                     (q-slow : :list)
                                     (q-fast-norm : :real))
  => :real
  (using (e env :- pyramidal-envelope)
    (let* ((box-ub
            (let lp ((qs q-slow) (mns e.k-min) (mxs e.k-max) (acc 0.0))
              (if (or (null? qs) (null? mns) (null? mxs))
                acc
                (let ((q (car qs)))
                  (lp (cdr qs) (cdr mns) (cdr mxs)
                      (+ acc (* q (if (>= q 0.0) (car mxs) (car mns)))))))))
           (ball-ub
            (if (null? e.centroid)
              box-ub
              (+ (%dot q-slow e.centroid) (* (%l2-norm q-slow) e.radius))))
           (slow-tight (if (null? e.k-min) ball-ub (min box-ub ball-ub))))
      (+ slow-tight (* (abs q-fast-norm) e.radial-max)))))

;; F3 (Theorem ICS-7): GDN Affine State-Transition Monoid `(M, B)` (associative, non-commutative).
(def (gdn-monoid-compose (t1 : gdn-affine-monoid) (t2 : gdn-affine-monoid))
  => gdn-affine-monoid
  (using ((a t1 :- gdn-affine-monoid)
          (b t2 :- gdn-affine-monoid))
    (gdn-affine-monoid (* a.m-coeff b.m-coeff)
                       (+ (* a.b-bias b.m-coeff) b.b-bias))))

(def (gdn-monoid-apply (t : gdn-affine-monoid) (state : :real))
  => :real
  (using (a t :- gdn-affine-monoid)
    (+ (* a.m-coeff state) a.b-bias)))

;; F5 (Theorem ICS-8b): Sealed `(root, epoch)` canonical C4 VerifiedOrder reduction.
(def (distributed-reduce-canonical-c4 (expected-root : :string)
                                      (expected-epoch : :fixnum)
                                      (shards : :list)
                                      (combine : :procedure)
                                      init-val)
  (let ((all-valid?
         (let lp ((rest shards))
           => :boolean
           (if (null? rest)
             #t
             (let ((sh (car rest)))
               (if (and (fx= (cadr sh) expected-epoch)
                        (string=? (caddr sh) expected-root))
                 (lp (cdr rest))
                 #f))))))
    (if (not all-valid?)
      (values #f 'split-brain-stale-shard init-val)
      (let* ((ordered (c4-stable-sort shards (lambda (a b) (fx< (car a) (car b)))))
             (reduced
              (let lp ((rest ordered) (acc init-val))
                (if (null? rest)
                  acc
                  (lp (cdr rest) (combine acc (cadddr (car rest))))))))
        (values #t 'canonical-c4-reduced reduced)))))

;; F1, F3, F4: 5-Mode Non-Prefix Structural KV-Hit Lattice.
(def (classify-structural-kv-hit (track : :symbol)
                                 (anchor-match? : :boolean)
                                 (contiguous-prefix? : :boolean)
                                 (star-causal-orthogonal? : :boolean)
                                 (reordered-siblings? : :boolean)
                                 (gdn-sequential-reorder? : :boolean)
                                 (cold-tier-quantized? : :boolean)
                                 (kl-within-bound? : :boolean)
                                 (region-tokens : :fixnum)
                                 (blast-radius-tokens : :fixnum))
  => structural-kv-hit-decision
  (cond
    ((not anchor-match?)
     (structural-kv-hit-decision #f 'rejected 'stratum-zero-anchor-mismatch 0 region-tokens))
    ((and (eq? track 'strict-bit-zero-ulp) cold-tier-quantized?)
     (structural-kv-hit-decision #f 'rejected 'quantized-cold-forbidden-in-strict 0 region-tokens))
    ((and (eq? track 'strict-bit-zero-ulp) gdn-sequential-reorder?)
     (structural-kv-hit-decision #f 'rejected 'gdn-non-commutative-strict-forbidden 0 region-tokens))
    (contiguous-prefix?
     (structural-kv-hit-decision #t 'mode-0-prefix 'c4-ancestor-prefix-hit region-tokens 0))
    ((and star-causal-orthogonal? reordered-siblings?)
     (structural-kv-hit-decision #t 'mode-2-sibling 'c4-star-causal-sibling-isomorphism region-tokens 0))
    (star-causal-orthogonal?
     (structural-kv-hit-decision #t 'mode-1a-star 'c4-star-causal-canonical-origin-hit region-tokens 0))
    ((and (eq? track 'measure-conserving-splice) kl-within-bound?)
     (let ((kept (max 0 (fx- region-tokens blast-radius-tokens))))
       (if (fx> blast-radius-tokens 0)
         (structural-kv-hit-decision #t 'mode-3-diff 'opt-in-blast-radius-splice kept blast-radius-tokens)
         (structural-kv-hit-decision #t 'mode-1b-splice 'opt-in-delta-rope-splice region-tokens 0))))
    (else
     (structural-kv-hit-decision #f 'rejected 'non-orthogonal-strict-rejected 0 region-tokens))))

;; F10 (Theorem ICS-14a): Six-guard numerical binding before strict 0-ULP EMUU-KV mount.
(def (org-gql-certify-kv-witness (w : kv-numerical-witness))
  => :boolean
  (using (kw w :- kv-numerical-witness)
    (and kw.gql-text-matched?
         kw.same-model-weights?
         kw.same-context-cut?
         kw.same-c4-origin?
         kw.bpe-seam-certified?
         kw.discourse-intact?)))

(.def StructuralKvHitLattice.
  classify: classify-structural-kv-hit
  certify-kv-witness: org-gql-certify-kv-witness
  merge-envelope: pyramidal-envelope-merge
  envelope-upper-bound: pyramidal-envelope-upper-bound
  compose-gdn-monoid: gdn-monoid-compose
  apply-gdn-monoid: gdn-monoid-apply
  reduce-canonical-c4: distributed-reduce-canonical-c4)
