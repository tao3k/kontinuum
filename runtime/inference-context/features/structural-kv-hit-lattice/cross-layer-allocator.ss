;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/cross-layer-allocator
;;;
;;; Wave D16-D17: Cross-Layer Total-Budget Water-Filling (`sum_l M_l == M_total`),
;;; Thought-Graph-AST (`OrgContext`) Causal-Star Anchor Projection, and Multi-Head
;;; Shift-Invariant Probability-Space GQA Group Scoring (`'prob-sum` / `'prob-max`)
;;;   (Formally verified in `CrossLayerBudgetAndCausalAnchorSafety.lean`
;;;    `[RED-NEG 106..110]` & `ShiftInvariantGqaAggregationSafety.lean`
;;;    `[RED-NEG 111..115]`):
;;;   - `ics-project-causal-span-blocks`: maps `{Block[0], Block[last]}` and
;;;     `OrgContext` / `Thought-Graph-AST` resonant token spans or block hits into
;;;     a deduplicated, in-bounds, strictly budget-capped (`<= top-m`) anchor list
;;;     (`Theorem 4`, `[RED-NEG 107]`).
;;;   - `ics-gqa-group-max-leaf-scores` & `ics-gqa-group-shift-invariant-leaf-scores`:
;;;     evaluates Stage-1 leaf scores across all `G = h_q / h_kv` query heads
;;;     sharing one KV head — either raw `max_h` or shift-invariant probability-
;;;     space `'prob-sum` (exact multi-head retained mass maximizer) / `'prob-max`
;;;     (lone sharp-head spike protector), eliminating cross-head logit-scale
;;;     monopoly (`[RED-NEG 111..113]`) with ZERO extra K/V DRAM reads!
;;;   - `ics-allocate-cross-layer-waterfilling`: allocates per-layer block budgets
;;;     `M_l in [m-min, n0_l]` strictly conserving `sum_l M_l == M_total` (ZERO
;;;     extra KV bytes, `Theorem 2`), greedily awarding marginal slots to the
;;;     highest Stage-1 proxy softmax weight (or direct probability-space weight
;;;     without double-softmax, `[RED-NEG 114]`) across global layers, fail-closed
;;;     rejecting `flat-strict-zero-ulp` (`[RED-NEG 109]`).
;;;   - `ics-pyramidal-stage-one-route-gqa` & `ics-certify-gqa-group-thermodynamic-route`:
;;;     GQA group-aware Stage-1 routing & Stage-2 exact multi-head softmax audit.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO SpinLocks,
;;; ZERO top-level mutable globals.

(import :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        "../../types.ss"
        "../../objects.ss"
        "../../ics-types.ss"
        "../../causal-mvcc-ascent.ss"
        "subspace-bounds.ss"
        "pyramidal-index.ss"
        "thermodynamic-router.ss")

(export
  +ics-gqa-agg-raw-max+
  +ics-gqa-agg-prob-sum+
  +ics-gqa-agg-prob-max+
  ics-gqa-agg-mode-admissible?
  (struct-out ics-cross-layer-allocation)
  (struct-out ics-gqa-group-thermo-cert)
  (struct-out ics-waterfill-sweep-entry)
  ics-project-causal-span-blocks
  ics-project-org-snapshot-causal-blocks
  ics-gqa-group-max-leaf-scores
  ics-gqa-group-shift-invariant-leaf-scores
  ics-allocate-cross-layer-waterfilling
  ics-pyramidal-stage-one-route-gqa
  ics-certify-gqa-group-thermodynamic-route
  ics-eval-waterfilling-sweep-over-snapshots)

;; GQA multi-head Stage-1 aggregation modes (`ShiftInvariantGqaAggregationSafety.lean`):
;;   - `raw-max`:  elementwise `max_h score(q_h, B)` (susceptible to cross-head logit offset)
;;   - `prob-sum`: exact shift-invariant `(1/G) * sum_h softmax(score(q_h, .))[B]`
;;                 (maximizes expected multi-head retained softmax mass / minimizes mean L1)
;;   - `prob-max`: exact shift-invariant `max_h softmax(score(q_h, .))[B]`
;;                 (eliminates cross-head logit monopoly & protects lone sharp-head spikes)
(def +ics-gqa-agg-raw-max+  'raw-max)
(def +ics-gqa-agg-prob-sum+ 'prob-sum)
(def +ics-gqa-agg-prob-max+ 'prob-max)

(def (ics-gqa-agg-mode-admissible? (routing-track : :symbol) (agg-mode : :symbol)) => :boolean
  (and (eq? routing-track +ics-routing-star-causal-routed-top-m+)
       (or (eq? agg-mode +ics-gqa-agg-raw-max+)
           (eq? agg-mode +ics-gqa-agg-prob-sum+)
           (eq? agg-mode +ics-gqa-agg-prob-max+))))

;; Cross-Layer Total-Budget-Conserved Water-Filling Allocation Receipt.
(defstruct ics-cross-layer-allocation
  ((admitted?       : :boolean)
   (routing-track   : :symbol)
   (total-budget    : :fixnum)
   (allocated-sum   : :fixnum)
   (m-min           : :fixnum)
   (layer-budgets   : :list)   ;; list of fixnums `[M_0, ..., M_{L-1}]`
   (layer-entropies : :list)   ;; normalized Stage-1 proxy entropy in `[0, 1]`
   (reason          : :symbol))
  transparent: #t
  final: #t)

;; Stage-2 Multi-Head GQA Group Exact Softmax Audit Certificate.
(defstruct ics-gqa-group-thermo-cert
  ((route               : ics-silicon-thermo-route)
   (group-size          : :fixnum)
   (head-certs          : :list)   ;; list of `ics-silicon-thermo-cert` (one per Q head)
   (all-heads-amax-ok?  : :boolean)
   (heads-amax-count    : :fixnum)
   (mean-retained-mass  : :flonum)
   (worst-retained-mass : :flonum)
   (mean-l1-error-bound : :flonum)
   (worst-l1-error-bound : :flonum)
   (mean-conc-gain      : :flonum))
  transparent: #t
  final: #t)

;; Aggregated single-snapshot Water-Filling + GQA Group Max + Causal Anchor Sweep Entry.
(defstruct ics-waterfill-sweep-entry
  ((label               : :symbol)
   (live-positions      : :fixnum)
   (audited-layers      : :fixnum)
   (gqa-group-size      : :fixnum)
   (total-blocks        : :fixnum)
   (selected-blocks     : :fixnum)
   (layer-budgets       : :list)
   (causal-anchors      : :list)
   (h0-amax-layers      : :fixnum)
   (h0-mean-ret         : :flonum)
   (h0-min-ret          : :flonum)
   (h0-mean-l1          : :flonum)
   (gqa-all-heads-amax  : :fixnum)
   (gqa-total-heads     : :fixnum)
   (gqa-mean-ret        : :flonum)
   (gqa-worst-ret       : :flonum)
   (gqa-mean-l1         : :flonum)
   (mean-kv-reduction   : :flonum))
  transparent: #t
  final: #t)

;; Theorem 4 & `[RED-NEG 107]`: deduplicated, in-bounds (`0 <= b < n-blocks`),
;; strictly budget-capped (`length <= top-m`) anchor projection combining
;; `{Block[0], Block[last]}`, explicit `causal-blocks`, and `token-spans`
;; (`(start-tok . end-tok)` pairs projected via `leaf-stride`).
(def (ics-project-causal-span-blocks
       (n-blocks : :fixnum)
       (top-m : :fixnum)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)
       causal-blocks: (causal-blocks '())
       token-spans: (token-spans '())
       leaf-stride: (leaf-stride +ics-default-leaf-stride+)) => :list
  (if (or (fx<= n-blocks 0) (fx<= top-m 0) (fx<= leaf-stride 0))
    '()
    (let ((seen (make-hash-table))
          (rev  '())
          (cnt  0))
      (def (try-add! b)
        (when (and (fx< cnt top-m)
                   (fx>= b 0)
                   (fx< b n-blocks)
                   (not (hash-get seen b)))
          (hash-put! seen b #t)
          (set! rev (cons b rev))
          (set! cnt (fx+ cnt 1))))
      (when pin-sink? (try-add! 0))
      (when pin-recent? (try-add! (fx- n-blocks 1)))
      (for-each
        (lambda (b)
          (when (fixnum? b) (try-add! b)))
        causal-blocks)
      (for-each
        (lambda (sp)
          (when (and (pair? sp) (fixnum? (car sp)) (fixnum? (cdr sp)))
            (let* ((s (fxmax 0 (car sp)))
                   (e (fxmax s (cdr sp)))
                   (b0 (fxquotient s leaf-stride))
                   (b1 (fxquotient (fxmax s (fx- e 1)) leaf-stride)))
              (do ((b b0 (fx+ b 1))) ((or (fx> b b1) (fx>= cnt top-m)))
                (try-add! b)))))
        token-spans)
      (reverse rev))))

;; Zero-LLM structural projection from a live `org-context-snapshot` into
;; `Super32` leaf block indices (maps active non-root resonant/causal atoms
;; proportionally onto `[0, n-blocks)` via their cumulative byte offsets).
(def (ics-project-org-snapshot-causal-blocks
       (snap : org-context-snapshot)
       (n-blocks : :fixnum)
       max-anchors: (max-anchors 4)) => :list
  (if (or (fx<= n-blocks 0) (fx<= max-anchors 0))
    '()
    (let* ((atoms (org-context-snapshot-atoms snap))
           (total-bytes (fxmax 1 (org-snapshot-total-bytes snap)))
           (seen (make-hash-table))
           (acc '())
           (cum 0)
           (n-added 0))
      (for-each
        (lambda (entry)
          (let* ((a  (if (pair? entry) (cdr entry) entry))
                 (bs (fxmax 0 (org-context-atom-byte-start a)))
                 (be (fxmax bs (org-context-atom-byte-end a)))
                 (ab (fx- be bs))
                 (id (org-context-atom-id a)))
            (when (and (fx< n-added max-anchors)
                       (not (string=? id "root"))
                       (fx> ab 0))
              (let* ((mid (if (fx> bs 0) (fx+ bs (fxquotient ab 2)) (fx+ cum (fxquotient ab 2))))
                     (blk (fxmin (fx- n-blocks 1)
                                 (fxquotient (fx* mid n-blocks) total-bytes))))
                (when (not (hash-get seen blk))
                  (hash-put! seen blk #t)
                  (set! acc (cons blk acc))
                  (set! n-added (fx+ n-added 1)))))
            (set! cum (fx+ cum ab))))
        atoms)
      (reverse acc))))

(def (%precompute-single-query (idx : ics-pyramid-index) (q-f32 : :f32vector))
  (using (ix idx :- ics-pyramid-index)
    (let* ((nf (u32vector-length ix.fast-pair-indices))
           (ns (u32vector-length ix.slow-dim-indices))
           (q-fast (make-f32vector nf 0.0))
           (q-slow-sq 0.0))
      (do ((i 0 (fx+ i 1))) ((fx>= i nf))
        (let* ((p (u32vector-ref ix.fast-pair-indices i))
               (qx (f32vector-ref q-f32 (fx* p 2)))
               (qy (f32vector-ref q-f32 (fx+ (fx* p 2) 1))))
          (f32vector-set! q-fast i (flsqrt (fl+ (fl* qx qx) (fl* qy qy))))))
      (do ((i 0 (fx+ i 1))) ((fx>= i ns))
        (let ((qv (f32vector-ref q-f32 (u32vector-ref ix.slow-dim-indices i))))
          (set! q-slow-sq (fl+ q-slow-sq (fl* qv qv)))))
      (values q-fast (flsqrt q-slow-sq)
              (ics-precompute-query-subspace-norms q-f32 ix.slow-dim-indices ix.subspace-offsets)))))

;; Compute a single query head's Stage-1 leaf scores into `dst` (ZERO extra K/V reads).
(def (%eval-single-head-leaf-scores!
       (idx : ics-pyramid-index)
       (q-f32 : :f32vector)
       (scale : :flonum)
       (score-mode : :symbol)
       (eff-beta : :flonum)
       (dst : :f64vector))
  (using (ix idx :- ics-pyramid-index)
    (let ((n0 (vector-length ix.level-zero)))
      (let-values (((q-fast q-slow q-sub) (%precompute-single-query idx q-f32)))
        (do ((b 0 (fx+ b 1))) ((fx>= b n0))
          (let* ((nd     (vector-ref ix.level-zero b))
                 (ub-raw (ics-node-hybrid-upper-bound idx nd q-f32 q-fast q-slow q-sub))
                 (raw-sc
                   (cond
                     ((eq? score-mode +ics-stage-one-score-upper-bound+) ub-raw)
                     ((eq? score-mode +ics-stage-one-score-centroid-proxy+)
                      (ics-node-centroid-proxy-score idx nd q-f32 ub-raw))
                     (else
                      (ics-node-hybrid-ucb-score
                        (ics-node-centroid-proxy-score idx nd q-f32 ub-raw)
                        ub-raw eff-beta)))))
            (f64vector-set! dst b (fl* scale raw-sc))))))))

;; Exact additive shift-invariant softmax normalization `p[b] = exp(s[b] - max_j s[j]) / Z`
;; (`Theorem 2` in `ShiftInvariantGqaAggregationSafety.lean`).
(def (%normalize-head-logits-to-probs! (raw : :f64vector) (probs : :f64vector))
  (let ((n0 (f64vector-length raw)))
    (when (fx> n0 0)
      (let ((rmax -1e30))
        (do ((b 0 (fx+ b 1))) ((fx>= b n0))
          (let ((s (f64vector-ref raw b)))
            (when (fl> s rmax) (set! rmax s))))
        (let ((z 0.0))
          (do ((b 0 (fx+ b 1))) ((fx>= b n0))
            (let ((w (flexp (fl- (f64vector-ref raw b) rmax))))
              (f64vector-set! probs b w)
              (set! z (fl+ z w))))
          (let ((inv-z (if (fl> z 0.0) (fl/ 1.0 z) 0.0)))
            (do ((b 0 (fx+ b 1))) ((fx>= b n0))
              (f64vector-set! probs b (fl* (f64vector-ref probs b) inv-z)))))))))

;; Theorem 5 & `[RED-NEG 108]`: compute Stage-1 leaf score vector `[n0]` as the
;; exact elementwise maximum across all query heads `q in q-list` sharing one KV
;; head (`max_{h in G} score(q_h, B)` — ZERO Q-averaging needle washout, ZERO
;; extra K/V DRAM reads!).
(def (ics-gqa-group-max-leaf-scores
       (idx : ics-pyramid-index)
       (q-list : :list)
       (scale : :flonum)
       score-mode: (score-mode +ics-stage-one-score-hybrid-ucb+)
       ucb-beta: (ucb-beta 0.15)) => :f64vector
  (using (ix idx :- ics-pyramid-index)
    (let* ((n0 (vector-length ix.level-zero))
           (out (make-f64vector n0 -1e30))
           (tmp (make-f64vector n0 0.0))
           (eff-beta (cond
                       ((eq? score-mode +ics-stage-one-score-upper-bound+) 1.0)
                       ((eq? score-mode +ics-stage-one-score-centroid-proxy+) 0.0)
                       (else ucb-beta))))
      (for-each
        (lambda (q-f32)
          (%eval-single-head-leaf-scores! idx q-f32 scale score-mode eff-beta tmp)
          (do ((b 0 (fx+ b 1))) ((fx>= b n0))
            (let ((sc (f64vector-ref tmp b)))
              (when (fl> sc (f64vector-ref out b))
                (f64vector-set! out b sc)))))
        q-list)
      out)))

;; Wave D17 (`ShiftInvariantGqaAggregationSafety.lean`, Theorems 2-4, `[RED-NEG 111..113]`):
;; Exact additive shift-invariant probability-space GQA group leaf scorer!
;;   - `prob-sum`: `(1/G) * sum_{h in G} p_h(b)` — maximizes expected multi-head
;;                 retained softmax mass and minimizes mean L1 across all G heads.
;;   - `prob-max`: `max_{h in G} p_h(b)` — eliminates cross-head logit-scale
;;                 monopoly while protecting lone sharp-head spikes.
;;   - `raw-max`:  delegates to `ics-gqa-group-max-leaf-scores`.
(def (ics-gqa-group-shift-invariant-leaf-scores
       (idx : ics-pyramid-index)
       (q-list : :list)
       (scale : :flonum)
       agg-mode: (agg-mode +ics-gqa-agg-prob-sum+)
       score-mode: (score-mode +ics-stage-one-score-hybrid-ucb+)
       ucb-beta: (ucb-beta 0.15)) => :f64vector
  (if (eq? agg-mode +ics-gqa-agg-raw-max+)
    (ics-gqa-group-max-leaf-scores
      idx q-list scale score-mode: score-mode ucb-beta: ucb-beta)
    (using (ix idx :- ics-pyramid-index)
      (let* ((n0 (vector-length ix.level-zero))
             (g  (length q-list))
             (out (make-f64vector n0 0.0))
             (raw (make-f64vector n0 0.0))
             (prb (make-f64vector n0 0.0))
             (eff-beta (cond
                         ((eq? score-mode +ics-stage-one-score-upper-bound+) 1.0)
                         ((eq? score-mode +ics-stage-one-score-centroid-proxy+) 0.0)
                         (else ucb-beta))))
        (when (and (fx> n0 0) (fx> g 0))
          (for-each
            (lambda (q-f32)
              (%eval-single-head-leaf-scores! idx q-f32 scale score-mode eff-beta raw)
              (%normalize-head-logits-to-probs! raw prb)
              (if (eq? agg-mode +ics-gqa-agg-prob-max+)
                (do ((b 0 (fx+ b 1))) ((fx>= b n0))
                  (let ((p (f64vector-ref prb b)))
                    (when (fl> p (f64vector-ref out b))
                      (f64vector-set! out b p))))
                (do ((b 0 (fx+ b 1))) ((fx>= b n0))
                  (f64vector-set! out b (fl+ (f64vector-ref out b) (f64vector-ref prb b))))))
            q-list)
          (when (not (eq? agg-mode +ics-gqa-agg-prob-max+))
            (let ((inv-g (fl/ 1.0 (exact->inexact g))))
              (do ((b 0 (fx+ b 1))) ((fx>= b n0))
                (f64vector-set! out b (fl* (f64vector-ref out b) inv-g))))))
        out))))

;; Convert a layer's Stage-1 score vector into `(values sorted-marginals norm-entropy)`.
;; When `scores-are-probs?` is `#t` (`Theorem 5` / `[RED-NEG 114]`), consumes
;; non-negative probability-space weights directly (NO double-softmax distortion!),
;; preserving exact expected multi-head marginal mass gains for Water-Filling.
(def (%layer-proxy-marginals-and-entropy
       (scores : :f64vector)
       (m-min : :fixnum)
       (pin-sink? : :boolean)
       (pin-recent? : :boolean)
       (causal-blocks : :list)
       (scores-are-probs? : :boolean))
  (let* ((n0 (f64vector-length scores)))
    (if (fx<= n0 0)
      (values '() 0.0)
      (let ((ws (make-f64vector n0 0.0))
            (z  0.0))
        (if scores-are-probs?
          (do ((b 0 (fx+ b 1))) ((fx>= b n0))
            (let ((w (flmax 0.0 (f64vector-ref scores b))))
              (f64vector-set! ws b w)
              (set! z (fl+ z w))))
          (let ((rmax -1e30))
            (do ((b 0 (fx+ b 1))) ((fx>= b n0))
              (let ((s (f64vector-ref scores b)))
                (when (fl> s rmax) (set! rmax s))))
            (do ((b 0 (fx+ b 1))) ((fx>= b n0))
              (let ((w (flexp (fl- (f64vector-ref scores b) rmax))))
                (f64vector-set! ws b w)
                (set! z (fl+ z w))))))
        (let ((inv-z (if (fl> z 0.0) (fl/ 1.0 z) 0.0))
              (ent   0.0))
          (do ((b 0 (fx+ b 1))) ((fx>= b n0))
            (let ((p (fl* (f64vector-ref ws b) inv-z)))
              (f64vector-set! ws b p)
              (when (fl> p 1e-15)
                (set! ent (fl- ent (fl* p (fllog p)))))))
          (let* ((max-ent (if (fx> n0 1) (fllog (exact->inexact n0)) 1.0))
                 (norm-h  (if (fl> max-ent 0.0) (fl/ ent max-ent) 0.0))
                 (pins    (ics-project-causal-span-blocks
                            n0 m-min
                            pin-sink?: pin-sink?
                            pin-recent?: pin-recent?
                            causal-blocks: causal-blocks))
                 (pin-ht  (make-hash-table))
                 (_       (for-each (lambda (b) (hash-put! pin-ht b #t)) pins))
                 (rem     (let loop ((b 0) (acc '()))
                            (if (fx>= b n0)
                              acc
                              (loop (fx+ b 1)
                                    (if (hash-get pin-ht b)
                                      acc
                                      (cons (f64vector-ref ws b) acc))))))
                 (sorted  (c4-stable-sort rem (lambda (a b) (fl> a b))))
                 (need-initial (fxmax 0 (fx- (fxmin m-min n0) (length pins))))
                 ;; Drop the `need-initial` highest unpinned weights already covered by `m-min`.
                 (tail-marginals
                   (let drop ((xs sorted) (k need-initial))
                     (if (or (null? xs) (fx<= k 0)) xs (drop (cdr xs) (fx- k 1))))))
            (values tail-marginals norm-h)))))))

;; Theorems 2, 3, `[RED-NEG 106]`, `[RED-NEG 109]`, `[RED-NEG 114]`:
;; Total-Budget-Conserved Cross-Layer Water-Filling Allocator (`sum_l M_l == M_total`).
;; Zero extra KV DRAM bytes! Fail-closed rejects `flat-strict-zero-ulp`.
(def (ics-allocate-cross-layer-waterfilling
       (layer-score-vecs : :list)
       (total-budget : :fixnum)
       m-min: (m-min 2)
       routing-track: (routing-track +ics-routing-star-causal-routed-top-m+)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)
       causal-blocks: (causal-blocks '())
       scores-are-probs?: (scores-are-probs? #f)) => ics-cross-layer-allocation
  (let* ((nl   (length layer-score-vecs))
         (caps (map f64vector-length layer-score-vecs)))
    (cond
      ((fx<= nl 0)
       (make-ics-cross-layer-allocation
         #f routing-track total-budget 0 m-min '() '() 'empty-layer-list))
      ((not (eq? routing-track +ics-routing-star-causal-routed-top-m+))
       ;; `[RED-NEG 109]`: strict `flat-strict-zero-ulp` rejects cross-layer truncation!
       (make-ics-cross-layer-allocation
         #f routing-track total-budget (apply fx+ caps) m-min caps
         (map (lambda (_) 0.0) caps) 'strict-track-rejects-waterfill))
      (else
       (let* ((cap-vec   (list->vector caps))
              (alloc-vec (make-vector nl 0))
              (marg-vec  (make-vector nl '()))
              (ent-vec   (make-vector nl 0.0))
              (min-sum   0)
              (cap-sum   0))
         (let init-loop ((ls layer-score-vecs) (i 0))
           (when (pair? ls)
             (let* ((cap (vector-ref cap-vec i))
                    (base (fxmin (fxmax 1 m-min) cap)))
               (vector-set! alloc-vec i base)
               (set! min-sum (fx+ min-sum base))
               (set! cap-sum (fx+ cap-sum cap))
               (let-values (((margs norm-h)
                             (%layer-proxy-marginals-and-entropy
                               (car ls) base pin-sink? pin-recent? causal-blocks
                               scores-are-probs?)))
                 (vector-set! marg-vec i margs)
                 (vector-set! ent-vec i norm-h)))
             (init-loop (cdr ls) (fx+ i 1))))
         (cond
           ((or (fx< total-budget min-sum) (fx> total-budget cap-sum))
            (make-ics-cross-layer-allocation
              #f routing-track total-budget min-sum m-min
              (vector->list alloc-vec) (vector->list ent-vec)
              'infeasible-total-budget))
           (else
            (let ((extra (fx- total-budget min-sum)))
              (do ((step 0 (fx+ step 1))) ((fx>= step extra))
                (let ((best-i -1)
                      (best-m -1.0))
                  (do ((i 0 (fx+ i 1))) ((fx>= i nl))
                    (when (fx< (vector-ref alloc-vec i) (vector-ref cap-vec i))
                      (let* ((ms (vector-ref marg-vec i))
                             (m  (if (pair? ms) (car ms) 0.0)))
                        (when (or (fx< best-i 0) (fl> m best-m))
                          (set! best-i i)
                          (set! best-m m)))))
                  (when (fx>= best-i 0)
                    (vector-set! alloc-vec best-i (fx+ (vector-ref alloc-vec best-i) 1))
                    (let ((ms (vector-ref marg-vec best-i)))
                      (when (pair? ms)
                        (vector-set! marg-vec best-i (cdr ms)))))))
              (let ((allocs (vector->list alloc-vec)))
                (make-ics-cross-layer-allocation
                  #t routing-track total-budget (apply fx+ allocs) m-min
                  allocs (vector->list ent-vec) 'waterfill-budget-conserved))))))))))

;; GQA Group-Aware & Causal-Anchor-Aware Stage-1 Top-M Router
;; (`Theorems 4, 5` & `[RED-NEG 107..108, 111..113]`).
(def (ics-pyramidal-stage-one-route-gqa
       (idx : ics-pyramid-index)
       (q-list : :list)
       (scale : :flonum)
       (top-m : :fixnum)
       routing-track: (routing-track +ics-routing-star-causal-routed-top-m+)
       score-mode: (score-mode +ics-stage-one-score-hybrid-ucb+)
       ucb-beta: (ucb-beta 0.15)
       gqa-agg-mode: (gqa-agg-mode +ics-gqa-agg-raw-max+)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)
       causal-blocks: (causal-blocks '())
       precomputed-scores: (precomputed-scores #f)) => ics-silicon-thermo-route
  (using (ix idx :- ics-pyramid-index)
    (let* ((n0 (vector-length ix.level-zero))
           (eff-beta (cond
                       ((eq? score-mode +ics-stage-one-score-upper-bound+) 1.0)
                       ((eq? score-mode +ics-stage-one-score-centroid-proxy+) 0.0)
                       (else ucb-beta))))
      (cond
        ((or (fx<= n0 0) (null? q-list))
         (make-ics-silicon-thermo-route
           routing-track score-mode eff-beta #f n0 top-m '() '() '() 0 1.0 'empty-input))
        ((eq? routing-track +ics-routing-flat-strict-zero-ulp+)
         (ics-pyramidal-stage-one-route
           idx (car q-list) scale top-m
           routing-track: routing-track
           score-mode: score-mode
           ucb-beta: ucb-beta
           pin-sink?: pin-sink?
           pin-recent?: pin-recent?))
        ((or (not (ics-stage-one-mode-admissible? routing-track score-mode eff-beta))
             (not (ics-gqa-agg-mode-admissible? routing-track gqa-agg-mode)))
         (make-ics-silicon-thermo-route
           routing-track score-mode eff-beta #f n0 top-m '() '() '() 0 1.0 'invalid-score-mode))
        ((or (fx< top-m 1) (fx> top-m n0))
         (make-ics-silicon-thermo-route
           routing-track score-mode eff-beta #f n0 top-m '() '() '() 0 1.0 'invalid-top-m))
        (else
         (let* ((scores (if (f64vector? precomputed-scores)
                          (:- precomputed-scores :f64vector)
                          (ics-gqa-group-shift-invariant-leaf-scores
                            idx q-list scale
                            agg-mode: gqa-agg-mode
                            score-mode: score-mode ucb-beta: eff-beta)))
                (pins   (ics-project-causal-span-blocks
                          n0 top-m
                          pin-sink?: pin-sink?
                          pin-recent?: pin-recent?
                          causal-blocks: causal-blocks))
                (sel-ht (make-hash-table))
                (_      (for-each (lambda (b) (hash-put! sel-ht b #t)) pins))
                (cands  (let loop ((b 0) (acc '()))
                          (if (fx>= b n0)
                            acc
                            (loop (fx+ b 1)
                                  (if (hash-get sel-ht b)
                                    acc
                                    (cons (cons b (f64vector-ref scores b)) acc))))))
                (ranked (c4-stable-sort
                          cands
                          (lambda (a b)
                            (or (fl> (cdr a) (cdr b))
                                (and (fl= (cdr a) (cdr b))
                                     (fx< (car a) (car b)))))))
                (need   (fxmax 0 (fx- top-m (length pins)))))
           (let fill ((rem ranked) (k need))
             (when (and (pair? rem) (fx> k 0))
               (hash-put! sel-ht (car (car rem)) #t)
               (fill (cdr rem) (fx- k 1))))
           (let* ((sel-list (let loop ((b (fx- n0 1)) (acc '()))
                              (if (fx< b 0)
                                acc
                                (loop (fx- b 1)
                                      (if (hash-get sel-ht b) (cons b acc) acc)))))
                  (drp-list (let loop ((b (fx- n0 1)) (acc '()))
                              (if (fx< b 0)
                                acc
                                (loop (fx- b 1)
                                      (if (hash-get sel-ht b) acc (cons b acc))))))
                  (evals    (fx* (length q-list) n0))
                  (nsel     (fxmax 1 (length sel-list))))
             (make-ics-silicon-thermo-route
               routing-track score-mode eff-beta #t n0 top-m sel-list pins drp-list evals
               (fl/ (exact->inexact n0) (exact->inexact nsel))
               (if (pair? causal-blocks)
                 'stage-one-gqa-causal-routed
                 'stage-one-gqa-max-routed)))))))))

;; Stage-2 Multi-Head GQA Group Exact Softmax Audit Certificate:
;; verifies exact retained mass, `2 * dropped` L1 bound, and argmax preservation
;; across EVERY query head `q in q-list` sharing the routed KV head!
(def (ics-certify-gqa-group-thermodynamic-route
       (idx : ics-pyramid-index)
       (keys-f32 : :f32vector)
       (q-list : :list)
       (scale : :flonum)
       (route : ics-silicon-thermo-route)
       quarter-ulp-floor: (quarter-ulp-floor 1e-7)) => ics-gqa-group-thermo-cert
  (let* ((certs (map (lambda (q-f32)
                       (ics-pyramidal-certify-thermodynamic-route
                         idx keys-f32 q-f32 scale route
                         quarter-ulp-floor: quarter-ulp-floor))
                     q-list))
         (g (length certs)))
    (if (fx<= g 0)
      (make-ics-gqa-group-thermo-cert route 0 '() #f 0 0.0 0.0 2.0 2.0 1.0)
      (let ((amax-cnt 0)
            (sum-ret  0.0)
            (min-ret  1.0)
            (sum-l1   0.0)
            (max-l1   0.0)
            (sum-gain 0.0))
        (for-each
          (lambda (c)
            (when (ics-silicon-thermo-cert-argmax-preserved? c)
              (set! amax-cnt (fx+ amax-cnt 1)))
            (let ((rm (ics-silicon-thermo-cert-retained-mass c))
                  (l1 (ics-silicon-thermo-cert-l1-error-bound c)))
              (set! sum-ret (fl+ sum-ret rm))
              (when (fl< rm min-ret) (set! min-ret rm))
              (set! sum-l1 (fl+ sum-l1 l1))
              (when (fl> l1 max-l1) (set! max-l1 l1))
              (set! sum-gain (fl+ sum-gain (ics-silicon-thermo-cert-concentration-gain c)))))
          certs)
        (let ((inv-g (fl/ 1.0 (exact->inexact g))))
          (make-ics-gqa-group-thermo-cert
            route g certs (fx= amax-cnt g) amax-cnt
            (fl* sum-ret inv-g) min-ret
            (fl* sum-l1 inv-g) max-l1
            (fl* sum-gain inv-g)))))))

;; Pure single-snapshot Water-Filling + GQA Group Max + Causal Anchor A/B evaluator
;; over captured `(vector idx keys-f32 q-f32 scale q-group)` global-layer snapshots.
(def (ics-eval-waterfilling-sweep-over-snapshots
       (live-positions : :fixnum)
       (snaps : :list)
       (org-snap : org-context-snapshot)
       (specs : :list)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)) => :list
  (let* ((nl       (length snaps))
         (n0-first (if (pair? snaps)
                     (vector-length (ics-pyramid-index-level-zero (vector-ref (car snaps) 0)))
                     0))
         (org-blks (ics-project-org-snapshot-causal-blocks org-snap n0-first max-anchors: 3)))
    (map
      (lambda (sp)
        (let* ((label    (list-ref sp 0))
               (mode     (list-ref sp 1))
               (tot-bgt  (list-ref sp 2))
               (smode    (list-ref sp 3))
               (beta     (list-ref sp 4))
               (gqa-spec (list-ref sp 5))
               (gqa-max? (and gqa-spec #t))
               (agg-mode (cond
                           ((symbol? gqa-spec) gqa-spec)
                           (gqa-spec +ics-gqa-agg-raw-max+)
                           (else +ics-gqa-agg-raw-max+)))
               (prob-wf? (and gqa-max? (not (eq? agg-mode +ics-gqa-agg-raw-max+))))
               (causal?  (list-ref sp 6))
               (m-min    (list-ref sp 7))
               (c-blks   (if causal? org-blks '()))
               (score-vs (map (lambda (sn)
                                (let ((idx   (vector-ref sn 0))
                                      (q0    (vector-ref sn 2))
                                      (scale (vector-ref sn 3))
                                      (qgrp  (vector-ref sn 4)))
                                  (ics-gqa-group-shift-invariant-leaf-scores
                                    idx (if gqa-max? qgrp (list q0)) scale
                                    agg-mode: agg-mode
                                    score-mode: smode ucb-beta: beta)))
                              snaps))
               (budgets  (if (or (fx<= nl 0) (eq? mode 'equal))
                           (let ((per (if (fx> nl 0) (fxmax 1 (fxquotient tot-bgt nl)) 1)))
                             (map (lambda (_) per) snaps))
                           (ics-cross-layer-allocation-layer-budgets
                             (ics-allocate-cross-layer-waterfilling
                               score-vs tot-bgt m-min: m-min
                               pin-sink?: pin-sink? pin-recent?: pin-recent?
                               causal-blocks: c-blks
                               scores-are-probs?: prob-wf?))))
               (tot-blks 0) (sel-blks 0) (gqa-g 0)
               (h0-amax 0) (h0-sret 0.0) (h0-mret 1.0) (h0-sl1 0.0)
               (ga-amax 0) (ga-tot 0) (ga-sret 0.0) (ga-wret 1.0) (ga-sl1 0.0) (sred 0.0))
          (let loop ((ss snaps) (svs score-vs) (bs budgets))
            (when (and (pair? ss) (pair? svs) (pair? bs))
              (let* ((sn   (car ss))
                     (idx  (vector-ref sn 0))
                     (keys (vector-ref sn 1))
                     (sc   (vector-ref sn 3))
                     (qgrp (vector-ref sn 4))
                     (m-l  (car bs))
                     (rt   (ics-pyramidal-stage-one-route-gqa
                             idx (if gqa-max? qgrp (list (car qgrp))) sc m-l
                             score-mode: smode ucb-beta: beta
                             gqa-agg-mode: agg-mode
                             pin-sink?: pin-sink? pin-recent?: pin-recent?
                             causal-blocks: c-blks precomputed-scores: (car svs)))
                     (gc   (ics-certify-gqa-group-thermodynamic-route idx keys qgrp sc rt))
                     (c0   (car (ics-gqa-group-thermo-cert-head-certs gc))))
                (set! gqa-g (ics-gqa-group-thermo-cert-group-size gc))
                (set! tot-blks (fx+ tot-blks (ics-silicon-thermo-route-total-blocks rt)))
                (set! sel-blks (fx+ sel-blks (length (ics-silicon-thermo-route-selected-leaves rt))))
                (when (ics-silicon-thermo-cert-argmax-preserved? c0) (set! h0-amax (fx+ h0-amax 1)))
                (let ((r0 (ics-silicon-thermo-cert-retained-mass c0)))
                  (set! h0-sret (fl+ h0-sret r0))
                  (when (fl< r0 h0-mret) (set! h0-mret r0)))
                (set! h0-sl1 (fl+ h0-sl1 (ics-silicon-thermo-cert-l1-error-bound c0)))
                (set! ga-amax (fx+ ga-amax (ics-gqa-group-thermo-cert-heads-amax-count gc)))
                (set! ga-tot (fx+ ga-tot (ics-gqa-group-thermo-cert-group-size gc)))
                (set! ga-sret (fl+ ga-sret (ics-gqa-group-thermo-cert-mean-retained-mass gc)))
                (let ((wr (ics-gqa-group-thermo-cert-worst-retained-mass gc)))
                  (when (fl< wr ga-wret) (set! ga-wret wr)))
                (set! ga-sl1 (fl+ ga-sl1 (ics-gqa-group-thermo-cert-mean-l1-error-bound gc)))
                (set! sred (fl+ sred (ics-silicon-thermo-route-kv-block-reduction rt)))
                (loop (cdr ss) (cdr svs) (cdr bs)))))
          (let ((inv (if (fx> nl 0) (fl/ 1.0 (exact->inexact nl)) 0.0)))
            (make-ics-waterfill-sweep-entry
              label (if (null? snaps) 0 live-positions) nl gqa-g tot-blks sel-blks budgets c-blks
              h0-amax (fl* h0-sret inv) (if (fx> nl 0) h0-mret 0.0) (fl* h0-sl1 inv)
              ga-amax ga-tot (fl* ga-sret inv) (if (fx> nl 0) ga-wret 0.0) (fl* ga-sl1 inv)
              (if (fx> nl 0) (fl* sred inv) 1.0)))))
      specs)))
