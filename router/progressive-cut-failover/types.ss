;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/progressive-cut-failover/types
;;; Module:    Router.progressive-cut-failover (Beyond-Transformer Progressive
;;;            CEGAR Bitplane Split-Merkle Cut, Fused VocabQuotient Epilogue &
;;;            Bucket-3 Ping-Pong SIGKILL Zero-Re-Prefill Failover)
;;;
;;; Typed Progressive Bitplane Cut Packets, Fused Epilogue Receipts, Ping-Pong
;;; Quaternary Failover Tickets/Receipts, and Sealed Yuanxu Scope Contract (`< 400 LOC`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        :tao3k/kontinuum/router/endogenous-substrate/types)

(export
  (struct-out router-cegar-progressive-slab-op)
  (struct-out router-progressive-cut-packet)
  (struct-out router-progressive-cut-receipt)
  (struct-out router-fused-epilogue-wave-receipt)
  (struct-out router-pingpong-cut-ticket)
  (struct-out router-pingpong-failover-receipt)
  RouterProgressiveCutFailoverScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct router-cegar-progressive-slab-op
  ((block-idx         : :fixnum)
   (key               : :t)
   (canonical-pos     : :fixnum)
   (mode              : :symbol)   ;; 'shared-merkle-hit | 'cegar-msb-certified | 'cegar-lsb-escalated
   (raw-byte-len      : :fixnum)
   (msb-payload       : :t)        ;; #f or :u8vector (BF16-MSB upper bitplane + tail bytes)
   (lsb-shipped       : :t)        ;; #f when deferred, :u8vector when escalated on wire
   (lsb-deferred      : :t)        ;; retained on sender for on-demand exact 0-ULP escalation
   (residual-l2-bound : :flonum)
   (wire-bytes        : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/progressive-cut-failover#router-cegar-progressive-slab-op)

(defstruct router-progressive-cut-packet
  ((total-blocks                : :fixnum)
   (shared-merkle-blocks        : :fixnum)
   (cegar-msb-only-blocks       : :fixnum)
   (cegar-lsb-escalated-blocks  : :fixnum)
   (slab-payload-bytes          : :fixnum)
   (merkle-digest-bytes         : :fixnum)
   (progressive-wire-bytes      : :integer)
   (split-merkle-full-wire-bytes : :integer)
   (monolithic-wire-bytes       : :integer)
   (shannon-progressive-gain    : :flonum)
   (slab-ops                    : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/progressive-cut-failover#router-progressive-cut-packet)

(defstruct router-progressive-cut-receipt
  ((admitted?                    : :boolean)
   (mode                         : :symbol)
   (selected-worker-id           : :symbol)
   (transport-lane               : :symbol)
   (tenant-isolated?             : :boolean)
   (cross-arch-iso-blocked?      : :boolean)
   (total-blocks                 : :fixnum)
   (shared-merkle-blocks         : :fixnum)
   (cegar-msb-only-blocks        : :fixnum)
   (cegar-lsb-escalated-blocks   : :fixnum)
   (ssm-transferred-bytes        : :fixnum)
   (progressive-wire-bytes       : :integer)
   (split-merkle-full-wire-bytes : :integer)
   (monolithic-wire-bytes        : :integer)
   (shannon-progressive-gain     : :flonum)
   (cegar-winner-flips           : :fixnum)
   (hydrated-exact-0ulp?         : :boolean)
   (hydrated-seq                 : :t)
   (cut-packet                   : :t)
   (peer-mount-receipt           : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/progressive-cut-failover#router-progressive-cut-receipt)

(defstruct router-fused-epilogue-wave-receipt
  ((mode                         : :symbol)
   (emitted-tokens               : :list)
   (winner-logit                 : :flonum)
   (zero-ulp-argmax-exact?       : :boolean)
   (lmhead-rows-evaluated        : :fixnum)
   (lmhead-rows-skipped          : :fixnum)
   (cold-clusters-pruned         : :fixnum)
   (cold-clusters-scanned        : :fixnum)
   (physical-epilogue-dram-bytes : :integer)
   (dense-epilogue-dram-bytes    : :integer)
   (epilogue-shannon-gain        : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/progressive-cut-failover#router-fused-epilogue-wave-receipt)

(defstruct router-pingpong-cut-ticket
  ((committed?            : :boolean)
   (peer-id               : :symbol)
   (active-pingpong-slot  : :fixnum)
   (arena-offset          : :fixnum)
   (frame-wire-bytes      : :fixnum)
   (pingpong-generation   : :integer)
   (snapshot-dred-epoch   : :fixnum)
   (retracted-clause-ids  : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/progressive-cut-failover#router-pingpong-cut-ticket)

(defstruct router-pingpong-failover-receipt
  ((admitted?                : :boolean)
   (verdict                  : :symbol)
   (standby-worker-id        : :symbol)
   (next-pingpong-slot       : :fixnum)
   (next-pingpong-generation : :integer)
   (frame-wire-bytes         : :fixnum)
   (re-prefill-tokens        : :fixnum)
   (replayed-tail-tokens     : :fixnum)
   (effective-dred-epoch     : :fixnum)
   (retracted-clause-ids     : :list)
   (hydrated-bit-identical?  : :boolean)
   (recovered-seq            : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/progressive-cut-failover#router-pingpong-failover-receipt)

(define-type RouterProgressiveCutFailoverScopeType
  (.cc (Record RouterProgressiveCutFailoverProto.:              [RouterProtoType]
               router-progressive-cut-failover-metrics:         [RouterProcedureType]
               reset-router-progressive-cut-failover-metrics!:  [RouterProcedureType]
               router-split-slab-cegar-bitplanes:               [RouterProcedureType]
               router-reconstruct-slab-from-bitplanes:          [RouterProcedureType]
               router-cegar-msb-certified-no-flip?:             [RouterProcedureType]
               router-build-progressive-cegar-cut-packet:       [RouterProcedureType]
               router-execute-progressive-cegar-subturn-cut!:   [RouterProcedureType]
               router-escalate-progressive-cut-to-exact-0ulp!:  [RouterProcedureType]
               router-schedule-fused-epilogue-superwave!:       [RouterProcedureType]
               router-snapshot-pingpong-quaternary-cut!:        [RouterProcedureType]
               router-execute-pingpong-sigkill-failover!:       [RouterProcedureType]
               router-recertify-progressive-failover-policy!:   [RouterProcedureType])
       identity: 'router/progressive-cut-failover/scope
       sealed: #t))
