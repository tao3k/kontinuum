;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; General Reasoning-Driven Closed-Loop Optimization Superclass &
;;; POO Domain Specializations (`reasoning/evolution/features/optimizer/objects.ss`).
;;; General layer: `OptimizerProposerBase.` -> `HumanUserOptimizer.` /
;;; `FactorGuidedOptimizer.` / `OpenAiAgentOptimizer.` with monotone non-regression,
;;; ceteris-paribus + rate-distortion causal taboo isolation, and factor attribution.
;;; POO domain extension: `KernelOptimizationMixin.` mixed into Kernel proposers.
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix .slot? .ref object? force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        :tao3k/kontinuum/std/testing/operator-bench
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-transport-http-post
                 host-http-client-response-status
                 host-http-client-response-content)
        "types.ss"
        "pareto-frontier.ss"
        "causal-context.ss"
        "causal-frontier.ss"
        "halt-target-envelope.ss")

(export
  (import: "types.ss")
  (import: "pareto-frontier.ss")
  (import: "causal-context.ss")
  (import: "causal-frontier.ss")
  ;; CLOS-MOP General Optimization Protocol (open for cross-module POO extensions)
  optimizer-propose-next         optimizer-propose-next$clos-generic
  optimizer-propose-batch        optimizer-propose-batch$clos-generic
  optimizer-build-prompt         optimizer-build-prompt$clos-generic
  optimizer-stratum0-constraints optimizer-stratum0-constraints$clos-generic
  optimizer-render-stratum0-context optimizer-render-stratum0-context$clos-generic
  optimizer-render-stratum1-delta   optimizer-render-stratum1-delta$clos-generic
  current-optimizer-delta-include-frontier?
  optimizer-build-messages       optimizer-build-messages$clos-generic
  optimizer-format-feedback      optimizer-format-feedback$clos-generic
  ;; General Optimizer Prototypes (Superclass Hierarchy)
  OptimizerProposerBase.
  HumanUserOptimizer.
  FactorGuidedOptimizer.
  OpenAiAgentOptimizer.
  make-human-user-optimizer
  make-openai-agent-optimizer
  ;; POO Subclass Specialization: High-Performance Kernel / Operator Optimization
  KernelOptimizationMixin.
  KernelHumanUserOptimizer.
  KernelFactorGuidedOptimizer.
  KernelOpenAiAgentOptimizer.
  make-kernel-human-optimizer
  make-kernel-openai-optimizer
  ;; Strict fail-closed JSON proposal parser (prompt & schema builders re-exported via `causal-context.ss`)
  parse-llm-opt-proposal
  ;; Closed-loop monotone non-regression session engine
  create-opt-session
  opt-session-taboo?
  opt-session-attributions
  opt-resolve-batch-configs
  opt-commit-evaluated-step!
  opt-commit-batch!
  opt-step!
  opt-run-loop!
  opt-session-summary
  format-opt-session-report
  ;; Facade & Yuanxu feature refiner
  OptimizerEngine.
  EnableOptimizer
  optimizer-sealed?
  optimizer-fault-count
  reset-optimizer-fault-count!)

;; -------------------------------------------------------------------------
;; 1. Fault Accounting & Canonical Keys
;; -------------------------------------------------------------------------

(def *optimizer-fault-count* (make-atomic-fxbox 0))
(def (optimizer-fault-count) => :fixnum
  (atomic-fxbox-ref *optimizer-fault-count* (memory-order acquire)))
(def (reset-optimizer-fault-count!) => :void
  (atomic-fxbox-set! *optimizer-fault-count* 0 (memory-order release))
  (void))

(def %opt-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%sexpr->str x)
  (call-with-output-string (lambda (p) (write x p))))

(def (%taboo-key axis-sym val)
  (string-append (symbol->string axis-sym) "=" (%sexpr->str val)))

(def (%fmt-dec x)
  (if (not (and (real? x) (finite? x)))
    "NaN"
    (let* ((v (exact->inexact x))
           (s (inexact->exact (round (fl* v 100.0))))
           (neg? (< s 0))
           (a (abs s))
           (w (quotient a 100))
           (f (remainder a 100)))
      (string-append (if neg? "-" "")
                     (number->string w) "."
                     (if (< f 10) "0" "")
                     (number->string f)))))

;; -------------------------------------------------------------------------
;; 2. General Closed-Loop Monotone Non-Regression Session Engine
;; -------------------------------------------------------------------------

(def (create-opt-session spec baseline-samples: (baseline-samples : :fixnum := 3))
  (let* ((axes     (.@ spec factor-axes))
         (base-cfg (operator-config-merge axes (.@ spec baseline-config) '()))
         (base-rep (opt-calibrate-baseline-report spec samples: baseline-samples))
         (tried-ht (make-hash-table))
         (taboo-ht (make-hash-table)))
    (hash-put! tried-ht (%sexpr->str base-cfg) #t)
    (let-values (((idx dred inc0-id lsess) (causal-opt-init! spec base-cfg base-rep)))
      (opt-session
        spec base-rep base-rep base-cfg
        '() (list base-rep) tried-ht taboo-ht 0 0 0
        idx dred inc0-id lsess #f '()))))

(def (opt-session-taboo? (sess : opt-session) axis-sym val) => :boolean
  (if (opt-session-dred-receipt sess)
    (causal-opt-axis-taboo? sess axis-sym val)
    (if (hash-key? (opt-session-taboo-ht sess) (%taboo-key axis-sym val)) #t #f)))

(def (opt-session-attributions (sess : opt-session))
  (diagnose-operator-factors
    (opt-session-spec sess)
    (opt-session-incumbent-report sess)
    (opt-session-eval-reports-rev sess)))

(def (%diff-changed-pairs prev-cfg next-cfg)
  (let lp ((xs next-cfg) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((k  (caar xs))
             (v  (cdar xs))
             (pv (operator-config-ref prev-cfg k #f)))
        (if (equal? pv v)
          (lp (cdr xs) acc)
          (lp (cdr xs) (cons (cons k v) acc)))))))

(def (opt-commit-evaluated-step! (sess : opt-session)
                                 (prop : opt-proposal)
                                 (cand-cfg : :list)
                                 (cand-rep : OperatorEvalReport))
  (let* ((spec     (opt-session-spec sess))
         (base-rep (opt-session-baseline-report sess))
         (inc-rep  (opt-session-incumbent-report sess))
         (inc-cfg  (opt-session-incumbent-config sess))
         (iter     (fx+ (opt-session-iteration sess) 1))
         (pid      (opt-proposal-proposer-id prop))
         (hyp      (opt-proposal-hypothesis prop))
         (raw      (opt-proposal-raw-response prop))
         (changed  (%diff-changed-pairs inc-cfg cand-cfg))
         (ver      (check-operator-non-regression spec base-rep inc-rep cand-rep))
         (max-tjr  (and (.slot? spec 'max-tail-jitter-ratio) (.@ spec max-tail-jitter-ratio)))
         (prom?    (let-values (((p? _pm) (pareto-dominates-report? cand-rep inc-rep ver
                                            max-tail-jitter-ratio: max-tjr))) p?))
         (new-taboo '())
         (taboo-rsn 'none))
    (set! (opt-session-iteration sess) iter)
    (hash-put! (opt-session-tried-configs-ht sess) (%sexpr->str cand-cfg) #t)
    (set! (opt-session-eval-reports-rev sess)
          (cons cand-rep (opt-session-eval-reports-rev sess)))
    (cond
      (prom?
       (set! (opt-session-incumbent-report sess) cand-rep)
       (set! (opt-session-incumbent-config sess) cand-cfg)
       (set! (opt-session-promotions sess)
             (fx+ (opt-session-promotions sess) 1))
       ;; Sync fallback table with Stratified DReD retraction: clear performance
       ;; taboos on promotion while retaining constraint-epoch RD violations (Lean Thm 31).
       (let ((tht (opt-session-taboo-ht sess)))
         (for-each (lambda (kv)
                     (unless (eq? (cdr kv) 'rate-distortion-violation)
                       (hash-remove! tht (car kv))))
                   (hash->list tht))))
      (else
       (set! (opt-session-rejections sess)
             (fx+ (opt-session-rejections sess) 1))
       ;; Ceteris-paribus causal taboo: when a single-factor change fails hard gates
       ;; or regresses > 5% vs incumbent, permanently refute that (axis . val) in TemporalCausality.
       (when (and (pair? changed)
                  (or (not (OperatorEvalReport-compile-ok? cand-rep))
                      (not (OperatorEvalReport-audit-ok? cand-rep))
                      (not (OperatorEvalReport-parity-ok? cand-rep))
                      (fl< (OperatorNonRegressionVerdict-speedup-vs-incumbent ver) 0.95)))
         (let* ((reason (if (pair? (OperatorNonRegressionVerdict-failed-gates ver))
                          (car (OperatorNonRegressionVerdict-failed-gates ver))
                          'incumbent-regression))
                (rd-pair (and (not (OperatorEvalReport-parity-ok? cand-rep))
                              (.slot? spec 'coding-axis-name)
                              (assq (.ref spec 'coding-axis-name) changed)))
                (tp      (cond ((fx= (length changed) 1) (car changed))
                               (rd-pair rd-pair)
                               (else #f)))
                (trsn    (if rd-pair 'rate-distortion-violation reason)))
           (when tp
             (hash-put! (opt-session-taboo-ht sess) (%taboo-key (car tp) (cdr tp)) trsn)
             (set! new-taboo (list tp))
             (set! taboo-rsn trsn))))))
    (let-values (((next-idx next-dred next-inc-id)
                  (causal-opt-record-step!
                    (opt-session-causal-index sess)
                    (opt-session-lineage-session sess)
                    spec iter (opt-session-incumbent-node-id sess)
                    cand-cfg cand-rep prom? new-taboo taboo-rsn)))
      (set! (opt-session-causal-index sess) next-idx)
      (set! (opt-session-dred-receipt sess) next-dred)
      (set! (opt-session-incumbent-node-id sess) next-inc-id))
    (let* ((attrs (opt-session-attributions sess))
           (rec   (make-opt-step-record
                    iter pid cand-cfg cand-rep ver attrs prom? new-taboo hyp raw)))
      (set! (opt-session-history-rev sess)
            (cons rec (opt-session-history-rev sess)))
      rec)))

(def (opt-step! (sess : opt-session) (prop : opt-proposal))
  (let* ((spec     (opt-session-spec sess))
         (axes     (.@ spec factor-axes))
         (base-rep (opt-session-baseline-report sess))
         (inc-rep  (opt-session-incumbent-report sess))
         (inc-cfg  (opt-session-incumbent-config sess))
         (pid      (opt-proposal-proposer-id prop))
         (ovs      (opt-proposal-factor-overrides prop))
         (hyp      (opt-proposal-hypothesis prop))
         (raw      (opt-proposal-raw-response prop)))
    (if (or (not (opt-proposal-valid-proposal? prop))
            (not (operator-config-valid? axes ovs)))
      (let* ((iter    (fx+ (opt-session-iteration sess) 1))
             (bad-rep (make-operator-eval-report
                        (.@ spec operator-name) (.@ spec backend) inc-cfg
                        compile-ok?: #f audit-ok?: #f parity-ok?: #f
                        latency-us: 0.0
                        diagnostics: "invalid-or-out-of-domain-proposal"))
             (ver     (check-operator-non-regression spec base-rep inc-rep bad-rep))
             (attrs   (opt-session-attributions sess))
             (rec     (make-opt-step-record
                        iter pid inc-cfg bad-rep ver attrs #f '() hyp raw)))
        (set! (opt-session-iteration sess) iter)
        (set! (opt-session-rejections sess)
              (fx+ (opt-session-rejections sess) 1))
        (set! (opt-session-history-rev sess)
              (cons rec (opt-session-history-rev sess)))
        rec)
      (let* ((cand-cfg (operator-config-merge axes inc-cfg ovs))
             (cand-rep (evaluate-operator-candidate spec cand-cfg)))
        (opt-commit-evaluated-step! sess prop cand-cfg cand-rep)))))

;; -------------------------------------------------------------------------
;; 3. Strict Fail-Closed JSON Proposal Parser
;;    (Stratum-0/1 multi-turn context compiler & Causal-Frontier JSON Schema
;;     projection live in `causal-context.ss` and are re-exported above.)
;; -------------------------------------------------------------------------

(def (%extract-json-object-substring (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0) (best #f))
      (if (fx>= i n)
        best
        (if (char=? (string-ref s i) #\{)
          (let scan ((j (fx+ i 1)) (depth 1) (in-str? #f) (esc? #f))
            (cond
              ((fx>= j n) best)
              (in-str?
               (let ((ch (string-ref s j)))
                 (cond (esc? (scan (fx+ j 1) depth #t #f))
                       ((char=? ch #\\) (scan (fx+ j 1) depth #t #t))
                       ((char=? ch #\") (scan (fx+ j 1) depth #f #f))
                       (else (scan (fx+ j 1) depth #t #f)))))
              ((char=? (string-ref s j) #\") (scan (fx+ j 1) depth #t #f))
              ((char=? (string-ref s j) #\{) (scan (fx+ j 1) (fx+ depth 1) #f #f))
              ((char=? (string-ref s j) #\})
               (let ((nd (fx- depth 1)))
                 (if (fx= nd 0)
                   (let* ((cand (substring s i (fx+ j 1)))
                          (next-best (if (or (not best)
                                             (string-contains cand "\"action\"")
                                             (string-contains cand "move_id")
                                             (string-contains cand "factor_overrides"))
                                       cand best)))
                     (lp (fx+ j 1) next-best))
                   (scan (fx+ j 1) nd #f #f))))
              (else (scan (fx+ j 1) depth #f #f))))
          (lp (fx+ i 1) best))))))

(def (%coerce-json-val-to-domain raw-val domain)
  (let lp ((ds domain))
    (if (null? ds)
      (values #f #f)
      (let ((d (car ds)))
        (cond
          ((equal? raw-val d) (values #t d))
          ((and (symbol? d) (string? raw-val)
                (string=? (string-downcase raw-val) (string-downcase (symbol->string d))))
           (values #t d))
          ((and (fixnum? d) (integer? raw-val) (= raw-val d))
           (values #t d))
          ((and (fixnum? d) (string? raw-val)
                (let ((num (string->number raw-val))) (and (integer? num) (= num d))))
           (values #t d))
          ((and (boolean? d) (string? raw-val)
                (or (and d (or (string=? raw-val "true") (string=? raw-val "#t")))
                    (and (not d) (or (string=? raw-val "false") (string=? raw-val "#f")))))
           (values #t d))
          (else (lp (cdr ds))))))))

(def (parse-llm-opt-proposal axes (raw-text : :string)
                             (proposer-id : :symbol := 'openai-llm-optimizer)
                             frontier: (frontier '()))
  (let ((js (%extract-json-object-substring (if (string? raw-text) raw-text ""))))
    (if (not js)
      (make-opt-proposal proposer-id '() "parse-error: no JSON object found" raw-text #f)
      (with-catch
        (lambda (ex)
          (atomic-fxbox-fetch-add! *optimizer-fault-count* 1 (memory-order relaxed))
          (make-opt-proposal proposer-id '()
            (call-with-output-string (lambda (p) (display "json-parse-error: " p) (display ex p)))
            raw-text #f))
        (lambda ()
          (let* ((obj (string->json js %opt-json-opts))
                 (mid (and (hash-table? obj)
                           (or (hash-get obj "action") (hash-get obj "move_id"))))
                 (fov (and (hash-table? obj) (hash-get obj "factor_overrides")))
                 (hyp (let ((h (and (hash-table? obj) (hash-get obj "hypothesis"))))
                        (if (string? h) h "llm-proposed-override"))))
            (cond
              ((and (string? mid) (pair? frontier))
               (let ((mv (causal-frontier-lookup-move frontier mid)))
                 (if mv
                   (make-opt-proposal proposer-id (causal-frontier-move-overrides mv) hyp raw-text #t)
                   (make-opt-proposal proposer-id '()
                     (string-append "unknown-or-exhausted move_id: " mid) raw-text #f))))
              ((not (hash-table? fov))
               (make-opt-proposal proposer-id '() "missing move_id or factor_overrides object" raw-text #f))
              (else
               (let lp ((pairs (hash->list fov)) (acc '()) (ok? #t))
                 (if (or (null? pairs) (not ok?))
                   (if (and ok? (pair? acc))
                     (make-opt-proposal proposer-id (reverse acc) hyp raw-text #t)
                     (make-opt-proposal proposer-id '()
                       "out-of-domain or empty factor_overrides" raw-text #f))
                   (let* ((kstr (car (car pairs)))
                          (rval (cdr (car pairs)))
                          (ksym (if (string? kstr) (string->symbol kstr) kstr))
                          (ax   (let find ((xs axes))
                                  (cond ((null? xs) #f)
                                        ((eq? (OperatorFactorAxis-name (car xs)) ksym) (car xs))
                                        (else (find (cdr xs)))))))
                     (if (not ax)
                       (lp '() '() #f)
                       (let-values (((matched? coerced)
                                     (%coerce-json-val-to-domain rval (OperatorFactorAxis-domain ax))))
                         (if matched?
                           (lp (cdr pairs) (cons (cons ksym coerced) acc) #t)
                           (lp '() '() #f)))))))))))))))

;; -------------------------------------------------------------------------
;; 4. CLOS-MOP General Optimizer Superclass Hierarchy
;; -------------------------------------------------------------------------

(.defgeneric optimizer-propose-next (proposer session))
(.defgeneric optimizer-propose-batch (proposer session max-candidates))
(.defgeneric optimizer-build-prompt (proposer session))
(.defgeneric optimizer-stratum0-constraints (proposer session))
(.defgeneric optimizer-render-stratum0-context (proposer session))
(.defgeneric optimizer-render-stratum1-delta (proposer session step-record))
(.defgeneric optimizer-build-messages (proposer session))
(.defgeneric optimizer-format-feedback (proposer session step-record))

(.def (OptimizerProposerBase. @ [])
  proposer-id: 'base-optimizer
  domain-label: "General Closed-Loop Optimization under Non-Regression Guard"
  system-prompt: "You are an autonomous systems optimizer. Reply strictly with one compact JSON object.")

(.defmethod (optimizer-propose-batch (p (prototype OptimizerProposerBase.)) session max-candidates)
  (if (fx<= max-candidates 0)
    '()
    (let ((one (optimizer-propose-next p session)))
      (if one (list one) '()))))

(.defmethod (optimizer-build-prompt (p (prototype OptimizerProposerBase.)) session)
  (optimizer-render-stratum0-context p session))

(.defmethod (optimizer-stratum0-constraints (p (prototype OptimizerProposerBase.)) _session)
  "")

;; Default pure Layer-6 structured JSON Stratum-0 & Stratum-1 renderers.
;; `Runtime.InferenceContext` (`IcsOrgGqlOptimizerContextMixin.`) specializes both
;; generics via CLOS-MOP to emit parser-verified Orgize AST + ISO GQL sections!
(.defmethod (optimizer-render-stratum0-context (p (prototype OptimizerProposerBase.)) session)
  (causal-opt-stratum0-json-payload
    session (.@ p domain-label) (optimizer-stratum0-constraints p session)))

(def current-optimizer-delta-include-frontier? (make-parameter #t))

(.defmethod (optimizer-render-stratum1-delta (p (prototype OptimizerProposerBase.)) session step-record)
  (causal-opt-stratum1-delta-json-payload session step-record
    include-frontier?: (and (current-optimizer-delta-include-frontier?) #t)))

;; Monotone append-only multi-turn message compiler (`lcp(M_t, M_{t+1}) = |M_t|`).
;; Intermediate batch steps omit superseded 12-move frontiers; only the trailing step includes it.
(.defmethod (optimizer-build-messages (p (prototype OptimizerProposerBase.)) session)
  (let ((s0 (or (and (string? (opt-session-stratum0-anchor-text session))
                     (opt-session-stratum0-anchor-text session))
                (let ((built (optimizer-render-stratum0-context p session)))
                  (set! (opt-session-stratum0-anchor-text session) built) built)))
        (seen-iters (make-hash-table-eqv))
        (min-iter   (causal-opt-last-constraint-rev-iter session)))
    (for-each (lambda (e) (hash-put! seen-iters (car e) #t)) (opt-session-turn-transcript-rev session))
    (let lp ((xs (let col ((rs (reverse (opt-session-history-rev session))) (acc '()))
                   (if (null? rs) (reverse acc)
                     (let ((it (opt-step-record-iteration (car rs))))
                       (col (cdr rs) (if (or (fx<= it min-iter) (hash-key? seen-iters it)) acc (cons (car rs) acc))))))))
      (when (pair? xs)
        (let* ((rec (car xs)) (it (opt-step-record-iteration rec)) (last? (null? (cdr xs)))
               (syn-prop (make-opt-proposal (opt-step-record-proposer-id rec) (opt-step-record-config-alist rec)
                           (opt-step-record-hypothesis rec) (opt-step-record-raw-response rec) #t))
               (asst  (extract-canonical-assistant-turn (opt-step-record-raw-response rec) syn-prop))
               (delta (parameterize ((current-optimizer-delta-include-frontier? last?))
                        (optimizer-render-stratum1-delta p session rec))))
          (hash-put! seen-iters it #t)
          (set! (opt-session-turn-transcript-rev session)
                (cons (list it asst delta) (opt-session-turn-transcript-rev session)))
          (lp (cdr xs)))))
    (let lp ((ts (reverse (opt-session-turn-transcript-rev session)))
             (acc (list (hash ("role" "user")   ("content" s0))
                        (hash ("role" "system") ("content" (.@ p system-prompt))))))
      (if (null? ts)
        (reverse acc)
        (let* ((entry (car ts))
               (asst  (cadr entry))
               (usr   (caddr entry)))
          (lp (cdr ts)
              (cons (hash ("role" "user") ("content" usr))
                    (cons (hash ("role" "assistant") ("content" asst))
                          acc))))))))

(.defmethod (optimizer-format-feedback (p (prototype OptimizerProposerBase.)) session step-record)
  (let ((spec (opt-session-spec session))
        (base (opt-session-baseline-report session))
        (inc  (opt-session-incumbent-report session)))
    (format-operator-diagnostic-report
      spec base inc
      (opt-step-record-verdict step-record)
      (opt-step-record-attributions step-record))))

;; 4a. General Human / Interactive User Optimizer
(.def (HumanUserOptimizer. @ [OptimizerProposerBase.])
  proposer-id: 'human-user-optimizer
  callback-fn: #f
  scripted-queue-box: #f)

(def (make-human-user-optimizer callback-fn: (cb #f)
                                scripted-overrides: (ovs '()))
  (.mix (.o callback-fn: cb
            scripted-queue-box: (make-atomic-box ovs))
        HumanUserOptimizer.))

(.defmethod (optimizer-propose-next (p (prototype HumanUserOptimizer.)) session)
  (let ((cb  (.@ p callback-fn))
        (qb  (.@ p scripted-queue-box))
        (pid (.@ p proposer-id)))
    (cond
      ((procedure? cb)
       (let* ((spec  (opt-session-spec session))
              (base  (opt-session-baseline-report session))
              (inc   (opt-session-incumbent-report session))
              (attrs (opt-session-attributions session))
              (diag  (format-operator-diagnostic-report
                       spec base inc
                       (check-operator-non-regression spec base base inc)
                       attrs))
              (ovs   (cb session diag)))
         (if (and (list? ovs) (pair? ovs))
           (make-opt-proposal pid ovs "human-user-override" (%sexpr->str ovs) #t)
           #f)))
      ((and qb (pair? (atomic-box-ref qb (memory-order acquire))))
       (let* ((cur (atomic-box-ref qb (memory-order acquire)))
              (nxt (car cur)))
         (atomic-box-set! qb (cdr cur) (memory-order release))
         (make-opt-proposal pid nxt "human-scripted-override" (%sexpr->str nxt) #t)))
      (else #f))))

;; 4b. General Deterministic Factor-Guided Ablation Optimizer
(.def (FactorGuidedOptimizer. @ [OptimizerProposerBase.])
  proposer-id: 'factor-guided-optimizer)

(.defmethod (optimizer-propose-batch (p (prototype FactorGuidedOptimizer.)) session max-candidates)
  (let* ((spec     (opt-session-spec session))
         (axes     (.@ spec factor-axes))
         (inc-cfg  (opt-session-incumbent-config session))
         (tried-ht (opt-session-tried-configs-ht session))
         (attrs    (opt-session-attributions session))
         (pid      (.@ p proposer-id))
         (limit    (fxmax 0 max-candidates)))
    (let lp-a ((as attrs) (acc '()) (cnt 0))
      (if (or (null? as) (fx>= cnt limit))
        (reverse acc)
        (let* ((at  (car as))
               (nm  (OperatorFactorAttribution-factor-name at))
               (ax  (let f ((xs axes))
                      (cond ((null? xs) #f)
                            ((eq? (OperatorFactorAxis-name (car xs)) nm) (car xs))
                            (else (f (cdr xs))))))
               (dom (if ax (OperatorFactorAxis-domain ax) '()))
               (cur (operator-config-ref inc-cfg nm #f)))
          (let lp-v ((vs dom) (a acc) (c cnt))
            (if (or (null? vs) (fx>= c limit))
              (lp-a (cdr as) a c)
              (let ((v (car vs)))
                (if (or (equal? v cur)
                        (opt-session-taboo? session nm v))
                  (lp-v (cdr vs) a c)
                  (let ((cand-cfg (operator-config-merge axes inc-cfg (list (cons nm v)))))
                    (if (hash-key? tried-ht (%sexpr->str cand-cfg))
                      (lp-v (cdr vs) a c)
                      (let ((prop (make-opt-proposal
                                    pid
                                    (list (cons nm v))
                                    (string-append "ablate highest-headroom factor " (symbol->string nm)
                                                   " -> " (%sexpr->str v))
                                    "" #t)))
                        (lp-v (cdr vs) (cons prop a) (fx+ c 1))))))))))))))

(.defmethod (optimizer-propose-next (p (prototype FactorGuidedOptimizer.)) session)
  (let ((xs (optimizer-propose-batch p session 1)))
    (if (pair? xs) (car xs) #f)))

;; 4c. General OpenAI-Compatible LLM Agent Optimizer
(.def (OpenAiAgentOptimizer. @ [OptimizerProposerBase.])
  proposer-id: 'openai-llm-optimizer
  base-url: "http://127.0.0.1:18440"
  model: "gemma-4-26b-a4b"
  max-tokens: 384
  temperature: 0.0
  enable-thinking?: #f
  use-json-schema?: #f
  system-prompt:
    "You are an autonomous systems optimizer operating under a strict non-regression verification harness. Ground every proposal in measured metrics, factor headroom, and tabooed regressions. Reply strictly with one compact JSON object and zero extra text.")

(def (make-openai-agent-optimizer base-url: (url "http://127.0.0.1:18440")
                                  model: (mdl "gemma-4-26b-a4b")
                                  max-tokens: (mtok 384)
                                  temperature: (temp 0.0)
                                  enable-thinking?: (think? #f)
                                  use-json-schema?: (jschema? #f))
  (.mix (.o base-url: url
            model: mdl
            max-tokens: mtok
            temperature: temp
            enable-thinking?: think?
            use-json-schema?: jschema?)
        OpenAiAgentOptimizer.))

(def (%extract-openai-assistant-text raw-body)
  (with-catch
    (lambda (_e) raw-body)
    (lambda ()
      (let* ((obj     (string->json raw-body %opt-json-opts))
             (choices (and (hash-table? obj) (hash-get obj "choices")))
             (first   (and (pair? choices) (car choices)))
             (msg     (and (hash-table? first) (hash-get first "message")))
             (content (and (hash-table? msg) (hash-get msg "content"))))
        (cond
          ((and (string? content) (fx> (string-length content) 0)) content)
          ((and (hash-table? msg) (string? (hash-get msg "reasoning_content")))
           (hash-get msg "reasoning_content"))
          (else raw-body))))))

(.defmethod (optimizer-propose-next (p (prototype OpenAiAgentOptimizer.)) session)
  (let* ((spec     (opt-session-spec session))
         (axes     (.@ spec factor-axes))
         (pid      (.@ p proposer-id))
         (use-sch? (and (.@ p use-json-schema?) #t))
         (rf       (if use-sch?
                     (build-causal-frontier-json-schema session)
                     (hash ("type" "json_object")))))
    ;; When Causal Action Frontier is exhausted under strict schema projection, stop cleanly.
    (if (and use-sch? (not rf))
      #f
      (let* ((msgs (optimizer-build-messages p session))
             (url  (string-append (.@ p base-url) "/v1/chat/completions"))
             (payload
               (json->string
                 (hash ("model" (.@ p model))
                       ("temperature" (.@ p temperature))
                       ("max_tokens" (.@ p max-tokens))
                       ("stream" #f)
                       ("enable_thinking" (and (.@ p enable-thinking?) #t))
                       ("response_format" rf)
                       ("messages" msgs))))
             (hdrs (list (cons "Content-Type" "application/json"))))
        (with-catch
          (lambda (ex)
            (atomic-fxbox-fetch-add! *optimizer-fault-count* 1 (memory-order relaxed))
            (make-opt-proposal pid '()
              (call-with-output-string (lambda (out) (display "http-error: " out) (display ex out)))
              "" #f))
          (lambda ()
            (let* ((resp   (host-transport-http-post url headers: hdrs body: (string->utf8 payload)))
                   (status (host-http-client-response-status resp))
                   (body   (utf8->string (host-http-client-response-content resp))))
              (if (not (and (fixnum? status) (fx>= status 200) (fx< status 300)))
                (make-opt-proposal pid '()
                  (string-append "http-status-" (number->string (if (fixnum? status) status 0)))
                  body #f)
                (let ((text (%extract-openai-assistant-text body)))
                  (parse-llm-opt-proposal axes text pid
                    frontier: (causal-optimizer-action-frontier session)))))))))))

;; -------------------------------------------------------------------------
;; 5. POO Subclass Specialization: High-Performance Kernel / Operator Optimization
;;    (Extends the general `Optimizer` superclass cleanly via `:clan/poo`!)
;; -------------------------------------------------------------------------

(.def (KernelOptimizationMixin. @ [])
  domain-label:
    "S-Tile-Lang High-Performance GPU/NPU Kernel Optimization (Roofline + Register Pressure + SFU + Pipe Overlap)"
  system-prompt:
    "You are an expert GPU/NPU compiler engineer optimizing S-Tile-Lang operators under live silicon and CST non-regression verification. Ground every move in roofline bandwidth, intermediate global-memory elimination (fusion), thread-private register caching, SFU transcendental lowering (exp vs exp2), and register-pressure regressions (e.g. vector width cliffs). Reply strictly with one JSON object.")

(.def (KernelHumanUserOptimizer. @ [KernelOptimizationMixin. HumanUserOptimizer.])
  proposer-id: 'kernel-human-optimizer)

(.def (KernelFactorGuidedOptimizer. @ [KernelOptimizationMixin. FactorGuidedOptimizer.])
  proposer-id: 'kernel-factor-guided-optimizer)

(.def (KernelOpenAiAgentOptimizer. @ [KernelOptimizationMixin. OpenAiAgentOptimizer.])
  proposer-id: 'kernel-openai-llm-optimizer)

(def (make-kernel-human-optimizer callback-fn: (cb #f)
                                  scripted-overrides: (ovs '()))
  (.mix (.o callback-fn: cb
            scripted-queue-box: (make-atomic-box ovs))
        KernelHumanUserOptimizer.))

(def (make-kernel-openai-optimizer base-url: (url "http://127.0.0.1:18440")
                                   model: (mdl "gemma-4-26b-a4b")
                                   max-tokens: (mtok 384)
                                   temperature: (temp 0.0)
                                   enable-thinking?: (think? #f)
                                   use-json-schema?: (jschema? #f))
  (.mix (.o base-url: url
            model: mdl
            max-tokens: mtok
            temperature: temp
            enable-thinking?: think?
            use-json-schema?: jschema?)
        KernelOpenAiAgentOptimizer.))

;; -------------------------------------------------------------------------
;; 6. Multi-Turn Optimization Loop & Summary
;; -------------------------------------------------------------------------

;; Pure dependency-inversion batch helpers (ZERO thread spawning / scheduling):
;; callers (Agent Core, Runtime.Concurrency Actor Core, or sequential harness)
;; resolve canonical configs, execute evaluation via their chosen concurrency
;; engine, and commit results deterministically in canonical order via
;; `opt-commit-batch!`.
(def (opt-resolve-batch-configs (sess : opt-session) (proposals : :list)) => :list
  (let* ((spec    (opt-session-spec sess))
         (axes    (.@ spec factor-axes))
         (inc-cfg (opt-session-incumbent-config sess)))
    (map (lambda (p)
           (let ((ovs (opt-proposal-factor-overrides p)))
             (cons p (if (and (opt-proposal-valid-proposal? p)
                              (operator-config-valid? axes ovs))
                       (operator-config-merge axes inc-cfg ovs)
                       #f))))
         proposals)))

(def (opt-commit-batch! (sess : opt-session) (evaluated-entries : :list))
  (let ((prom-before (opt-session-promotions sess))
        (rej-before  (opt-session-rejections sess)))
    (let lp ((xs evaluated-entries) (recs '()))
      (if (null? xs)
        (values (reverse recs)
                (fx- (opt-session-promotions sess) prom-before)
                (fx- (opt-session-rejections sess) rej-before))
        (let* ((entry (car xs))
               (prop  (car entry))
               (cfg   (cadr entry))
               (rep   (caddr entry))
               (rec   (if (and cfg (OperatorEvalReport? rep))
                        (opt-commit-evaluated-step! sess prop cfg rep)
                        (opt-step! sess prop))))
          (lp (cdr xs) (cons rec recs)))))))

(def (opt-run-loop! (sess : opt-session) proposer (max-iters : :fixnum := 6))
  (let lp ((i 0))
    (if (fx>= i max-iters)
      (reverse (opt-session-history-rev sess))
      (let ((prop (optimizer-propose-next proposer sess)))
        (if (not prop)
          (reverse (opt-session-history-rev sess))
          (begin
            (opt-step! sess prop)
            (lp (fx+ i 1))))))))

(def (opt-session-summary (sess : opt-session))
  (let* ((spec  (opt-session-spec sess))
         (base  (opt-session-baseline-report sess))
         (inc   (opt-session-incumbent-report sess))
         (ver   (check-operator-non-regression spec base base inc))
         (attrs (opt-session-attributions sess)))
    (list (cons 'target (.@ spec operator-name))
          (cons 'backend (.@ spec backend))
          (cons 'iterations (opt-session-iteration sess))
          (cons 'promotions (opt-session-promotions sess))
          (cons 'rejections (opt-session-rejections sess))
          (cons 'baseline-us (OperatorEvalReport-latency-us base))
          (cons 'champion-us (OperatorEvalReport-latency-us inc))
          (cons 'baseline-gb-s (OperatorEvalReport-achieved-gb-s base))
          (cons 'champion-gb-s (OperatorEvalReport-achieved-gb-s inc))
          (cons 'speedup (OperatorNonRegressionVerdict-speedup-vs-baseline ver))
          (cons 'fast-one? (OperatorNonRegressionVerdict-fast-one? ver))
          (cons 'fast-twenty? (OperatorNonRegressionVerdict-fast-twenty? ver))
          (cons 'fast-fifty? (OperatorNonRegressionVerdict-fast-fifty? ver))
          (cons 'champion-config (opt-session-incumbent-config sess))
          (cons 'taboo-count (hash-length (opt-session-taboo-ht sess)))
          (cons 'taboos (hash->list (opt-session-taboo-ht sess)))
          (cons 'causal-lineage (causal-opt-lineage-telemetry sess))
          (cons 'bottleneck-regime (OperatorNonRegressionVerdict-bottleneck-regime ver))
          (cons 'attributions attrs))))

(def (format-opt-session-report (sess : opt-session)) => :string
  (let* ((spec  (opt-session-spec sess))
         (base  (opt-session-baseline-report sess))
         (inc   (opt-session-incumbent-report sess))
         (ver   (check-operator-non-regression spec base base inc))
         (attrs (opt-session-attributions sess)))
    (string-append
      (format-operator-diagnostic-report spec base inc ver attrs)
      "Summary: iters=" (number->string (opt-session-iteration sess))
      " promotions=" (number->string (opt-session-promotions sess))
      " rejections=" (number->string (opt-session-rejections sess))
      " taboos=" (number->string (hash-length (opt-session-taboo-ht sess)))
      " champion=" (%sexpr->str (opt-session-incumbent-config sess)) "\n")))

;; -------------------------------------------------------------------------
;; 7. Sealed Facade & Yuanxu Feature Refiner
;; -------------------------------------------------------------------------

(def OptimizerEngine.
  (force-object
    (.o create-session:       create-opt-session
        step!:                opt-step!
        run-loop!:            opt-run-loop!
        session-summary:      opt-session-summary
        format-report:        format-opt-session-report
        build-llm-prompt:     build-optimizer-llm-prompt
        parse-llm-proposal:   parse-llm-opt-proposal
        human-optimizer:      HumanUserOptimizer.
        heuristic-optimizer:  FactorGuidedOptimizer.
        openai-optimizer:     OpenAiAgentOptimizer.
        kernel-human:         KernelHumanUserOptimizer.
        kernel-heuristic:     KernelFactorGuidedOptimizer.
        kernel-openai:        KernelOpenAiAgentOptimizer.
        fault-count:          optimizer-fault-count)))

(def (EnableOptimizer scope)
  (.mix scope
        (.o optimizer-engine:     OptimizerEngine.
            create-opt-session:   create-opt-session
            opt-step!:            opt-step!
            opt-run-loop!:        opt-run-loop!
            opt-session-summary:  opt-session-summary)))

(for-each force-object
          (list OptimizerProposerBase.
                HumanUserOptimizer.
                FactorGuidedOptimizer.
                OpenAiAgentOptimizer.
                KernelOptimizationMixin.
                KernelHumanUserOptimizer.
                KernelFactorGuidedOptimizer.
                KernelOpenAiAgentOptimizer.))

(def (optimizer-sealed?) => :boolean
  (if (and (object? OptimizerEngine.)
           (object? HumanUserOptimizer.)
           (object? FactorGuidedOptimizer.)
           (object? OpenAiAgentOptimizer.)
           (object? KernelOpenAiAgentOptimizer.))
    #t
    #f))
