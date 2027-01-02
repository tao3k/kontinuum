;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/weave-handoff/types
;;; Module:    Router.weave-handoff (Beyond-Transformer Sub-Turn Physical State Handoff)
;;;
;;; Typed `WEAVE` Peer Handoff Endpoints, Sub-Turn Physical State Migration Receipts,
;;; and Sealed Yuanxu Scope Contract (`RouterWeaveHandoffScopeType`, `< 400 LOC`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        :tao3k/kontinuum/router/endogenous-substrate/types
        :tao3k/kontinuum/router/weave-fabric/types)

(export
  (struct-out weave-peer-handoff-endpoint)
  (struct-out router-weave-subturn-handoff-receipt)
  RouterWeaveHandoffScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct weave-peer-handoff-endpoint
  ((worker-node    : weave-worker-node)
   (arena          : :t)
   (canonical-pool : :t)
   (federation-rt  : :t)
   (consumer-model : :t)
   (consumer-sgpt  : :t)
   (consumer-mf    : :t))
  transparent: #t final: #t id: tao3k/kontinuum/router/weave-handoff#weave-peer-handoff-endpoint)

(defstruct router-weave-subturn-handoff-receipt
  ((admitted?                  : :boolean)
   (handoff-mode               : :symbol)
   (selected-worker-id         : :symbol)
   (transport-sort             : :symbol)
   (tenant-isolated?           : :boolean)
   (cross-arch-iso-blocked?    : :boolean)
   (reused-merkle-slabs        : :fixnum)
   (delta-shipped-slabs        : :fixnum)
   (ssm-snapshot-shipped-bytes : :fixnum)
   (physical-wire-bytes        : :fixnum)
   (monolithic-prefix-bytes    : :fixnum)
   (shannon-handoff-gain       : :flonum)
   (preempt-copied-bytes       : :fixnum)
   (interactive-wait-us        : :fixnum)
   (monolithic-wait-us         : :fixnum)
   (meets-interactive-slo?     : :boolean)
   (hydrated-seq               : :t)
   (hydrated-bit-identical?    : :boolean)
   (graduated-mount-receipt    : :t)
   (emitted-cartridge          : :t))
  transparent: #t final: #t id: tao3k/kontinuum/router/weave-handoff#router-weave-subturn-handoff-receipt)

(define-type RouterWeaveHandoffScopeType
  (.cc (Record RouterWeavePhysicalHandoffProto.:             [RouterProtoType]
               router-weave-handoff-metrics:                 [RouterProcedureType]
               reset-router-weave-handoff-metrics!:          [RouterProcedureType]
               router-preseed-peer-canonical-slabs!:         [RouterProcedureType]
               router-execute-subturn-weave-physical-handoff!: [RouterProcedureType]
               router-recertify-weave-handoff-policy!:       [RouterProcedureType])
       identity: 'router/weave-handoff/scope
       sealed: #t))
