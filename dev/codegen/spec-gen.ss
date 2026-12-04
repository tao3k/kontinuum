#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source S-Expression C-AST Header Emitter (`dev/codegen/spec-gen.ss`).
;;;
;;; Scheme-side FFI bindings (`csrc/ffi-model-props.ss`) and Scheme constants
;;; (`compiler/graph-ir/dag-flags.ss`) are expanded directly at compile time
;;; via Gerbil `defsyntax` macros (ZERO generated `.ss` files on disk!).
;;;
;;; This tool builds structured S-expression C11 ASTs from the SAME single-source
;;; `compiler/abi/spec-tables.ss` and renders ONLY the standalone C11 `.h`
;;; header required by non-Gambit C11/Obj-C/CUDA/CBMC compilers via
;;; `compiler/abi/c-ast.ss`:
;;;   1. `csrc/include/kont_dag_flags_gen.h`
;;;
;;; Usage:
;;;   gxi dev/codegen/spec-gen.ss --write   # regenerate standalone C11 header
;;;   gxi dev/codegen/spec-gen.ss --check   # fail closed (exit 1) on any drift

(import "../../compiler/abi/spec-tables.ss"
        "../../compiler/abi/c-ast.ss")

(export main)

(def (dag-flags-c-ast)
  (let* ((fast-names (map car (filter (lambda (sp) (eq? (list-ref sp 3) 'fast-only)) +dag-flag-specs+)))
         (def-names  (map car (filter (lambda (sp) (eq? (list-ref sp 3) 'default))   +dag-flag-specs+)))
         (all-names  (map car +dag-flag-specs+))
         (flag-defs  (map (lambda (sp) `(c-define-bit ,(car sp) ,(caddr sp) ,(list-ref sp 4)))
                          +dag-flag-specs+)))
    `(c-header KONT_DAG_FLAGS_GEN_H
       ("AUTO-GENERATED via S-expr C-AST (`dev/codegen/spec-gen.ss`) — DO NOT HAND-EDIT."
        "Single-source Compute DAG flags, composite masks & C11 `_Static_assert` custody proofs.")
       (c-comment "Lowered Compute DAG execution feature flags (synthesized by Gerbil Scheme).")
       ,@flag-defs
       (c-blank)
       (c-define-mask KONT_DAG_FAST_ONLY_FLAGS_MASK ,@fast-names)
       (c-blank)
       (c-define-mask KONT_DAG_KNOWN_FLAGS_MASK ,@all-names)
       (c-blank)
       (c-define-mask KONT_DAG_DEFAULT_FLAGS ,@def-names)
       (c-blank)
       (c-static-assert-block
         ((== (bit-and KONT_DAG_DEFAULT_FLAGS KONT_DAG_FAST_ONLY_FLAGS_MASK) 0)
          "Audit0ULP default DAG flags must never include FastCommodity-only bits")
         ((== (bit-and KONT_DAG_REQUIRE_0ULP KONT_DAG_FAST_ONLY_FLAGS_MASK) 0)
          "KONT_DAG_REQUIRE_0ULP must be disjoint from FastCommodity-only bits")
         ((== (bit-and KONT_DAG_DEFAULT_FLAGS KONT_DAG_KNOWN_FLAGS_MASK) KONT_DAG_DEFAULT_FLAGS)
          "All default DAG flags must belong to KONT_DAG_KNOWN_FLAGS_MASK")
         ((== (bit-and KONT_DAG_FAST_ONLY_FLAGS_MASK KONT_DAG_KNOWN_FLAGS_MASK) KONT_DAG_FAST_ONLY_FLAGS_MASK)
          "All FastCommodity DAG flags must belong to KONT_DAG_KNOWN_FLAGS_MASK")
         ((!= (bit-and KONT_DAG_SCHEME_OWNED KONT_DAG_KNOWN_FLAGS_MASK) 0)
          "KONT_DAG_SCHEME_OWNED must belong to KONT_DAG_KNOWN_FLAGS_MASK")))))

(def (spec-limits-c-ast)
  (let ((defs (map (lambda (sp) `(c-define-u32 ,(car sp) ,(caddr sp) ,(cadddr sp)))
                   +spec-limit-specs+)))
    `(c-header KONT_SPEC_LIMITS_GEN_H
       ("AUTO-GENERATED via S-expr C-AST (`dev/codegen/spec-gen.ss`) — DO NOT HAND-EDIT."
        "Single-source Speculation & CopySpec buffer-capacity ABI limits (ADR-0072).")
       (c-comment "Static allocation upper bounds (runtime policy is governed by `kont_spec_policy_t`).")
       ,@defs
       (c-blank)
       (c-static-assert-block
         ((== KONT_SPEC_ALLOC_STRIDE (+ KONT_SPEC_ALLOC_MAX_W 1))
          "KONT_SPEC_ALLOC_STRIDE must equal KONT_SPEC_ALLOC_MAX_W + 1")
         ((>= KONT_SPEC_ALLOC_MAX_W 15)
          "KONT_SPEC_ALLOC_MAX_W must cover at least W=15")
         ((>= KONT_SPEC_ALLOC_MAX_NGRAM 2)
          "KONT_SPEC_ALLOC_MAX_NGRAM must cover at least bigram lookup")
         ((>= KONT_SPEC_ALLOC_MAX_REQS 1)
          "KONT_SPEC_ALLOC_MAX_REQS must be positive")))))

(def (read-file-string path)
  (if (file-exists? path)
    (call-with-input-file path (lambda (p) (read-line p #f)))
    #f))

(def (write-file-string path content)
  (call-with-output-file path (lambda (p) (display content p))))

(def (main . args)
  (let* ((mode (if (and (pair? args) (string=? (car args) "--write")) 'write 'check))
         (targets
          (list (cons "csrc/include/kont_dag_flags_gen.h"    (render-c-ast (dag-flags-c-ast)))
                (cons "csrc/include/kont_spec_limits_gen.h"  (render-c-ast (spec-limits-c-ast))))))
    (if (eq? mode 'write)
      (begin
        (for-each (lambda (kv)
                    (write-file-string (car kv) (cdr kv))
                    (displayln "[c-ast] wrote " (car kv)))
                  targets)
        (displayln "SPEC_GEN_WRITE_OK (c_headers=" (length targets)
                   " scheme_macros=2 dag_flags=" (length +dag-flag-specs+)
                   " model_props=" (length +model-prop-ffi-specs+) ")"))
      (let ((drifted '()))
        (for-each (lambda (kv)
                    (let ((cur (read-file-string (car kv))))
                      (unless (and (string? cur) (string=? cur (cdr kv)))
                        (set! drifted (cons (car kv) drifted)))))
                  targets)
        (if (pair? drifted)
          (begin
            (for-each (lambda (p) (displayln "[c-ast] DRIFT: " p)) (reverse drifted))
            (exit 1))
          (displayln "SPEC_GEN_CHECK_OK (c_headers=" (length targets)
                     " scheme_macros=2 dag_flags=" (length +dag-flag-specs+)
                     " model_props=" (length +model-prop-ffi-specs+) ")"))))))
