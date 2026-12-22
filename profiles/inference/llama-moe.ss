;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profile for `meta-llama/Llama-4-Scout-17B-16E`
;;; (GQA + QK-Norm + Sparse-MoE, zero C / Obj-C / Metal / kernel edits;
;;; migrated to canonical Plane-1 L1 `json-proto` prototypes in `ADR-0140`,
;;; `REQ-JPROTO-12`).

(import (only-in :clan/poo/object .def .@ .call .has? object? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/profiles/inference/weight-binding-core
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
        llama4-moe-profile-valid?
        llama4-moe-backend-valid?
        llama4-moe-regime-valid?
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

;; Eagerly materialize all JSON & POO prototypes at load time for lock-free multicore reads.
(for-each force-object
          (list LlamaMoeBaseJson
                LlamaMoeFhalfJson
                LlamaMoeMxfpJson
                LlamaMoeSpecJson
                Llama4MoeModelProfile.
                Llama4MoeF16ModelProfile.
                Llama4MoeMxfp4ModelProfile.
                Llama4MoeSpecProfile.))

;; Load-time immutable O(1) `eq?` domain sets & pre-lowered canonical LUT (zero runtime mutation).
(def +llama4-allowed-backends+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'apple-metal #t)
    (hash-put! ht 'cuda-sm90   #t)
    (hash-put! ht 'cpu-c11     #t)
    (hash-put! ht 'cpu-host    #t)
    ht))

(def +llama4-allowed-regimes+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'decode  #t)
    (hash-put! ht 'prefill #t)
    (hash-put! ht 'mixed   #t)
    ht))

(def +llama4-lowered-canonical-lut+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht Llama4MoeModelProfile.      (.call Llama4MoeModelProfile. .lower))
    (hash-put! ht Llama4MoeF16ModelProfile.   (.call Llama4MoeF16ModelProfile. .lower))
    (hash-put! ht Llama4MoeMxfp4ModelProfile. (.call Llama4MoeMxfp4ModelProfile. .lower))
    ht))

(def +llama4-spec-profile-lowered+
  (.call Llama4MoeSpecProfile. .lower))

(def (llama4-moe-backend-valid? backend) => :boolean
  (if (and (symbol? backend) (hash-get +llama4-allowed-backends+ backend)) #t #f))

(def (llama4-moe-regime-valid? regime) => :boolean
  (if (and (symbol? regime) (hash-get +llama4-allowed-regimes+ regime)) #t #f))

;; O(1) direct path for canonical profiles; full structural coherence for custom POO extensions.
(def (llama4-moe-profile-valid? prof) => :boolean
  (cond
   ((hash-get +llama4-lowered-canonical-lut+ prof) #t)
   ((and (object? prof)
         (.has? prof .lower)
         (model-family-spec-coherent? prof))
    #t)
   (else #f)))

(def (llama4-moe-profile-lowered (prof Llama4MoeModelProfile.))
  (let ((cached (hash-get +llama4-lowered-canonical-lut+ prof)))
    (cond
     (cached cached)
     ((llama4-moe-profile-valid? prof)
      (.call prof .lower))
     (else
      (error "llama4-moe-profile-lowered: invalid model profile" prof)))))

(def (llama4-moe-spec-profile-lowered)
  +llama4-spec-profile-lowered+)

(def (llama4-moe-weight-binding-table (prof Llama4MoeModelProfile.) (generation 1))
  (when (not (llama4-moe-profile-valid? prof))
    (error "llama4-moe-weight-binding-table: invalid model profile" prof))
  (when (not (and (fixnum? generation) (fx> generation 0)))
    (error "llama4-moe-weight-binding-table: generation must be positive fixnum" generation))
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
  (when (not (llama4-moe-profile-valid? prof))
    (error "llama4-moe-plan-program: invalid model profile" prof))
  (when (and n-layers (not (and (fixnum? n-layers) (fx> n-layers 0))))
    (error "llama4-moe-plan-program: n-layers must be #f or positive fixnum" n-layers))
  (when (not (llama4-moe-backend-valid? backend))
    (error "llama4-moe-plan-program: unsupported backend" backend))
  (when (not (boolean? require-0ulp?))
    (error "llama4-moe-plan-program: require-0ulp? must be boolean" require-0ulp?))
  (when (not (llama4-moe-regime-valid? regime))
    (error "llama4-moe-plan-program: unsupported regime" regime))
  (when (not (and (fixnum? generation) (fx> generation 0)))
    (error "llama4-moe-plan-program: generation must be positive fixnum" generation))
  (when (not (or (eq? qk-norm? 'from-profile) (boolean? qk-norm?)))
    (error "llama4-moe-plan-program: qk-norm? must be 'from-profile or boolean" qk-norm?))
  (let* ((nl  (if n-layers n-layers (.@ prof n-layers)))
         (qk? (if (eq? qk-norm? 'from-profile)
                (if (.has? prof has-qk-norm?) (.@ prof has-qk-norm?) #t)
                qk-norm?)))
    (compile-plan-bytecode 'gqa-moe nl backend require-0ulp? regime generation qk?)))
