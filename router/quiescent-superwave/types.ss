;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/quiescent-superwave/types
;;; Module:    Router.quiescent-superwave (Quiescent 4D Pareto S-Tile-Lang Champion
;;;            Hot-Bind & 120Hz VSync 7-Gate Persistent Layer-Superwave Co-Scheduler)
;;;
;;; Typed Coordinator State, VSync Persistent Superwave Turn Receipts, Quiescent
;;; Champion Evolution Receipts, and Sealed Yuanxu Scope Contract (`< 400 LOC`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        :tao3k/kontinuum/router/endogenous-substrate/types)

(export
  (struct-out router-quiescent-superwave-coordinator)
  (struct-out router-vsync-superwave-turn-receipt)
  (struct-out router-champion-evolution-receipt)
  RouterQuiescentSuperwaveScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct router-quiescent-superwave-coordinator
  ((champion-registry    : :t)
   (champion-dispatcher  : :t)
   (pareto-governor      : :t)
   (c3-graph             : :t)
   (obl-table            : :t)
   (target-class         : :string)
   (staged-pareto-box    : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/quiescent-superwave#router-quiescent-superwave-coordinator)

(defstruct router-vsync-superwave-turn-receipt
  ((admitted-persistent-superwave?  : :boolean)
   (execution-path                  : :symbol)
   (turn-handle                     : :t)
   (turn-champion-epoch             : :fixnum)
   (active-champion-proto           : :symbol)
   (superwave-cache-generation      : :fixnum)
   (vsync-decision                  : :t)
   (eliminated-launches             : :fixnum)
   (eliminated-hbm-bytes            : :integer)
   (logical-unfused-bytes           : :integer)
   (physical-shannon-bytes          : :integer)
   (compound-superwave-shannon-gain : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/quiescent-superwave#router-vsync-superwave-turn-receipt)

(defstruct router-champion-evolution-receipt
  ((admitted?                  : :boolean)
   (staged-for-quiescence?     : :boolean)
   (committed-now?             : :boolean)
   (reason                     : :symbol)
   (champion-epoch             : :fixnum)
   (superwave-cache-generation : :fixnum)
   (pending-mask               : :fixnum)
   (recertified-mask           : :fixnum)
   (proof-marshaled-bytes      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/quiescent-superwave#router-champion-evolution-receipt)

(define-type RouterQuiescentSuperwaveScopeType
  (.cc (Record RouterQuiescentSuperwaveProto.:                [RouterProtoType]
               router-quiescent-superwave-metrics:            [RouterProcedureType]
               reset-router-quiescent-superwave-metrics!:     [RouterProcedureType]
               create-router-quiescent-superwave-coordinator: [RouterProcedureType]
               router-begin-vsync-persistent-superwave-turn!: [RouterProcedureType]
               router-end-quiescent-superwave-turn!:          [RouterProcedureType]
               router-propose-pareto-champion-hotbind!:       [RouterProcedureType]
               router-record-superwave-silicon-telemetry!:    [RouterProcedureType])
       identity: 'router/quiescent-superwave/scope
       sealed: #t))
