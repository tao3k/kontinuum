;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Declarative POO Profile for Single-Backbone IDWR (`OpenJev-4B`)
;;; (`profiles/inference/openjev-compact.ss`, REQ-IDWR-1..5, ADR-0013; migrated
;;; to canonical Plane-1 L1 `json-proto` prototypes in `ADR-0138`, `REQ-JPROTO-9`):
;;;   - Shares 100% of Qwen4 BPE tokens and `hybrid_ssm.c` hybrid GDN + GQA
;;;     operators with `Qwen4-35B-A3B` (`0` re-tokenization,
;;;     `0` extra foreign encoder stacks).
;;;   - All 5 POO prototypes are embedded at compile time from zero-digit L1 JSON
;;;     files under `./specs/*.json` and composed via ordinary POO prototype
;;;     inheritance (`@ [ChildJson Parent.]`), so absent JSON keys inherit intact.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 make-plan-op
                 emit-plan-bytecode
                 +scratch-x+
                 +scratch-xb+
                 +scratch-none+
                 +plan-layer-per-iter+
                 +plan-op-set-interact-decide+
                 +plan-flag-audit-0ulp-ok+))

(export DecisionRouterTransportContract
        OpenJevDecisionProfileContract
        DecisionRouterTransportPolicy.
        EnsembleDecisionRouterPolicy.
        OpenJev4bDecisionProfile.
        OpenJev4bQ4DecisionProfile.
        OpenJev4bQ2tDecisionProfile.
        openjev-4b-decision-plan-program)

(def DecisionRouterTransportContract
  (ProtoRecord
    (list
      (list 'mode                    (ProtoSymbolEnum '(single-host-unified ensemble-rpc-op16)) 'single-host-unified)
      (list 'rpc-opcode              ProtoInteger 0)
      (list 'openjev-quant           (ProtoSymbolEnum '(mxfp4 q4_0 q2t)) 'mxfp4)
      (list 'shared-tokenizer?       ProtoBool    #t)
      (list 'extra-encoder-stacks    ProtoInteger 0)
      (list 'tau-escape-milli        ProtoInteger 550)
      (list 'tau-up-milli            ProtoInteger 750)
      (list 'tau-down-milli          ProtoInteger 550)
      (list 'max-brier-delta-milli   ProtoInteger 15)
      (list 'early-exit-layer        ProtoInteger 20)
      (list 'early-exit-tau-milli    ProtoInteger 880)
      (list 'early-exit-margin-milli ProtoInteger 250)
      (list 'prefetch-risk-tau-milli ProtoInteger 600)
      (list 'max-prefetch-mb         ProtoInteger 512)
      (list 'lambda-fault            ProtoReal    1.0)
      (list 'lambda-burn             ProtoReal    0.25))))

(def OpenJevDecisionProfileContract
  (ProtoRecord
    (list
      (list 'profile-id              ProtoSymbol  'openjev-4b-decision)
      (list 'family                  ProtoSymbol  'qwen4-hybrid-decision)
      (list 'state-kind              (ProtoSymbolEnum '(ssm-snapshot paged-kv mla-latent)) 'ssm-snapshot)
      (list 'decoupled-ssm?          ProtoBool    #t)
      (list 'ssm-slot-bytes          ProtoInteger 4194304)
      (list 'kv-block-bytes          ProtoInteger 65536)
      (list 'n-layers                ProtoInteger 32)
      (list 'hidden-dim              ProtoInteger 2560)
      (list 'set-dim                 ProtoInteger 512)
      (list 'set-layers              ProtoInteger 2)
      (list 'set-heads               ProtoInteger 8)
      (list 'ffn-dim                 ProtoInteger 2048)
      (list 'weight-dtype            (ProtoSymbolEnum '(mxfp4 q4_0 q2t)) 'mxfp4)
      (list 'head-weight-dtype       (ProtoSymbolEnum '(f16 bf16 f32)) 'f16)
      (list 'prefix-publish-policy   ProtoSymbol  'exact-boundary)
      (list 'tier3-cartridge-mode    ProtoSymbol  'none)
      (list 'default-spec-window     ProtoInteger 0)
      (list 'default-prefill-chunk   ProtoInteger 512)
      (list 'tokenizer-shared        ProtoSymbol  'qwen4-bpe-shared)
      (list 'max-options             ProtoInteger 20)
      (list 'option-persist-kv?      ProtoBool    #f)
      (list 'writeback-bytes         ProtoInteger 96)
      (list 'early-exit-layer        ProtoInteger 20)
      (list 'emmu-adaptive-custody?  ProtoBool    #t))))

;; Unified POO deployment topology & calibration policy (Phase 1 default: single-host).
;; Note: `rpc-opcode` is absent from `decision-router-single-host.json` (no slot defined).
(def DecisionRouterSingleHostJson
  (json-proto DecisionRouterTransportContract "./specs/decision-router-single-host.json"))
(def DecisionRouterTransportPolicy. DecisionRouterSingleHostJson)

;; Phase 2 deferred multi-node Ensemble override (swaps ONLY transport mode + rpc-opcode).
(def DecisionRouterEnsembleJson
  (json-proto DecisionRouterTransportContract "./specs/decision-router-ensemble.json"))
(.def (EnsembleDecisionRouterPolicy. @ [DecisionRouterEnsembleJson DecisionRouterTransportPolicy.]))

;; Canonical single-backbone `OpenJev-4B` (hybrid GDN + GQA) POO ModelProfile.
(def OpenJevDecisionMxfpJson
  (json-proto OpenJevDecisionProfileContract "./specs/openjev-decision-mxfp.json"))
(def OpenJev4bDecisionProfile. OpenJevDecisionMxfpJson)

;; Certified `Q4_0` baseline profile (2.383 GB, 0.00 mB Brier baseline).
(def OpenJevDecisionQfourJson
  (json-proto OpenJevDecisionProfileContract "./specs/openjev-decision-qfour.json"))
(.def (OpenJev4bQ4DecisionProfile. @ [OpenJevDecisionQfourJson OpenJev4bDecisionProfile.]))

;; Optional low-bit `Q2T` profile — admitted ONLY when Brier delta <= 0.015 (REQ-IDWR-5).
(def OpenJevDecisionQtwoJson
  (json-proto OpenJevDecisionProfileContract "./specs/openjev-decision-qtwo.json"))
(.def (OpenJev4bQ2tDecisionProfile. @ [OpenJevDecisionQtwoJson OpenJev4bDecisionProfile.]))

;; Emit a certified 0-ULP `Plan Bytecode` tail instruction for `OP_SET_INTERACT_DECIDE`.
(def (openjev-4b-decision-plan-program (num-options : :fixnum := 12)
                                       (dim : :fixnum := 256))
  (when (or (fx< num-options 2) (fx> num-options 20))
    (error "OpenJev-4B num-options out of [2, 20] bounds" num-options))
  (let ((ops (list (make-plan-op
                     +plan-op-set-interact-decide+
                     +scratch-x+
                     +scratch-none+
                     +scratch-xb+
                     +plan-flag-audit-0ulp-ok+
                     +plan-layer-per-iter+
                     num-options
                     dim))))
    (emit-plan-bytecode ops 1 'decode 1 #t 0 'qwen4-hybrid-decision 'metal)))
