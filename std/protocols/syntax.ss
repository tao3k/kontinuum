;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; High-Level Hygienic Gerbil Macros for `Std.Protocols`
;;; (`std/protocols/syntax.ss`).
;;;
;;; Synchronized with `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`
;;; and `docs/20-29-contributing/22.01-poo-composite-operators-and-strata.org`.
;;;
;;; Strictly structural syntax sugar that CANNOT be expressed via keyword-slot
;;; inheritance:
;;;   1. `defprotocol-snapshot`: Emits a Plane-3 `defstruct ... final: #t`,
;;;      a `:std/encoding/json` `{:json ...}` `defmethod` backed by `:std/list/walist`
;;;      (zero hand-written JSON strings!), and a fail-closed `make-<name>/checked`
;;;      constructor in one concise declarative form.
;;;   2. `defpipeline-chain`: Compiles a sequence of epistemic stages into a
;;;      zero-closure short-circuiting unboxed evaluation chain.
;;;   3. `defmethod/tracked`: CLOS `.defmethod` + lock-free atomic epoch bump.
;;;
;;; Strictly ZERO C/FFI imports.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/list/walist
        (only-in :clan/poo/object .o .@ .has? .slot? .ref object? force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod)
        "types.ss")

(export defprotocol-snapshot
        defpipeline-chain
        defmethod/tracked
        def-feature-assembly
        apply-yuanxu-feature
        feature-assembly-enabled?
        feature-assembly-enabled-list
        +feature-opt-prio-default+
        +feature-opt-prio-derived+
        +feature-opt-prio-explicit+
        +feature-opt-prio-force+
        (struct-out feature-module-spec)
        (struct-out feature-module-plan)
        (struct-out feature-option-derived)
        feature-option-merge-prio
        eval-feature-module-graph
        eval-feature-module-graph!
        feature-module-plan-cold-tainted-keys
        eval-feature-module-graph-hot-reload
        feature-module-plan-enabled?
        feature-module-plan-option
        protocol-pipeline-short-circuit
        protocol-pipeline-reject
        protocol-pipeline-result-tag
        protocol-snapshot-json-key-valid?
        StdProtocolsSyntaxContract.
        protocol-syntax-sealed?)

(begin-syntax
  (def (%stx-id ctx . parts)
    (datum->syntax ctx
      (string->symbol
        (apply string-append
               (map (lambda (p)
                      (cond ((string? p) p)
                            ((symbol? p) (symbol->string p))
                            (else (symbol->string (syntax->datum p)))))
                    parts))))))

;; -------------------------------------------------------------------------
;; 1. `defprotocol-snapshot`: Declarative Plane-3 Snapshot + Auto `:json`
;; -------------------------------------------------------------------------
;;
;; Syntax:
;;   (defprotocol-snapshot <name>
;;     ((<field> <json-key> <pred>) ...)
;;     [invariant: (lambda (snap) ...)])
;;
;; Generates:
;;   - `(defstruct <name> (<field> ...) final: #t)`
;;   - `(defmethod {:json <name>} (lambda (self) (walist (list (cons <json-key> (<name>-<field> self)) ...))))`
;;   - `(def (make-<name>/checked <field> ...) ...)` enforcing every `<pred>` + optional invariant.
(defsyntax (defprotocol-snapshot stx)
  (def (emit-snapshot name-stx fields-stx inv-expr)
    (let* ((f-list  (syntax->list fields-stx))
           (f-names (map (lambda (fs) (car (syntax->list fs))) f-list))
           (j-keys  (map (lambda (fs) (cadr (syntax->list fs))) f-list))
           (preds   (map (lambda (fs) (caddr (syntax->list fs))) f-list))
           (_check-nonempty
            (when (null? f-list)
              (raise-syntax-error 'defprotocol-snapshot "snapshot requires at least one field" stx name-stx)))
           (_check-unique
            (let ((seen (make-hash-table-eq)))
              (for-each
                (lambda (fn)
                  (let ((sym (syntax->datum fn)))
                    (when (hash-key? seen sym)
                      (raise-syntax-error 'defprotocol-snapshot "duplicate snapshot field" stx fn))
                    (hash-put! seen sym #t)))
                f-names)))
           (_check-jkeys
            (for-each
              (lambda (jk)
                (let ((d (syntax->datum jk)))
                  (unless (or (eq? d #f) (and (string? d) (fx> (string-length d) 0)))
                    (raise-syntax-error 'defprotocol-snapshot "json key must be #f or non-empty string" stx jk))))
              j-keys))
           (ctor    (%stx-id name-stx "make-" name-stx))
           (chk     (%stx-id name-stx "make-" name-stx "/checked"))
           (accs    (map (lambda (fn) (%stx-id name-stx name-stx "-" fn)) f-names))
           (json-entries
             (let lp ((ks j-keys) (as accs) (out '()))
               (if (null? ks)
                 (reverse out)
                 (let ((kd (syntax->datum (car ks))))
                   (if (not kd)
                     (lp (cdr ks) (cdr as) out)
                     (with-syntax ((jk (car ks)) (ac (car as)))
                       (lp (cdr ks) (cdr as)
                           (cons #'(cons jk (let ((v (ac self)))
                                              (if (symbol? v) (symbol->string v) v)))
                                 out)))))))))
      (with-syntax ((name name-stx)
                    (ctor ctor)
                    (chk chk)
                    (inv inv-expr)
                    ((fname ...) f-names)
                    ((pred ...) preds)
                    ((jentry ...) json-entries))
        #'(begin
            (defstruct name (fname ...) final: #t)
            (defmethod {:json name}
              (lambda (self)
                (walist (list jentry ...))))
            (def (chk fname ...)
              (unless (pred fname)
                (error "protocol-snapshot field contract violation" 'name 'fname fname))
              ...
              (let ((inst (ctor fname ...)))
                (unless (inv inst)
                  (error "protocol-snapshot invariant violation" 'name inst))
                inst))))))
  (syntax-case stx ()
    ((_ name ((fname jkey pred) ...) invariant: inv-fn)
     (emit-snapshot #'name #'((fname jkey pred) ...) #'inv-fn))
    ((_ name ((fname jkey pred) ...))
     (emit-snapshot #'name #'((fname jkey pred) ...) #'(lambda (_s) #t)))))

;; -------------------------------------------------------------------------
;; 2. `defpipeline-chain`: Zero-Closure Short-Circuiting Epistemic Pipeline
;; -------------------------------------------------------------------------
;;
;; Syntax:
;;   (defpipeline-chain (<fn-name> <ctx-var>)
;;     <stage-expr-1>
;;     <stage-expr-2>
;;     ...)
;;
;; Each `<stage-expr>` receives the current `<ctx-var>` and returns either:
;;   - `(cons 'short-circuit <val>)` -> immediately terminates and returns `<val>`
;;   - `(cons 'reject <reason>)`     -> immediately terminates fail-closed returning `(cons 'reject <reason>)`
;;   - any other value               -> becomes the updated `<ctx-var>` for the next stage
(defsyntax (defpipeline-chain stx)
  (syntax-case stx ()
    ((_ (fn-name ctx-var) stage0 stage ...)
     (with-syntax ((fn-name #'fn-name)
                   (ctx-var #'ctx-var)
                   (expanded
                    (let expand-stages ((rest (syntax->list #'(stage0 stage ...))))
                      (if (null? rest)
                        #'ctx-var
                        (with-syntax ((cur (car rest))
                                      (body (expand-stages (cdr rest))))
                          #'(let ((res cur))
                              (cond
                                ((and (pair? res) (eq? (car res) 'short-circuit))
                                 (cdr res))
                                ((and (pair? res) (eq? (car res) 'reject))
                                 res)
                                (else
                                 (let ((ctx-var res))
                                   body)))))))))
       #'(def (fn-name ctx-var)
           expanded)))))

;; -------------------------------------------------------------------------
;; 3. `defmethod/tracked`: CLOS `.defmethod` + Lock-Free Atomic Epoch Bump
;; -------------------------------------------------------------------------
;;
;; Syntax:
;;   (defmethod/tracked (gf-name arg-spec ...) body ...)
;;
;; Expands hygienically to `(.defmethod (gf-name arg-spec ...) body ...)`
;; followed immediately by `(clos-bump-epoch! 'gf-name)` so every
;; `clos-gen-cache-call-fast!` observer across all Actor-Fanout cores sees an
;; instant, lock-free cache invalidation on the very next acquire load.
(defsyntax (defmethod/tracked stx)
  (syntax-case stx ()
    ((_ (gf-name arg ...) body ...)
     #'(without-observation
         (lambda ()
           (.defmethod (gf-name arg ...) body ...)
           (clos-bump-epoch! 'gf-name))))))

;; -------------------------------------------------------------------------
;; 4. `def-feature-assembly`: NixOS-Style Declarative Yuanxu Feature Composition
;; -------------------------------------------------------------------------
;;
;; Composes Yuanxu's canonical `Feature` objects (`refine:`, `requires:`, `contract:`)
;; onto a base POO prototype with explicit per-feature `enable?` toggles — zero
;; second feature system, zero flat internal imports in host modules:
;;
;;   (def-feature-assembly <Name>
;;     base: <base-poo-expr>
;;     enable:
;;       ((<slot-name> <YuanxuFeature> <enable-bool-expr>) ...))
(def (apply-yuanxu-feature
       (host-name : :symbol)
       (slot-name : :symbol)
       feat
       (enable? : :boolean)
       inherited)
  (unless (object? inherited)
    (error "def-feature-assembly: inherited prototype must be a POO object" host-name slot-name))
  (if (not enable?)
    inherited
    (begin
      (unless (and (object? feat) (.has? feat refine) (procedure? (.ref feat 'refine)))
        (error "def-feature-assembly: Yuanxu Feature missing procedure `refine`" host-name slot-name feat))
      (let* ((refined ((.ref feat 'refine) inherited))
             (prev    (if (.has? inherited enabled-features) (.ref inherited 'enabled-features) '()))
             (next    (append (if (list? prev) prev '()) (list slot-name))))
        (unless (and (object? refined) (.slot? refined slot-name))
          (error "def-feature-assembly: Feature `refine` did not attach declared slot" host-name slot-name))
        (let ((out (.o (:: self refined) (enabled-features := next))))
          (without-observation (lambda () (force-object out)))
          out)))))

(def (feature-assembly-enabled-list host) => :list
  (if (and (object? host) (.has? host enabled-features))
    (let ((xs (.ref host 'enabled-features)))
      (if (list? xs) xs '()))
    '()))

(def (feature-assembly-enabled? host (slot-name : :symbol)) => :boolean
  (and (memq slot-name (feature-assembly-enabled-list host))
       (object? host)
       (.slot? host slot-name)
       #t))

;; -------------------------------------------------------------------------
;; 5. NixOS-Style Declarative Feature Module Graph & Priority Option Lattice
;; -------------------------------------------------------------------------
;;
;; Universal, domain-agnostic module-composition algebra bound 1-to-1 with
;; `nixos_feature_module_priority_lattice_sound` (`default < derived < explicit < force`):
;;   - Every module declares `(id enable? requires conflicts options assertions)`.
;;   - `eval-feature-module-graph` verifies duplicate-ID rejection, `requires`
;;     transitive closure, `conflicts` mutual exclusion, deterministic priority-
;;     lattice option merging (failing closed on equal-priority unequal values),
;;     and post-convergence cross-module `assertions`.
(def +feature-opt-prio-default+  0)
(def +feature-opt-prio-derived+  1)
(def +feature-opt-prio-explicit+ 2)
(def +feature-opt-prio-force+    3)

(defstruct feature-module-spec
  ((id         : :symbol)
   (enable?    : :boolean)
   (requires   : :list)   ;; list of symbol module ids
   (conflicts  : :list)   ;; list of symbol module ids
   (options    : :list)   ;; list of `(opt-key prio value)`
   (assertions : :list))  ;; list of `(assert-id pred-fn msg)` where `(pred-fn plan) -> boolean`
  transparent: #t
  final: #t)

(defstruct feature-option-derived
  ((fn : :procedure))
  transparent: #t
  final: #t)

(defstruct feature-module-plan
  ((enabled-ids    : :list)
   (options-ht     : :t)       ;; eq hash-table: opt-key -> `(prio . value)`
   (assertions-ok? : :boolean)
   (error-reason   : :t))      ;; `#f` when ok, or structured diagnostic list on fail-closed reject
  transparent: #t
  final: #t)

;; Deterministic NixOS option priority merge (1-to-1 with Lean `mergeOptionPrioVal`).
;; Returns `(values ok? merged-prio merged-val)`. Equal priority with unequal values
;; fails closed (`ok? = #f`) rather than silently taking last-writer-wins!
(def (feature-option-merge-prio (p1 : :fixnum) v1 (p2 : :fixnum) v2)
  (cond
    ((fx> p1 p2)    (values #t p1 v1))
    ((fx> p2 p1)    (values #t p2 v2))
    ((equal? v1 v2) (values #t p1 v1))
    (else           (values #f p1 v1))))

(def (feature-module-plan-enabled? (plan : feature-module-plan) (mod-id : :symbol)) => :boolean
  (and (memq mod-id (feature-module-plan-enabled-ids plan)) #t))

(def (feature-module-plan-option (plan : feature-module-plan) (opt-key : :symbol) (fallback #f))
  (let* ((ht  (feature-module-plan-options-ht plan))
         (ent (and (hash-table? ht) (hash-get ht opt-key))))
    (if (pair? ent) (cdr ent) fallback)))

;; Evaluate a list of `feature-module-spec` structs into a converged `feature-module-plan`.
;; Returns `(values ok? plan)`; any duplicate id, missing dependency, enabled conflict,
;; equal-priority option collision, or failed assertion returns `ok? = #f` with diagnostic.
(def (eval-feature-module-graph (modules : :list))
  (let ((by-id   (make-hash-table-eq))
        (en-set  (make-hash-table-eq))
        (en-rev  '())
        (opts-ht (make-hash-table-eq))
        (err     #f))
    ;; 1. Index modules & reject duplicate IDs
    (let lp ((xs modules))
      (when (and (pair? xs) (not err))
        (let ((m (car xs)))
          (if (not (feature-module-spec? m))
            (set! err (list 'invalid-module-spec m))
            (let ((id (feature-module-spec-id (:- m feature-module-spec))))
              (if (hash-key? by-id id)
                (set! err (list 'duplicate-module-id id))
                (begin
                  (hash-put! by-id id m)
                  (when (feature-module-spec-enable? (:- m feature-module-spec))
                    (hash-put! en-set id #t)
                    (set! en-rev (cons id en-rev)))
                  (lp (cdr xs)))))))))
    ;; 2. Check `requires` closure and `conflicts` mutual exclusion across enabled modules
    (when (not err)
      (let lp ((xs modules))
        (when (and (pair? xs) (not err))
          (let ((m (:- (car xs) feature-module-spec)))
            (when (feature-module-spec-enable? m)
              (let ((id (feature-module-spec-id m)))
                (for-each
                  (lambda (req)
                    (when (and (not err) (not (hash-key? en-set req)))
                      (set! err (list 'missing-required-module id req))))
                  (feature-module-spec-requires m))
                (for-each
                  (lambda (cfl)
                    (when (and (not err) (hash-key? en-set cfl))
                      (set! err (list 'conflicting-modules-enabled id cfl))))
                  (feature-module-spec-conflicts m)))))
          (lp (cdr xs)))))
    ;; 3a. Merge static options via strict priority lattice & collect open-recursion derived options
    (let ((derived-rev '()))
      (when (not err)
        (let lp ((xs modules))
          (when (and (pair? xs) (not err))
            (let ((m (:- (car xs) feature-module-spec)))
              (when (feature-module-spec-enable? m)
                (let ((id (feature-module-spec-id m)))
                  (for-each
                    (lambda (entry)
                      (when (not err)
                        (if (not (and (list? entry) (fx= (length entry) 3)
                                      (symbol? (car entry)) (fixnum? (cadr entry))))
                          (set! err (list 'invalid-option-entry id entry))
                          (let* ((k (car entry))
                                 (p (:- (cadr entry) :fixnum))
                                 (v (caddr entry)))
                            (if (feature-option-derived? v)
                              (set! derived-rev (cons (vector id k p (feature-option-derived-fn (:- v feature-option-derived)))
                                                      derived-rev))
                              (let ((cur (hash-get opts-ht k)))
                                (if (not cur)
                                  (hash-put! opts-ht k (cons p v))
                                  (let-values (((ok? mp mv) (feature-option-merge-prio (:- (car cur) :fixnum) (cdr cur) p v)))
                                    (if ok?
                                      (hash-put! opts-ht k (cons mp mv))
                                      (set! err (list 'equal-priority-option-conflict id k p (cdr cur) v)))))))))))
                    (feature-module-spec-options m)))))
            (lp (cdr xs)))))
      ;; 3b. Bounded Knaster-Tarski / acyclic open-recursion fixpoint over derived options
      ;;     (1-to-1 with `open_recursion_fixpoint_and_cold_taint_sound`: converges in `<= N`
      ;;     rounds or fails closed with `'cyclic-derived-option-fixpoint` — zero non-termination!)
      (let* ((derived-list (reverse derived-rev))
             (n-derived    (length derived-list)))
        (when (and (not err) (fx> n-derived 0))
          (let ((base-static (make-hash-table-eq)))
            (hash-for-each (lambda (k v) (hash-put! base-static k v)) opts-ht)
            (let iter ((step 0))
              (let ((next-ht  (make-hash-table-eq))
                    (cur-plan (make-feature-module-plan (reverse en-rev) opts-ht #t #f)))
                (hash-for-each (lambda (k v) (hash-put! next-ht k v)) base-static)
                (for-each
                  (lambda (d)
                    (when (not err)
                      (let* ((id  (vector-ref d 0))
                             (k   (vector-ref d 1))
                             (p   (:- (vector-ref d 2) :fixnum))
                             (fn  (vector-ref d 3))
                             (v   (fn cur-plan))
                             (cur (hash-get next-ht k)))
                        (if (not cur)
                          (hash-put! next-ht k (cons p v))
                          (let-values (((ok? mp mv) (feature-option-merge-prio (:- (car cur) :fixnum) (cdr cur) p v)))
                            (if ok?
                              (hash-put! next-ht k (cons mp mv))
                              (set! err (list 'equal-priority-option-conflict id k p (cdr cur) v))))))))
                  derived-list)
                (when (not err)
                  (let ((changed? #f))
                    (hash-for-each
                      (lambda (k nv)
                        (let ((ov (hash-get opts-ht k)))
                          (unless (and ov (equal? ov nv))
                            (set! changed? #t))))
                      next-ht)
                    (set! opts-ht next-ht)
                    (when changed?
                      (if (fx>= step n-derived)
                        (set! err (list 'cyclic-derived-option-fixpoint n-derived))
                        (iter (fx+ step 1))))))))))))
    ;; 4. Evaluate cross-module assertions over the converged plan
    (let ((plan (make-feature-module-plan (reverse en-rev) opts-ht (not err) err)))
      (when (not err)
        (let lp ((xs modules))
          (when (and (pair? xs) (not err))
            (let ((m (:- (car xs) feature-module-spec)))
              (when (feature-module-spec-enable? m)
                (let ((id (feature-module-spec-id m)))
                  (for-each
                    (lambda (asrt)
                      (when (not err)
                        (if (not (and (list? asrt) (fx= (length asrt) 3) (procedure? (cadr asrt))))
                          (set! err (list 'invalid-assertion-spec id asrt))
                          (unless ((cadr asrt) plan)
                            (set! err (list 'assertion-failed id (car asrt) (caddr asrt)))))))
                    (feature-module-spec-assertions m)))))
            (lp (cdr xs)))))
      (if err
        (values #f (make-feature-module-plan (reverse en-rev) opts-ht #f err))
        (values #t plan)))))

(def (eval-feature-module-graph! (modules : :list)) => feature-module-plan
  (let-values (((ok? plan) (eval-feature-module-graph modules)))
    (unless ok?
      (error "eval-feature-module-graph!: declarative feature graph rejected"
             (feature-module-plan-error-reason plan)))
    plan))

;; Return list of cold option keys whose resolved value changed between `old-plan` and `new-plan`
;; (catches both direct mutations AND transitive open-recursion `$computed` propagation!).
(def (feature-module-plan-cold-tainted-keys
       (cold-options : :list)
       (old-plan : feature-module-plan)
       (new-plan : feature-module-plan)) => :list
  (let lp ((ks cold-options) (acc '()))
    (if (null? ks)
      (reverse acc)
      (let* ((k  (car ks))
             (ov (feature-module-plan-option old-plan k '%absent))
             (nv (feature-module-plan-option new-plan k '%absent)))
        (lp (cdr ks) (if (equal? ov nv) acc (cons k acc)))))))

;; Fail-closed hot-reload evaluator: enforces `open_recursion_fixpoint_and_cold_taint_sound`
;; by rejecting any live `hot-swap? = #t` transition that mutates a cold topology option.
(def (eval-feature-module-graph-hot-reload
       (old-plan : feature-module-plan)
       (modules : :list)
       (cold-options : :list)
       (hot-swap? : :boolean := #t))
  (let-values (((ok? new-plan) (eval-feature-module-graph modules)))
    (if (not ok?)
      (values #f new-plan)
      (let ((tainted (if hot-swap?
                       (feature-module-plan-cold-tainted-keys cold-options old-plan new-plan)
                       '())))
        (if (pair? tainted)
          (values #f (make-feature-module-plan
                       (feature-module-plan-enabled-ids new-plan)
                       (feature-module-plan-options-ht new-plan)
                       #f
                       (list 'cold-option-tainted tainted)))
          (values #t new-plan))))))

(defsyntax (def-feature-assembly stx)
  (syntax-case stx ()
    ((_ name base: base-expr enable: ((slot-id feat-expr en-expr) ...))
     (let ((sids (syntax->list #'(slot-id ...))))
       (when (null? sids)
         (raise-syntax-error 'def-feature-assembly "enable list must be non-empty" stx #'name))
       (let ((seen (make-hash-table-eq)))
         (for-each
           (lambda (sid)
             (unless (identifier? sid)
               (raise-syntax-error 'def-feature-assembly "feature slot must be an identifier" stx sid))
             (let ((sym (syntax->datum sid)))
               (when (hash-key? seen sym)
                 (raise-syntax-error 'def-feature-assembly "duplicate feature slot in assembly" stx sid))
               (hash-put! seen sym #t)))
           sids))
       (let build ((clauses (syntax->list #'((slot-id feat-expr en-expr) ...)))
                   (acc     #'base-expr))
         (if (null? clauses)
           (with-syntax ((final-expr acc))
             #'(def name final-expr))
           (syntax-case (car clauses) ()
             ((s f e)
              (with-syntax ((acc-stx acc))
                (build (cdr clauses)
                       #'(apply-yuanxu-feature 'name 's f (and e #t) acc-stx)))))))))))

(def (protocol-pipeline-short-circuit val)
  (cons 'short-circuit val))

(def (protocol-pipeline-reject reason)
  (if (or (symbol? reason) (and (string? reason) (fx> (string-length reason) 0)))
    (cons 'reject reason)
    (cons 'reject 'invalid-reject-reason)))

(def (protocol-pipeline-result-tag res)
  (cond
   ((and (pair? res) (eq? (car res) 'short-circuit)) 'short-circuit)
   ((and (pair? res) (eq? (car res) 'reject))        'reject)
   (else 'continue)))

(def (protocol-snapshot-json-key-valid? k)
  (or (eq? k #f) (and (string? k) (fx> (string-length k) 0))))

(def StdProtocolsSyntaxContract.
  (.o module: 'std/protocols/syntax
      zero-ffi?: #t
      zero-closure-pipeline?: #t
      fail-closed-snapshot-validation?: #t
      short-circuit-ctor: protocol-pipeline-short-circuit
      reject-ctor: protocol-pipeline-reject
      result-tag: protocol-pipeline-result-tag
      json-key-valid?: protocol-snapshot-json-key-valid?))

(def *protocol-syntax-sealed?*
  (begin
    (force-object StdProtocolsSyntaxContract.)
    #t))

(def (protocol-syntax-sealed?)
  *protocol-syntax-sealed?*)
