;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol List)
        (only-in :clan/poo/number Integer))
(export (struct-out extension-manifest)
        (struct-out regime-context)
        (struct-out approved-plan-report)
        (struct-out closed-loop-report)
        ExtensionManifestType
        RegimeContextType
        ApprovedPlanReportType
        ClosedLoopReportType
        ExtensionRegistryScopeType)

(defstruct extension-manifest
  ((ext-id                  : :fixnum)
   (name                    : :symbol)
   (dialect                 : :symbol)
   (min-batch               : :fixnum)
   (max-batch               : :fixnum)
   (device-code             : :fixnum)
   (supports-deterministic? : :boolean)
   (max-kv-tier             : :fixnum)
   (measured-us-per-tok     : :fixnum)
   (quint-verified?         : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#extension-manifest)

(defstruct regime-context
  ((name                : :symbol)
   (batch-size          : :fixnum)
   (device-code         : :fixnum)
   (deterministic-mode? : :boolean)
   (kv-tier             : :fixnum)
   (vocab-size          : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#regime-context)

(defstruct approved-plan-report
  ((regime-name           : :symbol)
   (selected-kernel-name  : :symbol)
   (admitted-count        : :fixnum)
   (rejected-count        : :fixnum)
   (tokens-generated      : :fixnum)
   (deterministic-0ulp-ok? : :boolean)
   (mask-compliant?       : :boolean)
   (measured-c-token-us   : :integer)
   (live-blocks-after     : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#approved-plan-report)

(defstruct closed-loop-report
  ((regimes-verified              : :fixnum)
   (illegal-optimizations-rejected : :fixnum)
   (incremental-nodes-preserved   : :fixnum)
   (total-tokens-executed         : :fixnum)
   (single-regime-kernel          : :symbol)
   (coalesced-regime-kernel       : :symbol)
   (deterministic-regime-kernel   : :symbol)
   (zero-leak?                    : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#closed-loop-report)

(define-type (ExtensionManifestType @ Type.)
  .element?: extension-manifest?)

(define-type (RegimeContextType @ Type.)
  .element?: regime-context?)

(define-type (ApprovedPlanReportType @ Type.)
  .element?: approved-plan-report?)

(define-type (ClosedLoopReportType @ Type.)
  .element?: closed-loop-report?)

(define-type ExtensionRegistryScopeType
  (.cc (Record default-kernel-manifests: [(.cc Function. inputs: [] outputs: [(List ExtensionManifestType)])]
               select-admissible-kernel: [(.cc Function. inputs: [RegimeContextType] outputs: [(List Symbol)])]
               run-compiler-to-c11-closed-loop: [(.cc Function. inputs: [] outputs: [ClosedLoopReportType])]
               closed-loop-report-regimes-verified: [(.cc Function. inputs: [ClosedLoopReportType] outputs: [Integer])]
               closed-loop-report-illegal-optimizations-rejected: [(.cc Function. inputs: [ClosedLoopReportType] outputs: [Integer])]
               closed-loop-report-incremental-nodes-preserved: [(.cc Function. inputs: [ClosedLoopReportType] outputs: [Integer])]
               closed-loop-report-total-tokens-executed: [(.cc Function. inputs: [ClosedLoopReportType] outputs: [Integer])]
               closed-loop-report-single-regime-kernel: [(.cc Function. inputs: [ClosedLoopReportType] outputs: [Symbol])]
               closed-loop-report-coalesced-regime-kernel: [(.cc Function. inputs: [ClosedLoopReportType] outputs: [Symbol])]
               closed-loop-report-deterministic-regime-kernel: [(.cc Function. inputs: [ClosedLoopReportType] outputs: [Symbol])]
               closed-loop-report-zero-leak?: [(.cc Function. inputs: [ClosedLoopReportType] outputs: [Bool])])
       identity: 'extension-registry/scope
       sealed: #t))
