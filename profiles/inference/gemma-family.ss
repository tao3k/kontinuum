;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profiles for Google `Gemma-4`
;;; (`Gemma-4-26B-A4B` MoE + `Gemma-4-31B` Dense, zero C / Obj-C / Metal edits;
;;; migrated to canonical Plane-1 L1 `json-proto` prototypes including the
;;; 30-entry weight-binding table bundle in `ADR-0140`, `REQ-JPROTO-12`).

(import (only-in :clan/poo/object .def .@ .call .has? .ref object? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/profiles/inference/weight-binding-core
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
        (only-in :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
                 ExpertBaseCorePolicy.)
        "configs.ss"
        "headroom-overclock.ss"
        "model-spec-contracts.ss")

(export Gemma4Moe26BModelProfile.
        Gemma4Moe26BQ4kmModelProfile.
        Gemma4Moe26BMxfp4ModelProfile.
        Gemma4Moe26BPtq1ModelProfile.
        Gemma4Dense31BModelProfile.
        Gemma4Dense31BMxfp4ModelProfile.
        Gemma4SpecProfile.
        Gemma4MoeOverclockPolicy.
        Gemma4DenseOverclockPolicy.
        Gemma4Moe26BExpertResidencyProfile.
        GemmaWeightBindingsProfile.
        +gemma4-wbt-meta-flags+
        +gemma4-common-weight-bindings+
        +gemma4-moe-weight-bindings+
        +gemma4-dense-weight-bindings+
        gemma4-regime-valid?
        gemma4-backend-valid?
        gemma4-profile-valid?
        validate-gemma4-profile!
        gemma4-profile-lowered
        gemma4-spec-profile-lowered
        gemma4-weight-binding-table
        gemma4-plan-program)

(def GemmaWeightBindingsProfile.
  (json-proto WeightBindingBundleContract "./specs/gemma-weight-bindings.json"))

;; O(1) Eq-Hash Flag/Domain Tables (Zero Linear Scans)
(def +gemma4-wflag-bit-table+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'required  +wflag-required+)
    (hash-put! ht 'optional  +wflag-optional+)
    (hash-put! ht 'tie-embed +wflag-tie-embed+)
    (hash-put! ht 'force-f32 +wflag-force-f32+)
    (hash-put! ht 'vector    +wflag-vector+)
    (hash-put! ht 'alias     +wflag-alias+)
    ht))

(def +gemma4-valid-regimes+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) '(prefill decode mixed))
    ht))

(def +gemma4-valid-backends+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) '(cpu-c11 apple-amx apple-metal cuda-sm90))
    ht))

(def +gemma4-valid-ffn-kinds+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) '(sparse-moe dense-swiglu dense-geglu))
    ht))

(def (gemma4-regime-valid? r) => :boolean
  (if (and (symbol? r) (hash-get +gemma4-valid-regimes+ r)) #t #f))

(def (gemma4-backend-valid? b) => :boolean
  (if (and (symbol? b) (hash-get +gemma4-valid-backends+ b)) #t #f))

(def (%wflag-sym->bit sym) => :fixnum
  (let ((bit (and (symbol? sym) (hash-get +gemma4-wflag-bit-table+ sym))))
    (unless (fixnum? bit)
      (error "Unknown Gemma weight-binding flag symbol" sym))
    (:- bit :fixnum)))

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

;; Pre-lowered immutable Google Gemma-4 weight-binding lists (computed ONCE at load time,
;; eliminating per-call 30-entry JSON-proto lowering & list append allocations).
(def +gemma4-common-weight-bindings+
  (map %lower-wbe-proto (.ref GemmaWeightBindingsProfile. 'common-bindings)))

(def +gemma4-moe-ffn-weight-bindings+
  (map %lower-wbe-proto (.ref GemmaWeightBindingsProfile. 'moe-ffn-bindings)))

(def +gemma4-moe-weight-bindings+
  (append +gemma4-common-weight-bindings+ +gemma4-moe-ffn-weight-bindings+))

(def +gemma4-dense-weight-bindings+
  (append +gemma4-common-weight-bindings+ +dense-ffn-weight-bindings+))

(def +gemma4-wbt-meta-flags+
  (bitwise-ior +wbt-meta-rope-neox+
               +wbt-meta-explicit-rope+
               +wbt-meta-ffn-geglu+
               +wbt-meta-attn-k-eq-v+
               +wbt-meta-embed-sqrt-h+))

(def GemmaMoeBaseJson
  (json-proto ModelFamilySpecContract "./specs/gemma-moe-base.json"))
(def GemmaMoeQ4kmJson
  (json-proto ModelFamilySpecContract "./specs/gemma-moe-q4km.json"))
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
(.def (Gemma4Moe26BModelProfile. @ [GemmaMoeBaseJson ModelProfile.])
  expert-residency-profile: Gemma4Moe26BExpertResidencyProfile.)
(.def (Gemma4Moe26BQ4kmModelProfile. @ [GemmaMoeQ4kmJson Gemma4Moe26BModelProfile.]))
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

;; POO Base-Profile Expert Residency Contract (`ND-11a`/`ND-11b`) for `Gemma-4-26B-A4B`:
;; seeds universal Base-Core experts (`40%` of UMA Tier-1 cap, `4` immutable floor anchors)
;; during `/v1/models/warm` without blind linear file wiring, reserving `>= 12` dynamic
;; Tier-1 slots for ASCENT x ISO GQL x Lineage on-demand POO Expand & Remove.
(.def (Gemma4Moe26BExpertResidencyProfile. self [ExpertBaseCorePolicy.])
  profile-id:                    'gemma4-26b-a4b-expert-residency
  base-core-ratio-q16:           19661
  min-dynamic-slots:             16
  base-floor-protect-count:      4
  warm-calibration-tokens:       6
  warm-replace-blind-wiring?:    #t
  lazy-dynamic-expand?:          #t
  lazy-auto-remove?:             #t)

(def (gemma4-profile-valid? prof) => :boolean
  (if (and (object? prof)
           (.has? prof profile-id)
           (.has? prof n-layers)
           (.has? prof state-kind)
           (let* ((pid   (.@ prof profile-id))
                  (nl    (.@ prof n-layers))
                  (sk    (.@ prof state-kind))
                  (has-e (.has? prof n-routed-experts))
                  (n-exp (if has-e (.@ prof n-routed-experts) 0))
                  (fkind (if (.has? prof ffn-kind)
                           (.@ prof ffn-kind)
                           (if (and (fixnum? n-exp) (fx> n-exp 0)) 'sparse-moe 'dense-swiglu)))
                  (akind (if (.has? prof attention-kind) (.@ prof attention-kind) 'gqa)))
             (and (symbol? pid)
                  (fx> (string-length (symbol->string pid)) 0)
                  (fixnum? nl) (fx> nl 0)
                  (symbol? sk)
                  (symbol? akind)
                  (symbol? fkind) (hash-get +gemma4-valid-ffn-kinds+ fkind)
                  (fixnum? n-exp) (fx>= n-exp 0)
                  (if (eq? fkind 'sparse-moe)
                    (fx> n-exp 0)
                    (fx= n-exp 0)))))
    #t
    #f))

(def (validate-gemma4-profile! prof)
  (unless (gemma4-profile-valid? prof)
    (error "profiles/inference/gemma-family: invalid Gemma-4 profile" prof))
  prof)

(def (%compile-gemma4-wbt prof generation)
  (let* ((n-exp   (if (.has? prof n-routed-experts) (.@ prof n-routed-experts) 0))
         (fkind   (if (.has? prof ffn-kind)
                    (.@ prof ffn-kind)
                    (if (fx> n-exp 0) 'sparse-moe 'dense-swiglu)))
         (is-moe? (or (eq? fkind 'sparse-moe) (fx> n-exp 0)))
         (def-wb  (if is-moe?
                    +gemma4-moe-weight-bindings+
                    +gemma4-dense-weight-bindings+))
         (entries (if (.has? prof weight-bindings) (.@ prof weight-bindings) def-wb))
         (akind   (if (.has? prof attention-kind) (.@ prof attention-kind) 'gqa))
         (mflags  (if (.has? prof wbt-meta-flags)
                    (.@ prof wbt-meta-flags)
                    +gemma4-wbt-meta-flags+)))
    (unless (and (list? entries) (pair? entries))
      (error "profiles/inference/gemma-family: weight-bindings must be non-empty" entries))
    (compile-weight-binding-table
      (.@ prof profile-id) akind fkind (.@ prof state-kind) entries mflags generation)))

;; Eagerly realize all 9 prototypes & validate canonical Gemma-4 profiles at load time.
(def +gemma4-canonical-profiles+
  (list Gemma4Moe26BModelProfile.
        Gemma4Moe26BMxfp4ModelProfile.
        Gemma4Moe26BPtq1ModelProfile.
        Gemma4Dense31BModelProfile.
        Gemma4Dense31BMxfp4ModelProfile.))

(for-each force-object
          (append (list GemmaWeightBindingsProfile.
                        Gemma4SpecProfile.
                        Gemma4MoeOverclockPolicy.
                        Gemma4DenseOverclockPolicy.
                        Gemma4Moe26BExpertResidencyProfile.)
                  +gemma4-canonical-profiles+))

(for-each validate-gemma4-profile! +gemma4-canonical-profiles+)

;; O(1) Eq-Hash Immutable Lowered Caches (zero per-call reflection/allocation on hot paths).
(def +gemma4-profile-lowered-cache+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht p (.call p .lower)))
              +gemma4-canonical-profiles+)
    ht))

(def +gemma4-spec-profile-lowered+
  (.call Gemma4SpecProfile. .lower))

(def +gemma4-wbt-gen1-cache+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht p (%compile-gemma4-wbt p 1)))
              +gemma4-canonical-profiles+)
    ht))

(def (gemma4-profile-lowered (prof Gemma4Moe26BModelProfile.))
  (or (hash-get +gemma4-profile-lowered-cache+ prof)
      (begin
        (validate-gemma4-profile! prof)
        (.call prof .lower))))

(def (gemma4-spec-profile-lowered)
  +gemma4-spec-profile-lowered+)

(def (gemma4-weight-binding-table (prof Gemma4Moe26BModelProfile.) (generation 1))
  (unless (and (fixnum? generation) (fx> generation 0))
    (error "profiles/inference/gemma-family: generation must be positive fixnum" generation))
  (if (fx= generation 1)
    (or (hash-get +gemma4-wbt-gen1-cache+ prof)
        (begin
          (validate-gemma4-profile! prof)
          (%compile-gemma4-wbt prof 1)))
    (begin
      (validate-gemma4-profile! prof)
      (%compile-gemma4-wbt prof generation))))

(def (gemma4-plan-program (prof Gemma4Moe26BModelProfile.)
                          (n-layers #f)
                          (backend 'apple-metal)
                          (require-0ulp? #t)
                          (regime 'mixed)
                          (generation 1))
  (validate-gemma4-profile! prof)
  (unless (or (not n-layers) (and (fixnum? n-layers) (fx> n-layers 0)))
    (error "profiles/inference/gemma-family: invalid n-layers override" n-layers))
  (unless (gemma4-backend-valid? backend)
    (error "profiles/inference/gemma-family: invalid backend" backend))
  (unless (boolean? require-0ulp?)
    (error "profiles/inference/gemma-family: require-0ulp? must be boolean" require-0ulp?))
  (unless (gemma4-regime-valid? regime)
    (error "profiles/inference/gemma-family: invalid regime" regime))
  (unless (and (fixnum? generation) (fx> generation 0))
    (error "profiles/inference/gemma-family: generation must be positive fixnum" generation))
  (let* ((nl    (or n-layers (.@ prof n-layers)))
         (fkind (if (.has? prof ffn-kind) (.@ prof ffn-kind) 'sparse-moe))
         (arch  (if (eq? fkind 'sparse-moe) 'gqa-moe 'gqa-qknorm)))
    (compile-plan-bytecode arch nl backend require-0ulp? regime generation #t)))
