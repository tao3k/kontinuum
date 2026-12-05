;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lisp-Native Gerbil Compile-Time Macro for Zero-Boilerplate Yuanxu Interface
;;; Export Forwarding (`compiler/abi/interface-macro.ss`, ADR-0054 Stage IV).
;;;
;;; Replaces repetitive manual `name: impl.name` slot forwarding across Yuanxu
;;; `interface.ss` files with an explicit single-list declaration:
;;;   (export-impl-slots impl. fn-a fn-b ...)
;;; expanding at compile time into:
;;;   (.o fn-a: impl.fn-a fn-b: impl.fn-b ...)
;;; while preserving full POO/Yuanxu `scope-contract`, tags, and extensibility.

(import (only-in :clan/poo/object .o))

(export export-impl-slots)

(defsyntax (export-impl-slots stx)
  (syntax-case stx ()
    ((ctx prefix sym ...)
     (let* ((pfx-str (symbol->string (syntax->datum #'prefix)))
            (syms    (syntax->datum #'(sym ...)))
            (kv-pairs
             (let lp ((xs syms) (acc '()))
               (if (null? xs)
                 (reverse acc)
                 (let* ((s     (car xs))
                        (s-str (symbol->string s))
                        (kw    (string->keyword s-str))
                        (ref   (string->symbol (string-append pfx-str s-str))))
                   (lp (cdr xs) (cons ref (cons kw acc))))))))
       (datum->syntax #'ctx `(.o ,@kv-pairs))))))
