;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Pipelines` Open CLOS-MOP Stage Composition, 2-Arg
;;; Regime Dispatch, SRFI-226 Zero-Capture Short-Circuit & Hygienic Stage Macros
;;; (`std/pipelines/stages.ss`).
;;;
;;; Formal Feature Names:
;;;   - 'composable-serving-stage-pipeline-domain
;;;   - 'delimited-short-circuit-stage-runner
;;; Formal Implementation Names:
;;;   - 'clos-lifecycle-multidispatch-stage-composer
;;;   - 'srfi226-prompt-escape-and-telemetry-capability-runner
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports.
;;;   - Open POO stage prototype hierarchy (`PipelineStageBase.`,
;;;     `GuardStageMixin.`, `ShortCircuitStageMixin.`, `ObservabilityStageMixin.`)
;;;     participating directly in `Std.Contracts` `contract-and`, `policy-append`,
;;;     and `epistemic-lifecycle` CLOS method combinations.
;;;   - Open 2-argument CLOS multi-dispatch `(stage-dispatch stage regime ctx)`
;;;     over `(PipelineStageBase., ServingRegimeBase.)`.
;;;   - SRFI-226 `with-epistemic-escape` enables zero-capture short-circuiting
;;;     (L0 cache hit, forced-span saturation, or fail-closed guard rejection)
;;;     while emitting per-stage counts via `Std.Telemetry`'s capability effect.

(import :std/interface
        (only-in :clan/poo/object .def .@ .call object? force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/ops/fusion-syntax
        :tao3k/kontinuum/std/telemetry/objects
        "types.ss")

(export
  ;; Sealed domain LUT predicates
  pipeline-outcome-status-known?
  pipeline-stage-clause-known?
  pipeline-stage-element?
  std-pipelines-stages-sealed?

  ;; Open CLOS-MOP Stage Generics (+ `$clos-generic` for cross-module extension)
  pipeline-stage-names       pipeline-stage-names$clos-generic
  pipeline-stage-admissible? pipeline-stage-admissible?$clos-generic
  stage-dispatch             stage-dispatch$clos-generic

  ;; Extensible POO Stage Prototypes
  PipelineStageBase.
  GuardStageMixin.
  ShortCircuitStageMixin.
  ObservabilityStageMixin.

  ;; Sealed Typed Adapter Struct Implementing `PipelineStageIface`
  (struct-out typed-pipeline-stage)
  make-typed-pipeline-stage

  ;; SRFI-226 Zero-Capture Pipeline Runner + Hygienic Macros
  run-pipeline-stages
  define-pipeline-stage
  define-composed-pipeline)

(declare (block) (standard-bindings) (extended-bindings))

;; Load-time immutable O(1) `eq?` LUTs for pipeline statuses and stage grammar clauses.
(def +pipeline-outcome-status-set+
  (let ((t (make-hash-table-eq)))
    (hash-put! t 'completed #t)
    (hash-put! t 'short-circuited #t)
    (hash-put! t 'rejected #t)
    t))

(def +pipeline-stage-clause-set+
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (k) (hash-put! t k #t))
              '(feature: implementation: stage-name: guard: step: slots:))
    t))

(def (pipeline-outcome-status-known? status) => :boolean
  (and (symbol? status) (hash-key? +pipeline-outcome-status-set+ status)))

(def (pipeline-stage-clause-known? clause-kw) => :boolean
  (and (keyword? clause-kw) (hash-key? +pipeline-stage-clause-set+ clause-kw)))

(def (pipeline-stage-element? st) => :boolean
  (if (or (is-PipelineStageIface? st) (object? st)) #t #f))

;; ============================================================================
;; 1. Open CLOS-MOP Stage Generics & Extensible POO Stage Mixins
;; ============================================================================

(.defgeneric pipeline-stage-names (stage)
  (method-combination policy-append))

(.defgeneric pipeline-stage-admissible? (stage ctx)
  (method-combination contract-and))

(.defgeneric stage-dispatch (stage regime ctx))

(define-poo-engine PipelineStageBase. (AlgorithmEngineBase.)
  (feature: 'composable-serving-stage-pipeline-domain)
  (implementation: 'clos-lifecycle-multidispatch-stage-composer)
  (capabilities: '(clos-stage-composition delimited-short-circuit))
  (slots:
    stage-name: 'unnamed-stage
    can-short-circuit?: #f
    step-fn: (lambda (ctx escape!) ctx)))

(.def (GuardStageMixin. self [PipelineStageBase.])
  guard-stage?: #t)

(.def (ShortCircuitStageMixin. self [PipelineStageBase.])
  can-short-circuit?: #t)

(.def (ObservabilityStageMixin. self [PipelineStageBase.])
  metric-tag: 'pipeline-stage-invocations)

;; Eagerly materialize concrete POO stage prototypes at load time for multicore safety.
(for-each force-object
          (list PipelineStageBase.
                GuardStageMixin.
                ShortCircuitStageMixin.
                ObservabilityStageMixin.))

(def (std-pipelines-stages-sealed?) => :boolean
  (and (eq? (.@ PipelineStageBase. stage-name) 'unnamed-stage)
       (eq? (.@ GuardStageMixin. guard-stage?) #t)
       (eq? (.@ ShortCircuitStageMixin. can-short-circuit?) #t)
       (eq? (.@ ObservabilityStageMixin. metric-tag) 'pipeline-stage-invocations)
       (fx= (hash-length +pipeline-outcome-status-set+) 3)
       (fx= (hash-length +pipeline-stage-clause-set+) 6)))

(.defmethod (pipeline-stage-names (st (prototype PipelineStageBase.)))
  (qualifier policy-append)
  (list (.@ st stage-name)))

(.defmethod (pipeline-stage-admissible? (st (prototype PipelineStageBase.)) ctx)
  (qualifier (contract-and))
  (engine-contract-admissible? st ctx))

;; Default 2-arg CLOS multi-dispatch `(PipelineStageBase., ServingRegimeBase.)`
(.defmethod (stage-dispatch (st (prototype PipelineStageBase.))
                            (reg (prototype ServingRegimeBase.))
                            ctx)
  (engine-execute st ctx))

(.defmethod (stage-dispatch (st (prototype ShortCircuitStageMixin.))
                            (reg (prototype ColdNoveltyServingRegime.))
                            ctx)
  ;; Under ColdNovelty regime (Blue-Team R1), skip short-circuit probe tax!
  (make-lifecycle-result #t 'cold-novelty-bypass ctx
                         (list (cons 'bypassed-stage (.@ st stage-name)))))

;; ============================================================================
;; 2. Typed Native `:std/interface` Adapter for Hot-Path Stage Structs
;; ============================================================================

(defstruct typed-pipeline-stage
  ((name         :- :symbol)
   (admissible-f :- :procedure)
   (run-f        :- :procedure))
  final: #t)

(def (%tps-name (s : typed-pipeline-stage)) => :symbol
  (typed-pipeline-stage-name s))

(def (%tps-admissible? (s : typed-pipeline-stage) (ctx : :t)) => :boolean
  (if ((typed-pipeline-stage-admissible-f s) ctx) #t #f))

(def (%tps-run (s : typed-pipeline-stage) (ctx : :t))
  ((typed-pipeline-stage-run-f s) ctx))

(implement PipelineStageIface typed-pipeline-stage
  (stage-name        %tps-name)
  (stage-admissible? %tps-admissible?)
  (stage-run         %tps-run))

;; ============================================================================
;; 3. SRFI-226 Zero-Capture Short-Circuit & Telemetry-Aware Pipeline Runner
;; ============================================================================

;; Executes an ordered list of stages (either POO `PipelineStageBase.`
;; prototypes OR native `PipelineStageIface` structs) under `regime` with:
;;   - Fail-closed stage element and telemetry-sink contract validation.
;;   - Single-cast `PipelineStageIface` vtable dispatch and immutable `visited` loop accumulator.
;;   - Zero-capture SRFI-226 `with-epistemic-escape` instant short-circuit
;;     when a stage invokes `(escape! value)`.
;;   - Optional zero-capture `Std.Telemetry` sink emission (`telemetry-sink:`).
(def (run-pipeline-stages (stages : :list)
                          ctx
                          regime: (regime EpistemicServingRegime.)
                          telemetry-sink: (sink #f))
  (when (and sink (not (is-TelemetrySinkIface? sink)))
    (error "run-pipeline-stages: telemetry-sink must satisfy TelemetrySinkIface or be #f" sink))
  (unless (object? regime)
    (error "run-pipeline-stages: regime must be a ServingRegime POO object" regime))
  (let ((run-body
          (lambda (tel-cap)
            (with-epistemic-escape (short-circuit!)
              (let lp ((rest stages) (cur ctx) (visited '()))
                (if (null? rest)
                  (make-pipeline-outcome
                    'completed
                    (if (pair? visited) (car visited) 'empty)
                    cur
                    #f
                    (reverse visited))
                  (let ((st (car rest)))
                    (cond
                     ((is-PipelineStageIface? st)
                      (let* ((iface (cast PipelineStageIface st))
                             (sname (PipelineStageIface-stage-name iface))
                             (next-visited (cons sname visited)))
                        (when tel-cap
                          (record-telemetry-metric! tel-cap sname 1))
                        (if (not (PipelineStageIface-stage-admissible? iface cur))
                          (short-circuit!
                            (make-pipeline-outcome 'rejected sname cur #t (reverse next-visited)))
                          (lp (cdr rest)
                              (PipelineStageIface-stage-run iface cur)
                              next-visited))))
                     ((object? st)
                      (let* ((sname (.@ st stage-name))
                             (next-visited (cons sname visited)))
                        (when tel-cap
                          (record-telemetry-metric! tel-cap sname 1))
                        (if (not (pipeline-stage-admissible? st cur))
                          (short-circuit!
                            (make-pipeline-outcome 'rejected sname cur #t (reverse next-visited)))
                          (let* ((sfn (.@ st step-fn))
                                 (next-val
                                   (sfn cur (lambda (val)
                                              (when tel-cap
                                                (record-telemetry-metric! tel-cap 'pipeline-short-circuits 1))
                                              (short-circuit!
                                                (make-pipeline-outcome 'short-circuited sname val #t (reverse next-visited)))))))
                            (lp (cdr rest) next-val next-visited)))))
                     (else
                      (error "run-pipeline-stages: invalid stage element" st))))))))))
    (if sink
      (with-telemetry-sink (tcap sink)
        (run-body tcap))
      (run-body #f))))

;; ============================================================================
;; 4. Hygienic Declarative Stage & Composed Pipeline Macros (`syntax-case`)
;; ============================================================================

;; Syntax:
;;   (define-pipeline-stage MyStage. (ShortCircuitStageMixin.)
;;     (feature: 'my-stage-feature)
;;     (implementation: 'my-stage-impl)
;;     (stage-name: 'l0-lookup)
;;     (guard: (ctx) guard-expr)
;;     (step: (ctx escape!) body ...))
(defsyntax (define-pipeline-stage stx)
  (syntax-case stx ()
    ((_ stage-id (super-id ...) clause ...)
     (identifier? #'stage-id)
     (let lp ((rest (syntax->list #'(clause ...)))
              (feat #f) (impl #f) (sname #f) (guard-ctx #f) (guard-body #f)
              (step-ctx #f) (step-esc #f) (step-body #f) (extra-slots '()))
       (if (null? rest)
         (begin
           (unless feat (raise-syntax-error 'define-pipeline-stage "missing (feature: ...)" stx))
           (unless impl (raise-syntax-error 'define-pipeline-stage "missing (implementation: ...)" stx))
           (unless sname (raise-syntax-error 'define-pipeline-stage "missing (stage-name: ...)" stx))
           (unless step-body (raise-syntax-error 'define-pipeline-stage "missing (step: (ctx escape!) ...)" stx))
           (with-syntax ((sid #'stage-id)
                         ((sup ...) #'(super-id ...))
                         (f-e feat)
                         (i-e impl)
                         (sn-e sname)
                         (s-ctx step-ctx)
                         (s-esc step-esc)
                         ((sb ...) step-body)
                         ((esl ...) extra-slots))
             (if guard-body
               (with-syntax ((g-ctx guard-ctx) ((gb ...) guard-body))
                 #'(begin
                     (.def (sid self [sup ... PipelineStageBase.])
                       feature-name:        f-e
                       implementation-name: i-e
                       zero-ulp-exact?:     #t
                       stage-name:          sn-e
                       step-fn:             (lambda (s-ctx s-esc) sb ...)
                       esl ...)
                     (.defmethod (pipeline-stage-admissible? (st (prototype sid)) g-ctx)
                       (qualifier (contract-and))
                       (let () gb ...))))
               #'(.def (sid self [sup ... PipelineStageBase.])
                   feature-name:        f-e
                   implementation-name: i-e
                   zero-ulp-exact?:     #t
                   stage-name:          sn-e
                   step-fn:             (lambda (s-ctx s-esc) sb ...)
                   esl ...))))
         (syntax-case (car rest) ()
           ((feature: f)
            (begin
              (when feat (raise-syntax-error 'define-pipeline-stage "duplicate (feature: ...)" stx (car rest)))
              (lp (cdr rest) #'f impl sname guard-ctx guard-body step-ctx step-esc step-body extra-slots)))
           ((implementation: i)
            (begin
              (when impl (raise-syntax-error 'define-pipeline-stage "duplicate (implementation: ...)" stx (car rest)))
              (lp (cdr rest) feat #'i sname guard-ctx guard-body step-ctx step-esc step-body extra-slots)))
           ((stage-name: sn)
            (begin
              (when sname (raise-syntax-error 'define-pipeline-stage "duplicate (stage-name: ...)" stx (car rest)))
              (lp (cdr rest) feat impl #'sn guard-ctx guard-body step-ctx step-esc step-body extra-slots)))
           ((guard: (gc) gb ...)
            (begin
              (when guard-body (raise-syntax-error 'define-pipeline-stage "duplicate (guard: ...)" stx (car rest)))
              (lp (cdr rest) feat impl sname #'gc (syntax->list #'(gb ...)) step-ctx step-esc step-body extra-slots)))
           ((step: (sc se) sb ...)
            (begin
              (when step-body (raise-syntax-error 'define-pipeline-stage "duplicate (step: ...)" stx (car rest)))
              (lp (cdr rest) feat impl sname guard-ctx guard-body #'sc #'se (syntax->list #'(sb ...)) extra-slots)))
           ((slots: s ...)
            (begin
              (when (pair? extra-slots) (raise-syntax-error 'define-pipeline-stage "duplicate (slots: ...)" stx (car rest)))
              (lp (cdr rest) feat impl sname guard-ctx guard-body step-ctx step-esc step-body (syntax->list #'(s ...)))))
           (_ (raise-syntax-error 'define-pipeline-stage "invalid clause" stx (car rest)))))))))

;; Syntax:
;;   (define-composed-pipeline MyPipe.
;;     (feature: 'my-pipe)
;;     (implementation: 'composed-epistemic-pipe)
;;     (stages: StageA. StageB. StageC.))
(defsyntax (define-composed-pipeline stx)
  (syntax-case stx ()
    ((_ pipe-id
        (feature: feat-e)
        (implementation: impl-e)
        (stages: st-e ...))
     (identifier? #'pipe-id)
     #'(define-poo-engine (pipe-id %pself AlgorithmEngineBase.)
         (feature: feat-e)
         (implementation: impl-e)
         (capabilities: '(composed-pipeline delimited-short-circuit telemetry-instrumented))
         (slots:
           stage-list: (list st-e ...)
           stage-names: (lambda ()
                          (map (lambda (s)
                                 (if (is-PipelineStageIface? s)
                                   (PipelineStageIface-stage-name (cast PipelineStageIface s))
                                   (.@ s stage-name)))
                               (.@ %pself stage-list)))
           run: (lambda (ctx regime: (regime EpistemicServingRegime.)
                             telemetry-sink: (sink #f))
                  (run-pipeline-stages (.@ %pself stage-list) ctx
                                       regime: regime
                                       telemetry-sink: sink)))))))
