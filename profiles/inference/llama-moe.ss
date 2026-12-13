;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profile for `meta-llama/Llama-4-Scout-17B-16E`
;;; (GQA + QK-Norm + Sparse-MoE, zero C / Obj-C / Metal / kernel edits;
;;; migrated to canonical Plane-1 L1 `json-proto` prototypes in `ADR-0140`,
;;; `REQ-JPROTO-12`).

(import (only-in :clan/poo/object .def .@ .call .has?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/runtime/inference-engine/weight-binding-core
                 +global-weight-bindings+
                 +common-layer-weight-bindings+
                 +gqa-weight-bindings+
                 +sparse-moe-weight-bindings+
                 compile-weight-binding-table)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 compile-plan-bytecode)
        "configs.ss"
        "model-spec-contracts.ss")

(export Llama4MoeModelProfile.
        Llama4MoeF16ModelProfile.
        Llama4MoeMxfp4ModelProfile.
        Llama4MoeSpecProfile.
        llama4-moe-profile-lowered
        llama4-moe-spec-profile-lowered
        llama4-moe-weight-binding-table
        llama4-moe-plan-program)

;; Composable canonical Llama-4-Scout weight bindings (Global + Common + GQA + Sparse-MoE).
(def +llama4-moe-weight-bindings+
  (append +global-weight-bindings+
          +common-layer-weight-bindings+
          +gqa-weight-bindings+
          +sparse-moe-weight-bindings+))

(def LlamaMoeBaseJson
  (json-proto ModelFamilySpecContract "./specs/llama-moe-base.json"))
(def LlamaMoeFhalfJson
  (json-proto ModelFamilySpecContract "./specs/llama-moe-fhalf.json"))
(def LlamaMoeMxfpJson
  (json-proto ModelFamilySpecContract "./specs/llama-moe-mxfp.json"))
(def LlamaMoeSpecJson
  (json-proto SpecPolicyContract "./specs/llama-moe-spec.json"))

;; Canonical Llama-4-Scout-17B-16E (`Q4_0`) ModelProfile:
(.def (Llama4MoeModelProfile. @ [LlamaMoeBaseJson ModelProfile.])
  weight-bindings: +llama4-moe-weight-bindings+)

;; Quantization variants via 2-slot JSON POO prototype inheritance:
(.def (Llama4MoeF16ModelProfile. @ [LlamaMoeFhalfJson Llama4MoeModelProfile.]))
(.def (Llama4MoeMxfp4ModelProfile. @ [LlamaMoeMxfpJson Llama4MoeModelProfile.]))

;; Llama-4-Scout speculative policy profile (GQA Paged-KV COW + bounded expert budget):
(.def (Llama4MoeSpecProfile. @ [LlamaMoeSpecJson GqaCodeEditSpecProfile.]))

(def (llama4-moe-profile-lowered (prof Llama4MoeModelProfile.))
  (.call prof .lower))

(def (llama4-moe-spec-profile-lowered)
  (.call Llama4MoeSpecProfile. .lower))

(def (llama4-moe-weight-binding-table (prof Llama4MoeModelProfile.) (generation 1))
  (let ((entries (if (.has? prof weight-bindings)
                   (.@ prof weight-bindings)
                   +llama4-moe-weight-bindings+))
        (akind   (if (.has? prof attention-kind) (.@ prof attention-kind) 'gqa))
        (fkind   (if (.has? prof ffn-kind) (.@ prof ffn-kind) 'sparse-moe))
        (skind   (.@ prof state-kind))
        (mflags  (if (.has? prof wbt-meta-flags) (.@ prof wbt-meta-flags) 0)))
    (compile-weight-binding-table
      (.@ prof profile-id) akind fkind skind entries mflags generation)))

(def (llama4-moe-plan-program (prof Llama4MoeModelProfile.)
                              (n-layers #f)
                              (backend 'apple-metal)
                              (require-0ulp? #t)
                              (regime 'mixed)
                              (generation 1)
                              (qk-norm? 'from-profile))
  (let* ((nl  (if (and (fixnum? n-layers) (fx> n-layers 0)) n-layers (.@ prof n-layers)))
         (qk? (if (eq? qk-norm? 'from-profile)
                (if (.has? prof has-qk-norm?) (.@ prof has-qk-norm?) #t)
                (not (not qk-norm?)))))
    (compile-plan-bytecode 'gqa-moe nl backend require-0ulp? regime generation qk?)))
