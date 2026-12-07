#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Scheme S-Expr -> C11 AST Zero-String ABI Header Emitter
;;; (`dev/codegen/idwr-scheme-abi-gen.ss`, `REQ-IDWR-102`).
;;;
;;; Uses `:tao3k/kontinuum/compiler/abi/c-ast` (`c-header->c-tree` + `render-c-ast`)
;;; so ALL pure-numeric Scheme<->C wire layouts (OpenJev-4B 30-tensor slot indices,
;;; GGUF sparse-pager / dense-router / embd-head tensor wire strides, Qwen4 config
;;; wire layout, and compile-time `_Static_assert` guards) are synthesized from ONE
;;; canonical Scheme table with ZERO hand-written C ABI drift.
;;;
;;; Usage:
;;;   gxi dev/codegen/idwr-scheme-abi-gen.ss --write
;;;   gxi dev/codegen/idwr-scheme-abi-gen.ss --check

(import "../../compiler/abi/c-ast.ss")

(export +idwr-scheme-abi-constants+
        idwr-scheme-abi-c-ast
        main)

;; Canonical pure-numeric ABI constants shared identically by Scheme & C11.
;; Format: `(c-macro value comment)`
(def +idwr-scheme-abi-constants+
  '(;; 1. OpenJev-4B 30-tensor safetensors zero-string slot table (Wave 1.1)
    ("KONT_IDWR_OJ_SLOT_Q_PROJ_W"      0  "question_projection.weight [512, 2560]")
    ("KONT_IDWR_OJ_SLOT_Q_PROJ_B"      1  "question_projection.bias [512]")
    ("KONT_IDWR_OJ_SLOT_O_PROJ_W"      2  "option_projection.weight [512, 2560]")
    ("KONT_IDWR_OJ_SLOT_O_PROJ_B"      3  "option_projection.bias [512]")
    ("KONT_IDWR_OJ_SLOT_Q_COMPAT_W"    4  "question_compatibility.weight [512, 512]")
    ("KONT_IDWR_OJ_SLOT_O_COMPAT_W"    5  "option_compatibility.weight [512, 512]")
    ("KONT_IDWR_OJ_BASE_TENSORS"       6  "Fixed global projection/compat tensors before set blocks")
    ("KONT_IDWR_OJ_BLOCK_TENSORS"     12  "Tensors per OpenJev set-interactor transformer block")
    ("KONT_IDWR_OJ_TENSOR_COUNT"      30  "Total OpenJev-4B decision_head tensors (6 + 2 * 12)")
    ("KONT_IDWR_OJ_SPAN_WORDS"         2  "u64 words per tensor span: (byte_off, byte_len)")

    ;; 2. GGUF Sparse Pager flat u64 tensor wire row (Wave 1.2)
    ("KONT_IDWR_GGUF_STRATUM_SPINE"    0  "Always-resident or dense spine tensor stratum")
    ("KONT_IDWR_GGUF_STRATUM_EXPERT"   1  "Sparse routed MoE expert tensor stratum")
    ("KONT_IDWR_GGUF_STRATUM_PLE"      2  "Cold per-layer token embedding (PLE) stratum")
    ("KONT_IDWR_GGUF_ROLE_OTHER"       0  "Non-expert or general dense tensor role")
    ("KONT_IDWR_GGUF_ROLE_GATE"        1  "Routed MoE gate projection tensor")
    ("KONT_IDWR_GGUF_ROLE_UP"          2  "Routed MoE up projection tensor")
    ("KONT_IDWR_GGUF_ROLE_DOWN"        3  "Routed MoE down projection tensor")
    ("KONT_IDWR_GGUF_ROLE_GATE_UP"     4  "Fused routed MoE gate+up projection tensor")
    ("KONT_IDWR_GGUF_ROW_U64_WORDS"    6  "Packed u64 words per GGUF tensor row in Scheme->C ABI")

    ;; 3. Zero-Copy Dense Router per-layer wire layout (Wave 1.2)
    ("KONT_IDWR_ZDR_TLOC_U64_WORDS"    4  "u64 words per tensor loc: (off, len, d0|d1<<32, dt|pres<<32)")
    ("KONT_IDWR_ZDR_LAYER_U64_WORDS"  17  "u64 words per layer: 4 tlocs (16) + layer_dense_bytes (1)")

    ;; 4. Zero-Copy Embd + LM-Head pair wire layout (Wave 1.2)
    ("KONT_IDWR_ZCH_PAIR_U64_WORDS"   10  "u64 words: embd(off,d0,d1,dt,pres) + head(off,d0,d1,dt,pres)")

    ;; 5. Spectral Basis pair wire layout (Wave 1.2)
    ("KONT_IDWR_SB_META_U64_WORDS"    10  "u64 words: router(off,d0,d1,dt,0) + exp(off,d0,d1,d2,dt)")

    ;; 6. Qwen4 config.json Scheme->C pure-numeric wire layout (Wave 2)
    ("KONT_IDWR_QWEN4_WIRE_U32_WORDS"   25  "Pure u32 config fields validated from Scheme Record Contract")
    ("KONT_IDWR_SCHEME_ABI_VERSION"      1  "REQ-IDWR-102 zero-string Scheme->C numeric ABI version")

    ;; 7. Pre-Planned Scheme->C MoE Wavefront ABI layout (REQ-IDWR-103)
    ("KONT_IDWR_PREPLAN_MAX_SPINE"       4  "Max Tier-0 persistent spine slots per layer in pre-plan")
    ("KONT_IDWR_PREPLAN_MAX_COLD"        6  "Max Tier-1 cold expert IDs per layer in pre-plan")
    ("KONT_IDWR_PREPLAN_HDR_WORDS"       3  "Header u32 words per layer: (k_disp, n_spine, n_cold)")
    ("KONT_IDWR_PREPLAN_LAYER_WORDS"    13  "Total u32 words per layer: 3 hdr + 4 spine slots + 6 cold eids")
    ("KONT_IDWR_PREPLAN_ABI_VERSION"     1  "REQ-IDWR-103 Scheme-planned MoE wavefront ABI version")))

(def (idwr-scheme-abi-c-ast)
  (let ((defs (map (lambda (sp) `(c-define-u32 ,(car sp) ,(cadr sp) ,(caddr sp)))
                   +idwr-scheme-abi-constants+)))
    `(c-header KONT_IDWR_SCHEME_ABI_GEN_H
       ("AUTO-GENERATED via S-expr C-AST (`dev/codegen/idwr-scheme-abi-gen.ss`) — DO NOT HAND-EDIT."
        "Single-source REQ-IDWR-102..103 Zero-String Pure-Numeric Scheme<->C ABI & `_Static_assert` proofs.")
       (c-comment "Pure-numeric Scheme->C ABI slot indices, wire strides, and taxonomy enum IDs.")
       ,@defs
       (c-blank)
       (c-static-assert-block
         ((== KONT_IDWR_OJ_TENSOR_COUNT (+ KONT_IDWR_OJ_BASE_TENSORS (* 2 KONT_IDWR_OJ_BLOCK_TENSORS)))
          "OpenJev tensor count must equal 6 base + 2 * 12 block tensors")
         ((== KONT_IDWR_ZDR_LAYER_U64_WORDS (+ (* 4 KONT_IDWR_ZDR_TLOC_U64_WORDS) 1))
          "Dense router layer wire stride must equal 4 tensor locs + 1 dense_bytes word")
         ((== KONT_IDWR_GGUF_ROW_U64_WORDS 6)
          "GGUF sparse-pager wire row must remain exactly 6 u64 words (48 bytes)")
         ((== KONT_IDWR_ZCH_PAIR_U64_WORDS 10)
          "Zero-copy embd+head pair wire must remain exactly 10 u64 words")
         ((== KONT_IDWR_SB_META_U64_WORDS 10)
          "Spectral basis pair wire must remain exactly 10 u64 words")
         ((== KONT_IDWR_QWEN4_WIRE_U32_WORDS 25)
          "Qwen4 config wire vector must remain exactly 25 u32 words")
         ((== KONT_IDWR_PREPLAN_LAYER_WORDS (+ KONT_IDWR_PREPLAN_HDR_WORDS (+ KONT_IDWR_PREPLAN_MAX_SPINE KONT_IDWR_PREPLAN_MAX_COLD)))
          "Pre-planned MoE layer metadata stride must equal 3 header + 4 spine + 6 cold u32 words")))))

(def +repo-root+
  (path-normalize (path-expand "../.." (path-directory (this-source-file)))))

(def +target-header+
  (path-expand "csrc/include/kont_idwr_scheme_abi_gen.h" +repo-root+))

(def (render-header-text)
  (render-c-ast (c-header->c-tree (idwr-scheme-abi-c-ast))))

(def (main . args)
  (let* ((mode (if (pair? args) (car args) "--check"))
         (want (render-header-text)))
    (cond
     ((string=? mode "--write")
      (call-with-output-file +target-header+ (lambda (p) (display want p)))
      (displayln "[idwr-scheme-abi-gen] wrote " +target-header+
                 " (" (string-length want) " bytes)"))
     ((string=? mode "--check")
      (let ((cur (and (file-exists? +target-header+)
                      (call-with-input-file +target-header+ (lambda (p) (read-line p #f))))))
        (unless (and (string? cur) (string=? cur want))
          (displayln "[idwr-scheme-abi-gen] DRIFT DETECTED in " +target-header+)
          (exit 1))
        (displayln "[idwr-scheme-abi-gen] CHECK OK (" (string-length want) " bytes)")))
     (else
      (displayln "Usage: gxi dev/codegen/idwr-scheme-abi-gen.ss [--write|--check]")
      (exit 2)))))
