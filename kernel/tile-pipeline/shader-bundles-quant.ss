;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Metal Shader Bundles — Group 4 (`quant`):
;;;   Dequant-Traits (10-dtype shared contract) / Quant-Ext / Fused-Ext / Fused-P3
;;;   (4 `.gen.h` headers, 89 concrete kernels + 24 shared dequant helpers).
;;;   100% pure `compiler/abi/c/tree` CST composition (zero string slicing).
;;; Compiled AOT Actor-Fanout shader bundle module (composable with POO prototypes).

(import "./shader-bundle-core.ss"
        "./dequant-traits-ast.ss"
        "./quant-ext-ast.ss"
        "./fused-ext-ast.ss"
        "./fused-decode-stage-ast.ss")

(export emit-dequant-traits-bundle
        emit-quant-ext-bundle
        emit-fused-ext-bundle
        emit-fused-p3-bundle)

(def (emit-dequant-traits-bundle)
  (assemble-metal-unit-bundle (build-dequant-traits-unit) 0))

(def (emit-quant-ext-bundle)
  (assemble-metal-shader-bundle
    (stage-quant-ext-kernel-entries)
    #t
    '("#include <metal_simdgroup_matrix>")
    (list +head-rms-params-cst+)))

(def (emit-fused-ext-bundle)
  (assemble-metal-shader-bundle
    (stage-fused-ext-kernel-entries)
    #t
    '("#include <metal_simdgroup_matrix>")
    (list +ext-fused-swiglu-params-cst+
          +ext-fused-multi-proj-params-cst+
          +kont-select-multi-proj-cst+)))

(def (emit-fused-p3-bundle)
  (assemble-metal-shader-bundle
    (stage-fused-p3-kernel-entries)
    #t
    '("#include <metal_simdgroup_matrix>")))
