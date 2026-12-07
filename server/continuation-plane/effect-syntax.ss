;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Compile-Time `gxc` Macro Frontend for Static 4-Mode Delimited
;;; Prompt Specialization & `Frame Demand Descriptor` Emission
;;; (`server/continuation-plane/effect-syntax.ss`, C5 Compiler Pass C).
;;;
;;; Executes `runtime/concurrency/prompt-compiler.ss` at **macro-expansion time**
;;; (`for-syntax`):
;;;   1. `with-certified-effects` — statically classifies every `(tag (arg k) body ...)`
;;;      clause via the Lean-verified `KUse` lattice (`ContinuationEpochHeaderSafety.lean`
;;;      Thm 5), lowers `'tail-resumptive` clauses via Koka `strip-tail-k-call` to
;;;      zero-capture `tail-effect-handler`, lowers `'abort-only` to zero-capture
;;;      `abort-effect-handler`, and selects `'tail | 'fast-abort | 'full` at
;;;      compile time (`with-effect-handlers/kind` — zero runtime hash scan!).
;;;   2. `certified-effects-manifest` — returns the compile-time quoted manifest
;;;      `((dispatch-kind . KIND) (modes . ((tag . mode) ...)) (digest . "fnv64:..."))`.
;;;   3. `with-certified-frame` — statically computes `(read-set, dep-positions,
;;;      opaque-top?, code-digest)` at compile time (`Lean Thm 6`, auto-widening
;;;      ANY indirect/FFI/unknown callee to `opaque-top? = #t`!) and emits a single
;;;      O(1) pre-built `with-frame-static-descriptor` mark.

(import (for-syntax :tao3k/kontinuum/runtime/concurrency/prompt-compiler)
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/server/continuation-plane/effect-handlers)

(export with-certified-effects
        certified-effects-manifest
        with-certified-frame)

(begin-syntax
  (def (%parse-effect-clause stx cl-stx)
    (syntax-case cl-stx ()
      ((tag (arg k) body0 body ...)
       (let* ((t-sym (stx-e #'tag))
              (a-sym (stx-e #'arg))
              (k-sym (stx-e #'k))
              (b-dat (syntax->datum #'(body0 body ...))))
         (unless (and (symbol? t-sym) (symbol? a-sym) (symbol? k-sym))
           (raise-syntax-error #f "effect clause requires symbolic tag, arg, and k" stx cl-stx))
         (let ((mode (classify-handler-clause k-sym b-dat)))
           (list t-sym #'arg #'k #'(body0 body ...) b-dat mode))))
      (_
       (raise-syntax-error #f "expected effect clause (tag (arg k) body ...)" stx cl-stx))))

  (def (%lower-effect-clause kw-id parsed)
    (let* ((t-sym  (list-ref parsed 0))
           (arg-id (list-ref parsed 1))
           (k-id   (list-ref parsed 2))
           (body-s (list-ref parsed 3))
           (b-dat  (list-ref parsed 4))
           (mode   (list-ref parsed 5))
           (k-sym  (stx-e k-id)))
      (case mode
        ((tail-resumptive)
         (let* ((stripped-dat
                 (let lp ((xs b-dat))
                   (cond
                    ((null? xs) '())
                    ((null? (cdr xs)) (list (strip-tail-k-call k-sym (car xs))))
                    (else (cons (car xs) (lp (cdr xs)))))))
                (stripped-stx (datum->syntax arg-id stripped-dat)))
           (with-syntax ((tag-d (datum->syntax kw-id t-sym))
                         (a arg-id)
                         ((sb ...) stripped-stx))
             #'(cons 'tag-d (make-tail-effect-handler (lambda (a) sb ...))))))
        ((abort-only)
         (with-syntax ((tag-d (datum->syntax kw-id t-sym))
                       (a arg-id)
                       ((b ...) body-s))
           #'(cons 'tag-d (make-abort-effect-handler (lambda (a) b ...)))))
        (else
         ;; `'one-shot` or `'multi-shot`: bind `k` to live `effect-continuation`.
         (with-syntax ((tag-d (datum->syntax kw-id t-sym))
                       (a arg-id)
                       (k k-id)
                       ((b ...) body-s))
           #'(cons 'tag-d (lambda (a k) b ...))))))))

(defsyntax (certified-effects-manifest stx)
  (syntax-case stx ()
    ((kw (clause ...))
     (let* ((parsed (map (lambda (c) (%parse-effect-clause stx c))
                         (syntax->list #'(clause ...))))
            (modes  (map (lambda (p) (cons (list-ref p 0) (list-ref p 5))) parsed))
            (dkind  (classify-handler-table-kind (map cdr modes)))
            (digest (compute-frame-ast-digest
                      (cons dkind (map (lambda (p) (list (list-ref p 0) (list-ref p 5) (list-ref p 4)))
                                       parsed)))))
       (with-syntax ((manifest (datum->syntax #'kw
                                 `((dispatch-kind . ,dkind)
                                   (modes . ,modes)
                                   (digest . ,digest)))))
         #''manifest)))))

(defsyntax (with-certified-effects stx)
  (syntax-case stx ()
    ((kw (clause ...) body0 body ...)
     (let* ((parsed  (map (lambda (c) (%parse-effect-clause stx c))
                          (syntax->list #'(clause ...))))
            (dkind   (classify-handler-table-kind (map (lambda (p) (list-ref p 5)) parsed)))
            (lowered (map (lambda (p) (%lower-effect-clause #'kw p)) parsed)))
       (with-syntax ((k-sym (datum->syntax #'kw dkind))
                     ((entry ...) lowered))
         #'(with-effect-handlers/kind
             'k-sym
             (make-effect-handler-table entry ...)
             (lambda () body0 body ...)
             'kont-certified-effect-prompt
             #t))))))

;; Compile-time static `Frame Demand Descriptor` attachment (`Lean Thm 6`):
;;   `(with-certified-frame (schema-epoch (pure-sym ...) (extra-read ...)) body0 body ...)`
;; Computes `(reads, dep-positions, opaque-top?, fnv64-digest)` at `gxc` compile time!
(defsyntax (with-certified-frame stx)
  (syntax-case stx ()
    ((kw (schema-epoch (pure-sym ...) (extra-read ...)) body0 body ...)
     (let* ((ep-d    (syntax->datum #'schema-epoch))
            (pure-d  (syntax->datum #'(pure-sym ...)))
            (extra-d (syntax->datum #'(extra-read ...)))
            (body-d  (syntax->datum #'(body0 body ...))))
       (unless (and (fixnum? ep-d) (fx>= ep-d 0))
         (raise-syntax-error #f "schema-epoch must be a non-negative fixnum literal" stx #'schema-epoch))
       (let-values (((reads dpos opaque?) (analyze-frame-demand-ast body-d pure-d)))
         (let ((all-reads reads)
               (all-dpos  dpos))
           (for-each
             (lambda (k)
               (unless (member k all-reads)
                 (set! all-reads (append all-reads (list k))))
               (unless (assoc k all-dpos)
                 (set! all-dpos (cons (cons k 0) all-dpos))))
             extra-d)
           (let ((dig (compute-frame-ast-digest body-d)))
             (with-syntax ((r-lit  (datum->syntax #'kw all-reads))
                           (op-lit (datum->syntax #'kw opaque?))
                           (dg-lit (datum->syntax #'kw dig))
                           (ep-lit (datum->syntax #'kw ep-d))
                           (dp-lit (datum->syntax #'kw all-dpos)))
               #'(with-frame-static-descriptor
                   (make-frame-demand-descriptor 'r-lit 'op-lit 0 0 0 'dg-lit ep-lit '() 'dp-lit)
                   (lambda () body0 body ...))))))))))
