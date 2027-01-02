;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/disaggregated-failover/types
;;; Module:    Router.disaggregated-failover
;;;
;;; Typed `Bucket-3` Disaggregated Ping-Pong Staging Tickets, Optical CXL/UB
;;; Chained `256B` `Super32` Failover Receipts, and Sealed Yuanxu Scope Contract
;;; (`< 400 LOC`, zero C/FFI, zero OS mutexes).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  (struct-out router-disaggregated-bucket3-ticket)
  (struct-out router-disaggregated-failover-receipt)
  RouterDisaggregatedFailoverScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct router-disaggregated-bucket3-ticket
  ((staged?                    : :boolean)
   (fallback-local-s0-s1?      : :boolean)
   (verdict-tag                : :symbol)
   (active-slot-before         : :fixnum)
   (inactive-staged-slot       : :fixnum)
   (active-slot-torn-reads     : :fixnum)
   (bucket3-ticket             : :t)   ;; router-pingpong-cut-ticket
   (optical-chain-pack         : :t)   ;; cxl-ub-chained-dma-pack
   (wave-domain                : :fixnum)
   (dred-epoch                 : :fixnum)
   (plasticity-epoch           : :fixnum)
   (terminal-chain-seal-u60    : :integer)
   (dred-zombies-excluded      : :fixnum)
   (chained-sg-bytes           : :fixnum)
   (dense-remote-bytes         : :fixnum)
   (optical-chained-energy-pj  : :integer)
   (dense-remote-energy-pj     : :integer)
   (chained-shannon-gain       : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/disaggregated-failover#router-disaggregated-bucket3-ticket)

(defstruct router-disaggregated-failover-receipt
  ((admitted?                    : :boolean)
   (verdict-tag                  : :symbol)
   (standby-worker-id            : :symbol)
   (optical-chain-verified?      : :boolean)
   (fallback-local-s0-s1?        : :boolean)
   (next-pingpong-slot           : :fixnum)
   (next-pingpong-generation     : :integer)
   (re-prefill-tokens            : :fixnum)
   (replayed-tail-tokens         : :fixnum)
   (effective-dred-epoch         : :fixnum)
   (effective-retracted-clauses  : :list)
   (tombstone-resurrection-leaks : :fixnum)
   (dual-view-isolated?          : :boolean)
   (oopp-zero-bleed-ready?       : :boolean)
   (hydrated-bit-identical?      : :boolean)
   (chained-sg-bytes             : :fixnum)
   (dense-remote-bytes           : :fixnum)
   (chained-shannon-gain         : :flonum)
   (recovered-seq                : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/router/disaggregated-failover#router-disaggregated-failover-receipt)

(define-type RouterDisaggregatedFailoverScopeType
  (.cc (Record RouterDisaggregatedFailoverProto.:                    [Object]
               router-disaggregated-failover-metrics:                [ProcedureType]
               reset-router-disaggregated-failover-metrics!:         [ProcedureType]
               router-stage-bucket3-pingpong-disaggregated-cut!:     [ProcedureType]
               router-execute-bucket3-disaggregated-sigkill-failover!: [ProcedureType]
               router-recertify-disaggregated-failover-policy!:      [ProcedureType])
       identity: 'router/disaggregated-failover/scope
       sealed: #t))
