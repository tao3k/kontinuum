;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profile for `deepseek-ai/DeepSeek-V3` (671B MLA +
;;; Sparse-MoE, zero C / Obj-C / Metal / kernel edits; migrated to canonical
;;; Plane-1 L1 `json-proto` prototypes in `ADR-0140`, `REQ-JPROTO-12`):
;;;   All 4 prototypes embed zero-digit L1 JSON files under `./specs/` and
;;;   compose via real POO prototype inheritance (`@ [JsonLayer Parent.]`).

(import (only-in :clan/poo/object .def .@ .call .has? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/profiles/inference/weight-binding-core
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
        deepseek-v3-plan-program
        deepseek-v3-profile-coherent?
        deepseek-v3-spec-profile-coherent?
        deepseek-v3-plan-params-valid?)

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

;; Eagerly materialize all POO json-proto & model/spec prototypes at load time
;; so concurrent p8 multicore readers never race on lazy slot thunks.
(for-each force-object
          (list DeepSeekMlaBaseJson
                DeepSeekMlaQfourJson
                DeepSeekMlaMxfpJson
                DeepSeekMlaSpecJson
                DeepSeekV3ModelProfile.
                DeepSeekV3Q4ModelProfile.
                DeepSeekV3Mxfp4ModelProfile.
                DeepSeekV3SpecProfile.))

;; Load-time immutable O(1) eq? validation sets (zero runtime mutation).
(def +deepseek-valid-backends+
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! t s #t))
              '(apple-metal cuda-sm90 cuda-hopper cuda-tensor cpu-c11 cpu-neon cpu-avx512 vulkan rocm))
    t))

(def +deepseek-valid-regimes+
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! t s #t)) '(decode prefill mixed))
    t))

;; Pre-lowered immutable descriptors for O(1) zero-allocation canonical lookups.
(def +deepseek-v3-lowered-base+  (.call DeepSeekV3ModelProfile. .lower))
(def +deepseek-v3-lowered-q4+    (.call DeepSeekV3Q4ModelProfile. .lower))
(def +deepseek-v3-lowered-mxfp4+ (.call DeepSeekV3Mxfp4ModelProfile. .lower))
(def +deepseek-v3-spec-lowered+  (.call DeepSeekV3SpecProfile. .lower))

;; Fail-closed structural invariant checker for DeepSeek MLA + Sparse-MoE profiles.
(def (deepseek-v3-profile-coherent? prof) => :boolean
  (if (and prof
           (.has? prof state-kind)
           (.has? prof n-layers)
           (.has? prof kv-lora-rank)
           (.has? prof qk-nope-dim)
           (.has? prof qk-rope-dim)
           (.has? prof n-kv-heads)
           (.has? prof n-routed-experts)
           (.has? prof n-experts-per-tok)
           (.has? prof vocab-size))
    (let ((sk  (.@ prof state-kind))
          (nl  (.@ prof n-layers))
          (klr (.@ prof kv-lora-rank))
          (qkn (.@ prof qk-nope-dim))
          (qkr (.@ prof qk-rope-dim))
          (nkv (.@ prof n-kv-heads))
          (nre (.@ prof n-routed-experts))
          (nep (.@ prof n-experts-per-tok))
          (vs  (.@ prof vocab-size)))
      (and (eq? sk 'mla-latent)
           (fixnum? nl) (fx> nl 0)
           (fixnum? klr) (fx> klr 0)
           (fixnum? qkn) (fx> qkn 0)
           (fixnum? qkr) (fx> qkr 0)
           (fixnum? nkv) (fx= nkv 1)
           (fixnum? nre) (fx> nre 0)
           (fixnum? nep) (fx> nep 0) (fx<= nep nre)
           (fixnum? vs) (fx> vs 0)))
    #f))

;; Fail-closed invariant checker for DeepSeek-V3 speculative policy profiles.
(def (deepseek-v3-spec-profile-coherent? sp) => :boolean
  (if (and sp
           (.has? sp max-w)
           (.has? sp default-window)
           (.has? sp max-window)
           (.has? sp max-verify-rows)
           (.has? sp moe-unique-expert-cap)
           (.has? sp w-candidates))
    (let ((mw   (.@ sp max-w))
          (dw   (.@ sp default-window))
          (xw   (.@ sp max-window))
          (mvr  (.@ sp max-verify-rows))
          (mcap (.@ sp moe-unique-expert-cap))
          (wc   (.@ sp w-candidates)))
      (and (fixnum? mw) (fx> mw 0)
           (fixnum? dw) (fx> dw 0) (fx<= dw xw)
           (fixnum? xw) (fx<= xw mw)
           (fixnum? mvr) (fx> mvr 0)
           (fixnum? mcap) (fx> mcap 0)
           (pair? wc)
           (if (let lp ((xs wc))
                 (cond
                  ((null? xs) #t)
                  ((not (pair? xs)) #f)
                  ((and (fixnum? (car xs)) (fx> (car xs) 0) (fx<= (car xs) mw))
                   (lp (cdr xs)))
                  (else #f)))
             #t #f)))
    #f))

;; Fail-closed O(1) validator for DeepSeek-V3 plan bytecode compilation arguments.
(def (deepseek-v3-plan-params-valid? n-layers backend require-0ulp? regime generation) => :boolean
  (and (or (eq? n-layers #f) (and (fixnum? n-layers) (fx> n-layers 0) (fx<= n-layers 256)))
       (symbol? backend) (hash-key? +deepseek-valid-backends+ backend)
       (boolean? require-0ulp?)
       (symbol? regime) (hash-key? +deepseek-valid-regimes+ regime)
       (fixnum? generation) (fx> generation 0)))

(def (deepseek-v3-profile-lowered (prof DeepSeekV3ModelProfile.))
  (cond
   ((eq? prof DeepSeekV3ModelProfile.)      +deepseek-v3-lowered-base+)
   ((eq? prof DeepSeekV3Q4ModelProfile.)    +deepseek-v3-lowered-q4+)
   ((eq? prof DeepSeekV3Mxfp4ModelProfile.) +deepseek-v3-lowered-mxfp4+)
   (else (.call prof .lower))))

(def (deepseek-v3-spec-profile-lowered)
  +deepseek-v3-spec-lowered+)

(def (deepseek-v3-weight-binding-table (prof DeepSeekV3ModelProfile.) (generation 1))
  (unless (and (fixnum? generation) (fx> generation 0))
    (error "DeepSeek-V3 weight-binding-table requires positive fixnum generation" generation))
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
  (unless (deepseek-v3-plan-params-valid? n-layers backend require-0ulp? regime generation)
    (error "Invalid DeepSeek-V3 plan program parameters"
           n-layers backend require-0ulp? regime generation))
  (let* ((nl    (or n-layers (.@ prof n-layers)))
         (akind (if (and (.has? prof attention-kind)
                         (eq? (.@ prof attention-kind) 'sparse-mla))
                  'mla-dsa-moe
                  'mla-moe)))
    (compile-plan-bytecode akind nl backend require-0ulp? regime generation #f)))
