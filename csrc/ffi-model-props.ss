;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Macro-Expanded Read-Only `kont_model_t*` FFI Getters
;;; (`csrc/ffi-model-props.ss`, ADR-0053 Stage II).
;;;
;;; ZERO generated `.ss` files on disk, ZERO `string-append`: Gerbil's
;;; compile-time `defsyntax` macro reads `+model-prop-ffi-specs+` directly
;;; from `compiler/abi/spec-tables.ss` and expands into `(export ...)`,
;;; `(extern ...)`, and Gambit `(begin-foreign (namespace ...) (define ... (c-lambda ...)))`.

(import (for-syntax :tao3k/kontinuum/compiler/abi/spec-tables))

(defsyntax (define-model-prop-c-lambdas stx)
  (syntax-case stx ()
    ((ctx)
     (let* ((specs   +model-prop-ffi-specs+)
            (pspecs  +program-custody-ffi-specs+)
            (syms    (append (map car specs) (map car pspecs)))
            (defs    (map (lambda (sp)
                            `(define ,(car sp)
                               (c-lambda (kont_model_t*) ,(caddr sp) ,(cadr sp))))
                          specs))
            (pdefs   (map (lambda (sp)
                            `(define ,(car sp)
                               (c-lambda ,(caddr sp) ,(cadddr sp) ,(cadr sp))))
                          pspecs)))
       (datum->syntax
        #'ctx
        `(begin
           (export ,@syms)
           (extern ,@syms)
           (begin-foreign
             (c-declare "#include \"kont_abi.h\"")
             (c-declare "#include \"kont_program_budget.h\"")
             (c-define-type kont_model_t "kont_model_t")
             (c-define-type kont_model_t* (pointer kont_model_t))
             (namespace ("tao3k/kontinuum/csrc/ffi-model-props#" ,@syms))
             ,@defs
             ,@pdefs)))))))

(define-model-prop-c-lambdas)
