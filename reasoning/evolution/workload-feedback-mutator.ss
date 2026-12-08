;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Evolution Domain Module: Open Workload-Adaptive Multi-Subsystem
;;; Feedback Mutator (`runtime/evolution/workload-feedback-mutator.ss`,
;;; ADR-0074 Phase 32).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP, ZERO hardcoded fixed rules):
;;;   - `shift-lane-weight-conserving` performs exact sum-preserving, floor-preserving
;;;     weight reallocation from ANY donor lane to ANY target lane
;;;     (`FederatedEvolutionShadowSafety.lean` Theorem 10 / 40).
;;;   - `WorkloadRuleProto.` + `make-workload-feedback-mutator` compose ANY open list
;;;     of declarative telemetry-triggered reallocation rules into an
;;;     `EvolutionMutatorProto.` plugin reading open `extra-metrics`.
;;;   - `make-default-tri-subsystem-mutator` adapts live `'kv-paged`, `'cow-prefix`,
;;;     and `'spec-tree` allocations from real C11 KV-DRAM hit/miss, C11 Radix
;;;     eviction/occupancy, and live speculative draft/accept telemetry.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        :std/sync/atomic
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/regime-champion-memory)

(export shift-lane-weight-conserving
        shift-lane-weight-waterfill
        shift-lane-weight-multi-target-waterfill
        pick-richest-donor-lane
        pick-richest-donor-lane-excluding
        compose-matching-workload-rules
        compute-monotonic-delta
        make-delta-metrics-sampler
        ema-smooth-int
        make-ema-metrics-filter
        WorkloadRuleProto.
        classify-workload-regime
        age-utility-toward-neutral-x100
        blend-lane-weights-convex
        update-adaptive-prestage-alpha
        scale-alpha-by-confidence-x100
        make-regime-champion-memory
        make-workload-feedback-mutator
        make-default-tri-subsystem-mutator
        make-wave-latency-sla-guard)

(def (%metric-int (m : :t) (k : :string)) => :integer
  (let ((v (and (hash-table? m) (hash-get m k))))
    (if (and (integer? v) (exact? v)) (:- v :integer) 0)))

;; Reset-safe, non-negative sliding-window delta (`FederatedEvolutionShadowSafety.lean` Thm 11):
;;   - Returns `cur - prev` when `cur >= prev`, else `0` on counter reset/restart.
(def (compute-monotonic-delta (prev : :integer) (cur : :integer)) => :integer
  (if (> cur prev) (- cur prev) 0))

;; Wrap ANY raw telemetry thunk `(raw-fn) -> hash-table` into a mutex-guarded
;; sliding-window delta sampler: keys listed in `cumulative-keys` emit exact
;; per-window increments (eliminating historical dilution during sudden workload
;; regime shifts), while all other keys pass through untouched as live gauges.
(def (make-delta-metrics-sampler (raw-fn : :procedure)
                                 (cumulative-keys : :list))
  (let ((mu      (make-mutex 'kont-delta-metrics))
        (prev-h  (make-hash-table))
        (cum-set (let ((s (make-hash-table)))
                   (for-each (lambda (k) (hash-put! s k #t)) cumulative-keys)
                   s)))
    (lambda ()
      (let ((raw (raw-fn)))
        (if (not (hash-table? raw))
          raw
          (begin
            (mutex-lock! mu)
            (let ((out (make-hash-table)))
              (for-each
                (lambda (k)
                  (let ((v (hash-get raw k)))
                    (if (and (hash-key? cum-set k) (integer? v) (exact? v))
                      (let* ((cur  (:- v :integer))
                             (has? (hash-key? prev-h k))
                             (prev (if has? (:- (hash-get prev-h k) :integer) 0))
                             (d    (if has? (compute-monotonic-delta prev cur) (if (> cur 0) cur 0))))
                        (hash-put! prev-h k cur)
                        (hash-put! out k d))
                      (hash-put! out k v))))
                (hash-keys raw))
              (mutex-unlock! mu)
              out)))))))

;; Integer fixed-point EMA smoother (`FederatedEvolutionShadowSafety.lean` Thm 13):
;;   `ema = (alpha * sample + (100 - alpha) * prev) / 100`, strictly convex in `[min(prev,sample), max(prev,sample)]`.
(def (ema-smooth-int (prev : :integer) (sample : :integer) (alpha-x100 : :integer)) => :integer
  (let* ((a (cond ((<= alpha-x100 0) 0) ((>= alpha-x100 100) 100) (else alpha-x100))))
    (quotient (+ (* a sample) (* (- 100 a) prev)) 100)))

;; Composable EMA hysteresis filter wrapping ANY metrics thunk `(src-fn) -> hash-table`.
;; Smooths keys in `smooth-keys` with integer fixed-point `alpha-x100` (`1..100`);
;; `alpha-x100 = 100` is exact zero-lag pass-through.
(def (make-ema-metrics-filter (src-fn : :procedure)
                              (alpha-x100 : :integer)
                              (smooth-keys : :list))
  (let ((mu      (make-mutex 'kont-ema-metrics))
        (ema-h   (make-hash-table))
        (sm-set  (let ((s (make-hash-table)))
                   (for-each (lambda (k) (hash-put! s k #t)) smooth-keys)
                   s)))
    (lambda ()
      (let ((raw (src-fn)))
        (if (not (hash-table? raw))
          raw
          (begin
            (mutex-lock! mu)
            (let ((out (make-hash-table)))
              (for-each
                (lambda (k)
                  (let ((v (hash-get raw k)))
                    (if (and (hash-key? sm-set k) (integer? v) (exact? v))
                      (let* ((cur  (:- v :integer))
                             (nxt  (if (hash-key? ema-h k)
                                     (ema-smooth-int (:- (hash-get ema-h k) :integer) cur alpha-x100)
                                     cur)))
                        (hash-put! ema-h k nxt)
                        (hash-put! out k nxt))
                      (hash-put! out k v))))
                (hash-keys raw))
              (mutex-unlock! mu)
              out)))))))

;; Fold ANY list of matching `WorkloadRuleProto.` rules sequentially through
;; `shift-lane-weight-conserving`, preserving exact 100% sum and every lane floor
;; (`FederatedEvolutionShadowSafety.lean` Thm 12).
;; Returns `(values composite-lane-weights matched-count bounded-boost-x100)`.
(def (compose-matching-workload-rules (base-lw : :list) (matched-rules : :list))
  (let lp ((rs matched-rules) (lw base-lw) (cnt 0) (max-r 101))
    (if (null? rs)
      (let* ((bonus (if (> cnt 1) (* 3 (- cnt 1)) 0))
             (raw-r (+ max-r bonus))
             (cap-r (if (< raw-r 130) raw-r 130)))
        (values lw cnt cap-r))
      (let* ((rule  (car rs))
             (dl    (:- (.@ rule donor-lane) :symbol))
             (tl    (:- (.@ rule target-lane) :symbol))
             (tls   (let ((xs (.@ rule target-lanes))) (if (list? xs) xs '())))
             (dp    (:- (.@ rule delta-pct) :integer))
             (mf    (:- (.@ rule min-floor) :integer))
             (fb?   (and (.@ rule fallback-auto?) #t))
             (rx100 (:- (.@ rule boost-ratio-x100) :integer))
             (nlw   (cond
                     ((pair? tls)
                      (shift-lane-weight-multi-target-waterfill lw dl tls dp mf))
                     (fb?
                      (shift-lane-weight-waterfill lw dl tl dp mf))
                     (else
                      (shift-lane-weight-conserving lw dl tl dp mf)))))
        (if (equal? nlw lw)
          (lp (cdr rs) lw cnt max-r)
          (lp (cdr rs) nlw (+ cnt 1) (if (> rx100 max-r) rx100 max-r)))))))

;; Select the highest-headroom lane NOT in `excluded-lanes` strictly above `min-floor`
;; (`ContextualMarkovFederatedBounds.lean` Thm 18), guaranteeing non-cannibalization
;; across co-targeted lanes in open multi-target waterfill.
(def (pick-richest-donor-lane-excluding (lane-weights : :list)
                                        (excluded-lanes : :list)
                                        (min-floor : :integer := 5))
  (let lp ((xs lane-weights) (best-id #f) (best-val -1))
    (if (null? xs)
      best-id
      (let* ((e   (car xs))
             (lid (car e))
             (val (:- (cdr e) :integer)))
        (if (and (not (memq lid excluded-lanes))
                 (> val min-floor)
                 (> val best-val))
          (lp (cdr xs) lid val)
          (lp (cdr xs) best-id best-val))))))

(def (pick-richest-donor-lane (lane-weights : :list)
                              (target-lane : :symbol)
                              (min-floor : :integer := 5))
  (pick-richest-donor-lane-excluding lane-weights (list target-lane) min-floor))

;; Exact sum-preserving, floor-preserving reallocation across arbitrary N named lanes
;; (`FederatedEvolutionShadowSafety.lean` Theorem 10 & `FederatedConsensusAndAdaptiveCadence.lean` Thm 8):
;;   - `donor-lane: 'auto` dynamically selects the richest non-target lane above `min-floor`.
;;   - `eff-delta = min(max(0, delta-pct), max(0, donor-val - min-floor))`
;;   - Returns unchanged `lane-weights` if `eff-donor == target-lane`, either lane
;;     is absent, or `eff-delta == 0`.
(def (shift-lane-weight-conserving (lane-weights : :list)
                                   (donor-lane : :symbol)
                                   (target-lane : :symbol)
                                   (delta-pct : :integer)
                                   (min-floor : :integer := 5))
  => :list
  (let ((eff-donor (if (eq? donor-lane 'auto)
                     (pick-richest-donor-lane lane-weights target-lane min-floor)
                     donor-lane)))
    (if (or (not (symbol? eff-donor)) (eq? eff-donor target-lane) (<= delta-pct 0))
      lane-weights
      (let ((dp (assq eff-donor lane-weights))
            (tp (assq target-lane lane-weights)))
        (if (not (and dp tp))
          lane-weights
          (let* ((dval  (:- (cdr dp) :integer))
                 (avail (- dval min-floor))
                 (eff   (if (<= avail 0)
                          0
                          (if (< delta-pct avail) delta-pct avail))))
            (if (<= eff 0)
              lane-weights
              (:- (map (lambda (e)
                         (cond
                          ((eq? (car e) eff-donor)   (cons (car e) (- (:- (cdr e) :integer) eff)))
                          ((eq? (car e) target-lane) (cons (car e) (+ (:- (cdr e) :integer) eff)))
                          (else e)))
                       lane-weights)
                  :list))))))))

;; Full-graph multi-donor water-filling transfer (`FederatedConsensusAndAdaptiveCadence.lean` Thm 11):
;;   1. First transfers as much as possible from preferred `donor-lane` (if not `'auto`).
;;   2. Iteratively drains the richest remaining non-target lane above `min-floor` until either
;;      `delta-pct` is completely fulfilled OR every non-target lane reaches `min-floor`!
;; Strictly preserves total N-lane sum and every lane's floor while eliminating ALL donor dead-ends.
(def (shift-lane-weight-waterfill (lane-weights : :list)
                                  (donor-lane : :symbol)
                                  (target-lane : :symbol)
                                  (delta-pct : :integer)
                                  (min-floor : :integer := 5))
  => :list
  (if (or (<= delta-pct 0) (not (assq target-lane lane-weights)))
    lane-weights
    (let* ((t0   (:- (cdr (assq target-lane lane-weights)) :integer))
           (lw1  (if (or (eq? donor-lane 'auto) (eq? donor-lane target-lane))
                   lane-weights
                   (shift-lane-weight-conserving lane-weights donor-lane target-lane delta-pct min-floor)))
           (got1 (- (:- (cdr (assq target-lane lw1)) :integer) t0)))
      (let lp ((cur lw1) (rem (- delta-pct got1)) (steps (length lane-weights)))
        (if (or (<= rem 0) (<= steps 0))
          cur
          (let ((rich (pick-richest-donor-lane cur target-lane min-floor)))
            (if (not rich)
              cur
              (let* ((tb  (:- (cdr (assq target-lane cur)) :integer))
                     (nxt (shift-lane-weight-conserving cur rich target-lane rem min-floor))
                     (got (- (:- (cdr (assq target-lane nxt)) :integer) tb)))
                (if (<= got 0)
                  nxt
                  (lp nxt (- rem got) (- steps 1)))))))))))

;; Open multi-target non-cannibalizing water-filling transfer (Phases 54–55,
;; `ContextualMarkovFederatedBounds.lean` Thm 18 & `AdaptiveStrataVptAndWeightedWaterfill.lean` Thm 1):
;;   - Accepts EITHER bare target symbols (`'emmu-vm`, weight 1) OR weighted pairs
;;     (`'(emmu-vm . 7)`), normalizing automatically over whichever targets are present
;;     in `lane-weights` (adapting seamlessly across 5-lane, 6-lane, and arbitrary N-lane topologies!).
;;   - Computes pure-integer proportional apportionment `want_i = quotient(delta * w_i, total_w)`,
;;     distributing the integer remainder `+1` across leading targets so `sum(want_i) == delta`.
;;   - Never drains any target lane in `present` to fund a sibling target (`out_t >= in_t`).
;;   - Strictly conserves total N-lane sum and every lane floor `>= min-floor`!
(def (shift-lane-weight-multi-target-waterfill (lane-weights : :list)
                                               (donor-lane : :symbol)
                                               (target-lanes : :list)
                                               (delta-pct : :integer)
                                               (min-floor : :integer := 5))
  => :list
  (let* ((present-w (let lp ((ts target-lanes) (seen '()) (acc '()))
                      (if (null? ts)
                        (reverse acc)
                        (let* ((item (car ts))
                               (sym  (if (pair? item) (car item) item))
                               (w    (if (and (pair? item) (integer? (cdr item)) (> (cdr item) 0))
                                       (:- (cdr item) :integer)
                                       1)))
                          (if (and (symbol? sym) (assq sym lane-weights) (not (memq sym seen)))
                            (lp (cdr ts) (cons sym seen) (cons (cons sym w) acc))
                            (lp (cdr ts) seen acc))))))
         (present   (map car present-w)))
    (cond
     ((or (<= delta-pct 0) (null? present-w)) lane-weights)
     ((null? (cdr present-w))
      (shift-lane-weight-waterfill lane-weights donor-lane (caar present-w) delta-pct min-floor))
     (else
      (let* ((tot-w (apply + (map cdr present-w)))
             (bases (map (lambda (pw)
                           (cons (car pw) (quotient (* delta-pct (:- (cdr pw) :integer)) tot-w)))
                         present-w))
             (rem0  (- delta-pct (apply + (map cdr bases)))))
        (let loop-t ((ts bases) (rem-r rem0) (cur lane-weights))
          (if (null? ts)
            cur
            (let* ((tgt  (caar ts))
                   (base (:- (cdar ts) :integer))
                   (want (+ base (if (> rem-r 0) 1 0)))
                   (lw1  (if (or (eq? donor-lane 'auto)
                                 (memq donor-lane present)
                                 (<= want 0))
                           cur
                           (shift-lane-weight-conserving cur donor-lane tgt want min-floor)))
                   (got1 (- (:- (cdr (assq tgt lw1)) :integer)
                            (:- (cdr (assq tgt cur)) :integer)))
                   (lw2  (let lp ((st lw1) (left (- want got1)) (steps (length lw1)))
                           (if (or (<= left 0) (<= steps 0))
                             st
                             (let ((rich (pick-richest-donor-lane-excluding st present min-floor)))
                               (if (not rich)
                                 st
                                 (let* ((tb  (:- (cdr (assq tgt st)) :integer))
                                        (nxt (shift-lane-weight-conserving st rich tgt left min-floor))
                                        (got (- (:- (cdr (assq tgt nxt)) :integer) tb)))
                                   (if (<= got 0)
                                     nxt
                                     (lp nxt (- left got) (- steps 1))))))))))
              (loop-t (cdr ts) (if (> rem-r 0) (- rem-r 1) 0) lw2)))))))))

;; Open declarative workload-adaptation rule prototype.
(.def (WorkloadRuleProto. self [])
  rule-name: 'unnamed-workload-rule
  donor-lane: 'amx-pretrans
  target-lane: 'kv-paged
  target-lanes: '()
  delta-pct: 10
  min-floor: 5
  boost-ratio-x100: 108
  fallback-auto?: #f
  .matches?: (lambda (_extra-metrics) #f))

;; (`classify-workload-regime`, `age-utility-toward-neutral-x100`, and
;; `make-regime-champion-memory` live in `runtime/evolution/regime-champion-memory.ss`
;; and are re-exported above.)

;; Compose ANY open list of `WorkloadRuleProto.` instances into an `EvolutionMutatorProto.`.
(def (make-workload-feedback-mutator (rule-list : :list)
                                     (mut-name : :symbol := 'workload-feedback))
  (.mix (.o name: mut-name
            rules: rule-list
            .propose:
              (lambda (inc win min-res min-cd extra add!)
                (when (hash-table? extra)
                  (let* ((lw     (strategy-lane-weights inc))
                         (cur-cd (max min-cd (:- (.@ inc cooldown-epochs) :fixnum)))
                         (cur-r  (max min-res (:- (.@ inc host-reserve-bytes) :integer)))
                         (tok    (max 1 (overclock-telemetry-window-tok-s win)))
                         (ha     (overclock-telemetry-window-host-avail-bytes win)))
                    (let ((matched '()))
                      (for-each
                        (lambda (rule)
                          (when (.call rule .matches? extra)
                            (set! matched (cons rule matched))
                            (let* ((nm    (:- (.@ rule rule-name) :symbol))
                                   (dl    (:- (.@ rule donor-lane) :symbol))
                                   (tl    (:- (.@ rule target-lane) :symbol))
                                   (tls   (let ((xs (.@ rule target-lanes))) (if (list? xs) xs '())))
                                   (dp    (:- (.@ rule delta-pct) :integer))
                                   (mf    (:- (.@ rule min-floor) :integer))
                                   (fb?   (and (.@ rule fallback-auto?) #t))
                                   (rx100 (:- (.@ rule boost-ratio-x100) :integer))
                                   (nlw   (cond
                                           ((pair? tls)
                                            (shift-lane-weight-multi-target-waterfill lw dl tls dp mf))
                                           (fb?
                                            (shift-lane-weight-waterfill lw dl tl dp mf))
                                           (else
                                            (shift-lane-weight-conserving lw dl tl dp mf)))))
                              (unless (equal? nlw lw)
                                (add! nm nlw cur-cd cur-r
                                      (quotient (* tok (if (> rx100 100) rx100 101)) 100)
                                      ha)))))
                        rule-list)
                      ;; When >= 2 rules fire simultaneously, also synthesize a joint
                      ;; sum-and-floor-conserving multi-objective candidate!
                      (when (>= (length matched) 2)
                        (let-values (((comp-lw cnt comp-r)
                                      (compose-matching-workload-rules lw (reverse matched))))
                          (when (and (>= cnt 2) (not (equal? comp-lw lw)))
                            (add! 'composite-workload-adapt comp-lw cur-cd cur-r
                                  (quotient (* tok comp-r) 100)
                                  ha)))))))))
        EvolutionMutatorProto.))

;; Built-in open tri-subsystem workload-feedback mutator adapting live `'kv-paged`,
;; `'spec-tree`, and `'cow-prefix` allocations from real runtime telemetry.
(def (make-default-tri-subsystem-mutator (mut-name : :symbol := 'tri-subsystem-workload-feedback))
  (make-workload-feedback-mutator
    (list
      ;; 1. KV DRAM pool miss pressure -> shift headroom into `'kv-paged` (waterfill fallback enabled)
      (.mix (.o rule-name: 'kv-dram-pressure-boost
                donor-lane: 'amx-pretrans
                target-lane: 'kv-paged
                delta-pct: 12
                min-floor: 5
                boost-ratio-x100: 112
                fallback-auto?: #t
                .matches?:
                  (lambda (m)
                    (let ((misses (%metric-int m "kv_dram_misses"))
                          (hits   (%metric-int m "kv_dram_hits")))
                      (and (> misses 0) (> misses hits)))))
            WorkloadRuleProto.)
      ;; 2. High speculative acceptance (>= 65%) -> shift headroom into `'spec-tree`
      (.mix (.o rule-name: 'spec-accept-boost
                donor-lane: 'amx-pretrans
                target-lane: 'spec-tree
                delta-pct: 10
                min-floor: 5
                boost-ratio-x100: 110
                fallback-auto?: #t
                .matches?:
                  (lambda (m)
                    (let ((dr (%metric-int m "spec_drafted_tokens"))
                          (ac (%metric-int m "spec_accepted_tokens")))
                      (and (>= dr 4) (>= (* ac 100) (* dr 65))))))
            WorkloadRuleProto.)
      ;; 3. Low speculative acceptance (<= 35%) -> reclaim `'spec-tree` budget back into `'kv-paged`
      (.mix (.o rule-name: 'spec-low-accept-reclaim
                donor-lane: 'spec-tree
                target-lane: 'kv-paged
                delta-pct: 8
                min-floor: 5
                boost-ratio-x100: 107
                .matches?:
                  (lambda (m)
                    (let ((dr (%metric-int m "spec_drafted_tokens"))
                          (ac (%metric-int m "spec_accepted_tokens")))
                      (and (>= dr 4) (<= (* ac 100) (* dr 35))))))
            WorkloadRuleProto.)
      ;; 4. Active COW prefix churn -> shift headroom into `'cow-prefix` Radix cache
      (.mix (.o rule-name: 'cow-prefix-reuse-boost
                donor-lane: 'amx-pretrans
                target-lane: 'cow-prefix
                delta-pct: 10
                min-floor: 5
                boost-ratio-x100: 109
                fallback-auto?: #t
                .matches?:
                  (lambda (m)
                    (and (> (%metric-int m "radix_live_entries") 0)
                         (> (%metric-int m "radix_evicted_total") 0))))
            WorkloadRuleProto.)
      ;; 5. Causal bi-temporal fact invalidation storm -> reclaim `'spec-tree` into `'kv-paged`
      (.mix (.o rule-name: 'causal-invalidation-kv-reclaim
                donor-lane: 'spec-tree
                target-lane: 'kv-paged
                delta-pct: 8
                min-floor: 5
                boost-ratio-x100: 106
                .matches?:
                  (lambda (m)
                    (> (%metric-int m "causal_kv_invalidations") 0)))
            WorkloadRuleProto.)
      ;; 6. Async HBM<->DRAM prefetch partial waits -> boost `'lookahead-ring` slice budget
      (.mix (.o rule-name: 'lookahead-prefetch-stall-boost
                donor-lane: 'amx-pretrans
                target-lane: 'lookahead-ring
                delta-pct: 8
                min-floor: 5
                boost-ratio-x100: 108
                fallback-auto?: #t
                .matches?:
                  (lambda (m)
                    (> (%metric-int m "kv_pf_partial_waits") 0)))
            WorkloadRuleProto.)
      ;; 7. Adaptive prefill chunk ITL clamping -> reclaim dynamically from richest lanes into `'amx-pretrans`
      ;; (closes 5/5 bidirectional full-graph waterfill homeostasis — zero one-way donor ratchet trap!)
      (.mix (.o rule-name: 'amx-prefill-clamp-boost
                donor-lane: 'auto
                target-lane: 'amx-pretrans
                delta-pct: 10
                min-floor: 5
                boost-ratio-x100: 110
                fallback-auto?: #t
                .matches?:
                  (lambda (m)
                    (> (%metric-int m "prefill_chunk_clamped_waves") 0)))
            WorkloadRuleProto.)
      ;; 8. EMMU 32 GiB Zero-Copy Expert-VM eviction thrash -> weighted 70/30 open multi-target
      ;;    non-cannibalizing water-filling into `'emmu-vm` (70%) + `'lookahead-ring` (30%) when
      ;;    both exist, or 100% into `'lookahead-ring` on 5-lane servers (`Thm #103`)!
      (.mix (.o rule-name: 'emmu-expert-vm-thrash-boost
                donor-lane: 'auto
                target-lane: 'lookahead-ring
                target-lanes: '((emmu-vm . 7) (lookahead-ring . 3))
                delta-pct: 10
                min-floor: 5
                boost-ratio-x100: 111
                fallback-auto?: #t
                .matches?:
                  (lambda (m)
                    (let ((ev (%metric-int m "emmu_vm_evictions"))
                          (ph (%metric-int m "emmu_vm_prefetch_hits")))
                      (and (> ev 0) (> ev ph)))))
            WorkloadRuleProto.)
      ;; 9. Bidirectional VPT compact-Q2 demotion / hysteresis precision-loss feedback (Phase 57,
      ;;    `AdaptiveStrataVptAndWeightedWaterfill.lean` Thm #109): when GPU VPT is actively
      ;;    demoting experts into compact strata (or stalling in promotion deadband) faster than
      ;;    it recovers Native Q4, allocate weighted 80/20 waterfill (`emmu-vm` +8 / `lookahead-ring` +2)
      ;;    to expand EMMU headroom and restore native precision!
      (.mix (.o rule-name: 'vpt-compact-demotion-precision-recovery
                donor-lane: 'auto
                target-lane: 'lookahead-ring
                target-lanes: '((emmu-vm . 8) (lookahead-ring . 2))
                delta-pct: 10
                min-floor: 5
                boost-ratio-x100: 112
                fallback-auto?: #t
                .matches?:
                  (lambda (m)
                    (let ((dem (%metric-int m "vpt_demotions_to_compact"))
                          (hb  (%metric-int m "vpt_hysteresis_blocks"))
                          (pro (%metric-int m "vpt_promotions_to_hot")))
                      (and (> dem 0) (> (+ dem hb) pro)))))
            WorkloadRuleProto.))
    mut-name))

;; Pluggable ITL / wave-latency tail-protection `RegressionGuardProto.`
;; (`FederatedConsensusAndAdaptiveCadence.lean` Thm 4):
;; forces fail-closed rollback whenever `extra-metrics["avg_wave_us"] > limit-us`.
(def (make-wave-latency-sla-guard (limit-us : :integer)
                                  (guard-name : :symbol := 'wave-latency-sla-guard))
  (.mix (.o name: guard-name
            max-wave-us: limit-us
            .allow?:
              (lambda (_win _base-tok extra-metrics)
                (if (or (<= limit-us 0) (not (hash-table? extra-metrics)))
                  #t
                  (wave-latency-sla-allow? limit-us (%metric-int extra-metrics "avg_wave_us")))))
        RegressionGuardProto.))
