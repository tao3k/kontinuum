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
  (ext-id
   name
   dialect
   min-batch
   max-batch
   device-code
   supports-deterministic?
   max-kv-tier
   measured-us-per-tok
   quint-verified?)
  transparent: #t
  id: tao3k/kontinuum#extension-manifest)

(defstruct regime-context
  (name
   batch-size
   device-code
   deterministic-mode?
   kv-tier
   vocab-size)
  transparent: #t
  id: tao3k/kontinuum#regime-context)

(defstruct approved-plan-report
  (regime-name
   selected-kernel-name
   admitted-count
   rejected-count
   tokens-generated
   deterministic-0ulp-ok?
   mask-compliant?
   measured-c-token-us
   live-blocks-after)
  transparent: #t
  id: tao3k/kontinuum#approved-plan-report)

(defstruct closed-loop-report
  (regimes-verified
   illegal-optimizations-rejected
   incremental-nodes-preserved
   total-tokens-executed
   single-regime-kernel
   coalesced-regime-kernel
   deterministic-regime-kernel
   zero-leak?)
  transparent: #t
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
