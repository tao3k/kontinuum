;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Scope Types for `runtime/epistemic-attention/` (`ADR-0097`, `REQ-EMMU-48`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type Function. Object Record Bool)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType)
        "./objects.ss")

(export EpistemicAttentionPrototypesType
        EpistemicAttentionContractsType
        EpistemicAttentionScopeType)

(define-type EpistemicAttentionPrototypesType
  (.cc (Record base-layer: [Object]
               super32-attn: [Object]
               anchor-first-super32: [Object]
               head-role-split: [Object]
               epistemic-epilogue: [Object]
               intensional-predicate: [Object]
               chunked-wy-gdn: [Object]
               spectral-gdn: [Object]
               actuator-port: [Object]
               live-edvm-actuator: [Object]
               boundary-contract: [Object]
               six-law-attention: [Object]
               information-certificate: [Object]
               zero-ulp-exact-cert: [Object]
               argmax-invariant-cert: [Object]
               bounded-kl-cert: [Object]
               canonical-quotient-cert: [Object])
       sealed: #t))

(define-type EpistemicAttentionContractsType
  (.cc (Record sequence-mixing-layer: [Type]
               dispatch-spec: [Type]
               six-law-dispatch-plan: [Type]
               information-certificate: [Type])
       sealed: #t))

(define-type EpistemicAttentionScopeType
  (.cc (Record make-super32-attention-spec:
                 [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer]
                       outputs: [EpistemicAttnDispatchSpecType])]
               make-chunked-gdn-spec:
                 [(.cc Function. inputs: [Integer Integer Integer Integer Integer Bool]
                       outputs: [EpistemicAttnDispatchSpecType])]
               make-batched-gdn-spec: [ProcedureType]
               plan-head-role-split: [ProcedureType]
               evaluate-epistemic-epilogue: [ProcedureType]
               intensional-token-visible?: [ProcedureType]
               hot-tail-exfold-eligible?: [ProcedureType]
               compute-wave-epistemic-surprisal-bps: [ProcedureType]
               compute-spectral-replay-horizon: [ProcedureType]
               six-law-routed-blocklist-admit?: [ProcedureType]
               six-law-plan-attention-dispatch: [ProcedureType]
               cert-admit-anchor-first-super32?: [ProcedureType]
               cert-effective-super32-cutoff: [ProcedureType]
               make-super32-attention-stage:
                 [(.cc Function. inputs: [] optional: [Object] outputs: [Object])]
               make-chunked-gdn-stage:
                 [(.cc Function. inputs: [] optional: [Object] outputs: [Object])]
               bind-edvm-epistemic-session!: [ProcedureType]
               dispatch-live-edvm-attention-spec!: [ProcedureType]
               prototypes: [EpistemicAttentionPrototypesType]
               contracts: [EpistemicAttentionContractsType])
       identity: 'epistemic-attention/scope
       sealed: #t))
