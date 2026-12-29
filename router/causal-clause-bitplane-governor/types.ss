;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/causal-clause-bitplane-governor/types
;;; Module:    Router.causal-clause-bitplane-governor
;;;
;;; Typed records and Yuanxu Scope Contract for `Router.causal-clause-bitplane-governor`.
;;; Consumes down-dispatched `(emmu-kv +dual-view-isolation)` and
;;; `(oopp-prefill +block-isolated-attention)` features without duplicating KV or
;;; attention structs (`< 400 LOC`, zero C/FFI, zero OS mutexes).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  RouterCausalClauseBitplaneGovernorScopeType
  (struct-out router-causal-clause-cut-receipt)
  (struct-out router-hardware-counter-window)
  (struct-out router-counter-pareto-evolution-receipt))

(declare (block) (standard-bindings) (extended-bindings))

(define-type RouterCausalClauseBitplaneGovernorScopeType
  (.cc (Record
         RouterCausalClauseBitplaneGovernorProto.: [Object]
         router-causal-clause-bitplane-governor-metrics: [ProcedureType]
         reset-router-causal-clause-bitplane-governor-metrics!: [ProcedureType]
         router-execute-causal-clause-filtered-cut!: [ProcedureType]
         router-dispatch-oopp-super32-bitplane-prefetch!: [ProcedureType]
         create-router-hardware-counter-window: [ProcedureType]
         router-record-hardware-counter-sample!: [ProcedureType]
         router-synthesize-counter-cost-vector: [ProcedureType]
         router-closed-loop-counter-pareto-step!: [ProcedureType]
         router-recertify-causal-clause-bitplane-policy!: [ProcedureType])
       identity: 'router/causal-clause-bitplane-governor/scope
       sealed: #t))

(defstruct router-causal-clause-cut-receipt
  ((admitted?                       : :boolean)
   (mode                            : :symbol)
   (target-worker-id                : :symbol)
   (exact-lossless-preserved?       : :boolean)
   (turn-close-reason               : :symbol)
   (think-tokens-emitted            : :fixnum)
   (clauses-opened                  : :fixnum)
   (clauses-refuted                 : :fixnum)
   (moe-experts-unloaded            : :fixnum)
   (oopp-fact-waves-planned         : :fixnum)
   (active-zero-bleed?              : :boolean)
   (audit-view-exact-recall?        : :boolean)
   (turn-next-reprefill-waves       : :fixnum)
   (total-blocks                    : :fixnum)
   (shared-merkle-blocks            : :fixnum)
   (elided-dead-or-folded-blocks    : :fixnum)
   (cegar-msb-blocks                : :fixnum)
   (cegar-lsb-blocks                : :fixnum)
   (clause-filtered-wire-bytes      : :fixnum)
   (unfiltered-progressive-wire-bytes : :fixnum)
   (split-merkle-full-wire-bytes    : :fixnum)
   (monolithic-wire-bytes           : :fixnum)
   (wire-shannon-gain               : :flonum)
   (resurrected-dead-clauses        : :fixnum)
   (migrated-seq                    : :t)
   (cut-packet                      : :t))
  transparent: #t final: #t
  id: tao3k/kontinuum/router/causal-clause-bitplane-governor#router-causal-clause-cut-receipt)

(defstruct router-hardware-counter-window
  ((window-capacity   : :fixnum)
   (samples-box       : :t)
   (total-samples-box : :t))
  transparent: #t final: #t
  id: tao3k/kontinuum/router/causal-clause-bitplane-governor#router-hardware-counter-window)

(defstruct router-counter-pareto-evolution-receipt
  ((admitted?                  : :boolean)
   (action                     : :symbol)
   (staged-zero-tear?          : :boolean)
   (committed-quiescent?       : :boolean)
   (circuit-breaker-tripped?   : :boolean)
   (quarantined?               : :boolean)
   (active-champion-proto      : :symbol)
   (observed-wait-us           : :fixnum)
   (observed-dram-bytes        : :fixnum)
   (observed-energy-uj         : :fixnum)
   (observed-risk-mnats        : :fixnum)
   (superwave-cache-generation : :integer)
   (pending-mask               : :integer)
   (recertified-mask           : :integer))
  transparent: #t final: #t
  id: tao3k/kontinuum/router/causal-clause-bitplane-governor#router-counter-pareto-evolution-receipt)
