;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Macro-Expanded Compute DAG Flags & Masks
;;; (`compiler/graph-ir/dag-flags.ss`, ADR-0053 Stage II).
;;;
;;; ZERO generated `.ss` files on disk: Gerbil `defsyntax` expands directly from
;;; the single-source S-expr table `+dag-flag-specs+` in `compiler/abi/spec-tables.ss`.

(import (for-syntax :tao3k/kontinuum/compiler/abi/spec-tables))

(declare (block) (standard-bindings) (extended-bindings))

(defsyntax (define-dag-flags-from-spec stx)
  (syntax-case stx ()
    ((ctx)
     (let* ((specs +dag-flag-specs+)
            (seen-bits (make-hash-table-eq))
            (_ (for-each
                 (lambda (sp)
                   (let ((bit (caddr sp))
                         (cat (list-ref sp 3)))
                     (unless (and (fixnum? bit) (fx>= bit 0) (fx< bit 32))
                       (raise-syntax-error 'define-dag-flags-from-spec
                         "DAG flag bit position out of [0,31]" sp))
                     (when (hash-key? seen-bits bit)
                       (raise-syntax-error 'define-dag-flags-from-spec
                         "Duplicate DAG flag bit position" sp))
                     (unless (memq cat '(default fast-only custody ownership))
                       (raise-syntax-error 'define-dag-flags-from-spec
                         "Unknown DAG flag category" sp))
                     (hash-put! seen-bits bit cat)))
                 specs))
            (flag-syms (map (lambda (sp) (string->symbol (cadr sp))) specs))
            (flag-defs (map (lambda (sp)
                              `(def ,(string->symbol (cadr sp))
                                 ,(arithmetic-shift 1 (caddr sp))))
                            specs))
            (fast-syms (map (lambda (sp) (string->symbol (cadr sp)))
                            (filter (lambda (sp) (eq? (list-ref sp 3) 'fast-only)) specs)))
            (def-syms  (map (lambda (sp) (string->symbol (cadr sp)))
                            (filter (lambda (sp) (eq? (list-ref sp 3) 'default)) specs)))
            (cust-syms (map (lambda (sp) (string->symbol (cadr sp)))
                            (filter (lambda (sp) (eq? (list-ref sp 3) 'custody)) specs)))
            (own-syms  (map (lambda (sp) (string->symbol (cadr sp)))
                            (filter (lambda (sp) (eq? (list-ref sp 3) 'ownership)) specs)))
            (sym-bit-pairs
             (map (lambda (sp) (cons (string->symbol (cadr sp)) (arithmetic-shift 1 (caddr sp))))
                  specs))
            (cat-vec
             (let ((v (make-vector 32 #f)))
               (for-each (lambda (sp) (vector-set! v (caddr sp) (list-ref sp 3))) specs)
               v)))
       (datum->syntax
        #'ctx
        `(begin
           (export ,@flag-syms
                   +dag-flag-count+
                   +dag-fast-only-flags-mask+
                   +dag-default-flags+
                   +dag-custody-flags-mask+
                   +dag-ownership-flags-mask+
                   +dag-known-flags-mask+
                   dag-flags-known?
                   dag-flags-audit-0ulp-safe?
                   dag-flags-strip-fast-only
                   dag-flags-enforce-0ulp
                   dag-flag-bit-for-symbol
                   dag-flag-category-for-bit
                   dag-flags-masks-disjoint?)
           ,@flag-defs
           (def +dag-flag-count+ ,(length specs))
           (def +dag-fast-only-flags-mask+ (bitwise-ior ,@fast-syms))
           (def +dag-default-flags+ (bitwise-ior ,@def-syms))
           (def +dag-custody-flags-mask+ (bitwise-ior ,@cust-syms))
           (def +dag-ownership-flags-mask+ (bitwise-ior ,@own-syms))
           (def +dag-known-flags-mask+
             (bitwise-ior +dag-default-flags+
                          +dag-custody-flags-mask+
                          +dag-fast-only-flags-mask+
                          +dag-ownership-flags-mask+))
           (def +dag-flag-symbol->bit-lut+
             (let ((ht (make-hash-table-eq size: 64)))
               (for-each (lambda (p) (hash-put! ht (car p) (cdr p))) ',sym-bit-pairs)
               ht))
           (def +dag-bit->category-vec+ ',cat-vec)))))))

(define-dag-flags-from-spec)

(def +dag-u32-mask+ #xFFFFFFFF)

(def (dag-flags-known? flags) => :boolean
  (and (integer? flags)
       (exact? flags)
       (>= flags 0)
       (<= flags +dag-u32-mask+)
       (= (bitwise-and flags (bitwise-not +dag-known-flags-mask+)) 0)))

(def (dag-flags-audit-0ulp-safe? flags) => :boolean
  (and (dag-flags-known? flags)
       (or (= (bitwise-and flags +dag-require-0ulp+) 0)
           (= (bitwise-and flags +dag-fast-only-flags-mask+) 0))))

(def (dag-flags-strip-fast-only flags)
  (unless (dag-flags-known? flags)
    (error "dag-flags-strip-fast-only: unknown or out-of-range DAG flags mask" flags))
  (bitwise-and flags (bitwise-not +dag-fast-only-flags-mask+)))

(def (dag-flags-enforce-0ulp flags)
  (unless (dag-flags-known? flags)
    (error "dag-flags-enforce-0ulp: unknown or out-of-range DAG flags mask" flags))
  (bitwise-ior (bitwise-and flags (bitwise-not +dag-fast-only-flags-mask+))
               +dag-require-0ulp+))

(def (dag-flag-bit-for-symbol sym)
  (and (symbol? sym) (hash-get +dag-flag-symbol->bit-lut+ sym)))

(def (dag-flag-category-for-bit bit)
  (and (fixnum? bit) (fx>= bit 0) (fx< bit 32)
       (vector-ref +dag-bit->category-vec+ bit)))

(def (dag-flags-masks-disjoint?) => :boolean
  (and (= (bitwise-and +dag-default-flags+ +dag-fast-only-flags-mask+) 0)
       (= (bitwise-and +dag-default-flags+ +dag-custody-flags-mask+) 0)
       (= (bitwise-and +dag-default-flags+ +dag-ownership-flags-mask+) 0)
       (= (bitwise-and +dag-fast-only-flags-mask+ +dag-custody-flags-mask+) 0)
       (= (bitwise-and +dag-fast-only-flags-mask+ +dag-ownership-flags-mask+) 0)
       (= (bitwise-and +dag-custody-flags-mask+ +dag-ownership-flags-mask+) 0)
       (fx= (hash-length +dag-flag-symbol->bit-lut+) +dag-flag-count+)))
