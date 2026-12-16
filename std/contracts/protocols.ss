;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Contracts` Open CLOS-MOP Protocol Composition,
;;; Fail-Closed Method Combinations, Reactive Slot-Read Lenses & Hygienic
;;; Contract Declaration Macros (`std/contracts/protocols.ss`).
;;;
;;; Formal Feature Names:
;;;   - 'clos-contract-protocol-composition
;;;   - 'reactive-slot-lens-causal-cone
;;;   - 'protocol-guarded-method-bundle-registry
;;; Formal Implementation Names:
;;;   - 'ansi-clos-fail-closed-method-combination-and-open-generics
;;;   - 'mop-slot-read-observer-and-functional-prototype-lens
;;;   - 'idempotent-clos-generic-bundle-composer
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward imports.
;;;   - Custom ANSI CLOS-MOP Method Combinations (`.define-method-combination`):
;;;       * `contract-and`        : fail-closed short-circuiting C4 guard conjunction
;;;       * `policy-append`       : base-to-leaf C4 capability/diagnostic accumulation
;;;       * `epistemic-lifecycle` : 5-phase `around -> guard -> before -> primary -> after`
;;;   - Open 2-argument CLOS multi-dispatch `(engine-specialize engine regime)`.
;;;   - Reactive slot-read causal-cone tracking (`call-with-slot-read-observer`)
;;;     + immutable functional prototype updates (`slot-lens`).
;;;   - Hygienic `define-poo-engine` & `define-yuanxu-feature-spec` macros.

(import :std/sync/atomic
        :std/sync/completion
        :gerbil/runtime/thread
        (only-in :clan/poo/object .def .o .@ .call .ref .slot? object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/mop
                 .defgeneric .defmethod .define-method-combination
                 .defmethod-bundle
                 clos-generic-protocol
                 clos-compose-method-bundle
                 clos-generic-binding-current
                 call-with-slot-read-observer
                 slot-read-key
                 slot-lens)
        "types.ss")

(export
  ;; Custom CLOS-MOP Method Combinations
  contract-and
  policy-append
  epistemic-lifecycle

  ;; Open Contract Protocol & Cross-Module Generics (+ `$clos-generic`)
  +std-contract-protocol+
  engine-contract-admissible? engine-contract-admissible?$clos-generic
  engine-capabilities         engine-capabilities$clos-generic
  engine-diagnostics          engine-diagnostics$clos-generic
  engine-execute              engine-execute$clos-generic
  engine-specialize           engine-specialize$clos-generic
  engine-extension-tags       engine-extension-tags$clos-generic

  ;; Canonical Serving Regime Prototypes for Open Multi-Dispatch
  ServingRegimeBase.
  EpistemicServingRegime.
  ColdNoveltyServingRegime.
  RecurrentBarrierServingRegime.

  ;; Composable POO Contract Mixins
  ContractProtocolMixin.
  ReactiveConfigLensMixin.
  ProtocolBundleRegistry.

  ;; Functional Reactive Lens & Bundle Helpers
  trace-slot-dependencies
  derive-prototype-with-lens
  derive-prototype-with-slots
  causal-cone-affected?
  activate-contract-bundle-once!
  contract-bundle-activated?

  ;; Hygienic Declarative POO Engine & Yuanxu Feature Macros
  define-poo-engine
  define-yuanxu-feature-spec)

;; ============================================================================
;; 1. Custom ANSI CLOS-MOP Method Combinations
;; ============================================================================

;; Short-circuiting fail-closed conjunction across C4 mixin guards: if ANY
;; mixed-in guard rejects (`#f`), admissibility returns `#f` immediately.
(.define-method-combination contract-and
  (long)
  ((guards (contract-and) (order 'most-specific-first)))
  (let lp ((gs guards))
    (cond
      ((null? gs) #t)
      ((call-method (car gs)) (lp (cdr gs)))
      (else #f))))

;; Declarative base-to-leaf list accumulation across orthogonal POO mixins.
(.define-method-combination policy-append
  (short append)
  (order most-specific-last)
  (documentation "Accumulate capabilities, metrics, or diagnostics from base mixins to leaf"))

;; Structured 5-phase fail-closed epistemic execution lifecycle:
;;   `around` -> `guard` (all must hold; else short-circuit before side effects)
;;            -> `before` (base->leaf)
;;            -> `primary` (required; supports `call-next-method`)
;;            -> `after` (leaf->base).
(.define-method-combination epistemic-lifecycle
  (long)
  ((around  (around))
   (guards  (guard)  (order 'most-specific-first))
   (before  (before) (order 'most-specific-last))
   (primary ()       (required #t))
   (after   (after)  (order 'most-specific-first)))
  (let ((run-core
          (lambda ()
            (let lp-g ((gs guards))
              (cond
                ((null? gs)
                 (for-each (lambda (m) (call-method m)) before)
                 (let ((res (call-method (car primary) (cdr primary))))
                   (for-each (lambda (m) (call-method m)) after)
                   (if (lifecycle-result? res)
                     res
                     (make-lifecycle-result #t 'ok res '()))))
                ((call-method (car gs))
                 (lp-g (cdr gs)))
                (else
                 (make-lifecycle-result #f 'guard-rejected #f '())))))))
    (if (null? around)
      (run-core)
      (call-method (car around)
                   (append (cdr around) (list (make-method (run-core))))))))

;; ============================================================================
;; 2. Open Protocol, Multi-Dispatch Regime Hierarchy & Base Mixins
;; ============================================================================

(def +std-contract-protocol+ (clos-generic-protocol 'kontinuum.std.contract-protocol))

(.def (ContractProtocolMixin. self [])
  feature-name: 'clos-contract-protocol-composition
  implementation-name: 'ansi-clos-fail-closed-method-combination-and-open-generics
  zero-ulp-exact?: #t
  mop-protocol-version: 1
  describe: (lambda ()
              (list (cons 'feature (.@ self feature-name))
                    (cons 'implementation (.@ self implementation-name))
                    (cons 'zero-ulp-exact? (.@ self zero-ulp-exact?))))
  assert-contract!: (lambda ()
                      (unless (element? EngineProtocolContract self)
                        (error "EngineProtocolContract violation" self))
                      self)
  admissible?: (lambda (ctx) (engine-contract-admissible? self ctx))
  capabilities: (lambda () (engine-capabilities self))
  diagnostics: (lambda (ctx) (engine-diagnostics self ctx))
  execute: (lambda (ctx) (engine-execute self ctx))
  specialize-for: (lambda (regime) (engine-specialize self regime)))

(.def (ServingRegimeBase. self [ContractProtocolMixin.])
  feature-name: 'canonical-serving-regime
  implementation-name: 'open-clos-multi-dispatch-regime-base
  zero-ulp-exact?: #t
  regime-name: 'base
  dram-bypass-preferred?: #f
  recurrent-sync-enforced?: #f)

(.def (EpistemicServingRegime. self [ServingRegimeBase.])
  implementation-name: 'epistemic-forced-first-serving-regime
  regime-name: 'epistemic
  dram-bypass-preferred?: #t
  recurrent-sync-enforced?: #t)

(.def (ColdNoveltyServingRegime. self [ServingRegimeBase.])
  implementation-name: 'cold-novelty-fast-bypass-serving-regime
  regime-name: 'cold-novelty
  dram-bypass-preferred?: #f
  recurrent-sync-enforced?: #t)

(.def (RecurrentBarrierServingRegime. self [ServingRegimeBase.])
  implementation-name: 'recurrent-sync-barrier-serving-regime
  regime-name: 'recurrent-barrier
  dram-bypass-preferred?: #t
  recurrent-sync-enforced?: #t)

;; ============================================================================
;; 3. Open CLOS-MOP Contract Generics
;; ============================================================================

(.defgeneric engine-contract-admissible? (engine ctx)
  (method-combination contract-and))

(.defgeneric engine-capabilities (engine)
  (method-combination policy-append))

(.defgeneric engine-diagnostics (engine ctx)
  (method-combination policy-append))

(.defgeneric engine-execute (engine ctx)
  (method-combination epistemic-lifecycle))

(.defgeneric engine-specialize (engine regime))

(.defgeneric engine-extension-tags (engine)
  (protocol +std-contract-protocol+)
  (method-combination policy-append))

(without-observation
  (lambda ()
(.defmethod (engine-contract-admissible? (engine (prototype ContractProtocolMixin.)) _ctx)
  (qualifier (contract-and))
  (element? EngineProtocolContract engine))

(.defmethod (engine-capabilities (engine (prototype ContractProtocolMixin.)))
  (qualifier policy-append)
  (list (.@ engine feature-name)))

(.defmethod (engine-diagnostics (engine (prototype ContractProtocolMixin.)) _ctx)
  (qualifier policy-append)
  (list (cons 'feature (.@ engine feature-name))
        (cons 'implementation (.@ engine implementation-name))
        (cons 'zero-ulp-exact? (.@ engine zero-ulp-exact?))))

(.defmethod (engine-execute (engine (prototype ContractProtocolMixin.)) ctx)
  (qualifier (guard))
  (engine-contract-admissible? engine ctx))

(.defmethod (engine-execute (engine (prototype ContractProtocolMixin.)) ctx)
  (make-lifecycle-result #t 'identity ctx (engine-diagnostics engine ctx)))

;; Open 2-argument CLOS multi-dispatch over `(ContractProtocolMixin., ServingRegimeBase.)`
(.defmethod (engine-specialize (engine (prototype ContractProtocolMixin.))
                               (regime (prototype ServingRegimeBase.)))
  (list (cons 'engine (.@ engine feature-name))
        (cons 'regime (.@ regime regime-name))
        (cons 'strategy 'standard-exact)))

(.defmethod (engine-specialize (engine (prototype ContractProtocolMixin.))
                               (regime (prototype EpistemicServingRegime.)))
  (list (cons 'engine (.@ engine feature-name))
        (cons 'regime 'epistemic)
        (cons 'strategy 'forced-first-epistemic-bypass)))

(.defmethod (engine-specialize (engine (prototype ContractProtocolMixin.))
                               (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'engine (.@ engine feature-name))
        (cons 'regime 'cold-novelty)
        (cons 'strategy 'direct-fast-bypass-zero-probe-tax)))

(.defmethod (engine-specialize (engine (prototype ContractProtocolMixin.))
                               (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'engine (.@ engine feature-name))
        (cons 'regime 'recurrent-barrier)
        (cons 'strategy 'fail-closed-recurrent-sync-barrier)))

(.defmethod (engine-extension-tags (engine (prototype ContractProtocolMixin.)))
  (qualifier policy-append)
  '(contract-protocol-verified))
))

;; ============================================================================
;; 4. Reactive Slot-Read Causal-Cone Lenses & Idempotent Bundle Registry
;; ============================================================================

(def (%nonempty-symbol? s) => :boolean
  (if (and (symbol? s) (fx> (string-length (symbol->string s)) 0))
    #t
    #f))

(def (trace-slot-dependencies thunk)
  (unless (procedure? thunk)
    (error "trace-slot-dependencies: thunk must be a procedure" thunk))
  (let ((rev-keys '()))
    (let ((val (call-with-slot-read-observer
                 (lambda (sr)
                   (let ((k (slot-read-key sr)))
                     (unless (memq k rev-keys)
                       (set! rev-keys (cons k rev-keys)))))
                 thunk)))
      (values val (reverse rev-keys)))))

(def (derive-prototype-with-lens proto (slot-key : :symbol) new-val)
  (unless (object? proto)
    (error "derive-prototype-with-lens: target must be a POO object" proto))
  (unless (%nonempty-symbol? slot-key)
    (error "derive-prototype-with-lens: slot-key must be a non-empty symbol" slot-key))
  (let ((lx (slot-lens slot-key)))
    (.call lx .set new-val proto)))

(def (derive-prototype-with-slots proto (kv-alist : :list))
  (unless (object? proto)
    (error "derive-prototype-with-slots: target must be a POO object" proto))
  (let check ((xs kv-alist))
    (cond
      ((null? xs) #t)
      ((not (pair? xs))
       (error "derive-prototype-with-slots: kv-alist must be a proper list" kv-alist))
      ((not (and (pair? (car xs)) (%nonempty-symbol? (caar xs))))
       (error "derive-prototype-with-slots: each entry must be (nonempty-symbol . val)" (car xs)))
      (else (check (cdr xs)))))
  (let lp ((cur proto) (pairs kv-alist))
    (if (null? pairs)
      cur
      (let ((p (car pairs)))
        (lp (derive-prototype-with-lens cur (car p) (cdr p))
            (cdr pairs))))))

(def (causal-cone-affected? (dep-keys : :list) (mutated-keys : :list)) => :boolean
  (if (let lp ((ms mutated-keys))
        (cond
          ((null? ms) #f)
          ((not (pair? ms))
           (error "causal-cone-affected?: mutated-keys must be a proper list" mutated-keys))
          ((memq (car ms) dep-keys) #t)
          (else (lp (cdr ms)))))
    #t
    #f))

(def ReactiveConfigLensMixin.
  (let ((%trace trace-slot-dependencies)
        (%lens  derive-prototype-with-lens)
        (%slots derive-prototype-with-slots)
        (%cone? causal-cone-affected?))
    (.o (:: self [ContractProtocolMixin.])
      feature-name: 'reactive-slot-lens-causal-cone
      implementation-name: 'mop-slot-read-observer-and-functional-prototype-lens
      zero-ulp-exact?: #t
      trace-dependencies: %trace
      derive-with-lens: %lens
      derive-with-slots: %slots
      causal-cone-affected?: %cone?)))

(def %activated-bundle-snapshot-box (make-atomic-box '()))
(def %bundle-registry-gate (make-atomic-box #f))

(def (%call-with-bundle-registry-gate (thunk : :procedure))
  (let* ((my-done (make-completion 'std-contract-bundle-registry))
         (entered? #f)
         (released? #f)
         (release-now!
          (lambda ()
            (unless released?
              (set! released? #t)
              (completion-post! my-done #t)
              (atomic-box-compare-and-swap!
                %bundle-registry-gate my-done #f (memory-order acquire-release))))))
    (dynamic-wind
      (lambda ()
        (unless entered?
          (set! entered? #t)
          (let ((prev (atomic-box-swap! %bundle-registry-gate my-done (memory-order acquire-release))))
            (when prev
              (let ((wait-ok? #f))
                (unwind-protect
                  (begin
                    (completion-wait! (:- prev Completion))
                    (set! wait-ok? #t))
                  (unless wait-ok?
                    (release-now!))))))))
      thunk
      release-now!)))

(def (activate-contract-bundle-once! (bundle-id : :symbol) generic-binding bundle) => :boolean
  (unless (%nonempty-symbol? bundle-id)
    (error "activate-contract-bundle-once!: bundle-id must be a non-empty symbol" bundle-id))
  (unless (and generic-binding bundle)
    (error "activate-contract-bundle-once!: generic-binding and bundle must be non-false"
           bundle-id generic-binding bundle))
  (if (memq bundle-id (atomic-box-ref %activated-bundle-snapshot-box (memory-order acquire)))
    #f
    (%call-with-bundle-registry-gate
      (lambda ()
        (let ((cur (atomic-box-ref %activated-bundle-snapshot-box (memory-order acquire))))
          (if (memq bundle-id cur)
            #f
            (begin
              (clos-compose-method-bundle (clos-generic-binding-current generic-binding) bundle)
              (let lp ()
                (let* ((snap (atomic-box-ref %activated-bundle-snapshot-box (memory-order acquire)))
                       (nxt  (if (memq bundle-id snap) snap (cons bundle-id snap))))
                  (unless (or (eq? nxt snap)
                              (eq? (atomic-box-compare-and-swap!
                                     %activated-bundle-snapshot-box snap nxt (memory-order acquire-release))
                                   snap))
                    (lp))))
              #t)))))))

(def (contract-bundle-activated? (bundle-id : :symbol)) => :boolean
  (if (memq bundle-id (atomic-box-ref %activated-bundle-snapshot-box (memory-order acquire)))
    #t
    #f))

(.def (ProtocolBundleRegistry. self [ContractProtocolMixin.])
  feature-name: 'protocol-guarded-method-bundle-registry
  implementation-name: 'idempotent-clos-generic-bundle-composer
  zero-ulp-exact?: #t
  protocol: +std-contract-protocol+
  activate-once!: (lambda (id gb b) (activate-contract-bundle-once! id gb b))
  activated?: (lambda (id) (contract-bundle-activated? id)))

;; ============================================================================
;; 5. Hygienic Declarative POO Engine & Yuanxu Feature Declaration Macros
;; ============================================================================

(begin-syntax
  (def (%contract-make-id ctx . parts)
    (datum->syntax
      ctx
      (string->symbol
        (apply string-append
               (map (lambda (p)
                      (cond ((string? p) p)
                            ((symbol? p) (symbol->string p))
                            ((identifier? p) (symbol->string (stx-e p)))
                            (else (error "%contract-make-id: invalid part" p))))
                    parts)))))

  (def (%contract-kebab->pascal str)
    (let loop ((i 0) (cap? #t) (acc '()))
      (if (fx>= i (string-length str))
        (list->string (reverse acc))
        (let ((ch (string-ref str i)))
          (if (char=? ch #\-)
            (loop (fx+ i 1) #t acc)
            (loop (fx+ i 1) #f
                  (cons (if cap? (char-upcase ch) ch) acc))))))))

(defsyntax (define-poo-engine stx)
  (def (expand-poo-engine proto-stx self-stx supers-stx clauses-stx)
    (let lp ((rest (syntax->list clauses-stx))
             (feat #f) (impl #f) (exact? #'#t) (caps #f) (binds '()) (slots '()))
      (if (null? rest)
        (begin
          (unless feat (raise-syntax-error 'define-poo-engine "missing (feature: ...)" stx))
          (unless impl (raise-syntax-error 'define-poo-engine "missing (implementation: ...)" stx))
          (let* ((bind-triples
                   (map (lambda (b-id)
                          (let ((tmp (datum->syntax b-id (gensym '%poo-bind)))
                                (kw  (datum->syntax b-id
                                                    (string->keyword (symbol->string (stx-e b-id))))))
                            (list tmp b-id kw)))
                        binds))
                 (let-pairs (map (lambda (t) (list (car t) (cadr t))) bind-triples))
                 (bind-slots (apply append (map (lambda (t) (list (caddr t) (car t))) bind-triples)))
                 (all-slots  (append bind-slots slots)))
            (with-syntax ((p-id proto-stx)
                          (s-id self-stx)
                          ((sup ...) supers-stx)
                          (f-e feat)
                          (i-e impl)
                          (ex-e exact?)
                          (((bt bv) ...) let-pairs)
                          ((sl ...) all-slots))
              (let ((proto-form
                      (if (null? bind-triples)
                        #'(.def (p-id s-id [sup ... ContractProtocolMixin.])
                            feature-name:        f-e
                            implementation-name: i-e
                            zero-ulp-exact?:     ex-e
                            sl ...)
                        #'(def p-id
                            (let ((bt bv) ...)
                              (.o (:: s-id [sup ... ContractProtocolMixin.])
                                feature-name:        f-e
                                implementation-name: i-e
                                zero-ulp-exact?:     ex-e
                                sl ...))))))
                (if caps
                  (with-syntax ((pf proto-form) (c-e caps))
                    #'(begin
                        pf
                        (.defmethod (engine-capabilities (e (prototype p-id)))
                          (qualifier policy-append)
                          c-e)))
                  proto-form)))))
        (syntax-case (car rest) ()
          ((feature: f)         (lp (cdr rest) #'f impl exact? caps binds slots))
          ((implementation: i)  (lp (cdr rest) feat #'i exact? caps binds slots))
          ((zero-ulp-exact?: b) (lp (cdr rest) feat impl #'b caps binds slots))
          ((capabilities: c)    (lp (cdr rest) feat impl exact? #'c binds slots))
          ((bindings: b ...)    (lp (cdr rest) feat impl exact? caps (syntax->list #'(b ...)) slots))
          ((slots: s ...)       (lp (cdr rest) feat impl exact? caps binds (syntax->list #'(s ...))))
          (_ (raise-syntax-error 'define-poo-engine "invalid clause" stx (car rest)))))))
  (syntax-case stx ()
    ((_ (proto-id self-id super-id ...) clause ...)
     (and (identifier? #'proto-id) (identifier? #'self-id))
     (expand-poo-engine #'proto-id #'self-id #'(super-id ...) #'(clause ...)))
    ((_ proto-id (super-id ...) clause ...)
     (identifier? #'proto-id)
     (expand-poo-engine #'proto-id #'%self #'(super-id ...) #'(clause ...)))))

(defsyntax (define-yuanxu-feature-spec stx)
  (syntax-case stx ()
    ((_ name-id
        (scope-id: sid-e)
        (slot-name: slot-e)
        (feature: feat-e)
        (implementation: impl-e)
        (engine-slot: eslot-id)
        (engine: eng-e))
     (and (identifier? #'name-id) (identifier? #'eslot-id))
     (let* ((base     (symbol->string (stx-e #'name-id)))
            (feat-id  (%contract-make-id #'name-id (%contract-kebab->pascal base) "Feature."))
            (sc-id    (%contract-make-id #'name-id (%contract-kebab->pascal base) "ScopeType"))
            (eslot-kw (datum->syntax #'eslot-id
                                     (string->keyword (symbol->string (stx-e #'eslot-id))))))
       (with-syntax ((f-id feat-id) (s-id sc-id) (ekw eslot-kw))
         #'(begin
             (.def f-id
               feature: feat-e
               implementation: impl-e
               ekw eng-e)
             (def s-id
               (make-feature-scope-contract
                 sid-e slot-e feat-e impl-e
                 required-export-slot: (quote eslot-id)))))))))
