;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular POO Profile for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`,
;;; HF SHA 849378c8, ADR-0073; migrated to canonical Plane-1 L1 `json-proto`
;;; prototypes in `ADR-0140`, `REQ-JPROTO-12`).

(import (only-in :clan/poo/object .def .@ .call .has? object? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/profiles/inference/weight-binding-core
                 +hc-qsa-ple-weight-bindings+
                 +wbt-meta-rope-neox+
                 +wbt-meta-ssm-q-inv-sqrt+
                 +wbt-meta-force-q-gate+
                 +wbt-meta-explicit-rope+
                 +wbt-meta-explicit-ssm-qs+
                 compile-weight-binding-table)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 compile-plan-bytecode)
        (only-in :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
                 ExpertBaseCorePolicy.)
        "configs.ss"
        "headroom-overclock.ss"
        "model-spec-contracts.ss")

(export Qwen4MoeModelProfile.
        Qwen4MoeUncensoredModelProfile.
        Qwen4MoeMxfp4ModelProfile.
        Qwen4MoePtq1ModelProfile.
        Qwen4MoeSpecProfile.
        Qwen4MoeOverclockPolicy.
        Qwen4Moe35BExpertResidencyProfile.
        +qwen4-moe-wbt-meta-flags+
        qwen4-moe-regime-valid?
        qwen4-moe-layer-kind-at
        qwen4-moe-layer-schedule
        qwen4-moe-resolve-ple-layer-id
        qwen4-moe-profile-valid?
        validate-qwen4-moe-profile!
        qwen4-moe-profile-lowered
        qwen4-moe-spec-profile-lowered
        qwen4-moe-weight-binding-table
        qwen4-moe-plan-program)

(def QwenMoeBaseJson
  (json-proto ModelFamilySpecContract "./specs/qwen-moe-base.json"))
(def QwenMoeUncensoredJson
  (json-proto ModelFamilySpecContract "./specs/qwen-moe-uncensored.json"))
(def QwenMoeMxfpJson
  (json-proto ModelFamilySpecContract "./specs/qwen-moe-mxfp.json"))
(def QwenMoePtqJson
  (json-proto ModelFamilySpecContract "./specs/qwen-moe-ptq.json"))
(def QwenMoeSpecJson
  (json-proto SpecPolicyContract "./specs/qwen-moe-spec.json"))

;; POO Base-Profile Expert Residency Contract for `Qwen4-35B-A3B` (256E Top-8):
(.def (Qwen4Moe35BExpertResidencyProfile. self [ExpertBaseCorePolicy.])
  profile-id:                    'qwen4-35b-a3b-expert-residency
  base-core-ratio-q16:           19661
  min-dynamic-slots:             16
  base-floor-protect-count:      4
  warm-calibration-tokens:       6
  warm-replace-blind-wiring?:    #t
  lazy-dynamic-expand?:          #t
  lazy-auto-remove?:             #t)

;; Canonical Qwen/Qwen4-35B-A3B (`Q4_0`) POO ModelProfile:
(.def (Qwen4MoeModelProfile. @ [QwenMoeBaseJson ModelProfile.])
  weight-bindings:          +hc-qsa-ple-weight-bindings+
  expert-residency-profile: Qwen4Moe35BExpertResidencyProfile.)

;; Quantization & fine-tune variants via JSON POO prototype inheritance:
(.def (Qwen4MoeUncensoredModelProfile. @ [QwenMoeUncensoredJson Qwen4MoeModelProfile.]))
(.def (Qwen4MoeMxfp4ModelProfile. @ [QwenMoeMxfpJson Qwen4MoeModelProfile.]))
(.def (Qwen4MoePtq1ModelProfile. @ [QwenMoePtqJson Qwen4MoeModelProfile.]))

;; C1-hardened Qwen4-MoE speculative policy profile:
(.def (Qwen4MoeSpecProfile. @ [QwenMoeSpecJson HybridSsmSpecProfile.]))

;; Model-level dynamic extension of the hardware-blind `HeadroomOverclockEngine.`:
(.def (Qwen4MoeOverclockPolicy. @ MoeHeadroomOverclockPolicy.)
  profile-id: 'qwen4-35b-a3b-overclock-policy)

(def +qwen4-moe-wbt-meta-flags+
  (fxior +wbt-meta-rope-neox+
         +wbt-meta-ssm-q-inv-sqrt+
         +wbt-meta-force-q-gate+
         +wbt-meta-explicit-rope+
         +wbt-meta-explicit-ssm-qs+))

(def (qwen4-moe-regime-valid? regime) => :boolean
  (or (eq? regime 'decode)
      (eq? regime 'prefill)
      (eq? regime 'mixed)))

(def (qwen4-moe-layer-kind-at (layer-idx : :fixnum) (qsa-every : :fixnum)) => :symbol
  (unless (and (fx>= layer-idx 0) (fx> qsa-every 0))
    (error "qwen4-moe-layer-kind-at: invalid layer index or qsa-every" layer-idx qsa-every))
  (if (fx= (fxmodulo (fx+ layer-idx 1) qsa-every) 0)
    'hc-qsa
    'hc-gdn))

;; Backward-indexed single-pass schedule builder: builds in-order list with ZERO `reverse`.
(def (qwen4-moe-layer-schedule (n-layers : :fixnum) (qsa-every : :fixnum)) => :list
  (unless (and (fx> n-layers 0) (fx> qsa-every 0))
    (error "qwen4-moe-layer-schedule: n-layers and qsa-every must be positive" n-layers qsa-every))
  (let lp ((l (fx- n-layers 1)) (acc '()))
    (if (fx< l 0)
      acc
      (let ((lk (if (fx= (fxmodulo (fx+ l 1) qsa-every) 0) 'hc-qsa 'hc-gdn)))
        (lp (fx- l 1) (cons lk acc))))))

(def (qwen4-moe-resolve-ple-layer-id ple-ls (n-layers : :fixnum)) => :fixnum
  (unless (fx> n-layers 0)
    (error "qwen4-moe-resolve-ple-layer-id: n-layers must be positive" n-layers))
  (if (and (pair? ple-ls)
           (fixnum? (car ple-ls))
           (fx>= (car ple-ls) 0)
           (fx< (car ple-ls) n-layers))
    (car ple-ls)
    -1))

(def (qwen4-moe-profile-valid? prof) => :boolean
  (and (object? prof)
       (.has? prof profile-id)
       (symbol? (.@ prof profile-id))
       (.has? prof n-layers)
       (let ((nl (.@ prof n-layers)))
         (and (fixnum? nl) (fx> nl 0)))
       (.has? prof state-kind)
       (symbol? (.@ prof state-kind))
       (let ((qsa-ev (if (.has? prof qsa-every) (.@ prof qsa-every) 4)))
         (and (fixnum? qsa-ev) (fx> qsa-ev 0)))
       (let ((ple-ls (if (.has? prof ple-layer-ids) (.@ prof ple-layer-ids) '(1))))
         (or (null? ple-ls)
             (and (pair? ple-ls) (fixnum? (car ple-ls)) (fx>= (car ple-ls) 0))))))

(def (validate-qwen4-moe-profile! prof) => :boolean
  (unless (qwen4-moe-profile-valid? prof)
    (error "validate-qwen4-moe-profile!: invalid Qwen4-MoE profile" prof))
  #t)

(def (%compile-qwen4-moe-wbt prof generation)
  (let ((entries (if (.has? prof weight-bindings)
                   (.@ prof weight-bindings)
                   +hc-qsa-ple-weight-bindings+))
        (akind   (if (.has? prof attention-kind) (.@ prof attention-kind) 'hybrid-deltanet))
        (fkind   (if (.has? prof ffn-kind) (.@ prof ffn-kind) 'sparse-moe))
        (skind   (.@ prof state-kind))
        (mflags  (if (.has? prof wbt-meta-flags)
                   (.@ prof wbt-meta-flags)
                   +qwen4-moe-wbt-meta-flags+)))
    (compile-weight-binding-table
      (.@ prof profile-id) akind fkind skind entries mflags generation)))

;; Eagerly materialize all POO prototypes for multicore cold-start safety.
(for-each force-object
          (list QwenMoeBaseJson
                QwenMoeUncensoredJson
                QwenMoeMxfpJson
                QwenMoePtqJson
                QwenMoeSpecJson
                Qwen4MoeModelProfile.
                Qwen4MoeUncensoredModelProfile.
                Qwen4MoeMxfp4ModelProfile.
                Qwen4MoePtq1ModelProfile.
                Qwen4MoeSpecProfile.
                Qwen4MoeOverclockPolicy.
                Qwen4Moe35BExpertResidencyProfile.))

(for-each validate-qwen4-moe-profile!
          (list Qwen4MoeModelProfile.
                Qwen4MoeUncensoredModelProfile.
                Qwen4MoeMxfp4ModelProfile.
                Qwen4MoePtq1ModelProfile.))

;; O(1) pre-lowered immutable caches for canonical Qwen4-MoE prototypes.
(def +qwen4-moe-lowered-cache+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht p (.call p .lower)))
              (list Qwen4MoeModelProfile.
                    Qwen4MoeUncensoredModelProfile.
                    Qwen4MoeMxfp4ModelProfile.
                    Qwen4MoePtq1ModelProfile.))
    ht))

(def +qwen4-moe-spec-lowered+
  (.call Qwen4MoeSpecProfile. .lower))

(def +qwen4-moe-wbt-gen1-cache+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht p (%compile-qwen4-moe-wbt p 1)))
              (list Qwen4MoeModelProfile.
                    Qwen4MoeUncensoredModelProfile.
                    Qwen4MoeMxfp4ModelProfile.
                    Qwen4MoePtq1ModelProfile.))
    ht))

(def (qwen4-moe-profile-lowered (prof Qwen4MoeModelProfile.))
  (or (hash-get +qwen4-moe-lowered-cache+ prof)
      (begin
        (validate-qwen4-moe-profile! prof)
        (.call prof .lower))))

(def (qwen4-moe-spec-profile-lowered)
  +qwen4-moe-spec-lowered+)

(def (qwen4-moe-weight-binding-table (prof Qwen4MoeModelProfile.) (generation 1))
  (unless (and (fixnum? generation) (fx> generation 0))
    (error "qwen4-moe-weight-binding-table: generation must be positive fixnum" generation))
  (or (and (fx= generation 1) (hash-get +qwen4-moe-wbt-gen1-cache+ prof))
      (begin
        (validate-qwen4-moe-profile! prof)
        (%compile-qwen4-moe-wbt prof generation))))

(def (qwen4-moe-plan-program (prof Qwen4MoeModelProfile.)
                             (n-layers #f)
                             (backend 'apple-metal)
                             (audit-0ulp? #t)
                             (regime 'mixed)
                             (generation 1))
  (validate-qwen4-moe-profile! prof)
  (unless (or (not n-layers) (and (fixnum? n-layers) (fx> n-layers 0)))
    (error "qwen4-moe-plan-program: n-layers must be #f or positive fixnum" n-layers))
  (unless (symbol? backend)
    (error "qwen4-moe-plan-program: backend must be symbol" backend))
  (unless (boolean? audit-0ulp?)
    (error "qwen4-moe-plan-program: audit-0ulp? must be boolean" audit-0ulp?))
  (unless (qwen4-moe-regime-valid? regime)
    (error "qwen4-moe-plan-program: invalid regime" regime))
  (unless (and (fixnum? generation) (fx> generation 0))
    (error "qwen4-moe-plan-program: generation must be positive fixnum" generation))
  (let* ((nl     (or n-layers (.@ prof n-layers)))
         (ple-ls (if (.has? prof ple-layer-ids) (.@ prof ple-layer-ids) '(1)))
         (ple-id (qwen4-moe-resolve-ple-layer-id ple-ls nl))
         (qsa-ev (if (.has? prof qsa-every) (.@ prof qsa-every) 4))
         (sched  (qwen4-moe-layer-schedule nl qsa-ev)))
    (compile-plan-bytecode 'hc-gdn-qsa-moe nl backend audit-0ulp? regime generation #t sched ple-id)))
