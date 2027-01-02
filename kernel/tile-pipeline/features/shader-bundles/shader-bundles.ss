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

(import :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/shader-bundle-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-unary-quant
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-attn
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-quant
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-mla)

(export (import: :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/shader-bundle-core)
        (import: :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-unary-quant)
        (import: :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-core)
        (import: :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-attn)
        (import: :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-quant)
        (import: :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles-mla))
