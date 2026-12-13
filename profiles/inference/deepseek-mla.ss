;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profile for `deepseek-ai/DeepSeek-V3` (671B MLA +
;;; Sparse-MoE, zero C / Obj-C / Metal / kernel edits; migrated to canonical
;;; Plane-1 L1 `json-proto` prototypes in `ADR-0140`, `REQ-JPROTO-12`):
;;;   All 4 prototypes embed zero-digit L1 JSON files under `./specs/` and
;;;   compose via real POO prototype inheritance (`@ [JsonLayer Parent.]`).

(import (only-in :clan/poo/object .def .@ .call .has?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/runtime/inference-engine/weight-binding-core
                 +global-weight-bindings+
                 +common-layer-weight-bindings+
                 +mla-weight-bindings+
                 +sparse-moe-weight-bindings+
                 compile-weight-binding-table)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 compile-plan-bytecode)
        "configs.ss"
        "model-spec-contracts.ss")

(export DeepSeekV3ModelProfile.
        DeepSeekV3Q4ModelProfile.
        DeepSeekV3Mxfp4ModelProfile.
        DeepSeekV3SpecProfile.
        deepseek-v3-profile-lowered
        deepseek-v3-spec-profile-lowered
        deepseek-v3-weight-binding-table
        deepseek-v3-plan-program)

;; Composable canonical DeepSeek-V3 weight bindings (Global + Common + MLA + Sparse-MoE).
(def +deepseek-v3-weight-bindings+
  (append +global-weight-bindings+
          +common-layer-weight-bindings+
          +mla-weight-bindings+
          +sparse-moe-weight-bindings+))

(def DeepSeekMlaBaseJson
  (json-proto ModelFamilySpecContract "./specs/deepseek-mla-base.json"))
(def DeepSeekMlaQfourJson
  (json-proto ModelFamilySpecContract "./specs/deepseek-mla-qfour.json"))
(def DeepSeekMlaMxfpJson
  (json-proto ModelFamilySpecContract "./specs/deepseek-mla-mxfp.json"))
(def DeepSeekMlaSpecJson
  (json-proto SpecPolicyContract "./specs/deepseek-mla-spec.json"))

;; Canonical DeepSeek-V3 671B (`FP8_E4M3`) ModelProfile composed over `ModelProfile.`:
(.def (DeepSeekV3ModelProfile. @ [DeepSeekMlaBaseJson ModelProfile.])
  weight-bindings: +deepseek-v3-weight-bindings+)

;; Quantization variants via 2-slot JSON POO prototype inheritance:
(.def (DeepSeekV3Q4ModelProfile. @ [DeepSeekMlaQfourJson DeepSeekV3ModelProfile.]))
(.def (DeepSeekV3Mxfp4ModelProfile. @ [DeepSeekMlaMxfpJson DeepSeekV3ModelProfile.]))

;; DeepSeek-V3 speculative policy profile (native 1L MTP + bounded unique-expert cap):
(.def (DeepSeekV3SpecProfile. @ [DeepSeekMlaSpecJson GqaCodeEditSpecProfile.]))

(def (deepseek-v3-profile-lowered (prof DeepSeekV3ModelProfile.))
  (.call prof .lower))

(def (deepseek-v3-spec-profile-lowered)
  (.call DeepSeekV3SpecProfile. .lower))

(def (deepseek-v3-weight-binding-table (prof DeepSeekV3ModelProfile.) (generation 1))
  (let ((entries (if (.has? prof weight-bindings)
                   (.@ prof weight-bindings)
                   +deepseek-v3-weight-bindings+))
        (akind   (if (.has? prof attention-kind) (.@ prof attention-kind) 'mla))
        (fkind   (if (.has? prof ffn-kind) (.@ prof ffn-kind) 'sparse-moe))
        (skind   (.@ prof state-kind))
        (mflags  (if (.has? prof wbt-meta-flags) (.@ prof wbt-meta-flags) 0)))
    (compile-weight-binding-table
      (.@ prof profile-id) akind fkind skind entries mflags generation)))

(def (deepseek-v3-plan-program (prof DeepSeekV3ModelProfile.)
                               (n-layers #f)
                               (backend 'apple-metal)
                               (require-0ulp? #t)
                               (regime 'mixed)
                               (generation 1))
  (let* ((nl    (if (and (fixnum? n-layers) (fx> n-layers 0)) n-layers (.@ prof n-layers)))
         (akind (if (and (.has? prof attention-kind)
                         (eq? (.@ prof attention-kind) 'sparse-mla))
                  'mla-dsa-moe
                  'mla-moe)))
    (compile-plan-bytecode akind nl backend require-0ulp? regime generation #f)))
