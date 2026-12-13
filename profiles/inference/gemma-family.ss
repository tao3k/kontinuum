;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profiles for Google `Gemma-4`
;;; (`Gemma-4-26B-A4B` MoE + `Gemma-4-31B` Dense, zero C / Obj-C / Metal edits;
;;; migrated to canonical Plane-1 L1 `json-proto` prototypes including the
;;; 30-entry weight-binding table bundle in `ADR-0140`, `REQ-JPROTO-12`).

(import (only-in :clan/poo/object .def .@ .call .has? .ref)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/runtime/inference-engine/weight-binding-core
                 weight-binding-entry
                 +wflag-required+ +wflag-optional+ +wflag-tie-embed+
                 +wflag-force-f32+ +wflag-vector+ +wflag-alias+
                 +wbt-meta-rope-neox+ +wbt-meta-explicit-rope+
                 +wbt-meta-ffn-geglu+ +wbt-meta-attn-k-eq-v+
                 +wbt-meta-embed-sqrt-h+
                 +dense-ffn-weight-bindings+
                 compile-weight-binding-table)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 compile-plan-bytecode)
        "configs.ss"
        "headroom-overclock.ss"
        "model-spec-contracts.ss")

(export Gemma4Moe26BModelProfile.
        Gemma4Moe26BMxfp4ModelProfile.
        Gemma4Moe26BPtq1ModelProfile.
        Gemma4Dense31BModelProfile.
        Gemma4Dense31BMxfp4ModelProfile.
        Gemma4SpecProfile.
        Gemma4MoeOverclockPolicy.
        Gemma4DenseOverclockPolicy.
        GemmaWeightBindingsProfile.
        gemma4-profile-lowered
        gemma4-spec-profile-lowered
        gemma4-weight-binding-table
        gemma4-plan-program)

(def GemmaWeightBindingsProfile.
  (json-proto WeightBindingBundleContract "./specs/gemma-weight-bindings.json"))

(def (%wflag-sym->bit sym)
  (case sym
    ((required)  +wflag-required+)
    ((optional)  +wflag-optional+)
    ((tie-embed) +wflag-tie-embed+)
    ((force-f32) +wflag-force-f32+)
    ((vector)    +wflag-vector+)
    ((alias)     +wflag-alias+)
    (else (error "Unknown Gemma weight-binding flag symbol" sym))))

(def (%lower-wbe-proto e)
  (let ((mask (let lp ((fs (.ref e 'flags)) (acc 0))
                (if (null? fs) acc (lp (cdr fs) (fxior acc (%wflag-sym->bit (car fs))))))))
    (weight-binding-entry
      (.ref e 'role)
      (.ref e 'layer-filter)
      (.ref e 'transform)
      mask
      (.ref e 'gguf-pattern)
      (.ref e 'safetensors-pattern))))

;; Official HuggingFace Google Gemma-4 4-RMSNorm sandwich + QK/V-norm layout (lowered from L1 JSON).
(def (%gemma4-common-weight-bindings)
  (map %lower-wbe-proto (.ref GemmaWeightBindingsProfile. 'common-bindings)))

(def (%gemma4-moe-ffn-weight-bindings)
  (map %lower-wbe-proto (.ref GemmaWeightBindingsProfile. 'moe-ffn-bindings)))

(def (%gemma4-moe-weight-bindings)
  (append (%gemma4-common-weight-bindings) (%gemma4-moe-ffn-weight-bindings)))

(def (%gemma4-dense-weight-bindings)
  (append (%gemma4-common-weight-bindings) +dense-ffn-weight-bindings+))

(def +gemma4-wbt-meta-flags+
  (bitwise-ior +wbt-meta-rope-neox+
               +wbt-meta-explicit-rope+
               +wbt-meta-ffn-geglu+
               +wbt-meta-attn-k-eq-v+
               +wbt-meta-embed-sqrt-h+))

(def GemmaMoeBaseJson
  (json-proto ModelFamilySpecContract "./specs/gemma-moe-base.json"))
(def GemmaMoeMxfpJson
  (json-proto ModelFamilySpecContract "./specs/gemma-moe-mxfp.json"))
(def GemmaMoePtqJson
  (json-proto ModelFamilySpecContract "./specs/gemma-moe-ptq.json"))
(def GemmaDenseBaseJson
  (json-proto ModelFamilySpecContract "./specs/gemma-dense-base.json"))
(def GemmaDenseMxfpJson
  (json-proto ModelFamilySpecContract "./specs/gemma-dense-mxfp.json"))
(def GemmaFamilySpecJson
  (json-proto SpecPolicyContract "./specs/gemma-family-spec.json"))

;; Google Gemma-4-26B-A4B (`Q4_0`): 30L Hybrid Sliding/Global GQA + 128E Top-8 MoE.
(.def (Gemma4Moe26BModelProfile. @ [GemmaMoeBaseJson ModelProfile.]))
(.def (Gemma4Moe26BMxfp4ModelProfile. @ [GemmaMoeMxfpJson Gemma4Moe26BModelProfile.]))
(.def (Gemma4Moe26BPtq1ModelProfile. @ [GemmaMoePtqJson Gemma4Moe26BModelProfile.]))

;; Google Gemma-4-31B (`Q4_0`): 60L Hybrid Sliding/Global GQA + Dense SwiGLU.
;; Inherits `ModelProfile.` directly so `n-routed-experts` remains absent (`.has?` = `#f`).
(.def (Gemma4Dense31BModelProfile. @ [GemmaDenseBaseJson ModelProfile.]))
(.def (Gemma4Dense31BMxfp4ModelProfile. @ [GemmaDenseMxfpJson Gemma4Dense31BModelProfile.]))

(.def (Gemma4SpecProfile. @ [GemmaFamilySpecJson GqaCodeEditSpecProfile.]))

;; Model-level dynamic extensions of the hardware-blind `HeadroomOverclockEngine.`:
(.def (Gemma4MoeOverclockPolicy. @ MoeHeadroomOverclockPolicy.)
  profile-id: 'gemma4-26b-a4b-overclock-policy)

(.def (Gemma4DenseOverclockPolicy. @ DenseRollingFloorPolicy.)
  profile-id: 'gemma4-31b-dense-overclock-policy)

(def (gemma4-profile-lowered (prof Gemma4Moe26BModelProfile.))
  (.call prof .lower))

(def (gemma4-spec-profile-lowered)
  (.call Gemma4SpecProfile. .lower))

(def (gemma4-weight-binding-table (prof Gemma4Moe26BModelProfile.) (generation 1))
  (let* ((n-exp   (if (.has? prof n-routed-experts) (.@ prof n-routed-experts) 0))
         (fkind   (if (.has? prof ffn-kind)
                    (.@ prof ffn-kind)
                    (if (fx> n-exp 0) 'sparse-moe 'dense-swiglu)))
         (is-moe? (or (eq? fkind 'sparse-moe) (fx> n-exp 0)))
         (def-wb  (if is-moe?
                    (%gemma4-moe-weight-bindings)
                    (%gemma4-dense-weight-bindings)))
         (entries (if (.has? prof weight-bindings) (.@ prof weight-bindings) def-wb))
         (akind   (if (.has? prof attention-kind) (.@ prof attention-kind) 'gqa))
         (mflags  (if (.has? prof wbt-meta-flags)
                    (.@ prof wbt-meta-flags)
                    +gemma4-wbt-meta-flags+)))
    (compile-weight-binding-table
      (.@ prof profile-id) akind fkind (.@ prof state-kind) entries mflags generation)))

(def (gemma4-plan-program (prof Gemma4Moe26BModelProfile.)
                          (n-layers #f)
                          (backend 'apple-metal)
                          (require-0ulp? #t)
                          (regime 'mixed)
                          (generation 1))
  (let* ((nl    (if (and (fixnum? n-layers) (fx> n-layers 0)) n-layers (.@ prof n-layers)))
         (fkind (if (.has? prof ffn-kind) (.@ prof ffn-kind) 'sparse-moe))
         (arch  (if (eq? fkind 'sparse-moe) 'gqa-moe 'gqa-qknorm)))
    (compile-plan-bytecode arch nl backend require-0ulp? regime generation #t)))
