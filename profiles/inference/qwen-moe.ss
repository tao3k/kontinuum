;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular POO Profile for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`,
;;; HF SHA 849378c8, ADR-0073; migrated to canonical Plane-1 L1 `json-proto`
;;; prototypes in `ADR-0140`, `REQ-JPROTO-12`).

(import (only-in :clan/poo/object .def .@ .call .has?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/runtime/inference-engine/weight-binding-core
                 +hc-qsa-ple-weight-bindings+
                 +wbt-meta-rope-neox+
                 +wbt-meta-ssm-q-inv-sqrt+
                 +wbt-meta-force-q-gate+
                 +wbt-meta-explicit-rope+
                 +wbt-meta-explicit-ssm-qs+
                 compile-weight-binding-table)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 compile-plan-bytecode)
        "configs.ss"
        "headroom-overclock.ss"
        "model-spec-contracts.ss")

(export Qwen4MoeModelProfile.
        Qwen4MoeMxfp4ModelProfile.
        Qwen4MoePtq1ModelProfile.
        Qwen4MoeSpecProfile.
        Qwen4MoeOverclockPolicy.
        qwen4-moe-profile-lowered
        qwen4-moe-spec-profile-lowered
        qwen4-moe-weight-binding-table
        qwen4-moe-plan-program)

(def QwenMoeBaseJson
  (json-proto ModelFamilySpecContract "./specs/qwen-moe-base.json"))
(def QwenMoeMxfpJson
  (json-proto ModelFamilySpecContract "./specs/qwen-moe-mxfp.json"))
(def QwenMoePtqJson
  (json-proto ModelFamilySpecContract "./specs/qwen-moe-ptq.json"))
(def QwenMoeSpecJson
  (json-proto SpecPolicyContract "./specs/qwen-moe-spec.json"))

;; Canonical Qwen/Qwen4-35B-A3B (`Q4_0`) POO ModelProfile:
(.def (Qwen4MoeModelProfile. @ [QwenMoeBaseJson ModelProfile.])
  weight-bindings: +hc-qsa-ple-weight-bindings+)

;; Quantization variants via 2-slot JSON POO prototype inheritance:
(.def (Qwen4MoeMxfp4ModelProfile. @ [QwenMoeMxfpJson Qwen4MoeModelProfile.]))
(.def (Qwen4MoePtq1ModelProfile. @ [QwenMoePtqJson Qwen4MoeModelProfile.]))

;; C1-hardened Qwen4-MoE speculative policy profile:
(.def (Qwen4MoeSpecProfile. @ [QwenMoeSpecJson HybridSsmSpecProfile.]))

;; Model-level dynamic extension of the hardware-blind `HeadroomOverclockEngine.`:
(.def (Qwen4MoeOverclockPolicy. @ MoeHeadroomOverclockPolicy.)
  profile-id: 'qwen4-35b-a3b-overclock-policy)

(def (qwen4-moe-profile-lowered (prof Qwen4MoeModelProfile.))
  (.call prof .lower))

(def (qwen4-moe-spec-profile-lowered)
  (.call Qwen4MoeSpecProfile. .lower))

(def +qwen4-moe-wbt-meta-flags+
  (fxior +wbt-meta-rope-neox+
         +wbt-meta-ssm-q-inv-sqrt+
         +wbt-meta-force-q-gate+
         +wbt-meta-explicit-rope+
         +wbt-meta-explicit-ssm-qs+))

(def (qwen4-moe-weight-binding-table (prof Qwen4MoeModelProfile.) (generation 1))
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

(def (qwen4-moe-plan-program (prof Qwen4MoeModelProfile.)
                             (n-layers #f)
                             (backend 'apple-metal)
                             (audit-0ulp? #t)
                             (regime 'mixed)
                             (generation 1))
  (let* ((nl     (if (and (fixnum? n-layers) (fx> n-layers 0)) n-layers (.@ prof n-layers)))
         (ple-ls (if (.has? prof ple-layer-ids) (.@ prof ple-layer-ids) '(1)))
         (ple-id (if (and (pair? ple-ls) (fixnum? (car ple-ls)) (fx< (car ple-ls) nl))
                   (car ple-ls)
                   -1))
         (qsa-ev (if (.has? prof qsa-every) (.@ prof qsa-every) 4))
         (sched  (let lp ((l 0) (acc '()))
                   (if (fx>= l nl)
                     (reverse acc)
                     (let ((lk (if (and (fx> qsa-ev 0) (fx= (fxmodulo (fx+ l 1) qsa-ev) 0))
                                 'hc-qsa
                                 'hc-gdn)))
                       (lp (fx+ l 1) (cons lk acc)))))))
    (compile-plan-bytecode 'hc-gdn-qsa-moe nl backend audit-0ulp? regime generation #t sched ple-id)))
