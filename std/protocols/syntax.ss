;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; High-Level Hygienic Gerbil Macros for `Std.Protocols`
;;; (`std/protocols/syntax.ss`, ADR-0202 Wave-15).
;;;
;;; Strictly structural syntax sugar that CANNOT be expressed via keyword-slot
;;; inheritance (`docs/architecture/poo-mop-coding-style.org §2.3`):
;;;   1. `defprotocol-snapshot`: Emits a Plane-3 `defstruct ... final: #t`,
;;;      a `:std/encoding/json` `{:json ...}` `defmethod` backed by `:std/list/walist`
;;;      (zero hand-written JSON strings!), and a fail-closed `make-<name>/checked`
;;;      constructor in one concise declarative form.
;;;   2. `defpipeline-chain`: Compiles a sequence of epistemic stages into a
;;;      zero-closure short-circuiting unboxed evaluation chain.
;;;
;;; Strictly ZERO C/FFI imports.

(import :std/list/walist
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod)
        "types.ss")

(export defprotocol-snapshot
        defpipeline-chain
        defmethod/tracked)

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
                    (let expand-stages ((c #'ctx-var) (rest (syntax->list #'(stage0 stage ...))))
                      (if (null? rest)
                        c
                        (with-syntax ((c c)
                                      (cur (car rest))
                                      (body (expand-stages #'ctx-var (cdr rest))))
                          #'(let ((res (let ((ctx-var c)) cur)))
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
