;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Evolution Pareto Overclock Strategy Evaluator
;;; (`runtime/evolution/overclock-pareto.ss`).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP, ZERO C11 dependency):
;;;   - Evaluates native `:clan/poo/object` overclock strategy prototypes along
;;;     the `(throughput, host_safety_margin)` Pareto frontier.
;;;   - Open N-lane headroom budget model (`lane-weights:` alist of
;;;     `((lane-id . pct) ...)` for ANY `N >= 1` named lanes, Lean 4 Theorem 29),
;;;     with zero hardcoded lane count limits.
;;;   - Rejects fail-closed any candidate violating `0-ULP` custody, N-lane sum
;;;     `<= 100%`, or workstation `min-host-reserve-bytes`, rolling back safely
;;;     to the incumbent strategy when no safe candidate dominates.

(import (only-in :clan/poo/object .def .@))

(export (struct-out evolution-pareto-decision)
        OverclockStrategyCandidate.
        strategy-lane-weights
        lane-weights-valid?
        normalize-named-lane-weights
        adjust-named-lane-weight
        compute-taboo-backoff-gens
        update-empirical-utility-x100
        calibrate-predicted-tok-s
        shrink-federated-utility-x100
        project-federated-tok-s
        canonical-lane-weights-key
        strategy->json-hash
        parse-json-lane-weights
        pool-peer-evidence-x100
        pool-peer-evidence-lcb-x100
        compute-adaptive-cadence-period
        wave-latency-sla-allow?
        evolve-overclock-strategy)

(defstruct evolution-pareto-decision
  ((promoted?       : :boolean)
   (selected-name   : :symbol)
   selected-strategy
   (rejected-unsafe : :fixnum)
   (pareto-count    : :fixnum)
   (reason          : :symbol))
  final: #t
  id: tao3k/kontinuum#evolution-pareto-decision)

(.def (OverclockStrategyCandidate. @ [])
  name: 'baseline
  ;; Open N-lane alist `((lane-id . pct) ...)` — takes precedence when non-#f.
  ;; Any number of named lanes (`2`, `4`, `6`, `N`) may be declared here.
  lane-weights: #f
  amx-pretrans-pct: 45
  spec-tree-pct: 20
  cow-prefix-pct: 25
  lookahead-ring-pct: 10
  cooldown-epochs: 2
  host-reserve-bytes: (* 4 1024 1048576)
  predicted-tok-s: 100
  predicted-host-avail-bytes: (* 8 1024 1048576)
  ulp0-clean?: #t)

;; Extract canonical N-lane alist `((lane-id . pct) ...)` from any strategy prototype.
(def (strategy-lane-weights cand) => :list
  (let ((lw (.@ cand lane-weights)))
    (if (and (pair? lw) (pair? (car lw)))
      (:- lw :list)
      (list (cons 'amx-pretrans   (:- (.@ cand amx-pretrans-pct) :fixnum))
            (cons 'spec-tree      (:- (.@ cand spec-tree-pct) :fixnum))
            (cons 'cow-prefix     (:- (.@ cand cow-prefix-pct) :fixnum))
            (cons 'lookahead-ring (:- (.@ cand lookahead-ring-pct) :fixnum))))))

;; Verify Lean 4 Theorem 29 precondition: non-empty N-lane alist with every
;; weight `>= 0` and total sum `<= 100`.
(def (lane-weights-valid? lw) => :boolean
  (if (not (pair? lw))
    #f
    (let ((ok?
           (let lp ((xs lw) (sum 0))
             (if (null? xs)
               (<= sum 100)
               (let ((e (car xs)))
                 (if (and (pair? e) (symbol? (car e)) (integer? (cdr e)) (>= (cdr e) 0))
                   (lp (cdr xs) (+ sum (:- (cdr e) :integer)))
                   #f))))))
      (if ok? #t #f))))

;; Normalize ANY `N >= 1` named lane scores into integer percentages summing to 100,
;; preserving a safe per-lane floor `min(min-floor, floor(100 / N))` (Lean 4 Theorem 29).
(def (normalize-named-lane-weights (scores-alist : :list) (min-floor : :fixnum := 5)) => :list
  (if (null? scores-alist)
    '()
    (let* ((n     (length scores-alist))
           (cap-b (quotient 100 n))
           (base  (if (fx< min-floor cap-b)
                    (if (fx> min-floor 0) min-floor 0)
                    cap-b))
           (dist  (- 100 (* n base)))
           (clean (map (lambda (e)
                         (let ((v (cdr e)))
                           (cons (car e) (if (and (integer? v) (> v 0)) v 0))))
                       scores-alist))
           (tot   (let lp ((xs clean) (s 0))
                    (if (null? xs) s (lp (cdr xs) (+ s (cdr (car xs))))))))
      (if (<= tot 0)
        (let* ((eq-d (quotient dist n))
               (rem  (- dist (* n eq-d))))
          (:- (let lp ((xs clean) (first? #t) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (lp (cdr xs) #f
                      (cons (cons (car (car xs))
                                  (+ base eq-d (if first? rem 0)))
                            acc))))
              :list))
        (let* ((raw-d (map (lambda (e) (cons (car e) (quotient (* (cdr e) dist) tot))) clean))
               (d-sum (let lp ((xs raw-d) (s 0))
                        (if (null? xs) s (lp (cdr xs) (+ s (cdr (car xs)))))))
               (rem   (- dist d-sum)))
          (:- (let lp ((xs raw-d) (first? #t) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (lp (cdr xs) #f
                      (cons (cons (car (car xs))
                                  (+ base (cdr (car xs)) (if first? rem 0)))
                            acc))))
              :list))))))

;; Adjust a single named lane by `delta` (clamped `>= 0`) and re-normalize N lanes to 100%.
(def (adjust-named-lane-weight (lw : :list) (lane-id : :symbol) (delta : :fixnum)
                               (min-floor : :fixnum := 5))
  => :list
  (let* ((found? #f)
         (updated
          (map (lambda (e)
                 (if (eq? (car e) lane-id)
                   (begin
                     (set! found? #t)
                     (let ((nv (+ (cdr e) delta)))
                       (cons (car e) (if (> nv 0) nv 0))))
                   e))
               lw))
         (with-new (if found?
                     updated
                     (append updated (list (cons lane-id (if (> delta 0) delta 0)))))))
    (normalize-named-lane-weights with-new min-floor)))

(def (%candidate-safe? cand (min-host-reserve : :integer)) => :boolean
  (let ((lw (strategy-lane-weights cand))
        (ha (:- (.@ cand predicted-host-avail-bytes) :integer))
        (ok (:- (.@ cand ulp0-clean?) :boolean)))
    (and ok
         (lane-weights-valid? lw)
         (>= ha min-host-reserve))))

(def (%pareto-dominates? a b) => :boolean
  (let ((ta (:- (.@ a predicted-tok-s) :integer))
        (tb (:- (.@ b predicted-tok-s) :integer))
        (ha (:- (.@ a predicted-host-avail-bytes) :integer))
        (hb (:- (.@ b predicted-host-avail-bytes) :integer)))
    (and (>= ta tb) (>= ha hb) (or (> ta tb) (> ha hb)))))

(def (evolve-overclock-strategy current-strat
                                (candidates : :list)
                                (min-host-reserve-bytes : :integer))
  => evolution-pareto-decision
  (let* ((safe   '())
         (unsafe 0))
    (for-each
      (lambda (c)
        (if (%candidate-safe? c min-host-reserve-bytes)
          (set! safe (cons c safe))
          (set! unsafe (fx+ unsafe 1))))
      candidates)
    (if (null? safe)
      (make-evolution-pareto-decision
        #f (:- (.@ current-strat name) :symbol) current-strat unsafe 0 'fail-closed-rollback)
      (let* ((front
              (filter
                (lambda (c)
                  (not (ormap (lambda (other) (and (not (eq? other c)) (%pareto-dominates? other c)))
                              safe)))
                safe))
             (best
              (let lp ((xs (cdr front)) (cur (car front)))
                (if (null? xs)
                  cur
                  (let ((nx (car xs)))
                    (if (> (:- (.@ nx predicted-tok-s) :integer)
                           (:- (.@ cur predicted-tok-s) :integer))
                      (lp (cdr xs) nx)
                      (lp (cdr xs) cur))))))
             (cur-tok (:- (.@ current-strat predicted-tok-s) :integer))
             (bst-tok (:- (.@ best predicted-tok-s) :integer))
             (cur-safe? (%candidate-safe? current-strat min-host-reserve-bytes)))
        (if (or (not cur-safe?) (> bst-tok cur-tok))
          (make-evolution-pareto-decision
            #t (:- (.@ best name) :symbol) best unsafe (length front) 'pareto-promoted)
          (make-evolution-pareto-decision
            #f (:- (.@ current-strat name) :symbol) current-strat unsafe (length front) 'keep-incumbent))))))

;;; =========================================================================
;;; Closed-Loop Empirical Utility & Exponential-Backoff Taboo Math (Phase 35)
;;; =========================================================================

;; Bounded exponential-backoff taboo cooldown in generations (`FederatedEvolutionShadowSafety.lean` Thm 15):
;;   - `base-ttl <= 0` -> `0` (explicit permanent taboo).
;;   - Otherwise `base-ttl <= result <= max(base-ttl, max-ttl)`, doubling per strike (`2^(min(6, strikes-1))`).
(def (compute-taboo-backoff-gens (base-ttl : :fixnum)
                                 (strikes : :fixnum)
                                 (max-ttl : :fixnum := 64))
  => :fixnum
  (if (fx<= base-ttl 0)
    0
    (let* ((eff-max (if (fx>= max-ttl base-ttl) max-ttl base-ttl))
           (s       (if (fx> strikes 1) strikes 1))
           (sh      (if (fx> (fx- s 1) 6) 6 (fx- s 1)))
           (raw     (* base-ttl (arithmetic-shift 1 sh))))
      (if (< raw eff-max) (:- raw :fixnum) eff-max))))

;; Pure integer fixed-point EMA update of realized strategy throughput utility (`[50, 200]`,
;; `100` = neutral baseline; `FederatedEvolutionShadowSafety.lean` Thm 16).
(def (update-empirical-utility-x100 (prev-u : :integer)
                                    (obs-tok : :integer)
                                    (base-tok : :integer)
                                    (alpha-x100 : :integer := 40))
  => :integer
  (let* ((pu      (max 50 (min 200 prev-u)))
         (a       (max 0 (min 100 alpha-x100)))
         (raw     (if (<= base-tok 0)
                    100
                    (quotient (* (max 0 obs-tok) 100) base-tok)))
         (clamped (max 50 (min 200 raw))))
    (quotient (+ (* a clamped) (* (- 100 a) pu)) 100)))

;; Calibrate a candidate's prior `predicted-tok-s` using its learned empirical utility ratio:
;; exact identity when `empirical-u-x100 == 100`, strictly `>= 1` whenever `raw-pred >= 1`.
(def (calibrate-predicted-tok-s (raw-pred : :integer)
                                (empirical-u-x100 : :integer))
  => :integer
  (if (= empirical-u-x100 100)
    raw-pred
    (let* ((u      (max 50 (min 200 empirical-u-x100)))
           (scaled (quotient (* (max 1 raw-pred) u) 100)))
      (if (> scaled 1) scaled 1))))

;; Bayesian / James-Stein conservative shrinkage of a remote peer's dimensionless
;; empirical utility ratio toward the neutral `100` prior (`FederatedEvolutionShadowSafety.lean` Thm 17):
;;   `shrunk = (n * clamp(peer_u, 50, 200) + k * 100) / (n + k)`
;; Eliminates single-sample burst hijacking and preserves exact `[50, 200]` closure.
(def (shrink-federated-utility-x100 (peer-u-x100 : :integer)
                                    (evidence-count : :integer)
                                    (prior-weight : :integer := 4))
  => :integer
  (if (<= evidence-count 0)
    100
    (let ((u (max 50 (min 200 peer-u-x100)))
          (k (if (> prior-weight 0) prior-weight 1)))
      (quotient (+ (* evidence-count u) (* k 100))
                (+ evidence-count k)))))

;; Hardware-scale-invariant projection of a remote peer strategy onto THIS host's
;; local throughput scale (`local-tok`):
;;   - When `evidence-count > 0` and `peer-u-x100 != 100`: projects the Bayesian-shrunk
;;     dimensionless gain ratio onto `local-tok`, enabling slow->fast discovery AND
;;     blocking fast-host degrading strategies from poisoning slower peers!
;;   - When `evidence-count <= 0` or `peer-u-x100 == 100`: preserves raw `peer-obs-tok`.
(def (project-federated-tok-s (local-tok : :integer)
                              (peer-obs-tok : :integer)
                              (peer-u-x100 : :integer)
                              (evidence-count : :integer)
                              (prior-weight : :integer := 4))
  => :integer
  (if (and (> evidence-count 0) (not (= peer-u-x100 100)))
    (calibrate-predicted-tok-s
      (if (> local-tok 1) local-tok 1)
      (shrink-federated-utility-x100 peer-u-x100 evidence-count prior-weight))
    peer-obs-tok))

;;; =========================================================================
;;; Multi-Peer Sybil-Capped Pooled Consensus, Adaptive Cadence & SLA Guard (Phase 37)
;;; =========================================================================

;; Deterministic order-independent content key for any N-lane weight alist:
;; enables content-addressed consensus pooling so same-named strategies with
;; different physical lane vectors NEVER cross-contaminate each other!
(def (canonical-lane-weights-key (lw : :list)) => :string
  (let ((sorted
         (let lp ((xs lw) (acc '()))
           (if (null? xs)
             acc
             (let* ((item (car xs))
                    (k    (symbol->string (car item))))
               (let ins ((ys acc) (pre '()))
                 (if (or (null? ys) (string<=? k (symbol->string (car (car ys)))))
                   (lp (cdr xs) (append (reverse pre) (cons item ys)))
                   (ins (cdr ys) (cons (car ys) pre)))))))))
    (let lp ((xs sorted) (out ""))
      (if (null? xs)
        out
        (let* ((e   (car xs))
               (seg (string-append (symbol->string (car e)) "=" (number->string (:- (cdr e) :integer)))))
          (lp (cdr xs) (if (fx= (string-length out) 0) seg (string-append out "," seg))))))))

;; Canonical JSON-ready hash representation of any `OverclockStrategyCandidate.`.
(def (strategy->json-hash s)
  (let* ((lw (strategy-lane-weights s))
         (lh (make-hash-table)))
    (for-each (lambda (e) (hash-put! lh (symbol->string (car e)) (cdr e))) lw)
    (hash ("name"               (symbol->string (:- (.@ s name) :symbol)))
          ("lane_weights"       lh)
          ("cooldown_epochs"    (:- (.@ s cooldown-epochs) :fixnum))
          ("host_reserve_bytes" (:- (.@ s host-reserve-bytes) :integer))
          ("predicted_tok_s"    (:- (.@ s predicted-tok-s) :integer))
          ("ulp0_clean"         (:- (.@ s ulp0-clean?) :boolean)))))

;; Parse arbitrary N-lane weights from JSON strategy hash (with 4-key schema fallback).
(def (parse-json-lane-weights st)
  (let ((lwh (hash-get st "lane_weights")))
    (if (hash-table? lwh)
      (let ((ks (hash-keys lwh))
            (acc '())
            (ok? #t))
        (for-each
          (lambda (k)
            (let ((v (hash-get lwh k)))
              (if (and (string? k) (integer? v))
                (set! acc (cons (cons (string->symbol k) v) acc))
                (set! ok? #f))))
          ks)
        (and ok? (reverse acc)))
      (let ((w0 (hash-get st "amx_pretrans_pct"))
            (w1 (hash-get st "spec_tree_pct"))
            (w2 (hash-get st "cow_prefix_pct"))
            (w3 (hash-get st "lookahead_ring_pct")))
        (and (integer? w0) (integer? w1) (integer? w2) (integer? w3)
             (list (cons 'amx-pretrans w0)
                   (cons 'spec-tree w1)
                   (cons 'cow-prefix w2)
                   (cons 'lookahead-ring w3)))))))

;; Pool `(utility-x100 . evidence-count)` pairs from M distinct peers with per-peer
;; Sybil evidence cap (`max-peer-evidence >= 1`, `FederatedConsensusAndAdaptiveCadence.lean` Thms 1-2).
;; Returns `(values pooled-u-x100 total-capped-evidence)`.
(def (pool-peer-evidence-x100 (pairs : :list) (max-peer-evidence : :integer := 16))
  (let ((cap (if (> max-peer-evidence 0) max-peer-evidence 1)))
    (let lp ((xs pairs) (wsum 0) (nsum 0))
      (if (null? xs)
        (if (<= nsum 0)
          (values 100 0)
          (values (quotient wsum nsum) nsum))
        (let* ((e  (car xs))
               (u  (max 50 (min 200 (:- (car e) :integer))))
               (rn (:- (cdr e) :integer))
               (n  (if (<= rn 0) 0 (if (< rn cap) rn cap))))
          (lp (cdr xs) (+ wsum (* n u)) (+ nsum n)))))))

;; Dispersion-penalized Lower Confidence Bound (LCB) pooled utility
;; (`FederatedConsensusAndAdaptiveCadence.lean` Thm 5):
;;   `mad = sum(n_i * |u_i - u_pool|) / sum(n_i)`
;;   `u_lcb = max(50, u_pool - (clamp(beta, 0, 100) * mad) / 100)`
;; Zero penalty on unanimous consensus (`mad = 0`); rejects high-variance polarized strategies!
;; Returns `(values lcb-u-x100 total-capped-evidence weighted-mad)`.
(def (pool-peer-evidence-lcb-x100 (pairs : :list)
                                  (max-peer-evidence : :integer := 16)
                                  (beta-x100 : :integer := 50))
  (let-values (((u-pool n-pool) (pool-peer-evidence-x100 pairs max-peer-evidence)))
    (if (<= n-pool 0)
      (values 100 0 0)
      (let* ((cap  (if (> max-peer-evidence 0) max-peer-evidence 1))
             (beta (max 0 (min 100 beta-x100)))
             (dsum (let lp ((xs pairs) (acc 0))
                     (if (null? xs)
                       acc
                       (let* ((e  (car xs))
                              (u  (max 50 (min 200 (:- (car e) :integer))))
                              (rn (:- (cdr e) :integer))
                              (n  (if (<= rn 0) 0 (if (< rn cap) rn cap)))
                              (df (if (>= u u-pool) (- u u-pool) (- u-pool u))))
                         (lp (cdr xs) (+ acc (* n df)))))))
             (mad  (quotient dsum n-pool))
             (pen  (quotient (* beta mad) 100))
             (lcb  (max 50 (- u-pool pen))))
        (values lcb n-pool mad)))))

;; Bounded exponential cadence dilation under steady state (`FederatedConsensusAndAdaptiveCadence.lean` Thm 3):
;;   - `steady-streak == 0` snaps immediately back to `max(1, base-every)` for zero-lag reaction.
;;   - Consecutive steady ticks dilate period `base * 2^(min(4, streak))` capped at `max(base, max-every)`.
(def (compute-adaptive-cadence-period (base-every : :fixnum)
                                      (steady-streak : :fixnum)
                                      (max-every : :fixnum := 64))
  => :fixnum
  (let* ((b   (if (fx> base-every 1) base-every 1))
         (hi  (if (fx>= max-every b) max-every b))
         (sh  (if (fx<= steady-streak 0)
                0
                (if (fx> steady-streak 4) 4 steady-streak)))
         (raw (* b (arithmetic-shift 1 sh))))
    (if (< raw hi) (:- raw :fixnum) hi)))

;; Fail-closed wave-latency SLA guard (`FederatedConsensusAndAdaptiveCadence.lean` Thm 4):
;; `max-wave-us <= 0` disables the cap; otherwise requires `avg-wave-us <= max-wave-us`.
(def (wave-latency-sla-allow? (max-wave-us : :integer) (avg-wave-us : :integer)) => :boolean
  (if (<= max-wave-us 0)
    #t
    (<= avg-wave-us max-wave-us)))
