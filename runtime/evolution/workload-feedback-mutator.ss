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
        :std/encoding/json
        :std/sync/atomic
        :tao3k/kontinuum/runtime/evolution/overclock-pareto
        :tao3k/kontinuum/runtime/evolution/self-evolution-loop)

(export shift-lane-weight-conserving
        shift-lane-weight-waterfill
        pick-richest-donor-lane
        compose-matching-workload-rules
        compute-monotonic-delta
        make-delta-metrics-sampler
        ema-smooth-int
        make-ema-metrics-filter
        WorkloadRuleProto.
        classify-workload-regime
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
             (dp    (:- (.@ rule delta-pct) :integer))
             (mf    (:- (.@ rule min-floor) :integer))
             (fb?   (and (.@ rule fallback-auto?) #t))
             (rx100 (:- (.@ rule boost-ratio-x100) :integer))
             (nlw   (if fb?
                      (shift-lane-weight-waterfill lw dl tl dp mf)
                      (shift-lane-weight-conserving lw dl tl dp mf))))
        (if (equal? nlw lw)
          (lp (cdr rs) lw cnt max-r)
          (lp (cdr rs) nlw (+ cnt 1) (if (> rx100 max-r) rx100 max-r)))))))

;; Select the highest-headroom non-target lane strictly above `min-floor`
;; (`FederatedConsensusAndAdaptiveCadence.lean` Thm 8), eliminating fixed-donor ratchet starvation.
(def (pick-richest-donor-lane (lane-weights : :list)
                              (target-lane : :symbol)
                              (min-floor : :integer := 5))
  (let lp ((xs lane-weights) (best-id #f) (best-val -1))
    (if (null? xs)
      best-id
      (let* ((e   (car xs))
             (lid (car e))
             (val (:- (cdr e) :integer)))
        (if (and (not (eq? lid target-lane))
                 (> val min-floor)
                 (> val best-val))
          (lp (cdr xs) lid val)
          (lp (cdr xs) best-id best-val))))))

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

;; Open declarative workload-adaptation rule prototype.
(.def (WorkloadRuleProto. self [])
  rule-name: 'unnamed-workload-rule
  donor-lane: 'amx-pretrans
  target-lane: 'kv-paged
  delta-pct: 10
  min-floor: 5
  boost-ratio-x100: 108
  fallback-auto?: #f
  .matches?: (lambda (_extra-metrics) #f))

;; Derive an open, canonical, order-independent workload-regime fingerprint directly from
;; ANY list of `WorkloadRuleProto.` instances (ZERO hardcoded regime tables or enums!).
(def (classify-workload-regime (rule-list : :list) extra-metrics) => :string
  (if (not (hash-table? extra-metrics))
    "steady"
    (let ((names '()))
      (for-each
        (lambda (r)
          (when (.call r .matches? extra-metrics)
            (set! names (cons (symbol->string (:- (.@ r rule-name) :symbol)) names))))
        rule-list)
      (if (null? names)
        "steady"
        (let ((sorted
               (let lp ((xs names) (acc '()))
                 (if (null? xs)
                   acc
                   (let ((s (car xs)))
                     (let ins ((ys acc) (pre '()))
                       (if (or (null? ys) (string<=? s (car ys)))
                         (lp (cdr xs) (append (reverse pre) (cons s ys)))
                         (ins (cdr ys) (cons (car ys) pre)))))))))
          (let lp ((xs (cdr sorted)) (out (car sorted)))
            (if (null? xs)
              out
              (lp (cdr xs) (string-append out "+" (car xs))))))))))

;; Contextual Regime Champion Memory (`EvolutionMutatorProto.`, Lean 4 Consensus Thms 13-17):
;; Remembers the highest-utility confirmed champion per open workload regime signature,
;; proposes O(1) instant recall when a previously-seen regime returns, self-invalidates stale
;; champions on post-promotion rollback, supports cross-node federated zero-shot pre-warming,
;; and persists durably across restarts with fail-closed local safety re-validation!
(def %regime-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%strategy-same-identity? a b) => :boolean
  (and (eq? (:- (.@ a name) :symbol) (:- (.@ b name) :symbol))
       (string=? (canonical-lane-weights-key (strategy-lane-weights a))
                 (canonical-lane-weights-key (strategy-lane-weights b)))))

(def (%json-hash->champion-strategy h)
  (if (not (hash-table? h))
    #f
    (let* ((nms (hash-get h "name"))
           (lw  (parse-json-lane-weights h))
           (cd  (hash-get h "cooldown_epochs"))
           (res (hash-get h "host_reserve_bytes"))
           (pt  (hash-get h "predicted_tok_s"))
           (pa  (hash-get h "predicted_host_avail_bytes"))
           (ulp (hash-get h "ulp0_clean")))
      (if (not (and (string? nms) (> (string-length nms) 0)
                    (pair? lw) (lane-weights-valid? lw)
                    (fixnum? cd) (integer? res) (boolean? ulp)))
        #f
        (.mix (.o name: (string->symbol nms)
                  lane-weights: lw
                  cooldown-epochs: cd
                  host-reserve-bytes: res
                  predicted-tok-s: (if (integer? pt) (max 1 pt) 1)
                  predicted-host-avail-bytes: (if (integer? pa) (max 0 pa) 0)
                  ulp0-clean?: ulp)
              OverclockStrategyCandidate.)))))

(def (make-regime-champion-memory (rule-list : :list)
                                  (mut-name : :symbol := 'regime-champion-recall))
  (let ((mu         (make-mutex 'kont-regime-champ))
        (champs     (make-hash-table))
        (recalls-b  (make-atomic-fxbox 0))
        (inval-b    (make-atomic-fxbox 0))
        (fedseed-b  (make-atomic-fxbox 0))
        (fedsupp-b  (make-atomic-fxbox 0))
        (restored-b (make-atomic-fxbox 0))
        (last-reg-b (box "steady")))
    (.mix (.o name: mut-name
              rules: rule-list
              .classify:
                (lambda (extra-metrics)
                  (classify-workload-regime rule-list extra-metrics))
              .record-confirmed!:
                (lambda (strat extra-metrics (utility-x100 : :integer := 100) (min-res : :integer := 0))
                  (let* ((reg  (classify-workload-regime rule-list extra-metrics))
                         (lw   (strategy-lane-weights strat))
                         (res  (:- (.@ strat host-reserve-bytes) :integer))
                         (ulp? (:- (.@ strat ulp0-clean?) :boolean))
                         (u    (max 50 (min 200 utility-x100))))
                    (set-box! last-reg-b reg)
                    (if (not (and ulp? (>= res min-res) (lane-weights-valid? lw)))
                      #f
                      (begin
                        (mutex-lock! mu)
                        (let* ((old   (hash-get champs reg))
                               (old-u (if (pair? old) (:- (cdr old) :integer) 0))
                               (keep? (or (not old) (>= u old-u))))
                          (when keep?
                            (hash-put! champs reg (cons strat u)))
                          (mutex-unlock! mu)
                          keep?)))))
              ;; Self-invalidation on regression rollback (Lean 4 Consensus Thm 15):
              ;; evicts any stored champion matching the rolled-back `(name, weights)` so
              ;; workload/thermal drift never traps the loop in stale champion lock-in!
              .invalidate-on-rollback!:
                (lambda (failed-strat (extra-metrics #f))
                  (let ((evicted 0))
                    (mutex-lock! mu)
                    (if (hash-table? extra-metrics)
                      (let* ((reg (classify-workload-regime rule-list extra-metrics))
                             (hit (hash-get champs reg)))
                        (when (and (pair? hit) (%strategy-same-identity? (car hit) failed-strat))
                          (hash-remove! champs reg)
                          (set! evicted (fx+ evicted 1))))
                      (for-each
                        (lambda (reg)
                          (let ((hit (hash-get champs reg)))
                            (when (and (pair? hit) (%strategy-same-identity? (car hit) failed-strat))
                              (hash-remove! champs reg)
                              (set! evicted (fx+ evicted 1)))))
                        (hash-keys champs)))
                    (mutex-unlock! mu)
                    (when (fx> evicted 0)
                      (atomic-fxbox-fetch-add! inval-b evicted (memory-order relaxed)))
                    evicted))
              ;; Zero-shot cross-node federated regime pre-warming (Lean 4 Consensus Thm 17):
              ;; strictly requires shrunk conservative LCB utility > 100 AND all local safety gates!
              .seed-federated-champion!:
                (lambda ((regime-sig : :string) strat (shrunk-u-x100 : :integer)
                         (min-res : :integer := 0) (min-cd : :fixnum := 1))
                  (let* ((lw   (strategy-lane-weights strat))
                         (res  (:- (.@ strat host-reserve-bytes) :integer))
                         (cd   (:- (.@ strat cooldown-epochs) :fixnum))
                         (ulp? (:- (.@ strat ulp0-clean?) :boolean))
                         (u    (max 50 (min 200 shrunk-u-x100))))
                    (if (not (and (> (string-length regime-sig) 0)
                                  (> u 100)
                                  ulp?
                                  (>= res min-res)
                                  (fx>= cd min-cd)
                                  (lane-weights-valid? lw)))
                      #f
                      (begin
                        (mutex-lock! mu)
                        (let* ((old   (hash-get champs regime-sig))
                               (old-u (if (pair? old) (:- (cdr old) :integer) 0))
                               (keep? (or (not old) (> u old-u))))
                          (when keep?
                            (hash-put! champs regime-sig (cons strat u)))
                          (mutex-unlock! mu)
                          (when keep?
                            (atomic-fxbox-fetch-add! fedseed-b 1 (memory-order relaxed)))
                          keep?)))))
              .export-hash:
                (lambda ()
                  (let ((cmap (make-hash-table)))
                    (mutex-lock! mu)
                    (for-each
                      (lambda (reg)
                        (let ((hit (hash-get champs reg)))
                          (when (pair? hit)
                            (hash-put! cmap reg
                                       (hash ("utility_x100" (cdr hit))
                                             ("strategy"     (strategy->json-hash (car hit))))))))
                      (hash-keys champs))
                    (mutex-unlock! mu)
                    (hash ("version" 1) ("champions" cmap))))
              ;; Fail-closed cross-restart restoration (Lean 4 Consensus Thm 16):
              ;; re-validates every persisted champion against CURRENT machine `min-res`, `min-cd`,
              ;; `0-ULP`, and lane-weight validity, dropping any unsafe or corrupted entry cleanly.
              .restore-hash!:
                (lambda (h (min-res : :integer := 0) (min-cd : :fixnum := 1))
                  (let ((cmap (and (hash-table? h) (hash-get h "champions")))
                        (cnt  0))
                    (when (hash-table? cmap)
                      (for-each
                        (lambda (reg)
                          (when (and (string? reg) (> (string-length reg) 0))
                            (let* ((ent  (hash-get cmap reg))
                                   (uv   (and (hash-table? ent) (hash-get ent "utility_x100")))
                                   (st   (and (hash-table? ent)
                                              (%json-hash->champion-strategy (hash-get ent "strategy")))))
                              (when (and st (integer? uv))
                                (let ((res  (:- (.@ st host-reserve-bytes) :integer))
                                      (cd   (:- (.@ st cooldown-epochs) :fixnum))
                                      (ulp? (:- (.@ st ulp0-clean?) :boolean))
                                      (u    (max 50 (min 200 uv))))
                                  (when (and ulp? (>= res min-res) (fx>= cd min-cd))
                                    (mutex-lock! mu)
                                    (let* ((old   (hash-get champs reg))
                                           (old-u (if (pair? old) (:- (cdr old) :integer) 0)))
                                      (when (or (not old) (>= u old-u))
                                        (hash-put! champs reg (cons st u))
                                        (set! cnt (fx+ cnt 1))))
                                    (mutex-unlock! mu)))))))
                        (hash-keys cmap)))
                    (when (fx> cnt 0)
                      (atomic-fxbox-fetch-add! restored-b cnt (memory-order relaxed)))
                    cnt))
              .save-json!:
                (lambda ((path : :string))
                  (let* ((tmp  (string-append path ".tmp"))
                         (data (let ((cmap (make-hash-table)))
                                 (mutex-lock! mu)
                                 (for-each
                                   (lambda (reg)
                                     (let ((hit (hash-get champs reg)))
                                       (when (pair? hit)
                                         (hash-put! cmap reg
                                                    (hash ("utility_x100" (cdr hit))
                                                          ("strategy"     (strategy->json-hash (car hit))))))))
                                   (hash-keys champs))
                                 (mutex-unlock! mu)
                                 (hash ("version" 1) ("champions" cmap)))))
                    (call-with-output-file tmp (lambda (p) (write-json p data)))
                    (rename-file tmp path)
                    #t))
              .load-json!:
                (lambda ((path : :string) (min-res : :integer := 0) (min-cd : :fixnum := 1))
                  (if (not (file-exists? path))
                    0
                    (let ((h (with-catch (lambda (_) #f)
                               (lambda ()
                                 (call-with-input-file path
                                   (lambda (p) (read-json p %regime-json-read-opts)))))))
                      (if (not (hash-table? h))
                        0
                        (let ((cmap (hash-get h "champions"))
                              (cnt  0))
                          (when (hash-table? cmap)
                            (for-each
                              (lambda (reg)
                                (when (and (string? reg) (> (string-length reg) 0))
                                  (let* ((ent (hash-get cmap reg))
                                         (uv  (and (hash-table? ent) (hash-get ent "utility_x100")))
                                         (st  (and (hash-table? ent)
                                                   (%json-hash->champion-strategy (hash-get ent "strategy")))))
                                    (when (and st (integer? uv))
                                      (let ((res  (:- (.@ st host-reserve-bytes) :integer))
                                            (cd   (:- (.@ st cooldown-epochs) :fixnum))
                                            (ulp? (:- (.@ st ulp0-clean?) :boolean))
                                            (u    (max 50 (min 200 uv))))
                                        (when (and ulp? (>= res min-res) (fx>= cd min-cd))
                                          (mutex-lock! mu)
                                          (let* ((old   (hash-get champs reg))
                                                 (old-u (if (pair? old) (:- (cdr old) :integer) 0)))
                                            (when (or (not old) (>= u old-u))
                                              (hash-put! champs reg (cons st u))
                                              (set! cnt (fx+ cnt 1))))
                                          (mutex-unlock! mu)))))))
                              (hash-keys cmap)))
                          (when (fx> cnt 0)
                            (atomic-fxbox-fetch-add! restored-b cnt (memory-order relaxed)))
                          cnt)))))
              .propose:
                (lambda (inc win min-res min-cd extra add!)
                  (let ((reg (classify-workload-regime rule-list extra)))
                    (set-box! last-reg-b reg)
                    (mutex-lock! mu)
                    (let ((hit (hash-get champs reg)))
                      (mutex-unlock! mu)
                      (when (pair? hit)
                        (let* ((ch   (car hit))
                               (cu   (:- (cdr hit) :integer))
                               (clw  (strategy-lane-weights ch))
                               (ilw  (strategy-lane-weights inc))
                               (ccd  (:- (.@ ch cooldown-epochs) :fixnum))
                               (cres (:- (.@ ch host-reserve-bytes) :integer))
                               (culp (:- (.@ ch ulp0-clean?) :boolean))
                               (tok  (max 1 (overclock-telemetry-window-tok-s win)))
                               (ha   (overclock-telemetry-window-host-avail-bytes win)))
                          (when (and culp
                                     (>= cres min-res)
                                     (>= ccd min-cd)
                                     (lane-weights-valid? clw)
                                     (not (string=? (canonical-lane-weights-key clw)
                                                    (canonical-lane-weights-key ilw))))
                            (atomic-fxbox-fetch-add! recalls-b 1 (memory-order relaxed))
                            (add! (:- (.@ ch name) :symbol)
                                  clw ccd cres
                                  (calibrate-predicted-tok-s tok (if (> cu 105) cu 115))
                                  ha)))))))
              ;; Deterministic sorted export of all stored `(regime-sig strat utility-x100)` tuples
              ;; for bounded round-robin Anti-Entropy catalog sync (`Lean 4 Consensus Thm 18`).
              .list-champions:
                (lambda ()
                  (mutex-lock! mu)
                  (let* ((ks (hash-keys champs))
                         (sorted
                          (let lp ((xs ks) (acc '()))
                            (if (null? xs)
                              acc
                              (let ((s (car xs)))
                                (let ins ((ys acc) (pre '()))
                                  (if (or (null? ys) (string<=? s (car ys)))
                                    (lp (cdr xs) (append (reverse pre) (cons s ys)))
                                    (ins (cdr ys) (cons (car ys) pre))))))))
                         (out (map (lambda (r)
                                     (let ((hit (hash-get champs r)))
                                       (list r (car hit) (cdr hit))))
                                   sorted)))
                    (mutex-unlock! mu)
                    out))
              ;; Byzantine-resilient quorum negative-evidence suppression (`Lean 4 Consensus Thms 19-20`):
              ;; A single peer (`peers < min-quorum`) NEVER evicts a stored champion; only `peers >= min-quorum`
              ;; corroborating origins with shrunk LCB utility `< 100` can immunize/evict matching `(name, weights)`.
              .suppress-federated-champion!:
                (lambda ((regime-sig : :string) strat (shrunk-u-x100 : :integer)
                         (corroborating-peers : :integer) (min-quorum : :integer := 2))
                  (let ((eff-q (if (>= min-quorum 2) min-quorum 2)))
                    (if (not (and (> (string-length regime-sig) 0)
                                  (< shrunk-u-x100 100)
                                  (>= corroborating-peers eff-q)))
                      #f
                      (let ((evicted? #f))
                        (mutex-lock! mu)
                        (let ((hit (hash-get champs regime-sig)))
                          (when (and (pair? hit) (%strategy-same-identity? (car hit) strat))
                            (hash-remove! champs regime-sig)
                            (set! evicted? #t)))
                        (mutex-unlock! mu)
                        (when evicted?
                          (atomic-fxbox-fetch-add! fedsupp-b 1 (memory-order relaxed)))
                        evicted?))))
              .snapshot:
                (lambda ()
                  (mutex-lock! mu)
                  (let ((cnt  (hash-length champs))
                        (regs (hash-keys champs)))
                    (mutex-unlock! mu)
                    (hash ("champions_count"              cnt)
                          ("recalls_total"                (atomic-fxbox-ref recalls-b (memory-order acquire)))
                          ("invalidations_total"          (atomic-fxbox-ref inval-b (memory-order acquire)))
                          ("federated_seeds_total"        (atomic-fxbox-ref fedseed-b (memory-order acquire)))
                          ("federated_suppressions_total" (atomic-fxbox-ref fedsupp-b (memory-order acquire)))
                          ("restored_total"               (atomic-fxbox-ref restored-b (memory-order acquire)))
                          ("last_regime"                  (unbox last-reg-b))
                          ("regimes"                      regs)))))
          EvolutionMutatorProto.)))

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
                                   (dp    (:- (.@ rule delta-pct) :integer))
                                   (mf    (:- (.@ rule min-floor) :integer))
                                   (fb?   (and (.@ rule fallback-auto?) #t))
                                   (rx100 (:- (.@ rule boost-ratio-x100) :integer))
                                   (nlw   (if fb?
                                            (shift-lane-weight-waterfill lw dl tl dp mf)
                                            (shift-lane-weight-conserving lw dl tl dp mf))))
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
