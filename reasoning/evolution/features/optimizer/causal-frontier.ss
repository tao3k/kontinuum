;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Conservation-Law Stratified Causal Action Frontier, Lineage Telemetry &
;;; Closed-Set Byte-DFA JSON Schema Projection for `Evolution.Optimizing`
;;; (`reasoning/evolution/features/optimizer/causal-frontier.ss`).
;;;
;;; Formal Verification (`BaselineAndFactorCone.lean` Theorems 33–35):
;;;   - Theorem 33: Non-downgrading quarantine saddle-escape seed admission.
;;;   - Theorem 35: Admissibility-gated 3-tier conservation frontier stratification
;;;     (hard-prunes fusion reversions from single-launch fused incumbents and
;;;      Shannon downgrades on admissible incumbents; prioritizes high-leverage
;;;      non-default moves + multi-factor synergy strictly ahead of non-conservation
;;;      baseline fallbacks; preserves Shannon recovery backoff on inadmissible
;;;      incumbents under bitemporal contract tightening!).
;;;
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` imports, ZERO C/FFI,
;;; ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        "types.ss"
        "pareto-frontier.ss"
        "causal-context.ss")

(export
  causal-optimizer-action-frontier
  causal-opt-lineage-telemetry
  causal-opt-stratum0-json-payload
  causal-opt-stratum1-delta-json-payload
  build-optimizer-llm-prompt
  causal-frontier-lookup-move
  build-causal-frontier-json-schema
  build-optimizer-json-schema
  causal-frontier-sealed?)

(def (%cf-sexpr->str x) => :string
  (call-with-output-string (lambda (p) (write x p))))

(def (%cf-axis-val->json v)
  (cond ((symbol? v) (symbol->string v))
        ((or (number? v) (string? v) (boolean? v)) v)
        (else (%cf-sexpr->str v))))

(def (%cf-find-axis axes nm)
  (let lp ((xs axes))
    (cond ((null? xs) #f)
          ((eq? (OperatorFactorAxis-name (car xs)) nm) (car xs))
          (else (lp (cdr xs))))))

(def (%cf-axis-headroom-score attrs nm)
  (let lp ((as attrs))
    (cond ((null? as) 0.0)
          ((eq? (OperatorFactorAttribution-factor-name (car as)) nm)
           (let ((v (OperatorFactorAttribution-headroom-score (car as))))
             (if (real? v) (exact->inexact v) 0.0)))
          (else (lp (cdr as))))))

(def (%cf-report-basic-valid? (rep : OperatorEvalReport)) => :boolean
  (if (and (OperatorEvalReport-compile-ok? rep)
           (OperatorEvalReport-audit-ok? rep)
           (OperatorEvalReport-parity-ok? rep)
           (fx= (OperatorEvalReport-nan-inf-count rep) 0))
    #t #f))

(def (%cf-tail-admissible? (rep : OperatorEvalReport) max-tail-jr) => :boolean
  (if (not (and (real? max-tail-jr) (fl> (exact->inexact max-tail-jr) 1.0)))
    #t
    (let* ((p50  (exact->inexact (OperatorEvalReport-latency-us rep)))
           (t-in (exact->inexact (OperatorEvalReport-tail-latency-us rep)))
           (p99  (if (fl> t-in 0.0) (flmax p50 t-in) p50))
           (jr   (if (fl> p50 1e-6) (fl/ p99 p50) 1.0)))
      (fl<= jr (exact->inexact max-tail-jr)))))

;; Joint four-bound spec-envelope admissibility unifying compile/audit/parity/NaN, RD,
;; active tail-jitter, and ResourceEnvelope budgets (Theorems 51 & 57).
(def (%cf-report-admissible? (rep : OperatorEvalReport) spec) => :boolean
  (operator-report-spec-admissible? rep spec))

;; Ranked Cleanliness-Stratified Multi-Anchor Quarantine Cascade Selection
;; (`MultiEpochAndQuarantineSafety.lean` Theorems 45 & 50):
;;   - Tier 0 (clean runtime-quarantined champion: 0 active taboos, RD-admissible
;;     under current spec, hardware/runtime quarantine) STRICTLY dominates
;;   - Tier 1 (single-tabooed contract-demoted anchor for Shannon backoff repair),
;;   - ordered lexicographically by `(tier ASC, lat ASC)` and deduplicated so
;;     an exhausted primary anchor cascades seamlessly to secondary clean anchors!
(def (%cf-insert-ranked-anchor (entry : :pair) (ranked : :list)) => :list
  (let ((t (car entry)) (l (cadr entry)))
    (let lp ((xs ranked))
      (cond ((null? xs) (list entry))
            ((let ((xt (caar xs)) (xl (cadar xs)))
               (or (fx< t xt) (and (fx= t xt) (fl< l xl))))
             (cons entry xs))
            (else (cons (car xs) (lp (cdr xs))))))))

(def (%cf-find-quarantined-anchors (sess : opt-session) (axes : :list) (inc-cfg : :list) (inc-rep : OperatorEvalReport)) => :list
  (let ((lsess (opt-session-lineage-session sess)))
    (if (not (causal-lineage-session? lsess))
      '()
      (let* ((bans      (causal-lineage-session-immortal-bans lsess))
             (idx       (opt-session-causal-index sess))
             (iter      (opt-session-iteration sess))
             (spec      (opt-session-spec sess))
             (rd-budget (exact->inexact (.@ spec max-abs-err-budget)))
             (max-jr    (.@ spec max-tail-jitter-ratio))
             (crev      (if (epistemic-org-graph-index? idx)
                          (length (epistemic-index-sexpr-select-node-ids idx '(tag "opt_constraint") (causal-opt-mvcc-ctx iter)))
                          0))
             (inc-canon (operator-config-merge axes inc-cfg '()))
             (inc-lat   (exact->inexact (OperatorEvalReport-latency-us inc-rep)))
             (best-ht   (make-hash-table)))
        (for-each
          (lambda (r)
            (let* ((lat  (exact->inexact (OperatorEvalReport-latency-us r)))
                   (rcfg (operator-config-merge axes (OperatorEvalReport-config-alist r) '()))
                   (br   (hash-get bans (causal-opt-cfg-fp60 rcfg crev)))
                   (hwq? (causal-opt-hw-quarantined? sess rcfg))
                   (qual-ban?
                     (or hwq?
                         (and (string? br)
                              (not (string=? br "observed-promoted"))
                              (not (string=? br "observed-rejected"))
                              (not (string=? br "observed-baseline"))
                              (not (string=? br "revised-baseline"))
                              (not (string=? br "revised-incumbent"))))))
              (when (and (OperatorEvalReport-compile-ok? r)
                         (OperatorEvalReport-audit-ok? r)
                         (fx= (OperatorEvalReport-nan-inf-count r) 0)
                         (fl< lat inc-lat)
                         (not (equal? rcfg inc-canon))
                         qual-ban?)
                (let* ((tcnt  (let lp-a ((xs axes) (n 0))
                                (if (null? xs) n
                                  (let* ((ax (car xs))
                                         (nm (OperatorFactorAxis-name ax))
                                         (dv (OperatorFactorAxis-default-value ax)))
                                    (lp-a (cdr xs)
                                          (if (causal-opt-axis-taboo? sess nm (operator-config-ref rcfg nm dv))
                                            (fx+ n 1) n))))))
                       (rd-ok?   (and (OperatorEvalReport-parity-ok? r)
                                      (fl<= (exact->inexact (OperatorEvalReport-max-abs-err r)) rd-budget)))
                       (tail-ok? (%cf-tail-admissible? r max-jr))
                       (env-ok?  (operator-report-resource-envelope-admissible? r spec))
                       (rt-q?    (or hwq? (and (string? br) (not (string=? br "constraint-revision-inadmissible")))))
                       (tier     (cond ((and (fx= tcnt 0) rd-ok? tail-ok? env-ok? rt-q?) 0)
                                       ((fx= tcnt 1) 1)
                                       (else 2))))
                  (when (fx< tier 2)
                    (let* ((ck   (%cf-sexpr->str rcfg))
                           (prev (hash-get best-ht ck)))
                      (when (or (not prev)
                                (fx< tier (car prev))
                                (and (fx= tier (car prev)) (fl< lat (cadr prev))))
                        (hash-put! best-ht ck (list tier lat rcfg)))))))))
          (opt-session-eval-reports-rev sess))
        (let ((ranked '()))
          (hash-for-each (lambda (_k entry) (set! ranked (%cf-insert-ranked-anchor entry ranked))) best-ht)
          (map caddr ranked))))))

;; -------------------------------------------------------------------------
;; 1. Conservation-Law Admissibility-Gated Stratified Causal Action Frontier
;; -------------------------------------------------------------------------

(def (causal-optimizer-action-frontier
       (sess : opt-session)
       max-moves: (max-moves : :fixnum := +causal-frontier-default-max-moves+)
       include-two-factor?: (include-two-factor? : :boolean := #t)) => :list
  (let* ((spec     (opt-session-spec sess))
         (axes     (.@ spec factor-axes))
         (inc-cfg  (opt-session-incumbent-config sess))
         (inc-rep  (opt-session-incumbent-report sess))
         (inc-adm? (%cf-report-admissible? inc-rep spec))
         (single-l? (fx= (OperatorEvalReport-launch-count inc-rep) 1))
         (attrs    (diagnose-operator-factors spec inc-rep (opt-session-eval-reports-rev sess)))
         (ordered-axes
           (let ((seen (make-hash-table-eq)) (out '()))
             (for-each (lambda (ax)
                         (let ((nm (OperatorFactorAxis-name ax)))
                           (unless (hash-key? seen nm)
                             (hash-put! seen nm #t)
                             (set! out (cons ax out)))))
                       (append (let lp ((as attrs) (acc '()))
                                 (if (null? as) (reverse acc)
                                   (let ((ax (%cf-find-axis axes (OperatorFactorAttribution-factor-name (car as)))))
                                     (lp (cdr as) (if ax (cons ax acc) acc)))))
                               axes))
             (reverse out)))
         (seen-cfg (make-hash-table))
         (unlocked-ht (let ((h (make-hash-table)))
                        (for-each (lambda (tk) (hash-put! h tk #t)) (causal-opt-retracted-taboos sess))
                        h))
         (q-anchors (%cf-find-quarantined-anchors sess axes inc-cfg inc-rep))
         (blocked-1f '())
         (shannon-recov '())
         (fallback-queues '())
         ;; Partition untried non-taboo 1-factor moves into:
         ;;   - Pruned (when `inc-adm?`): conservation-violating `fusion -> defv`
         ;;     (from single-launch) and `shannon-coding` downgrades (`vi < cidx`),
         ;;   - Tier 1 (`per-axis-queues`): non-default moves ordered highest-rung first
         ;;     (+ DReD-unlocked boosts, + Shannon recovery backoff when `not inc-adm?`),
         ;;   - Tier 3 (`fallback-queues`): non-conservation baseline reversions (`v == defv`).
         (per-axis-queues
           (map (lambda (ax)
                  (let* ((nm   (OperatorFactorAxis-name ax))
                         (kind (OperatorFactorAxis-kind ax))
                         (defv (OperatorFactorAxis-default-value ax))
                         (dom  (OperatorFactorAxis-domain ax))
                         (dlen (length dom))
                         (cur  (operator-config-ref inc-cfg nm defv))
                         (cidx (let lp ((xs dom) (i 0))
                                 (cond ((null? xs) 0)
                                       ((equal? (car xs) cur) i)
                                       (else (lp (cdr xs) (fx+ i 1))))))
                         (sc   (%cf-axis-headroom-score attrs nm))
                         (pri  '())
                         (qs   '())
                         (fb   '()))
                    (let lp-v ((vs (reverse dom)) (vi (fx- dlen 1)))
                      (when (pair? vs)
                        (let* ((v        (car vs))
                               (is-def?  (equal? v defv))
                               (cur-def? (equal? cur defv))
                               (cons-prune?
                                 (and inc-adm?
                                      (or (and (eq? kind 'fusion) (not cur-def?) single-l? is-def?)
                                          (and (eq? kind 'shannon-coding) (fx< vi cidx))))))
                          (unless (or (equal? v cur)
                                      (causal-opt-axis-taboo? sess nm v)
                                      cons-prune?)
                            (let* ((ovs      (list (cons nm v)))
                                   (cand-cfg (operator-config-merge axes inc-cfg ovs))
                                   (ckey     (%cf-sexpr->str cand-cfg)))
                              (cond
                                ((causal-opt-config-tried? sess cand-cfg)
                                 ;; Non-downgrading quarantine seed admission (Lean Thm 33)
                                 (when (and (not is-def?)
                                            (or (not (eq? kind 'shannon-coding)) (fx> vi cidx)))
                                   (set! blocked-1f (cons (cons nm v) blocked-1f))))
                                ((not (hash-key? seen-cfg ckey))
                                 (hash-put! seen-cfg ckey #t)
                                 (let ((is-fb? (and is-def? (not cur-def?)
                                                    (not (and (not inc-adm?) (eq? kind 'shannon-coding)))))
                                       (is-srec? (and (not inc-adm?) (eq? kind 'shannon-coding) (fx< vi cidx))))
                                   (cond
                                     (is-srec?
                                      (let ((ev (vector ovs cand-cfg (+ sc 0.6) nm)))
                                        (set! shannon-recov (cons ev shannon-recov))
                                        (set! pri (cons ev pri))))
                                     (is-fb?
                                      (set! fb (cons (vector ovs cand-cfg (fl* sc 0.5) nm) fb)))
                                     ((hash-key? unlocked-ht (causal-opt-taboo-key nm v))
                                      (set! pri (cons (vector ovs cand-cfg (+ sc 0.5) nm) pri)))
                                     (else
                                      (set! qs (cons (vector ovs cand-cfg sc nm) qs))))))))))
                        (lp-v (cdr vs) (fx- vi 1))))
                    (when (pair? fb)
                      (set! fallback-queues (cons (reverse fb) fallback-queues)))
                    (append (reverse pri) (reverse qs))))
                ordered-axes))
         (two-resv (if (and include-two-factor? (fx>= max-moves 8)) 4 0))
         (s-cap    (fxmax 1 (fx- max-moves two-resv)))
         (esc-list '())
         (mf-list  '())
         (seen-esc (make-hash-table))
         (seen-mf  (make-hash-table)))
    ;; Priority 1a: Ranked Multi-Anchor Quarantine-Punctured Orthogonal Escape (Lean Thms 37, 45 & 50)
    (when (and include-two-factor? (pair? q-anchors))
      (let lp-a ((as q-anchors))
        (when (and (pair? as) (null? esc-list) (fx< (length esc-list) max-moves))
          (let-values (((aesc-rev _acnt)
                        (pareto-generate-quarantine-anchor-escapes
                          axes ordered-axes inc-cfg (car as)
                          (lambda (c) (causal-opt-config-tried? sess c))
                          (lambda (nm v) (causal-opt-axis-taboo? sess nm v))
                          seen-esc 0 max-moves)))
            (if (pair? aesc-rev)
              (set! esc-list (append esc-list (reverse aesc-rev)))
              (lp-a (cdr as)))))))
    ;; Priority 1b: 1-Factor Blocked-Seed Quarantine Saddle-Escape (Lean Thms 10 & 33)
    (when (and include-two-factor? (pair? blocked-1f) (fx< (length esc-list) max-moves))
      (let-values (((besc-rev _bcnt)
                    (pareto-generate-quarantine-escape-moves
                      axes ordered-axes inc-cfg (reverse blocked-1f)
                      (lambda (c) (causal-opt-config-tried? sess c))
                      (lambda (nm v) (causal-opt-axis-taboo? sess nm v))
                      seen-esc (length esc-list) max-moves)))
        (set! esc-list (append esc-list (reverse besc-rev)))))
    ;; Synthesize Attribution-Guided & Bottleneck-Conditioned Multi-Factor Synergy
    (when include-two-factor?
      (hash-for-each (lambda (k v) (hash-put! seen-mf k v)) seen-esc)
      (let-values (((mf-rev _mcnt)
                    (pareto-generate-attribution-frontier-moves
                      axes inc-cfg attrs inc-rep
                      (.@ spec peak-bandwidth-gb-s)
                      (opt-session-eval-reports-rev sess)
                      (lambda (c) (causal-opt-config-tried? sess c))
                      (lambda (nm v) (causal-opt-axis-taboo? sess nm v))
                      seen-mf 0 max-moves
                      eligible-fn: (lambda (r)
                                     (let ((rcfg (operator-config-merge axes (OperatorEvalReport-config-alist r) '())))
                                       (and (%cf-report-admissible? r spec)
                                            (not (causal-opt-hw-quarantined? sess rcfg)))))
                      incumbent-admissible?: inc-adm?)))
        (set! mf-list (reverse mf-rev))))
    ;; Split leading `'attribution-synthesized` composite from remaining multi-factor moves
    (let* ((attr-comp (let lp ((ms mf-list))
                        (cond ((null? ms) #f)
                              ((eq? (causal-frontier-move-move-kind (car ms)) 'attribution-synthesized) (car ms))
                              (else (lp (cdr ms))))))
           (rest-mf   (if attr-comp
                        (let lp ((ms mf-list) (acc '()) (dropped? #f))
                          (cond ((null? ms) (reverse acc))
                                ((and (not dropped?) (eq? (car ms) attr-comp)) (lp (cdr ms) acc #t))
                                (else (lp (cdr ms) (cons (car ms) acc) dropped?))))
                        mf-list))
           ;; Build round-robin Tier-1 single-factor wave (up to `s-cap` slots)
           (rr-singles
             (let ((out '()))
               (let rr ((queues per-axis-queues) (rem-cap s-cap))
                 (when (and (fx> rem-cap 0) (pair? queues))
                   (let ((next-qs '()) (progressed? #f))
                     (for-each
                       (lambda (q)
                         (when (pair? q)
                           (if (fx> rem-cap 0)
                             (let ((e (car q)))
                               (set! rem-cap (fx- rem-cap 1)) (set! progressed? #t)
                               (set! out (cons (make-causal-frontier-move "" (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) 'single-factor) out))
                               (when (pair? (cdr q)) (set! next-qs (cons (cdr q) next-qs))))
                             (set! next-qs (cons q next-qs)))))
                       queues)
                     (when (and progressed? (fx> rem-cap 0) (pair? next-qs)) (rr (reverse next-qs) rem-cap)))))
               (reverse out)))
           (srec-moves
             (map (lambda (e) (make-causal-frontier-move "" (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) 'single-factor))
                  (reverse shannon-recov)))
           (overflow-moves
             (let ((out '()))
               (for-each
                 (lambda (q-list)
                   (for-each
                     (lambda (q)
                       (for-each
                         (lambda (e)
                           (set! out (cons (make-causal-frontier-move "" (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) 'single-factor) out)))
                         q))
                     q-list))
                 (list per-axis-queues (reverse fallback-queues)))
               (reverse out)))
           ;; Admissibility-Stratified Headroom-Dominated Assembly (Lean Thm 38):
           ;;   1. Quarantine escapes (`esc-list`),
           ;;   2. Inadmissible incumbent -> Shannon feasibility recovery first, then composite;
           ;;      Admissible incumbent   -> Attribution-synthesized composite at M1!
           ;;   3. Round-robin Tier-1 singles, remaining multi-factor moves, overflow & Tier-3 fallbacks.
           (ordered-raw
             (if inc-adm?
               (append esc-list (if attr-comp (list attr-comp) '()) rr-singles rest-mf overflow-moves)
               (append esc-list srec-moves (if attr-comp (list attr-comp) '()) rr-singles rest-mf overflow-moves)))
           (emitted-ht (make-hash-table))
           (final-rev  '())
           (cnt        0))
      (for-each
        (lambda (m)
          (when (fx< cnt max-moves)
            (let ((ck (%cf-sexpr->str (causal-frontier-move-target-config m))))
              (unless (hash-key? emitted-ht ck)
                (hash-put! emitted-ht ck #t)
                (set! cnt (fx+ cnt 1))
                (set! final-rev
                      (cons (make-causal-frontier-move
                              (string-append "M" (number->string cnt))
                              (causal-frontier-move-overrides m)
                              (causal-frontier-move-target-config m)
                              (causal-frontier-move-headroom-score m)
                              (causal-frontier-move-move-kind m))
                            final-rev))))))
        ordered-raw)
      (reverse final-rev))))

;; -------------------------------------------------------------------------
;; 2. Lineage Telemetry & Pure Structured JSON Payloads
;; -------------------------------------------------------------------------

(def (causal-opt-lineage-telemetry (sess : opt-session)) => :list
  (let* ((idx   (opt-session-causal-index sess)) (dred (opt-session-dred-receipt sess))
         (lsess (opt-session-lineage-session sess)) (rets (causal-opt-retracted-incumbents sess))
         (gvis  (causal-opt-grounded-visible-ids sess)) (front (causal-optimizer-action-frontier sess))
         (s0    (opt-session-stratum0-anchor-text sess)) (dag (causal-opt-verify-lineage-dag sess))
         (dag-v (let ((p (and (pair? dag) (assq 'valid? dag)))) (and p (eq? (cdr p) #t)))))
    (list (cons 'graph-nodes (if (epistemic-org-graph-index? idx) (epistemic-org-graph-index-node-count idx) 0))
          (cons 'graph-edges (if (epistemic-org-graph-index? idx) (epistemic-org-graph-index-edge-count idx) 0))
          (cons 'dred-iterations (if (memory-revision-receipt? dred) (memory-revision-receipt-dred-iterations dred) 0))
          (cons 'grounded-visible-count (length gvis))
          (cons 'retracted-incumbent-count (length rets))
          (cons 'retracted-incumbent-ids rets)
          (cons 'dred-retracted-taboos (causal-opt-retracted-taboos sess))
          (cons 'active-incumbent-node (opt-session-incumbent-node-id sess))
          (cons 'evidence-sealed-count (if (causal-lineage-session? lsess) (evidence-store-count (causal-lineage-session-estore lsess)) 0))
          (cons 'lineage-active-gen (if (causal-lineage-session? lsess) (causal-lineage-session-active-gen lsess) 0))
          (cons 'lineage-immortal-bans (if (causal-lineage-session? lsess) (hash-length (causal-lineage-session-immortal-bans lsess)) 0))
          (cons 'lineage-dead-excisions (if (causal-lineage-session? lsess) (causal-lineage-session-dead-excisions lsess) 0))
          (cons 'lineage-ascent-dag-valid? dag-v)
          (cons 'frontier-remaining (length front))
          (cons 'pareto-frontier-size (cdr (assq 'frontier-size (pareto-session-frontier-summary sess))))
          (cons 'append-only-turns (length (opt-session-turn-transcript-rev sess)))
          (cons 'stratum0-bytes (if (string? s0) (string-length s0) 0))
          (cons 'grounded-cone-gql (causal-opt-grounded-cone-gql)))))

(def (%cf-move->json-obj (m : causal-frontier-move))
  (let ((ov-h (make-hash-table)))
    (for-each (lambda (kv) (hash-put! ov-h (symbol->string (car kv)) (%cf-axis-val->json (cdr kv))))
              (causal-frontier-move-overrides m))
    (hash ("id" (causal-frontier-move-move-id m)) ("factor_overrides" ov-h))))

(def (causal-opt-stratum0-json-payload
       (sess : opt-session) (domain-header : :string := "general optimization target")
       (domain-constraints : :string := "")) => :string
  (let* ((spec (opt-session-spec sess)) (base-rep (opt-session-baseline-report sess))
         (axes-js (map (lambda (ax)
                         (hash ("name" (symbol->string (OperatorFactorAxis-name ax)))
                               ("kind" (symbol->string (OperatorFactorAxis-kind ax)))
                               ("domain" (map %cf-axis-val->json (OperatorFactorAxis-domain ax)))
                               ("description" (OperatorFactorAxis-description ax))))
                       (.@ spec factor-axes)))
         (frontier (map %cf-move->json-obj (causal-optimizer-action-frontier sess))))
    (json->string
      (hash ("stratum" 0) ("domain" domain-header) ("target" (symbol->string (.@ spec operator-name)))
            ("backend" (symbol->string (.@ spec backend))) ("roofline_gb_s" (.@ spec peak-bandwidth-gb-s))
            ("baseline_lat_us" (OperatorEvalReport-latency-us base-rep))
            ("baseline_config" (%cf-sexpr->str (OperatorEvalReport-config-alist base-rep)))
            ("constraints" domain-constraints) ("gql_grounded_query" (causal-opt-grounded-cone-gql))
            ("axes" axes-js) ("causal_frontier" frontier)))))

(def (causal-opt-stratum1-delta-json-payload
       (sess : opt-session) (rec : opt-step-record)
       include-frontier?: (include-frontier? : :boolean := #t)) => :string
  (let* ((spec    (opt-session-spec sess))
         (base-rep (opt-session-baseline-report sess))
         (rep     (opt-step-record-report rec))
         (inc-rep (opt-session-incumbent-report sess))
         (lsess   (opt-session-lineage-session sess))
         (unf-b   (let ((u (.@ spec logical-unfused-bytes)))
                    (if (and (integer? u) (> u 0)) u (OperatorEvalReport-memory-bytes base-rep))))
         (inc-b   (max 1 (OperatorEvalReport-memory-bytes inc-rep)))
         (inc-bw  (exact->inexact (OperatorEvalReport-achieved-gb-s inc-rep)))
         (inc-us  (exact->inexact (OperatorEvalReport-latency-us inc-rep)))
         (inc-tl  (flmax inc-us (exact->inexact (OperatorEvalReport-tail-latency-us inc-rep))))
         (pk-bw   (exact->inexact (.@ spec peak-bandwidth-gb-s)))
         (flops   (.@ spec workload-flops))
         (h-min   (.@ spec entropy-floor-bytes))
         (frontier (if include-frontier? (map %cf-move->json-obj (causal-optimizer-action-frontier sess)) '())))
    (json->string
      (hash ("stratum" 1) ("iteration" (opt-step-record-iteration rec))
            ("outcome" (if (opt-step-record-promoted? rec) "PROMOTED" "REJECTED"))
            ("lat_us" (OperatorEvalReport-latency-us rep))
            ("tail_us" (OperatorEvalReport-tail-latency-us rep))
            ("active_incumbent_id" (opt-session-incumbent-node-id sess))
            ("active_incumbent_lat_us" inc-us)
            ("active_incumbent_tail_us" inc-tl)
            ("ceiling_regime" (symbol->string (classify-operator-ceiling-regime spec inc-rep)))
            ("roofline_tier" (symbol->string (.call spec physical-channel-tier flops inc-b inc-bw)))
            ("hier_roofline_pct" (.call spec hierarchical-channel-pct flops inc-b inc-us inc-bw))
            ("shannon_gain" (.call spec shannon-compression-gain unf-b inc-b))
            ("shannon_super_roofline_mult" (.call spec shannon-super-roofline-multiplier unf-b inc-b inc-bw pk-bw))
            ("shannon_channel_eff_pct" (.call spec shannon-channel-efficiency-pct h-min inc-b))
            ("tail_jitter_ratio" (.call spec tail-jitter-ratio inc-us inc-tl))
            ("tail_stability_pct" (.call spec tail-stability-pct inc-us inc-tl))
            ("max_abs_err_budget" (.@ spec max-abs-err-budget))
            ("max_tail_jitter_ratio" (.@ spec max-tail-jitter-ratio))
            ("binding_bound_id"
             (let ((reg (classify-operator-ceiling-regime spec inc-rep)))
               (case reg
                 ((rate-distortion-violation dram-wall-shannon-headroom) "shannon-channel")
                 ((tail-jitter-violation tail-stability-headroom) "tail-stability")
                 ((theoretical-ceiling-saturated) "none")
                 (else "roofline"))))
            ("retracted_incumbents" (causal-opt-retracted-incumbents sess))
            ("dred_retracted_taboos" (causal-opt-retracted-taboos sess))
            ("lineage_immortal_bans" (if (causal-lineage-session? lsess) (hash-length (causal-lineage-session-immortal-bans lsess)) 0))
            ("new_taboos" (map (lambda (kv) (causal-opt-taboo-key (car kv) (cdr kv))) (opt-step-record-tabooed-pairs rec)))
            ("causal_frontier" frontier)))))

(def (build-optimizer-llm-prompt (sess : opt-session) (domain-header : :string := "general optimization target")) => :string
  (causal-opt-stratum0-json-payload sess domain-header ""))

;; -------------------------------------------------------------------------
;; 3. Dynamic Closed-Set Causal-Frontier JSON Schema Projection (Byte-DFA)
;; -------------------------------------------------------------------------

(def (causal-frontier-lookup-move (frontier : :list) (move-id : :string))
  (let lp ((xs frontier))
    (cond ((null? xs) #f)
          ((string=? (causal-frontier-move-move-id (car xs)) move-id) (car xs))
          (else (lp (cdr xs))))))

(def (build-causal-frontier-json-schema
       (sess : opt-session)
       max-frontier-moves: (max-moves : :fixnum := +causal-frontier-default-max-moves+))
  (let ((frontier (causal-optimizer-action-frontier sess max-moves: max-moves)))
    (if (null? frontier) #f
      (hash ("type" "json_schema")
            ("json_schema"
             (hash ("name" "causal_frontier_optimizer_proposal") ("strict" #t)
                   ("schema"
                    (hash ("type" "object") ("required" '("action" "hypothesis")) ("additionalProperties" #f)
                          ("properties"
                           (hash ("action" (hash ("type" "string") ("enum" (map causal-frontier-move-move-id frontier))))
                                 ("hypothesis" (hash ("type" "string") ("pattern" +causal-hypothesis-ascii-pattern+)))))))))))))

(def (build-optimizer-json-schema axes)
  (let ((props (make-hash-table)))
    (for-each (lambda (ax)
                (hash-put! props (symbol->string (OperatorFactorAxis-name ax))
                           (hash ("enum" (map %cf-axis-val->json (OperatorFactorAxis-domain ax))))))
              axes)
    (hash ("type" "json_schema")
          ("json_schema"
           (hash ("name" "optimizer_proposal") ("strict" #f)
                 ("schema"
                  (hash ("type" "object") ("required" '("factor_overrides" "hypothesis")) ("additionalProperties" #f)
                        ("properties"
                         (hash ("factor_overrides" (hash ("type" "object") ("additionalProperties" #f) ("properties" props)))
                               ("hypothesis" (hash ("type" "string"))))))))))))

(def (causal-frontier-sealed?) => :boolean
  (if (and (fx= +causal-frontier-default-max-moves+ 12)
           (fx> (string-length +causal-hypothesis-ascii-pattern+) 0))
    #t #f))
