;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/spacetime-cartridge-governor/types
;;; Module:    Router.spacetime-cartridge-governor (Beyond-Transformer Coordinate-Pinned
;;;            Bellman Latent Spacetime, Ephemeral `<think>` KV Isolation, Spine-Preserving
;;;            MoE Sub-Depth & Bucket-1 `E_univ` Zero-Wave Cartridge Self-Acceleration)
;;;
;;; Typed Spacetime-Thinking Receipts, Tenant-Fenced Cartridge Crystals, Governor Hub,
;;; and Sealed Yuanxu Scope Contract (`< 400 LOC`, zero `Any`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        :tao3k/kontinuum/router/endogenous-substrate/types)

(export
  (struct-out router-spacetime-think-receipt)
  (struct-out router-tenant-cartridge-crystal)
  (struct-out router-cartridge-governor-hub)
  (struct-out router-cartridge-turn-receipt)
  RouterSpacetimeCartridgeGovernorScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct router-spacetime-think-receipt
  ((mode                      : :symbol)
   (exact-lossless-firewall?  : :boolean)
   (think-tokens-emitted      : :fixnum)
   (max-think-budget          : :fixnum)
   (think-close-reason        : :symbol)
   (dead-branches-tombstoned  : :fixnum)
   (think-kv-retracted?       : :boolean)
   (active-zero-bleed-fnv64   : :integer)
   (audit-recall-fnv64        : :integer)
   (gdn-ro-latent-steps       : :fixnum)
   (coordinates-locked?       : :boolean)
   (kv-pos-after              : :fixnum)
   (gdn-steps-after           : :fixnum)
   (rope-pos-after            : :fixnum)
   (subdepth-admitted?        : :boolean)
   (effective-moe-layers      : :fixnum)
   (total-spine-layers        : :fixnum)
   (moe-bytes-saved           : :fixnum)
   (kernel-wave-channel       : :symbol)
   (answer-winner-token       : :fixnum)
   (followup-winner-token     : :fixnum)
   (conformal-risk-mnats      : :fixnum)
   (tau-cert-mnats            : :fixnum)
   (shannon-spacetime-gain    : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/spacetime-cartridge-governor#router-spacetime-think-receipt)

(defstruct router-tenant-cartridge-crystal
  ((weave-tenant-id      : :string)
   (weave-domain-u64     : :integer)
   (route-key            : :symbol)
   (fwht-lanes           : :vector)
   (premise-clause       : :fixnum)
   (winner-token         : :fixnum)
   (confirm-count        : :fixnum)
   (plasticity-epoch     : :fixnum)
   (dred-epoch           : :fixnum)
   (conformal-risk-mnats : :fixnum)
   (attested-digest      : :string)
   (emitted-cartridge    : :t)
   (crystallized?        : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/spacetime-cartridge-governor#router-tenant-cartridge-crystal)

(defstruct router-cartridge-governor-hub
  ((proto                     : :t)
   (confirm-turns             : :fixnum)
   (tau-cert-mnats            : :fixnum)
   (dred-epoch                : :fixnum)
   (plasticity-epoch          : :fixnum)
   (retracted-clause-ids      : :list)
   (crystals                  : :list)
   (turns-executed            : :fixnum)
   (l0-zero-wave-hits         : :fixnum)
   (peer-e-univ-mounts        : :fixnum)
   (cross-tenant-rejects      : :fixnum)
   (cross-arch-e-iso-rejects  : :fixnum)
   (taint-graduation-blocks   : :fixnum)
   (dred-decrystallizations   : :fixnum)
   (stale-l0-hits             : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/spacetime-cartridge-governor#router-cartridge-governor-hub)

(defstruct router-cartridge-turn-receipt
  ((phase                         : :symbol)
   (admitted?                     : :boolean)
   (winner-token                  : :fixnum)
   (neural-layers-woken           : :fixnum)
   (zero-wave-l0?                 : :boolean)
   (crystallized-now?             : :boolean)
   (heterogeneous-e-univ-mounted? : :boolean)
   (cross-arch-e-iso-blocked?     : :boolean)
   (taint-blocked?                : :boolean)
   (effective-dred-epoch          : :fixnum)
   (stale-l0-hits                 : :fixnum)
   (logical-dense-bytes           : :integer)
   (physical-shannon-bytes        : :integer)
   (turn-shannon-gain             : :flonum)
   (emitted-cartridge             : :t)
   (peer-mount-receipt            : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/spacetime-cartridge-governor#router-cartridge-turn-receipt)

(define-type RouterSpacetimeCartridgeGovernorScopeType
  (.cc (Record RouterSpacetimeCartridgeGovernorProto.:              [RouterProtoType]
               router-spacetime-cartridge-governor-metrics:         [RouterProcedureType]
               reset-router-spacetime-cartridge-governor-metrics!:  [RouterProcedureType]
               router-select-asymmetric-kernel-wave-channel:        [RouterProcedureType]
               router-execute-spacetime-thinking-turn!:             [RouterProcedureType]
               create-router-cartridge-governor-hub:                [RouterProcedureType]
               router-lookup-tenant-cartridge-crystal:              [RouterProcedureType]
               router-step-weave-cartridge-self-accel!:             [RouterProcedureType]
               router-serve-graduated-heterogeneous-peer-l0!:       [RouterProcedureType]
               router-retract-weave-cartridge-dred!:                [RouterProcedureType]
               router-recertify-spacetime-cartridge-governor-policy!: [RouterProcedureType])
       identity: 'router/spacetime-cartridge-governor/scope
       sealed: #t))
