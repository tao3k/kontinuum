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
        :tao3k/kontinuum/runtime/evolution/overclock-pareto
        :tao3k/kontinuum/runtime/evolution/self-evolution-loop)

(export shift-lane-weight-conserving
        WorkloadRuleProto.
        make-workload-feedback-mutator
        make-default-tri-subsystem-mutator)

(def (%metric-int (m : :t) (k : :string)) => :integer
  (let ((v (and (hash-table? m) (hash-get m k))))
    (if (and (integer? v) (exact? v)) (:- v :integer) 0)))

;; Exact sum-preserving, floor-preserving reallocation across arbitrary N named lanes
;; (`FederatedEvolutionShadowSafety.lean` Theorem 10):
;;   - `eff-delta = min(max(0, delta-pct), max(0, donor-val - min-floor))`
;;   - Returns unchanged `lane-weights` if `donor-lane == target-lane`, either lane
;;     is absent, or `eff-delta == 0`.
(def (shift-lane-weight-conserving (lane-weights : :list)
                                   (donor-lane : :symbol)
                                   (target-lane : :symbol)
                                   (delta-pct : :integer)
                                   (min-floor : :integer := 5))
  => :list
  (if (or (eq? donor-lane target-lane) (<= delta-pct 0))
    lane-weights
    (let ((dp (assq donor-lane lane-weights))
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
                        ((eq? (car e) donor-lane)  (cons (car e) (- (:- (cdr e) :integer) eff)))
                        ((eq? (car e) target-lane) (cons (car e) (+ (:- (cdr e) :integer) eff)))
                        (else e)))
                     lane-weights)
                :list)))))))

;; Open declarative workload-adaptation rule prototype.
(.def (WorkloadRuleProto. self [])
  rule-name: 'unnamed-workload-rule
  donor-lane: 'amx-pretrans
  target-lane: 'kv-paged
  delta-pct: 10
  min-floor: 5
  boost-ratio-x100: 108
  .matches?: (lambda (_extra-metrics) #f))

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
                    (for-each
                      (lambda (rule)
                        (when (.call rule .matches? extra)
                          (let* ((nm    (:- (.@ rule rule-name) :symbol))
                                 (dl    (:- (.@ rule donor-lane) :symbol))
                                 (tl    (:- (.@ rule target-lane) :symbol))
                                 (dp    (:- (.@ rule delta-pct) :integer))
                                 (mf    (:- (.@ rule min-floor) :integer))
                                 (rx100 (:- (.@ rule boost-ratio-x100) :integer))
                                 (nlw   (shift-lane-weight-conserving lw dl tl dp mf)))
                            (unless (equal? nlw lw)
                              (add! nm nlw cur-cd cur-r
                                    (quotient (* tok (if (> rx100 100) rx100 101)) 100)
                                    ha)))))
                      rule-list)))))
        EvolutionMutatorProto.))

;; Built-in open tri-subsystem workload-feedback mutator adapting live `'kv-paged`,
;; `'spec-tree`, and `'cow-prefix` allocations from real runtime telemetry.
(def (make-default-tri-subsystem-mutator (mut-name : :symbol := 'tri-subsystem-workload-feedback))
  (make-workload-feedback-mutator
    (list
      ;; 1. KV DRAM pool miss pressure -> shift headroom into `'kv-paged`
      (.mix (.o rule-name: 'kv-dram-pressure-boost
                donor-lane: 'amx-pretrans
                target-lane: 'kv-paged
                delta-pct: 12
                min-floor: 5
                boost-ratio-x100: 112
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
                .matches?:
                  (lambda (m)
                    (and (> (%metric-int m "radix_live_entries") 0)
                         (> (%metric-int m "radix_evicted_total") 0))))
            WorkloadRuleProto.))
    mut-name))
