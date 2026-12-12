;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Metal Shader Bundles — Group 5 (`mla`):
;;;   MLA-MoE / MoE-Router / MLA-AMX / MoE-Fused families
;;;   (4 `.gen.h` headers, 71 concrete kernels).
;;; Compiled AOT Actor-Fanout shader bundle module (composable with POO prototypes).

(import "./shader-bundle-core.ss"
        "./mla-moe-ast.ss"
        "./moe-router-ast.ss"
        "./mla-amx-ast.ss"
        "./moe-fused-ast.ss"
        (rename-in "./qwen-moe-ast.ss" (emit-qwen4-moe-bundle %emit-qwen4-moe-bundle)))

(export emit-mla-moe-bundle
        emit-moe-router-bundle
        emit-mla-amx-bundle
        emit-moe-fused-bundle
        emit-qwen4-moe-bundle)

(def (emit-mla-moe-bundle)
  (assemble-metal-shader-bundle (mla-moe-bundle-entries) #t '("#include <metal_simdgroup_matrix>")))

(def (emit-moe-router-bundle)
  (assemble-metal-shader-bundle (moe-router-bundle-entries) #t '("#include <metal_simdgroup_matrix>")))

(def (emit-mla-amx-bundle)
  (assemble-metal-shader-bundle (mla-amx-bundle-entries) #t '("#include <metal_simdgroup_matrix>")))

(def (emit-moe-fused-bundle)
  (assemble-metal-shader-bundle (moe-fused-bundle-entries) #t '("#include <metal_simdgroup_matrix>")))

(def (emit-qwen4-moe-bundle)
  (%emit-qwen4-moe-bundle))
