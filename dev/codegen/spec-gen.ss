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

(def (dtype-cap-mask caps)
  (let ((bits '((tiled-amx      . 1)
                (fused-swiglu   . 2)
                (fused-multi    . 4)
                (fast-b1-gemv   . 8)
                (fast-b1-swiglu . 16)
                (fast-b1-multi  . 32)
                (audit-0ulp     . 64))))
    (let lp ((xs caps) (acc 0))
      (if (null? xs)
        acc
        (let ((kv (assq (car xs) bits)))
          (unless kv (error "Unknown dtype capability symbol" (car xs)))
          (lp (cdr xs) (bitwise-ior acc (cdr kv))))))))

(def (dtype-matrix-c-ast)
  (let* ((n (length +dtype-capability-specs+))
         (x-rows
          (map (lambda (row)
                 (list `(int ,(list-ref row 0))
                       (string->symbol (list-ref row 2))
                       (list-ref row 3)
                       (string->symbol (list-ref row 4))
                       (string->symbol (list-ref row 5))
                       `(u ,(list-ref row 7))
                       `(u ,(list-ref row 8))
                       `(u ,(dtype-cap-mask (list-ref row 9)))))
               +dtype-capability-specs+))
         (tiled-msl-rows
          (map (lambda (row)
                 (list (string->symbol (list-ref row 3))
                       (string->symbol (list-ref row 4))))
               +dtype-capability-specs+))
         (fast-msl-rows
          (map (lambda (row)
                 (list (string->symbol (list-ref row 3))
                       (string->symbol (list-ref row 5))))
               (filter (lambda (row) (not (eq? (list-ref row 6) 'specialized)))
                       +dtype-capability-specs+)))
         (slot-if-stmts
          (map (lambda (row)
                 `(if (== w_dt ,(string->symbol (list-ref row 2)))
                    ((return (int ,(list-ref row 0))))))
               +dtype-capability-specs+))
         (caps-if-stmts
          (map (lambda (row)
                 `(if (== w_dt ,(string->symbol (list-ref row 2)))
                    ((return (u ,(dtype-cap-mask (list-ref row 9)))))))
               +dtype-capability-specs+))
         (fast-rpt-if-stmts
          (map (lambda (row)
                 `(if (== w_dt ,(string->symbol (list-ref row 2)))
                    ((return (u ,(if (eq? (list-ref row 6) 'coalesced-1sg2r) 8 4))))))
               +dtype-capability-specs+))
         (fast-tgx-if-stmts
          (map (lambda (row)
                 `(if (== w_dt ,(string->symbol (list-ref row 2)))
                    ((return (u ,(if (eq? (list-ref row 6) 'coalesced-1sg2r) 128 32))))))
               +dtype-capability-specs+)))
    `(c-header KONT_DTYPE_MATRIX_GEN_H
       ("AUTO-GENERATED via S-expr C-AST (`dev/codegen/spec-gen.ss`) — DO NOT HAND-EDIT."
        "Single-source Frontier / Quantized Weight Dtype Capability Matrix (POO/MOP Plane-1 -> Plane-3)."
        "Eliminates all hardcoded `[7]`, `ext_names[7]`, `dtypes[7]`, `switch (w_dt)`, and hand-typed MSL lists.")
       (c-include "\"kont_tensor.h\"")
       (c-include "<stdint.h>")
       (c-blank)
       (c-define-u32 KONT_EXT_DTYPE_COUNT ,n "Total frontier/quantized weight dtypes in matrix")
       (c-blank)
       (c-define-bit KONT_DCAP_TILED_AMX      0 "Tiled AMX GEMM family")
       (c-define-bit KONT_DCAP_FUSED_SWIGLU   1 "Fused Gate+Up+SwiGLU AMX family")
       (c-define-bit KONT_DCAP_FUSED_MULTI    2 "Fused Multi-Proj (2..4) AMX family")
       (c-define-bit KONT_DCAP_FAST_B1_GEMV   3 "FastCommodity B=1 zero-SRAM GEMV")
       (c-define-bit KONT_DCAP_FAST_B1_SWIGLU 4 "FastCommodity B=1 zero-SRAM Fused SwiGLU")
       (c-define-bit KONT_DCAP_FAST_B1_MULTI  5 "FastCommodity B=1 zero-SRAM Fused Multi-Proj")
       (c-define-bit KONT_DCAP_AUDIT_0ULP     6 "Certified Audit0ULP baseline")
       (c-blank)
       (c-define-mask KONT_DCAP_ALL_FRONTIER
         KONT_DCAP_TILED_AMX KONT_DCAP_FUSED_SWIGLU KONT_DCAP_FUSED_MULTI
         KONT_DCAP_FAST_B1_GEMV KONT_DCAP_FAST_B1_SWIGLU KONT_DCAP_FAST_B1_MULTI
         KONT_DCAP_AUDIT_0ULP)
       (c-blank)
       (c-comment "X(slot, c_enum, msl_name, tiled_loader, fast_loader, block_elems, max_sram, cap_mask)")
       (c-define-xmacro KONT_FOR_EACH_EXT_DTYPE X ,@x-rows)
       (c-blank)
       (c-comment "Generated MSL kernel instantiation strings (zero hand-typed dtype lists in shaders).")
       (c-define-msl-insts KONT_MSL_EXT_TILED_INSTANTIATIONS KONT_DEFINE_EXT_TILED_KERNELS ,@tiled-msl-rows)
       (c-blank)
       (c-define-msl-insts KONT_MSL_EXT_FUSED_INSTANTIATIONS KONT_DEFINE_EXT_FUSED_KERNELS ,@tiled-msl-rows)
       (c-blank)
       (c-define-msl-insts KONT_MSL_EXT_FAST_DECODE_INSTANTIATIONS KONT_DEFINE_FAST_DECODE_KERNELS ,@fast-msl-rows)
       (c-blank)
       (c-inline-fn int kont_dtype_matrix_ext_slot ((kont_dtype_t w_dt))
         ,@slot-if-stmts
         (return (int -1)))
       (c-blank)
       (c-inline-fn uint32_t kont_dtype_matrix_caps ((kont_dtype_t w_dt))
         ,@caps-if-stmts
         (return (u 0)))
       (c-blank)
       (c-inline-fn uint32_t kont_dtype_fast_rows_per_tg ((kont_dtype_t w_dt))
         ,@fast-rpt-if-stmts
         (return (u 4)))
       (c-blank)
       (c-inline-fn uint32_t kont_dtype_fast_tg_threads ((kont_dtype_t w_dt))
         ,@fast-tgx-if-stmts
         (return (u 32)))
       (c-blank)
       (c-inline-fn uint64_t kont_dtype_effective_scale_off
                    ((kont_dtype_t w_dt) (uint64_t scale_off) (uint32_t N) (uint32_t K))
         (if (and (== w_dt KONT_DTYPE_Q4_0) (== scale_off (u 0)))
           ((return (shr (* (cast uint64_t N) (cast uint64_t K)) (u 1)))))
         (return scale_off))
       (c-blank)
       (c-static-assert-block
         ((== KONT_EXT_DTYPE_COUNT ,n)
          "KONT_EXT_DTYPE_COUNT must match single-source +dtype-capability-specs+")
         ((!= (bit-and KONT_DCAP_ALL_FRONTIER KONT_DCAP_AUDIT_0ULP) 0)
          "All frontier dtypes must certify Audit0ULP baseline")))))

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
                (cons "csrc/include/kont_spec_limits_gen.h"  (render-c-ast (spec-limits-c-ast)))
                (cons "csrc/include/kont_dtype_matrix_gen.h" (render-c-ast (dtype-matrix-c-ast))))))
    (if (eq? mode 'write)
      (begin
        (for-each (lambda (kv)
                    (write-file-string (car kv) (cdr kv))
                    (displayln "[c-ast] wrote " (car kv)))
                  targets)
        (displayln "SPEC_GEN_WRITE_OK (c_headers=" (length targets)
                   " scheme_macros=2 dag_flags=" (length +dag-flag-specs+)
                   " model_props=" (length +model-prop-ffi-specs+)
                   " ext_dtypes=" (length +dtype-capability-specs+) ")"))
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
                     " model_props=" (length +model-prop-ffi-specs+)
                     " ext_dtypes=" (length +dtype-capability-specs+) ")"))))))
