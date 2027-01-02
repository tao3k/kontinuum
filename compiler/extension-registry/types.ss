;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Symbol List)
        (only-in :clan/poo/number Integer))
(export (struct-out extension-manifest)
        (struct-out regime-context)
        (struct-out approved-plan-report)
        (struct-out closed-loop-report)
        +ext-dev-amx+
        +ext-dev-metal+
        +ext-dev-cuda+
        extension-device-code-valid?
        extension-manifest-contract-valid?
        regime-context-contract-valid?
        approved-plan-report-contract-valid?
        closed-loop-report-contract-valid?
        extension-manifest-admissible?
        make-extension-manifest-index
        ExtensionManifestType
        RegimeContextType
        ApprovedPlanReportType
        ClosedLoopReportType
        ExtensionRegistryScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(def +ext-dev-amx+   1)
(def +ext-dev-metal+ 2)
(def +ext-dev-cuda+  3)

(def (%non-empty-symbol? x) => :boolean
  (if (and (symbol? x) (fx> (string-length (symbol->string x)) 0)) #t #f))

;; O(1) zero-allocation closed-domain device capability code validator (`1=amx, 2=metal, 3=cuda`).
(def (extension-device-code-valid? code) => :boolean
  (if (and (fixnum? code)
           (fx>= code +ext-dev-amx+)
           (fx<= code +ext-dev-cuda+))
    #t
    #f))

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

(def (extension-manifest-contract-valid? m) => :boolean
  (if (and (extension-manifest? m)
           (let ((eid (extension-manifest-ext-id m))
                 (minb (extension-manifest-min-batch m))
                 (maxb (extension-manifest-max-batch m))
                 (dev (extension-manifest-device-code m))
                 (kvt (extension-manifest-max-kv-tier m))
                 (us (extension-manifest-measured-us-per-tok m)))
             (and (fixnum? eid) (fx> eid 0)
                  (%non-empty-symbol? (extension-manifest-name m))
                  (%non-empty-symbol? (extension-manifest-dialect m))
                  (fixnum? minb) (fixnum? maxb)
                  (fx>= minb 1) (fx<= minb maxb)
                  (extension-device-code-valid? dev)
                  (boolean? (extension-manifest-supports-deterministic? m))
                  (fixnum? kvt) (fx>= kvt 0)
                  (fixnum? us) (fx> us 0)
                  (boolean? (extension-manifest-quint-verified? m)))))
    #t
    #f))

(def (regime-context-contract-valid? r) => :boolean
  (if (and (regime-context? r)
           (let ((bs (regime-context-batch-size r))
                 (dev (regime-context-device-code r))
                 (kvt (regime-context-kv-tier r))
                 (vs (regime-context-vocab-size r)))
             (and (%non-empty-symbol? (regime-context-name r))
                  (fixnum? bs) (fx> bs 0)
                  (extension-device-code-valid? dev)
                  (boolean? (regime-context-deterministic-mode? r))
                  (fixnum? kvt) (fx>= kvt 0)
                  (fixnum? vs) (fx> vs 0))))
    #t
    #f))

(def (approved-plan-report-contract-valid? r) => :boolean
  (if (and (approved-plan-report? r)
           (let ((adm (approved-plan-report-admitted-count r))
                 (rej (approved-plan-report-rejected-count r))
                 (tok (approved-plan-report-tokens-generated r))
                 (us (approved-plan-report-measured-c-token-us r))
                 (lb (approved-plan-report-live-blocks-after r)))
             (and (%non-empty-symbol? (approved-plan-report-regime-name r))
                  (%non-empty-symbol? (approved-plan-report-selected-kernel-name r))
                  (fixnum? adm) (fx>= adm 0)
                  (fixnum? rej) (fx>= rej 0)
                  (fixnum? tok) (fx>= tok 0)
                  (boolean? (approved-plan-report-deterministic-0ulp-ok? r))
                  (boolean? (approved-plan-report-mask-compliant? r))
                  (exact-integer? us) (>= us 0)
                  (exact-integer? lb) (>= lb 0))))
    #t
    #f))

(def (closed-loop-report-contract-valid? r) => :boolean
  (if (and (closed-loop-report? r)
           (let ((rv (closed-loop-report-regimes-verified r))
                 (ir (closed-loop-report-illegal-optimizations-rejected r))
                 (np (closed-loop-report-incremental-nodes-preserved r))
                 (te (closed-loop-report-total-tokens-executed r)))
             (and (fixnum? rv) (fx>= rv 0)
                  (fixnum? ir) (fx>= ir 0)
                  (fixnum? np) (fx>= np 0)
                  (fixnum? te) (fx>= te 0)
                  (%non-empty-symbol? (closed-loop-report-single-regime-kernel r))
                  (%non-empty-symbol? (closed-loop-report-coalesced-regime-kernel r))
                  (%non-empty-symbol? (closed-loop-report-deterministic-regime-kernel r))
                  (boolean? (closed-loop-report-zero-leak? r)))))
    #t
    #f))

;; O(1) zero-allocation admissibility predicate matching Ascent regime-shift rules.
(def (extension-manifest-admissible? m r) => :boolean
  (if (and (extension-manifest-contract-valid? m)
           (regime-context-contract-valid? r)
           (extension-manifest-quint-verified? m)
           (fx= (extension-manifest-device-code m) (regime-context-device-code r))
           (let ((b (regime-context-batch-size r)))
             (and (fx>= b (extension-manifest-min-batch m))
                  (fx<= b (extension-manifest-max-batch m))))
           (fx<= (regime-context-kv-tier r) (extension-manifest-max-kv-tier m))
           (or (not (regime-context-deterministic-mode? r))
               (extension-manifest-supports-deterministic? m)))
    #t
    #f))

;; Single-pass O(N) eqv? manifest index keyed by `ext-id`; fail-closed on invalid/duplicate IDs.
(def (make-extension-manifest-index (manifests : :list))
  (let ((idx (make-hash-table-eqv)))
    (let lp ((xs manifests))
      (if (null? xs)
        idx
        (let ((m (car xs)))
          (unless (extension-manifest-contract-valid? m)
            (error "make-extension-manifest-index: invalid extension-manifest" m))
          (let ((eid (extension-manifest-ext-id m)))
            (when (hash-key? idx eid)
              (error "make-extension-manifest-index: duplicate extension-manifest ext-id" eid))
            (hash-put! idx eid m)
            (lp (cdr xs))))))))

(define-type (ExtensionManifestType @ Type.)
  .element?: extension-manifest-contract-valid?)

(define-type (RegimeContextType @ Type.)
  .element?: regime-context-contract-valid?)

(define-type (ApprovedPlanReportType @ Type.)
  .element?: approved-plan-report-contract-valid?)

(define-type (ClosedLoopReportType @ Type.)
  .element?: closed-loop-report-contract-valid?)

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

(for-each force-object
  (list ExtensionManifestType
        RegimeContextType
        ApprovedPlanReportType
        ClosedLoopReportType
        ExtensionRegistryScopeType))
