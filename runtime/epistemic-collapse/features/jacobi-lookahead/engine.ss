;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
;;; Feature:   DisjointParallelJacobiLookahead (`(decode +jacobi-lookahead)`)
;;;
;;; Implements zero-extra-pass disjoint parallel Jacobi lookahead planning:
;;;   1. Exact Break-Even & Serial-Self-Draft Dominance Laws (exact integer
;;;      arithmetic, zero floating-point drift).
;;;   2. Disjoint Verification/Lookahead Partition (`V ∩ J = ∅`) with explicit
;;;      `committable-mask` (`1` for `V`, `0` for `J`), hardware Zero-Blit
;;;      capacity conservation (`|V| + |J| <= 8` on recurrent GDN Tree-WY,
;;;      `<= 16` on pure-attention), and guarded commit projection proving zero
;;;      KV/GDN contamination from any mutation inside `J`.
;;;   3. Zero-Extra-Expert-DRAM MoE Reuse confining `J`'s routed experts strictly
;;;      inside `V`'s already-loaded expert union (`J_experts ⊆ V_experts`,
;;;      `|V_experts ∪ J_experts| == |V_experts|`) with probability renormalization.
;;;   4. Online Break-Even ROI Gate shrinking `|J| -> 0` on incompressible
;;;      entropy storms with periodic single-slot canary re-probing and recovery.
;;;   5. Bounded Jacobi Fixed-Point N-Gram Pool + Pluggable `SubMsDraftSlotIface`
;;;      (compatible with shadow-draft / MTP / EAGLE lookahead candidate feeders)
;;;      and zero-allocation `still` telemetry sink.
;;;
;;; Strictly ZERO C/FFI imports, ZERO serving imports, ZERO raw mutexes, ZERO `Any`.

(import :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        "types.ss")

(export
  +jacobi-gdn-zero-blit-cap+
  +jacobi-pure-attn-tree-cap+
  +jacobi-default-max-lookahead-slots+
  +jacobi-default-max-neg-roi-streak+
  +jacobi-default-canary-interval+
  +jacobi-default-pool-capacity+
  +jacobi-telemetry-slot-planned-waves+
  +jacobi-telemetry-slot-active-j-slots+
  +jacobi-telemetry-slot-roi-shrinks+
  +jacobi-telemetry-slot-roi-canaries+
  +jacobi-telemetry-slot-moe-drops+
  +jacobi-telemetry-slot-contamination-blocks+
  +jacobi-telemetry-slot-pool-hits+
  +jacobi-telemetry-slot-pool-inserts+
  ;; Exact formal mathematical laws
  serial-self-draft-dominated?
  zero-extra-pass-tree-beats-baseline?
  jacobi-hardware-zero-blit-cap
  ;; Zero-contamination guarded commit projection
  jacobi-slot-committable?
  apply-disjoint-wave-commit!
  verify-disjoint-plan-invariants
  ;; Zero-extra-expert-DRAM MoE confinement
  dedup-expert-ids
  confine-lookahead-experts-to-verification-union
  jacobi-moe-wave-beats-baseline?
  ;; Bounded Jacobi N-Gram Lookahead Pool
  (struct-out jacobi-ngram-pool)
  make-jacobi-ngram-pool-empty
  jacobi-ngram-pool-insert!
  jacobi-ngram-pool-probe!
  jacobi-ngram-pool-reset!
  ;; Pluggable closure-backed Sub-ms Draft Slot adapter
  (struct-out closure-sub-ms-draft-slot)
  make-closure-sub-ms-draft-slot-iface
  ;; Planner & online break-even ROI governor
  (struct-out jacobi-lookahead-planner)
  jacobi-lookahead-planner-sub-ms-slot-opt
  create-jacobi-lookahead-planner
  make-jacobi-lookahead-planner-iface
  jacobi-plan-disjoint-wave!
  jacobi-observe-wave-outcome!
  jacobi-planner-roi-snapshot
  jacobi-planner-reset!
  jacobi-planner-attach-sub-ms-slot!
  jacobi-planner-set-b1-presync-fn!
  jacobi-planner-sync-b1-pre!
  jacobi-planner-set-b1-cooldown-stash-fn!
  jacobi-planner-stash-b1-cooldown!
  jacobi-planner-set-non-mtp-postsync-fn!
  jacobi-planner-sync-non-mtp-post!
  jacobi-planner-set-non-mtp-post-cooldown-stash-fn!
  jacobi-planner-stash-non-mtp-post-cooldown!
  mtp-non-mtp-wave-post-sync-count
  jacobi-planner-telemetry-snapshot
  DisjointJacobiLookaheadEngine.)

(def +jacobi-gdn-zero-blit-cap+           8)
(def +jacobi-pure-attn-tree-cap+          16)
(def +jacobi-default-max-lookahead-slots+ 4)
(def +jacobi-default-max-neg-roi-streak+  3)
(def +jacobi-default-canary-interval+     8)
(def +jacobi-default-pool-capacity+       256)

;; 128B cache-line-aligned `still` telemetry sink layout (16 x int64).
(def +jacobi-telemetry-slot-planned-waves+        0)
(def +jacobi-telemetry-slot-active-j-slots+       1)
(def +jacobi-telemetry-slot-roi-shrinks+          2)
(def +jacobi-telemetry-slot-roi-canaries+         3)
(def +jacobi-telemetry-slot-moe-drops+            4)
(def +jacobi-telemetry-slot-contamination-blocks+ 5)
(def +jacobi-telemetry-slot-pool-hits+            6)
(def +jacobi-telemetry-slot-pool-inserts+         7)

(def +jacobi-telemetry-sink+
  (make-still-telemetry-sink
    8
    '(jacobi-planned-waves
      jacobi-active-j-slots
      jacobi-roi-shrinks
      jacobi-roi-canaries
      jacobi-confined-moe-drops
      jacobi-contamination-blocks
      jacobi-pool-hits
      jacobi-pool-inserts)))

(def (%telemetry-inc! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! +jacobi-telemetry-sink+ slot delta)
  (void))

(def (%telemetry-set! (slot : :fixnum) (val : :fixnum)) => :void
  (telemetry-sink-record-slot! +jacobi-telemetry-sink+ slot val)
  (void))

(def (%telemetry-sum (slot : :fixnum)) => :fixnum
  (let-values (((_c sum _m _l) (telemetry-sink-read-slot +jacobi-telemetry-sink+ slot)))
    (:- sum :fixnum)))

(def (%telemetry-last (slot : :fixnum)) => :fixnum
  (let-values (((_c _s _m last) (telemetry-sink-read-slot +jacobi-telemetry-sink+ slot)))
    (:- last :fixnum)))

(def (jacobi-planner-telemetry-snapshot) => :list
  `((planned-waves        . ,(%telemetry-sum +jacobi-telemetry-slot-planned-waves+))
    (active-j-slots       . ,(%telemetry-last +jacobi-telemetry-slot-active-j-slots+))
    (roi-shrinks          . ,(%telemetry-sum +jacobi-telemetry-slot-roi-shrinks+))
    (roi-canaries         . ,(%telemetry-sum +jacobi-telemetry-slot-roi-canaries+))
    (confined-moe-drops   . ,(%telemetry-sum +jacobi-telemetry-slot-moe-drops+))
    (contamination-blocks . ,(%telemetry-sum +jacobi-telemetry-slot-contamination-blocks+))
    (pool-hits            . ,(%telemetry-sum +jacobi-telemetry-slot-pool-hits+))
    (pool-inserts         . ,(%telemetry-sum +jacobi-telemetry-slot-pool-inserts+))))

;; ============================================================================
;; 1. Exact Break-Even & Serial Self-Draft Impossibility Laws
;; ============================================================================

;; Serial self-drafting of depth `k-depth` cannot beat single-token baseline
;; even at 100% acceptance whenever `k-depth * t-draft + t-verify >= (k-depth + 1) * t-b1`.
(def (serial-self-draft-dominated? (k-depth : :fixnum)
                                   (t-draft : :fixnum)
                                   (t-verify : :fixnum)
                                   (t-b1 : :fixnum))
  => :boolean
  (and (fx>= k-depth 1)
       (fx> t-b1 0)
       (fx>= t-draft 0)
       (fx>= t-verify 0)
       (>= (+ (* k-depth t-draft) t-verify)
           (* (+ k-depth 1) t-b1))))

;; Zero-extra-pass parallel lookahead tree (`t-draft = 0`) with expected
;; accepted tokens `k-num / k-den` and wave time `t-b1 + t-extra` strictly beats
;; baseline `B=1` iff `k-den * (t-b1 + t-extra) < k-num * t-b1`
;; (equivalently `k-den * t-extra < (k-num - k-den) * t-b1` for `k-num >= k-den`).
(def (zero-extra-pass-tree-beats-baseline? (k-num : :fixnum)
                                           (k-den : :fixnum)
                                           (t-b1 : :fixnum)
                                           (t-extra : :fixnum))
  => :boolean
  (and (fx> k-den 0)
       (fx> t-b1 0)
       (fx>= t-extra 0)
       (fx>= k-num 0)
       (< (* k-den (+ t-b1 t-extra))
          (* k-num t-b1))))

;; Hardware Zero-Blit capacity conservation upper bound:
;; `8` slots on recurrent GDN Tree-WY backbones, `16` slots on pure-attention trees.
(def (jacobi-hardware-zero-blit-cap (recurrent-gdn? : :boolean)
                                    (requested-cap : :fixnum := 16))
  => :fixnum
  (let ((hw-cap (if recurrent-gdn? +jacobi-gdn-zero-blit-cap+ +jacobi-pure-attn-tree-cap+)))
    (fxmax 1 (fxmin hw-cap (fxmax 1 requested-cap)))))

;; ============================================================================
;; 2. Guarded Commit Projection & Disjoint Partition Verification
;; ============================================================================

;; True iff slot `idx` belongs strictly to the committable verification partition `V`.
(def (jacobi-slot-committable? (plan : jacobi-wave-plan) (idx : :fixnum))
  => :boolean
  (using (p plan :- jacobi-wave-plan)
    (and (fx>= idx 0)
         (fx< idx p.verify-count)
         (fx< idx (u8vector-length p.committable-mask))
         (fx= (u8vector-ref p.committable-mask idx) 1))))

;; Guarded state commit: copies ONLY slots with `idx < accepted-k` AND
;; `jacobi-slot-committable?` (`idx < verify-count`) into `committed-state`.
;; Any attempt to commit a lookahead slot (`idx >= verify-count`) is rejected and
;; recorded in `contamination-blocks`; mutating ANY `J` slot in `wave-values`
;; leaves `committed-state` bit-identical at every index!
(def (apply-disjoint-wave-commit! (plan : jacobi-wave-plan)
                                  (wave-values : :s32vector)
                                  (committed-state : :s32vector)
                                  (requested-accept-k : :fixnum))
  => :fixnum
  (using (p plan :- jacobi-wave-plan)
    (let* ((max-len  (fxmin (s32vector-length wave-values)
                            (s32vector-length committed-state)))
           (raw-k    (fxmax 0 requested-accept-k))
           (safe-v   (fxmin p.verify-count max-len))
           (safe-k   (fxmin raw-k safe-v)))
      (when (fx> raw-k p.verify-count)
        (%telemetry-inc! +jacobi-telemetry-slot-contamination-blocks+
                         (fx- raw-k p.verify-count)))
      (do ((i 0 (fx+ i 1))) ((fx>= i safe-k))
        (when (jacobi-slot-committable? p i)
          (s32vector-set! committed-state i (s32vector-ref wave-values i))))
      safe-k)))

;; Fail-closed structural invariant checker for a `jacobi-wave-plan`:
;;   - `1 <= verify-count <= total-slots <= capacity-cap`
;;   - `total-slots == verify-count + lookahead-count`
;;   - `committable-mask[i] == 1` iff `i < verify-count` and `0` iff `verify-count <= i < total-slots`
;;   - topological parent validity: `pars[0] = -1`, `0 <= pars[i] < i` for `1 <= i < total-slots`
;;   - strict non-contamination: no verification slot has a lookahead parent.
(def (verify-disjoint-plan-invariants (plan : jacobi-wave-plan))
  => :boolean
  (using (p plan :- jacobi-wave-plan)
    (and (fx>= p.verify-count 1)
         (fx>= p.lookahead-count 0)
         (fx= p.total-slots (fx+ p.verify-count p.lookahead-count))
         (fx<= p.total-slots p.capacity-cap)
         (fx>= (u8vector-length p.committable-mask) p.total-slots)
         (fx>= (s32vector-length p.slot-tokens) p.total-slots)
         (fx>= (s32vector-length p.slot-parents) p.total-slots)
         (fx= (s32vector-ref p.slot-parents 0) -1)
         (let lp ((i 0 :- :fixnum)) => :boolean
           (if (fx>= i p.total-slots)
             #t
             (let ((m   (u8vector-ref p.committable-mask i))
                   (par (s32vector-ref p.slot-parents i)))
               (cond
                 ((fx< i p.verify-count)
                  (and (fx= m 1)
                       (or (fx= i 0) (and (fx>= par 0) (fx< par i) (fx< par p.verify-count)))
                       (lp (fx+ i 1))))
                 (else
                  (and (fx= m 0)
                       (fx>= par 0)
                       (fx< par i)
                       (lp (fx+ i 1)))))))))))

;; ============================================================================
;; 3. Zero-Extra-Expert-DRAM MoE Reuse Confinement
;; ============================================================================

;; Order-preserving deduplication of fixnum expert IDs.
(def (dedup-expert-ids (ids : :list)) => :list
  (let ((seen (make-hash-table-eq)))
    (let lp ((xs ids) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((e (:- (car xs) :fixnum)))
          (if (hash-get seen e)
            (lp (cdr xs) acc)
            (begin
              (hash-put! seen e #t)
              (lp (cdr xs) (cons e acc)))))))))

;; Strictly confine lookahead sub-tree `J` expert routing to verification sub-tree
;; `V`'s already-loaded expert union (`J_experts ⊆ V_experts`):
;;   - Every expert in `j-experts-raw` not in `v-experts` is dropped (`dropped-count`).
;;   - If `j-weights-raw` is provided (matching length), surviving weights are
;;     renormalized to sum to `1.0` (or uniform over survivors if raw sum <= 0).
;;   - If the intersection is empty and `v-experts` is non-empty, falls back to the
;;     first loaded expert of `v-experts` with weight `1.0`, guaranteeing
;;     `|dedup(V ∪ J_confined)| == |dedup(V)|` and `extra-experts-count == 0`!
(def (confine-lookahead-experts-to-verification-union (v-experts : :list)
                                                      (j-experts-raw : :list)
                                                      (j-weights-raw : :list := '()))
  => jacobi-moe-confinement
  (let* ((v-dedup (dedup-expert-ids v-experts))
         (v-set   (make-hash-table-eq))
         (j-seen  (make-hash-table-eq))
         (has-w?  (and (pair? j-weights-raw)
                       (fx= (length j-weights-raw) (length j-experts-raw)))))
    (for-each (lambda (e) (hash-put! v-set (:- e :fixnum) #t)) v-dedup)
    (let lp ((es j-experts-raw)
             (ws (if has-w? j-weights-raw '()))
             (kept-e '())
             (kept-w '())
             (dropped 0))
      (if (null? es)
        (let* ((final-e (reverse kept-e))
               (raw-w   (reverse kept-w)))
          (when (fx> dropped 0)
            (%telemetry-inc! +jacobi-telemetry-slot-moe-drops+ dropped))
          (cond
            ((null? v-dedup)
             (make-jacobi-moe-confinement '() j-experts-raw '() '() dropped 0))
            ((null? final-e)
             ;; Fallback strictly inside `V`'s loaded union: 0 extra MoE DRAM!
             (make-jacobi-moe-confinement
               v-dedup j-experts-raw (list (car v-dedup)) '(1.0) dropped 0))
            (else
             (let* ((w-sum (let sum-lp ((xs raw-w) (s 0.0))
                             (if (null? xs) s
                               (sum-lp (cdr xs) (fl+ s (flmax 0.0 (:- (car xs) :flonum)))))))
                    (n-k   (length final-e))
                    (norm-w (if (fl> w-sum 0.0)
                              (map (lambda (w) (fl/ (flmax 0.0 (:- w :flonum)) w-sum)) raw-w)
                              (let ((u (fl/ 1.0 (exact->inexact n-k))))
                                (map (lambda (_) u) final-e)))))
               (make-jacobi-moe-confinement
                 v-dedup j-experts-raw final-e norm-w dropped 0)))))
        (let* ((e (:- (car es) :fixnum))
               (w (if has-w? (:- (car ws) :flonum) 1.0))
               (ws-next (if has-w? (cdr ws) '())))
          (if (and (hash-get v-set e) (not (hash-get j-seen e)))
            (begin
              (hash-put! j-seen e #t)
              (lp (cdr es) ws-next (cons e kept-e) (cons w kept-w) dropped))
            (lp (cdr es) ws-next kept-e kept-w
                (if (hash-get v-set e) dropped (fx+ dropped 1)))))))))

;; Coupled MoE + Lookahead dominance check:
;; Because `J` is strictly confined to `V`'s expert union, the deduplicated MoE
;; union cardinality is strictly `U = |dedup(V)|` regardless of `|J|`.
;; Strictly beats `B=1` iff `t_dense + c_exp * U < k_acc * (t_dense + c_exp * K)`.
(def (jacobi-moe-wave-beats-baseline? (t-dense : :flonum)
                                      (c-exp : :flonum)
                                      (full-k : :fixnum)
                                      (v-experts : :list)
                                      (expected-accept-k : :flonum))
  => :boolean
  (let ((u-v (length (dedup-expert-ids v-experts))))
    (and (fl> c-exp 0.0)
         (fl>= expected-accept-k 1.0)
         (fl< (fl+ t-dense (fl* c-exp (exact->inexact u-v)))
              (fl* expected-accept-k (fl+ t-dense (fl* c-exp (exact->inexact full-k))))))))

;; ============================================================================
;; 4. Bounded Jacobi Fixed-Point N-Gram Pool (Zero Heap Blowup)
;; ============================================================================

;; Fixed-capacity ring-evicted n-gram pool harvesting `non_committable` Jacobi
;; lookahead trajectories. Each anchor token maps to a compact `s32vector`
;; continuation of length `1..4`.
(defstruct jacobi-ngram-pool
  ((capacity  : :fixnum)
   (ring-keys : :s32vector)
   (ring-pos  : :fixnum)
   (ring-len  : :fixnum)
   (entries   : :t)
   (hits      : :fixnum)
   (inserts   : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#jacobi-ngram-pool)

(def (make-jacobi-ngram-pool-empty (capacity : :fixnum := +jacobi-default-pool-capacity+))
  => jacobi-ngram-pool
  (let ((cap (fxmax 16 (fxmin 4096 capacity))))
    (make-jacobi-ngram-pool cap (make-s32vector cap -1) 0 0 (make-hash-table-eq) 0 0)))

(def (jacobi-ngram-pool-reset! (pool : jacobi-ngram-pool)) => :void
  (using (p pool :- jacobi-ngram-pool)
    (do ((i 0 (fx+ i 1))) ((fx>= i p.capacity))
      (s32vector-set! p.ring-keys i -1))
    (set! p.ring-pos 0)
    (set! p.ring-len 0)
    (hash-clear! p.entries)
    (set! p.hits 0)
    (set! p.inserts 0))
  (void))

;; Insert a harvested continuation `seq` (`seq-len >= 1`) keyed by `anchor-tok`.
(def (jacobi-ngram-pool-insert! (pool : jacobi-ngram-pool)
                                (anchor-tok : :fixnum)
                                (seq : :s32vector)
                                (seq-len : :fixnum))
  => :fixnum
  (using (p pool :- jacobi-ngram-pool)
    (let ((n (fxmin (fxmin 4 (s32vector-length seq)) seq-len)))
      (if (or (fx< anchor-tok 0) (fx<= n 0))
        0
        (let ((copy (make-s32vector n 0)))
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (s32vector-set! copy i (s32vector-ref seq i)))
          (when (not (hash-get p.entries anchor-tok))
            (let ((evict-k (s32vector-ref p.ring-keys p.ring-pos)))
              (when (fx>= evict-k 0)
                (hash-remove! p.entries evict-k))
              (s32vector-set! p.ring-keys p.ring-pos anchor-tok)
              (set! p.ring-pos (fxmodulo (fx+ p.ring-pos 1) p.capacity))
              (when (fx< p.ring-len p.capacity)
                (set! p.ring-len (fx+ p.ring-len 1)))))
          (hash-put! p.entries anchor-tok copy)
          (set! p.inserts (fx+ p.inserts 1))
          (%telemetry-inc! +jacobi-telemetry-slot-pool-inserts+ 1)
          n)))))

;; Probe up to `max-j` lookahead candidate tokens for `anchor-tok` into `out-toks`.
(def (jacobi-ngram-pool-probe! (pool : jacobi-ngram-pool)
                               (anchor-tok : :fixnum)
                               (out-toks : :s32vector)
                               (max-j : :fixnum))
  => :fixnum
  (using (p pool :- jacobi-ngram-pool)
    (let ((entry (and (fx>= anchor-tok 0) (fx> max-j 0) (hash-get p.entries anchor-tok))))
      (if (not (s32vector? entry))
        0
        (let* ((ev (:- entry :s32vector))
               (n  (fxmin max-j (fxmin (s32vector-length ev) (s32vector-length out-toks)))))
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (s32vector-set! out-toks i (s32vector-ref ev i)))
          (when (fx> n 0)
            (set! p.hits (fx+ p.hits 1))
            (%telemetry-inc! +jacobi-telemetry-slot-pool-hits+ 1))
          n)))))

;; ============================================================================
;; 5. Pluggable Closure-Backed `SubMsDraftSlotIface`
;; ============================================================================

(defstruct closure-sub-ms-draft-slot
  ((propose-fn : :procedure)
   (observe-fn : :procedure)
   (reset-fn   : :procedure))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#closure-sub-ms-draft-slot)

(def (%csds-propose! (self : closure-sub-ms-draft-slot)
                     (anchor-tok : :fixnum) (out-toks : :s32vector) (max-j : :fixnum))
  => :fixnum
  (:- ((closure-sub-ms-draft-slot-propose-fn self) anchor-tok out-toks max-j) :fixnum))

(def (%csds-observe! (self : closure-sub-ms-draft-slot)
                     (committed-toks : :s32vector) (committed-len : :fixnum))
  => :void
  ((closure-sub-ms-draft-slot-observe-fn self) committed-toks committed-len)
  (void))

(def (%csds-reset! (self : closure-sub-ms-draft-slot)) => :void
  ((closure-sub-ms-draft-slot-reset-fn self))
  (void))

(implement SubMsDraftSlotIface closure-sub-ms-draft-slot
  (propose-lookahead! %csds-propose!)
  (observe-commit!    %csds-observe!)
  (reset-slot!        %csds-reset!))

(def (make-closure-sub-ms-draft-slot-iface (propose-fn : :procedure)
                                           (observe-fn : :procedure := (lambda (_ __) (void)))
                                           (reset-fn   : :procedure := (lambda () (void))))
  (SubMsDraftSlotIface (make-closure-sub-ms-draft-slot propose-fn observe-fn reset-fn)))

;; ============================================================================
;; 6. Disjoint Parallel Jacobi Lookahead Planner & Online Break-Even ROI Gate
;; ============================================================================

(defstruct jacobi-lookahead-planner
  ((max-lookahead-slots   : :fixnum)
   (max-neg-roi-streak    : :fixnum)
   (canary-interval       : :fixnum)
   (lookahead-budget      : :fixnum)
   (consecutive-neg-roi   : :fixnum)
   (waves-since-shrink    : :fixnum)
   (roi-shrink-count      : :fixnum)
   (roi-canary-count      : :fixnum)
   (roi-reexpand-count    : :fixnum)
   (planned-waves         : :fixnum)
   (ewma-accept-len       : :flonum)
   (ewma-overhead-ratio   : :flonum)
   (last-wave-canary?     : :boolean)
   (last-wave-had-j?      : :boolean)
   (pool                  : jacobi-ngram-pool)
   (sub-ms-slot-box       : :t)
   (b1-presync-box        : :t)
   (non-mtp-postsync-box  : :t)
   (b1-cd-stash-box       : :t)
   (non-mtp-cd-stash-box  : :t)
   (scratch-j-toks        : :s32vector)
   (state-gen-ab          : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#jacobi-lookahead-planner)

(def (jacobi-lookahead-planner-sub-ms-slot-opt (planner : jacobi-lookahead-planner))
  (atomic-box-ref (jacobi-lookahead-planner-sub-ms-slot-box planner) (memory-order acquire)))

(def (create-jacobi-lookahead-planner
       (initial-budget      : :fixnum := 2)
       (max-lookahead-slots : :fixnum := +jacobi-default-max-lookahead-slots+)
       (max-neg-roi-streak  : :fixnum := +jacobi-default-max-neg-roi-streak+)
       (canary-interval     : :fixnum := +jacobi-default-canary-interval+)
       (pool-capacity       : :fixnum := +jacobi-default-pool-capacity+)
       (sub-ms-slot-opt     : :t := #f))
  => jacobi-lookahead-planner
  (let* ((max-j   (fxmax 0 (fxmin 8 max-lookahead-slots)))
         (init-b  (fxmax 0 (fxmin max-j initial-budget)))
         (streak  (fxmax 1 max-neg-roi-streak))
         (c-int   (fxmax 1 canary-interval))
         (slot    (if (and sub-ms-slot-opt (SubMsDraftSlotIface? sub-ms-slot-opt))
                    sub-ms-slot-opt
                    #f)))
    (make-jacobi-lookahead-planner
      max-j streak c-int init-b
      0 0 0 0 0 0
      1.0 1.0 #f #f
      (make-jacobi-ngram-pool-empty pool-capacity)
      (make-atomic-box slot)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-s32vector 16 0)
      (make-atomic-fxbox 0))))

(def (jacobi-planner-attach-sub-ms-slot! (planner : jacobi-lookahead-planner) slot-opt) => :boolean
  (if (or (not slot-opt) (SubMsDraftSlotIface? slot-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-sub-ms-slot-box planner) slot-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-set-b1-presync-fn! (planner : jacobi-lookahead-planner) fn-opt) => :boolean
  (if (or (not fn-opt) (procedure? fn-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-b1-presync-box planner) fn-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-sync-b1-pre! (planner : jacobi-lookahead-planner) (cur-tok : :fixnum)) => :void
  (let ((fn (atomic-box-ref (jacobi-lookahead-planner-b1-presync-box planner) (memory-order acquire))))
    (when (procedure? fn) (fn cur-tok)))
  (void))

(def (jacobi-planner-set-b1-cooldown-stash-fn! (planner : jacobi-lookahead-planner) fn-opt) => :boolean
  (if (or (not fn-opt) (procedure? fn-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-b1-cd-stash-box planner) fn-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-stash-b1-cooldown! (planner : jacobi-lookahead-planner) (cur-tok : :fixnum)) => :void
  (let ((fn (atomic-box-ref (jacobi-lookahead-planner-b1-cd-stash-box planner) (memory-order acquire))))
    (when (procedure? fn) (fn cur-tok)))
  (void))

;; Pure Lean-bound post-wave MTP catch-up token count for non-MTP `B >= 2` waves
;; (`mtpNonMtpWavePostSyncCount` in `AboveShannonFrechetHorizonMtpCoherenceAndFreerideLaw.lean`):
;; returns `0` on `n-acc = 1` (zero extra CBs!) and `n-acc - 1` when `n-acc >= 2` on a linear prefix.
(def (mtp-non-mtp-wave-post-sync-count
       (has-slot? : :boolean) (is-mtp-wave? : :boolean) (linear-prefix? : :boolean)
       (n-acc : :fixnum) (base-after-pre : :fixnum) (new-main : :fixnum) (max-seq : :fixnum)) => :fixnum
  (if (and has-slot? (not is-mtp-wave?) linear-prefix?
           (fx>= n-acc 2)
           (fx= (fx+ base-after-pre n-acc) new-main)
           (fx< (fx+ new-main 1) max-seq))
    (fx- n-acc 1)
    0))

(def (jacobi-planner-set-non-mtp-postsync-fn! (planner : jacobi-lookahead-planner) fn-opt) => :boolean
  (if (or (not fn-opt) (procedure? fn-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-non-mtp-postsync-box planner) fn-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-sync-non-mtp-post!
       (planner : jacobi-lookahead-planner) (out-accepted : :s32vector)
       (n-acc : :fixnum) (pos0 : :fixnum)) => :void
  (when (fx>= n-acc 2)
    (let ((fn (atomic-box-ref (jacobi-lookahead-planner-non-mtp-postsync-box planner) (memory-order acquire))))
      (when (procedure? fn) (fn out-accepted n-acc pos0))))
  (void))

(def (jacobi-planner-set-non-mtp-post-cooldown-stash-fn! (planner : jacobi-lookahead-planner) fn-opt) => :boolean
  (if (or (not fn-opt) (procedure? fn-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-non-mtp-cd-stash-box planner) fn-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-stash-non-mtp-post-cooldown!
       (planner : jacobi-lookahead-planner) (out-accepted : :s32vector)
       (n-acc : :fixnum) (pos0 : :fixnum)) => :void
  (when (fx>= n-acc 2)
    (let ((fn (atomic-box-ref (jacobi-lookahead-planner-non-mtp-cd-stash-box planner) (memory-order acquire))))
      (when (procedure? fn) (fn out-accepted n-acc pos0))))
  (void))

(def (jacobi-planner-reset! (planner : jacobi-lookahead-planner)
                            (initial-budget : :fixnum := 2))
  => :void
  (using (p planner :- jacobi-lookahead-planner)
    (set! p.lookahead-budget (fxmax 0 (fxmin p.max-lookahead-slots initial-budget)))
    (set! p.consecutive-neg-roi 0)
    (set! p.waves-since-shrink 0)
    (set! p.roi-shrink-count 0)
    (set! p.roi-canary-count 0)
    (set! p.roi-reexpand-count 0)
    (set! p.planned-waves 0)
    (set! p.ewma-accept-len 1.0)
    (set! p.ewma-overhead-ratio 1.0)
    (set! p.last-wave-canary? #f)
    (set! p.last-wave-had-j? #f)
    (jacobi-ngram-pool-reset! p.pool)
    (let ((slot (atomic-box-ref p.sub-ms-slot-box (memory-order acquire))))
      (when (and slot (SubMsDraftSlotIface? slot))
        (SubMsDraftSlotIface-reset-slot! slot)))
    (atomic-fxbox-fetch-add! p.state-gen-ab 1 (memory-order acquire-release)))
  (void))

;; Plan a unified zero-extra-pass wave by preserving verification sub-tree `V`
;; in `[0, verify-n)` (`committable-mask = 1`) and appending strictly
;; `non_committable` parallel Jacobi lookahead slots `J` in
;; `[verify-n, verify-n + j-actual)` (`committable-mask = 0`), respecting:
;;   - hardware Zero-Blit cap (`8` recurrent GDN, `16` pure-attention),
;;   - online break-even ROI budget (`lookahead-budget`, or 1-slot canary probe
;;     when `lookahead-budget == 0` and `waves-since-shrink >= canary-interval`),
;;   - candidate sourcing priority: pluggable `SubMsDraftSlotIface` -> Jacobi
;;     fixed-point n-gram pool -> deterministic root-anchored lookahead seed.
(def (jacobi-plan-disjoint-wave! (planner : jacobi-lookahead-planner)
                                 (toks : :s32vector)
                                 (pars : :s32vector)
                                 (verify-n : :fixnum)
                                 (requested-cap : :fixnum)
                                 (recurrent-gdn? : :boolean))
  => jacobi-wave-plan
  (using (p planner :- jacobi-lookahead-planner)
    (let* ((buf-lim   (fxmin (s32vector-length toks) (s32vector-length pars)))
           (hw-cap    (fxmin buf-lim (jacobi-hardware-zero-blit-cap recurrent-gdn? requested-cap)))
           (v-actual  (fxmax 1 (fxmin verify-n hw-cap)))
           (rem-cap   (fxmax 0 (fx- hw-cap v-actual)))
           (was-act?  (fx> p.lookahead-budget 0))
           (canary?   (and (not was-act?)
                           (fx> p.max-lookahead-slots 0)
                           (fx>= p.waves-since-shrink p.canary-interval)
                           (fx> rem-cap 0)))
           (j-target  (cond
                        (was-act? (fxmin p.lookahead-budget (fxmin p.max-lookahead-slots rem-cap)))
                        (canary?  1)
                        (else     0)))
           (anchor    (if (fx> v-actual 0) (s32vector-ref toks (fx- v-actual 1)) 0))
           (root-tok  (s32vector-ref toks 0))
           (cand-n    (if (fx<= j-target 0)
                        0
                        (let* ((slot  (atomic-box-ref p.sub-ms-slot-box (memory-order acquire)))
                               (sub-n (if (and slot (SubMsDraftSlotIface? slot))
                                        (:- (SubMsDraftSlotIface-propose-lookahead!
                                              slot anchor p.scratch-j-toks j-target)
                                            :fixnum)
                                        0))
                               (clamped-sub (fxmax 0 (fxmin j-target sub-n))))
                          (if (fx>= clamped-sub j-target)
                            j-target
                            (let* ((need   (fx- j-target clamped-sub))
                                   (tmp    (make-s32vector need 0))
                                   (pool-n (jacobi-ngram-pool-probe! p.pool anchor tmp need)))
                              (do ((i 0 (fx+ i 1))) ((fx>= i pool-n))
                                (s32vector-set! p.scratch-j-toks (fx+ clamped-sub i)
                                                (s32vector-ref tmp i)))
                              (let ((filled (fx+ clamped-sub pool-n)))
                                ;; Remaining Jacobi lookahead slots carry anchored
                                ;; fixed-point probes for parallel trajectory seeding.
                                (do ((i filled (fx+ i 1))) ((fx>= i j-target))
                                  (s32vector-set! p.scratch-j-toks i
                                                  (if (fx= i 0) anchor root-tok)))
                                j-target))))))
           (j-actual  (fxmin j-target cand-n))
           (total     (fx+ v-actual j-actual))
           (mask      (make-u8vector total 0))
           (out-toks  (make-s32vector total 0))
           (out-pars  (make-s32vector total -1)))
      ;; Copy committable verification sub-tree `V` (`[0, v-actual)`).
      (s32vector-set! pars 0 -1)
      (do ((i 0 (fx+ i 1))) ((fx>= i v-actual))
        (u8vector-set! mask i 1)
        (s32vector-set! out-toks i (s32vector-ref toks i))
        (let ((par-i (if (fx= i 0) -1 (fxmax 0 (fxmin (fx- i 1) (s32vector-ref pars i))))))
          (s32vector-set! pars i par-i)
          (s32vector-set! out-pars i par-i)))
      ;; Append strictly `non_committable` Jacobi lookahead sub-tree `J`
      ;; (`[v-actual, total)`), chained from verification tail `v-actual - 1`
      ;; so `J` never alters any verification parent and stays topologically sorted.
      (do ((j 0 (fx+ j 1))) ((fx>= j j-actual))
        (let ((slot (fx+ v-actual j))
              (par  (if (fx= j 0) (fx- v-actual 1) (fx+ v-actual (fx- j 1))))
              (tok  (s32vector-ref p.scratch-j-toks j)))
          (u8vector-set! mask slot 0)
          (s32vector-set! toks slot tok)
          (s32vector-set! pars slot par)
          (s32vector-set! out-toks slot tok)
          (s32vector-set! out-pars slot par)))
      (set! p.planned-waves (fx+ p.planned-waves 1))
      (set! p.last-wave-canary? canary?)
      (set! p.last-wave-had-j? (fx> j-actual 0))
      (when canary?
        (set! p.roi-canary-count (fx+ p.roi-canary-count 1))
        (set! p.waves-since-shrink 0)
        (%telemetry-inc! +jacobi-telemetry-slot-roi-canaries+ 1))
      (%telemetry-inc! +jacobi-telemetry-slot-planned-waves+ 1)
      (%telemetry-set! +jacobi-telemetry-slot-active-j-slots+ j-actual)
      (make-jacobi-wave-plan
        v-actual j-actual total hw-cap canary? mask out-toks out-pars))))

;; Update online Break-Even ROI gate & harvest lookahead trajectories after a wave.
;; Enforces `invRoiGateBoundsProseRegret`:
;;   - `consecutive-neg-roi < max-neg-roi-streak` ALWAYS holds after every step
;;     (reaching `max-neg-roi-streak` shrinks `lookahead-budget -> 0` and resets
;;     the streak immediately to `0`, restoring 0-regret `B=1`!).
;;   - When `accepted-k >= 2` AND break-even holds (`accepted-k > wave-us / baseline-us`),
;;     resets negative streak and re-expands `lookahead-budget` cleanly up to
;;     `max-lookahead-slots`.
(def (jacobi-observe-wave-outcome! (planner : jacobi-lookahead-planner)
                                   (accepted-k : :fixnum)
                                   (wave-us : :flonum)
                                   (baseline-us : :flonum)
                                   (lookahead-emitted : :s32vector := '#s32())
                                   (lookahead-n : :fixnum := 0)
                                   (anchor-tok : :fixnum := -1))
  => jacobi-roi-snapshot
  (using (p planner :- jacobi-lookahead-planner)
    (let* ((k-safe     (fxmax 1 accepted-k))
           (base-safe  (if (and (flfinite? baseline-us) (fl> baseline-us 0.0)) baseline-us 1.0))
           (wave-safe  (if (and (flfinite? wave-us) (fl> wave-us 0.0)) wave-us base-safe))
           (ratio      (fl/ wave-safe base-safe))
           ;; Exact integer cross-check at 1000x microsecond scale
           (t-b1-int   (fxmax 1 (inexact->exact (round (fl* base-safe 1000.0)))))
           (t-w-int    (fxmax t-b1-int (inexact->exact (round (fl* wave-safe 1000.0)))))
           (t-ex-int   (fxmax 0 (fx- t-w-int t-b1-int)))
           (pos-roi?   (and (fx>= k-safe 2)
                            (zero-extra-pass-tree-beats-baseline? k-safe 1 t-b1-int t-ex-int)))
           (was-act?   (fx> p.lookahead-budget 0)))
      ;; Update EWMA observables (alpha = 0.25).
      (set! p.ewma-accept-len
        (fl+ (fl* 0.75 p.ewma-accept-len) (fl* 0.25 (exact->inexact k-safe))))
      (set! p.ewma-overhead-ratio
        (fl+ (fl* 0.75 p.ewma-overhead-ratio) (fl* 0.25 ratio)))
      ;; Harvest non-committable lookahead tokens into the bounded Jacobi n-gram pool.
      (when (and (fx>= anchor-tok 0) (fx> lookahead-n 0) (s32vector? lookahead-emitted))
        (jacobi-ngram-pool-insert! p.pool anchor-tok lookahead-emitted lookahead-n))
      ;; Online Break-Even ROI State Machine.
      (cond
        (pos-roi?
         (let ((reexp? (fx= p.lookahead-budget 0)))
           (set! p.lookahead-budget
             (fxmin p.max-lookahead-slots
                    (if reexp? (fxmin 2 p.max-lookahead-slots)
                        (fxmin p.max-lookahead-slots (fx+ p.lookahead-budget 1)))))
           (set! p.consecutive-neg-roi 0)
           (set! p.waves-since-shrink 0)
           (when (and reexp? (fx> p.lookahead-budget 0))
             (set! p.roi-reexpand-count (fx+ p.roi-reexpand-count 1)))))
        (was-act?
         (let ((next-streak (fx+ p.consecutive-neg-roi 1)))
           (if (fx>= next-streak p.max-neg-roi-streak)
             (begin
               (set! p.lookahead-budget 0)
               (set! p.consecutive-neg-roi 0)
               (set! p.waves-since-shrink 0)
               (set! p.roi-shrink-count (fx+ p.roi-shrink-count 1))
               (%telemetry-inc! +jacobi-telemetry-slot-roi-shrinks+ 1))
             (begin
               (set! p.consecutive-neg-roi next-streak)
               (set! p.waves-since-shrink 0)))))
        (else
         ;; Budget is 0 (0-regret B=1 regime): advance canary cooldown counter
         ;; unless this wave already consumed a canary probe.
         (set! p.consecutive-neg-roi 0)
         (if p.last-wave-canary?
           (set! p.waves-since-shrink 0)
           (set! p.waves-since-shrink (fx+ p.waves-since-shrink 1)))))
      (set! p.last-wave-canary? #f)
      (atomic-fxbox-fetch-add! p.state-gen-ab 1 (memory-order acquire-release))
      (jacobi-planner-roi-snapshot p))))

(def (jacobi-planner-roi-snapshot (planner : jacobi-lookahead-planner))
  => jacobi-roi-snapshot
  (using (p planner :- jacobi-lookahead-planner)
    (using (pool p.pool :- jacobi-ngram-pool)
      (make-jacobi-roi-snapshot
        p.lookahead-budget
        p.max-lookahead-slots
        p.consecutive-neg-roi
        p.waves-since-shrink
        p.roi-shrink-count
        p.roi-canary-count
        p.roi-reexpand-count
        p.ewma-accept-len
        p.ewma-overhead-ratio
        pool.hits
        pool.inserts
        p.planned-waves
        (%telemetry-sum +jacobi-telemetry-slot-contamination-blocks+)
        (%telemetry-sum +jacobi-telemetry-slot-moe-drops+)))))

;; ============================================================================
;; 7. `:std/interface` Implementation & POO Prototype
;; ============================================================================

(def (%jlp-plan-wave! (self : jacobi-lookahead-planner)
                      (toks : :s32vector) (pars : :s32vector) (verify-n : :fixnum)
                      (cap : :fixnum) (recurrent-gdn? : :boolean))
  => jacobi-wave-plan
  (jacobi-plan-disjoint-wave! self toks pars verify-n cap recurrent-gdn?))

(def (%jlp-observe-wave! (self : jacobi-lookahead-planner)
                         (accepted-k : :fixnum) (wave-us : :flonum) (baseline-us : :flonum)
                         (lookahead-emitted : :s32vector) (lookahead-n : :fixnum)
                         (anchor-tok : :fixnum))
  => jacobi-roi-snapshot
  (jacobi-observe-wave-outcome! self accepted-k wave-us baseline-us
                                lookahead-emitted lookahead-n anchor-tok))

(def (%jlp-confine-experts (self : jacobi-lookahead-planner)
                           (v-experts : :list) (j-experts-raw : :list) (j-weights-raw : :list))
  => jacobi-moe-confinement
  (confine-lookahead-experts-to-verification-union v-experts j-experts-raw j-weights-raw))

(def (%jlp-reset-planner! (self : jacobi-lookahead-planner)) => :void
  (jacobi-planner-reset! self))

(def (%jlp-roi-snapshot (self : jacobi-lookahead-planner)) => jacobi-roi-snapshot
  (jacobi-planner-roi-snapshot self))

(implement JacobiLookaheadPlannerIface jacobi-lookahead-planner
  (plan-wave!      %jlp-plan-wave!)
  (observe-wave!   %jlp-observe-wave!)
  (confine-experts %jlp-confine-experts)
  (reset-planner!  %jlp-reset-planner!)
  (roi-snapshot    %jlp-roi-snapshot))

(def (make-jacobi-lookahead-planner-iface
       (initial-budget      : :fixnum := 2)
       (max-lookahead-slots : :fixnum := +jacobi-default-max-lookahead-slots+)
       (max-neg-roi-streak  : :fixnum := +jacobi-default-max-neg-roi-streak+)
       (canary-interval     : :fixnum := +jacobi-default-canary-interval+)
       (pool-capacity       : :fixnum := +jacobi-default-pool-capacity+)
       (sub-ms-slot-opt     : :t := #f))
  (let ((raw (create-jacobi-lookahead-planner
               initial-budget max-lookahead-slots max-neg-roi-streak
               canary-interval pool-capacity sub-ms-slot-opt)))
    (values (JacobiLookaheadPlannerIface raw) raw)))

(.def DisjointJacobiLookaheadEngine.
  identity:               'decode-disjoint-parallel-jacobi-lookahead-engine
  feature:                'jacobi-lookahead
  gdn-zero-blit-cap:      +jacobi-gdn-zero-blit-cap+
  pure-attn-tree-cap:     +jacobi-pure-attn-tree-cap+
  max-lookahead-slots:    +jacobi-default-max-lookahead-slots+
  max-neg-roi-streak:     +jacobi-default-max-neg-roi-streak+
  canary-interval:        +jacobi-default-canary-interval+
  zero-extra-expert-dram: #t
  non-committable-j:      #t)
