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

(defsyntax (define-dag-flags-from-spec stx)
  (syntax-case stx ()
    ((ctx)
     (let* ((specs +dag-flag-specs+)
            (flag-syms (map (lambda (sp) (string->symbol (cadr sp))) specs))
            (flag-defs (map (lambda (sp)
                              `(def ,(string->symbol (cadr sp))
                                 ,(arithmetic-shift 1 (caddr sp))))
                            specs))
            (fast-syms (map (lambda (sp) (string->symbol (cadr sp)))
                            (filter (lambda (sp) (eq? (list-ref sp 3) 'fast-only)) specs)))
            (def-syms  (map (lambda (sp) (string->symbol (cadr sp)))
                            (filter (lambda (sp) (eq? (list-ref sp 3) 'default)) specs))))
       (datum->syntax
        #'ctx
        `(begin
           (export ,@flag-syms
                   +dag-fast-only-flags-mask+
                   +dag-default-flags+
                   +dag-known-flags-mask+)
           ,@flag-defs
           (def +dag-fast-only-flags-mask+ (bitwise-ior ,@fast-syms))
           (def +dag-default-flags+ (bitwise-ior ,@def-syms))
           (def +dag-known-flags-mask+
             (bitwise-ior +dag-default-flags+
                          +dag-require-0ulp+
                          +dag-fast-only-flags-mask+
                          +dag-scheme-owned+))))))))

(define-dag-flags-from-spec)
