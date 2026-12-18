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
          (force-object out)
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
