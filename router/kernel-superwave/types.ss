;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/kernel-superwave/types
;;; Module:    Router.kernel-superwave (Hardware-Aware Router x Kernel.STileLang Co-Scheduler)
;;;
;;; Typed Superwave Co-Scheduling Receipts, Sub-Turn `<think>` Spectral Drift &
;;; `Split-Merkle` `WEAVE` Handoff Verdicts, and Sealed Scope Contract (< 400 LOC).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        :tao3k/kontinuum/router/endogenous-substrate/types)

(export
  (struct-out router-kernel-superwave-receipt)
  (struct-out router-subturn-drift-verdict)
  RouterKernelSuperwaveScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct router-kernel-superwave-receipt
  ((admitted?                  : :boolean)
   (backend                    : :symbol)
   (substrate-id               : :symbol)
   (layer                      : :fixnum)
   (k-eff                      : :fixnum)
   (m-eff-total                : :fixnum)
   (m-max-group                : :fixnum)
   (compute-wave-path          : :symbol)
   (vector-channel-cost        : :fixnum)
   (matrix-channel-cost        : :fixnum)
   (pingpong-zero-hbm?         : :boolean)
   (pingpong-sram-bytes        : :fixnum)
   (interstage-hbm-spill-bytes : :fixnum)
   (unfused-hbm-bytes          : :fixnum)
   (stile-router-0ulp-clean?   : :boolean)
   (tape-records-emitted       : :fixnum)
   (exact-dispatches           : :fixnum)
   (lowbit-dispatches          : :fixnum)
   (eora-epilogues             : :fixnum)
   (shannon-superwave-bytes    : :integer)
   (degenerate-roofline-bytes  : :integer)
   (shannon-superwave-gain     : :flonum))
  transparent: #t final: #t id: tao3k/kontinuum/router#router-kernel-superwave-receipt)

(defstruct router-subturn-drift-verdict
  ((action                     : :symbol)
   (clause-boundary?           : :boolean)
   (cjk-clause?                : :boolean)
   (spectral-hamming-dist      : :fixnum)
   (spectral-drift-pct         : :fixnum)
   (selected-worker-id         : :symbol)
   (transport-sort             : :symbol)
   (local-cold-reload-bytes    : :integer)
   (handoff-shannon-cost-bytes : :integer)
   (reused-split-merkle-blocks : :fixnum)
   (delta-split-merkle-blocks  : :fixnum)
   (tenant-isolated?           : :boolean)
   (updated-anchor-sig256      : :u64vector))
  transparent: #t final: #t id: tao3k/kontinuum/router#router-subturn-drift-verdict)

(define-type RouterKernelSuperwaveScopeType
  (.cc (Record RouterKernelSuperwaveProto.:              [RouterProtoType]
               router-kernel-superwave-metrics:          [RouterProcedureType]
               reset-router-kernel-superwave-metrics!:   [RouterProcedureType]
               router-backend->shannon-and-stile-lowering: [RouterProcedureType]
               router-certify-stile-router-0ulp?:        [RouterProcedureType]
               router-co-schedule-kernel-superwave!:     [RouterProcedureType]
               router-evaluate-subturn-think-drift-and-handoff!: [RouterProcedureType]
               router-recertify-kernel-superwave-policy!: [RouterProcedureType])
       identity: 'router/kernel-superwave/scope
       sealed: #t))
