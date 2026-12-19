;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/residency-resonance
;;;
;;; Parametric Multi-Tier Pyramidal Residency Allocator (`500K` Single-Host &
;;; `2M-3M+` Distributed), Sealed Canonical `C4 VerifiedOrder` Distributed Softmax
;;; Reduction (F5), and Wait-Free CAS-COW `Context <-> Decode` Resonance Bus
;;; (RFC-0006 REQ-ICS-3, REQ-ICS-5, REQ-ICS-6, Theorems ICS-3/4/8a/8b, `[RED-NEG 74..75]`):
;;;   - Strictly ZERO raw mutexes, ZERO SpinLocks, ZERO top-level mutable globals.
;;;   - Wait-free CAS-COW snapshot publication via `:std/sync/atomic` (`atomic-box-cas!`).
;;;   - Enforces strict deadband hysteresis (`fold-thresh < promote-thresh`) AND
;;;     Maxwell's Demon observer cost guard (`observer-cost-ns <= expected-savings-ns`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        "../../ics-types.ss")

(export
  ics-compute-tier-one-bytes
  ics-compute-naive-flat-kv-bytes
  ics-plan-residency-tiers
  ics-shard-tile-admissible?
  ics-reduce-distributed-softmax-tiles
  (struct-out ics-resonance-bus)
  create-ics-resonance-bus
  ics-resonance-bus-snapshot
  ics-resonance-bus-region-tier
  ics-resonance-bus-step!
  ics-resonance-bus-telemetry)

;; --- 1. Parametric 500K Single-Host & 2M-3M+ Distributed Tier-1 Residency (Theorem ICS-3) ---

(def (ics-compute-tier-one-bytes
       (n-swa : :fixnum)
       (w-swa : :fixnum)
       (n-glob : :fixnum)
       (k-active : :fixnum)
       (l-ctx : :fixnum)
       (bytes-per-tok : :fixnum)
       (env-bytes-per-block : :fixnum)
       leaf-stride: (leaf-stride 32)) => :integer
  (let ((n-blocks (quotient (+ l-ctx (- leaf-stride 1)) leaf-stride)))
    (+ (* n-swa w-swa bytes-per-tok)
       (* n-glob k-active bytes-per-tok)
       (* n-blocks env-bytes-per-block))))

(def (ics-compute-naive-flat-kv-bytes
       (n-swa : :fixnum)
       (n-glob : :fixnum)
       (l-ctx : :fixnum)
       (bytes-per-tok : :fixnum)) => :integer
  (* (+ n-swa n-glob) l-ctx bytes-per-tok))

;; Deterministic greedy-optimal region tier placement under strict `budget-bytes`
;; and `k-active` token cap (`region-entries` is a list of `(id stratum token-len heat-score)`).
;; Stratum-0 anchors & highest-heat regions claim Tier-1; warm regions claim Tier-2;
;; remaining cold regions fold cleanly into lossless Tier-3 PackStore.
(def (ics-plan-residency-tiers
       (region-entries : :list)
       (n-swa : :fixnum)
       (w-swa : :fixnum)
       (n-glob : :fixnum)
       (k-active : :fixnum)
       (l-ctx : :fixnum)
       (bytes-per-tok : :fixnum)
       (env-bytes-per-block : :fixnum)
       (budget-bytes : :integer)
       warm-cap-tokens: (warm-cap-tokens 65536))
  => ics-residency-tier-plan
  (let* ((t1-bytes (ics-compute-tier-one-bytes
                     n-swa w-swa n-glob k-active l-ctx bytes-per-tok env-bytes-per-block))
         (naive-bytes (ics-compute-naive-flat-kv-bytes n-swa n-glob l-ctx bytes-per-tok))
         (ratio (if (> t1-bytes 0)
                  (fl/ (exact->inexact naive-bytes) (exact->inexact t1-bytes))
                  1.0))
         (sorted (c4-stable-sort
                   region-entries
                   (lambda (a b)
                     (let ((sa (cadr a)) (sb (cadr b))
                           (ha (cadddr a)) (hb (cadddr b)))
                       (cond
                        ((not (fx= sa sb)) (fx< sa sb)) ;; Stratum-0 strictly prioritized
                        ((not (fx= ha hb)) (fx> ha hb)) ;; Higher heat first
                        (else (string<? (car a) (car b))))))))
         (t1-rem k-active)
         (t2-rem warm-cap-tokens)
         (t1 '()) (t2 '()) (t3 '()))
    (for-each
      (lambda (entry)
        (let ((id (car entry))
              (toks (caddr entry)))
          (cond
           ((fx<= toks t1-rem)
            (set! t1-rem (fx- t1-rem toks))
            (set! t1 (cons id t1)))
           ((fx<= toks t2-rem)
            (set! t2-rem (fx- t2-rem toks))
            (set! t2 (cons id t2)))
           (else
            (set! t3 (cons id t3))))))
      sorted)
    (make-ics-residency-tier-plan
      t1-bytes
      naive-bytes
      ratio
      (<= t1-bytes budget-bytes)
      (reverse t1)
      (reverse t2)
      (reverse t3))))

;; --- 2. Sealed `(C4RootDigest, epoch)` Canonical Distributed Softmax Reduction (F5) ---

;; `[RED-NEG ICS-10]` & `[RED-NEG 75]`: Reject any tile with mismatched digest OR stale epoch.
(def (ics-shard-tile-admissible?
       (snap-digest : :string)
       (snap-epoch : :fixnum)
       (tile : ics-shard-partial-tile)) => :boolean
  (using (t tile :- ics-shard-partial-tile)
    (and (string=? t.root-digest snap-digest)
         (fx= t.epoch snap-epoch))))

;; Theorem ICS-8b: Reduces admitted partial Softmax tiles `(m_s, l_s, O_s)` strictly
;; in ascending `c4-order-idx` order regardless of network arrival order, yielding
;; bit-for-bit identical IEEE-754 FP32 output across all arrival permutations!
(def (ics-reduce-distributed-softmax-tiles
       (snap-digest : :string)
       (snap-epoch : :fixnum)
       (tiles : :list))
  => ics-distributed-reduce-result
  (let ((admitted '())
        (rejected 0))
    (for-each
      (lambda (t)
        (if (ics-shard-tile-admissible? snap-digest snap-epoch t)
          (set! admitted (cons t admitted))
          (set! rejected (fx+ rejected 1))))
      tiles)
    (let ((ordered (c4-stable-sort
                     admitted
                     (lambda (a b)
                       (fx< (ics-shard-partial-tile-c4-order-idx a)
                            (ics-shard-partial-tile-c4-order-idx b))))))
      (if (null? ordered)
        (make-ics-distributed-reduce-result 0 rejected '() -1e30 0.0 (make-f32vector 0 0.0))
        (let* ((first (car ordered))
               (dim (f32vector-length (ics-shard-partial-tile-out-f32 first)))
               (m-acc (ics-shard-partial-tile-max-logit first))
               (l-acc (ics-shard-partial-tile-sum-exp first))
               (o-acc (make-f32vector dim 0.0))
               (first-o (ics-shard-partial-tile-out-f32 first)))
          (do ((d 0 (fx+ d 1))) ((fx>= d dim))
            (f32vector-set! o-acc d (f32vector-ref first-o d)))
          (for-each
            (lambda (tile)
              (using (t tile :- ics-shard-partial-tile)
                (unless (fx= (f32vector-length t.out-f32) dim)
                  (error "ics-reduce-distributed-softmax-tiles: head-dim mismatch"
                         (f32vector-length t.out-f32) dim))
                (let* ((m-new (flmax m-acc t.max-logit))
                       (a-scale (if (fl> l-acc 0.0) (flexp (fl- m-acc m-new)) 0.0))
                       (b-scale (if (fl> t.sum-exp 0.0) (flexp (fl- t.max-logit m-new)) 0.0))
                       (l-new (fl+ (fl* l-acc a-scale) (fl* t.sum-exp b-scale))))
                  (do ((d 0 (fx+ d 1))) ((fx>= d dim))
                    (let ((v (fl+ (fl* (f32vector-ref o-acc d) a-scale)
                                  (fl* (f32vector-ref t.out-f32 d) b-scale))))
                      (f32vector-set! o-acc d v)))
                  (set! m-acc m-new)
                  (set! l-acc l-new))))
            (cdr ordered))
          ;; Normalize final accumulated numerator by `l-acc` when positive.
          (when (fl> l-acc 0.0)
            (let ((inv-l (fl/ 1.0 l-acc)))
              (do ((d 0 (fx+ d 1))) ((fx>= d dim))
                (f32vector-set! o-acc d (fl* (f32vector-ref o-acc d) inv-l)))))
          (make-ics-distributed-reduce-result
            (length ordered)
            rejected
            (map ics-shard-partial-tile-c4-order-idx ordered)
            m-acc
            l-acc
            o-acc))))))

;; --- 3. Wait-Free CAS-COW `Context <-> Decode` Resonance Bus (REQ-ICS-5) ---

(defstruct ics-resonance-bus
  ((fold-thresh    : :fixnum)
   (promote-thresh : :fixnum)
   (snap-box       : :t))  ;; `:std/sync/atomic` box holding immutable `ics-resonance-snapshot`
  transparent: #t
  final: #t)

(def (%clone-tier-table (src :~ hash-table?))
  (let ((dst (make-hash-table)))
    (hash-for-each (lambda (k v) (hash-put! dst k v)) src)
    dst))

;; Strict hysteresis enforced fail-closed at construction (`[RED-NEG ICS-5]`):
;; `fold-thresh < promote-thresh` is mandatory.
(def (create-ics-resonance-bus
       (anchor-digest : :string)
       verify-track: (verify-track +ics-track-strict-zero-ulp+)
       fold-thresh: (fold-thresh 25)
       promote-thresh: (promote-thresh 75)
       initial-tiers: (initial-tiers '()))
  => ics-resonance-bus
  (unless (fx< fold-thresh promote-thresh)
    (error "ics-resonance-bus: strict hysteresis violated (fold-thresh must be < promote-thresh)"
           fold-thresh promote-thresh))
  (let ((ht (make-hash-table)))
    (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) initial-tiers)
    (let ((snap (make-ics-resonance-snapshot
                  1 anchor-digest verify-track ht 0 0 0 0)))
      (make-ics-resonance-bus fold-thresh promote-thresh (make-atomic-box snap)))))

(def (ics-resonance-bus-snapshot (bus : ics-resonance-bus)) => ics-resonance-snapshot
  (atomic-box-ref (ics-resonance-bus-snap-box bus) (memory-order acquire)))

(def (ics-resonance-bus-region-tier
       (bus : ics-resonance-bus) (region-id : :string)
       default-tier: (default-tier +ics-tier-warm+)) => :symbol
  (let ((snap (ics-resonance-bus-snapshot bus)))
    (or (hash-get (ics-resonance-snapshot-region-tiers snap) region-id)
        default-tier)))

;; Wait-free CAS-COW state transition matching Lean 4 `guardedResonanceTransition`
;; and `publishResonanceSnapshotPatch` (Theorems 10, 11, 13):
;;   - Preserves immutable `anchor-digest` and `verify-track` across all updates.
;;   - Rejects net-negative observer overhead (`observer-cost-ns > expected-savings-ns`).
;;   - Holds tier unchanged inside deadband `(fold-thresh, promote-thresh)`.
(def (ics-resonance-bus-step!
       (bus : ics-resonance-bus)
       (region-id : :string)
       (heat-score : :fixnum)
       (observer-cost-ns : :fixnum)
       (expected-savings-ns : :fixnum)
       default-tier: (default-tier +ics-tier-warm+))
  => ics-resonance-decision
  (using (b bus :- ics-resonance-bus)
    (let loop ()
      (let* ((old (atomic-box-ref b.snap-box (memory-order acquire)))
             (old-tiers (ics-resonance-snapshot-region-tiers old))
             (cur-tier (or (hash-get old-tiers region-id) default-tier))
             (next-epoch (fx+ (ics-resonance-snapshot-epoch old) 1)))
        (let-values (((next-tier action dp df dh dm)
                      (cond
                       ((fx> observer-cost-ns expected-savings-ns)
                        (values cur-tier 'maxwell-blocked 0 0 0 1))
                       ((fx>= heat-score b.promote-thresh)
                        (values +ics-tier-hot+ 'promote 1 0 0 0))
                       ((fx<= heat-score b.fold-thresh)
                        (values +ics-tier-cold-folded+ 'fold 0 1 0 0))
                       (else
                        (values cur-tier 'deadband-hold 0 0 1 0)))))
          (let ((new-tiers (%clone-tier-table old-tiers)))
            (hash-put! new-tiers region-id next-tier)
            (let ((next-snap
                    (make-ics-resonance-snapshot
                      next-epoch
                      (ics-resonance-snapshot-anchor-digest old)
                      (ics-resonance-snapshot-verify-track old)
                      new-tiers
                      (fx+ (ics-resonance-snapshot-promotions old) dp)
                      (fx+ (ics-resonance-snapshot-folds old) df)
                      (fx+ (ics-resonance-snapshot-deadband-holds old) dh)
                      (fx+ (ics-resonance-snapshot-maxwell-blocks old) dm))))
              (if (eq? (atomic-box-compare-and-swap! b.snap-box old next-snap
                                                     (memory-order acquire-release))
                       old)
                (make-ics-resonance-decision region-id cur-tier next-tier action next-epoch)
                (loop)))))))))

(def (ics-resonance-bus-telemetry (bus : ics-resonance-bus)) => :list
  (let ((s (ics-resonance-bus-snapshot bus)))
    (list
      (cons 'epoch (ics-resonance-snapshot-epoch s))
      (cons 'anchor-digest (ics-resonance-snapshot-anchor-digest s))
      (cons 'verify-track (ics-resonance-snapshot-verify-track s))
      (cons 'promotions (ics-resonance-snapshot-promotions s))
      (cons 'folds (ics-resonance-snapshot-folds s))
      (cons 'deadband-holds (ics-resonance-snapshot-deadband-holds s))
      (cons 'maxwell-blocks (ics-resonance-snapshot-maxwell-blocks s)))))
