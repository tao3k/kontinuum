;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Build-Time Metal Shader Bundle Synthesizer Facade
;;; (ADR-0071 Pillar III, `REQ-SINGLE-SOURCE-KERNEL-CODEGEN`,
;;; `shadow_handwritten_count == 0` — 100% ZERO hand-written Metal MSL).
;;;
;;; Re-exports all 5 domain bundle groups (31 `.gen.h` headers total):
;;;   - `shader-bundles-ptq1`  (11 headers: PTQ1/Looped/Hybrid-SSM/Q2T-BM8)
;;;   - `shader-bundles-core`  (7 headers: GEMM/F16/Decode-Fast/P3b/Q2T/Spec-Tree/P3c)
;;;   - `shader-bundles-attn`  (5 headers: Attn/Flash-GQA/Lineage-GQA/d256)
;;;   - `shader-bundles-quant` (4 headers: Dequant-Traits/Quant-Ext/Fused-Ext/Fused-P3)
;;;   - `shader-bundles-mla`   (4 headers: MLA-MoE/MoE-Router/MLA-AMX/MoE-Fused)
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import "./shader-bundle-core.ss"
        "./shader-bundles-unary-quant.ss"
        "./shader-bundles-core.ss"
        "./shader-bundles-attn.ss"
        "./shader-bundles-quant.ss"
        "./shader-bundles-mla.ss")

(export (import: "./shader-bundle-core.ss")
        (import: "./shader-bundles-unary-quant.ss")
        (import: "./shader-bundles-core.ss")
        (import: "./shader-bundles-attn.ss")
        (import: "./shader-bundles-quant.ss")
        (import: "./shader-bundles-mla.ss"))
