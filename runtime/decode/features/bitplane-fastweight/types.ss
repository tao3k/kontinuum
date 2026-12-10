;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
;;; Feature:   Typed `:std/interface` contracts and `final: #t` structs for
;;;            `(decode +bitplane-fastweight)` (progressive MSB -> lazy LSB
;;;            decoding, MoE interval pruning, local depth exit, and online
;;;            homoiconic symbolic fast-weights).

(import :std/interface
        (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Exactly)
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit)

(export
  (interface-out ProgressiveBitPlaneIface)
  (interface-out MoEIntervalPrunerIface)
  (interface-out SymbolicFastWeightStoreIface)
  (interface-out BitplaneFastweightRegimeIface)

  (struct-out msb-plane-probe)
  (struct-out lsb-upgrade-request)
  (struct-out lsb-upgrade-result)
  (struct-out moe-prune-decision)
  (struct-out local-depth-exit-decision)
  (struct-out closure-progressive-bitplane-decoder)
  (struct-out interval-moe-pruner)
  (struct-out fastweight-pattern-slot)
  (struct-out symbolic-fast-weight-rule)
  (struct-out fastweight-match-result)
  (struct-out bitplane-trace-event)
  (struct-out bitplane-trace-recorder)
  (struct-out live-symbolic-fastweight-store)
  (struct-out bitplane-fastweight-regime-adapter)

  DecodeBitplaneFastweightFeatureContract)

(defstruct msb-plane-probe
  ((req-id        : :string)
   (step-idx      : :fixnum)
   (top-tok       : :fixnum)
   (runner-tok    : :fixnum)
   (top-logit     : :fixnum)
   (runner-logit  : :fixnum)
   (msb-err-bound : :fixnum)
   (msb-bytes     : :fixnum)
   (lsb-bytes     : :fixnum)
   (partial-text  : :string))
  final: #t)

(defstruct lsb-upgrade-request
  ((req-id     : :string)
   (step-idx   : :fixnum)
   (probe      : msb-plane-probe)
   (dred-epoch : :fixnum))
  final: #t)

(defstruct lsb-upgrade-result
  ((req-id           : :string)
   (step-idx         : :fixnum)
   (final-tok        : :fixnum)
   (lsb-delta-top    : :fixnum)
   (lsb-delta-runner : :fixnum)
   (final-text       : :string)
   (lsb-bytes-read   : :fixnum)
   (status           : :symbol))
  final: #t)

(defstruct moe-prune-decision
  ((pruned?         : :boolean)
   (total-experts   : :fixnum)
   (visited-experts : :fixnum)
   (pruned-experts  : :fixnum)
   (margin          : :fixnum)
   (rem-bound       : :fixnum))
  final: #t)

(defstruct local-depth-exit-decision
  ((exited?       : :boolean)
   (exit-layer    : :fixnum)
   (total-layers  : :fixnum)
   (saved-layers  : :fixnum)
   (global-rem    : :fixnum)
   (local-rem     : :fixnum)
   (eff-rem       : :fixnum)
   (recurrent-ok? : :boolean))
  final: #t)

(defstruct fastweight-pattern-slot
  ((var-name      : :symbol)
   (contract-kind : :symbol))
  final: #t)

(defstruct symbolic-fast-weight-rule
  ((rule-id        : :string)
   (regime-sym     : :symbol)
   (literals       : :list)
   (slots          : :list)
   (template-body  : :string)
   (sev-state-id   : :fixnum)
   (proposer-id    : :fixnum)
   (endorser-id    : :fixnum)
   (dred-epoch     : :fixnum)
   (cone-mask      : :fixnum)
   (residual-holes : :fixnum)
   (hits-box       : :t))
  final: #t)

(defstruct fastweight-match-result
  ((rule              : symbolic-fast-weight-rule)
   (bindings          : :list)
   (instantiated-text : :string)
   (residual-holes    : :fixnum))
  final: #t)

(defstruct closure-progressive-bitplane-decoder
  ((msb-fn  : :procedure)
   (lsb-fn  : :procedure)
   (msb-box : :t)
   (lsb-box : :t))
  final: #t)

(defstruct interval-moe-pruner
  ((pruned-total-box : :t))
  final: #t)

(defstruct bitplane-trace-event
  ((kind             : :symbol)
   (msb-margin       : :fixnum)
   (msb-err-bound    : :fixnum)
   (lsb-reads        : :fixnum)
   (lsb-wasted       : :fixnum)
   (moe-pruned       : :fixnum)
   (local-exit-layer : :fixnum)
   (min-rec-layer    : :fixnum)
   (tail-rec-delta   : :fixnum)
   (gpu-waves        : :fixnum)
   (ulp-flips        : :fixnum)
   (stale-resumes    : :fixnum)
   (active-lane-a    : :fixnum)
   (active-lane-b    : :fixnum)
   (done-count       : :fixnum)
   (tail-captures    : :fixnum)
   (lease-conserved? : :boolean)
   (fw-sev-sound?    : :boolean))
  final: #t)

(defstruct bitplane-trace-recorder
  ((mu          : :mutex)
   (event-count : :fixnum)
   (events-b    : :t))
  final: #t)

(defstruct live-symbolic-fastweight-store
  ((sev            : sev-store)
   (mcde           : mcde-store)
   (rules-box      : :t)
   (dred-epoch-box : :t)
   (inv-cone-box   : :t)
   (next-state-box : :t)
   (write-mu       : :t))
  final: #t)

(defstruct bitplane-fastweight-regime-adapter
  ((engine : :t))
  final: #t)

(interface ProgressiveBitPlaneIface
  (eval-msb-plane! req-id step-idx prompt-hash) => msb-plane-probe
  (upgrade-lsb-batch! requests) => :list)

(interface MoEIntervalPrunerIface
  (prune-experts-interval total-experts visited-experts partial-top partial-runner rem-bound)
  => moe-prune-decision)

(interface SymbolicFastWeightStoreIface
  (match-prompt prompt-str regime-sym cur-epoch inv-cone-mask) => :t
  (distill-rule! rule proposer-id endorser-id root-valid?) => :t
  (invalidate-cone! new-epoch cone-mask) => :fixnum
  (rule-count) => :fixnum)

(interface BitplaneFastweightRegimeIface
  (select-precision regime probe) => :symbol
  (admit-moe-prune? regime decision) => :boolean
  (admit-fastweight-rule? regime rule cur-ep inv-cone sev) => :boolean
  (telemetry-snapshot) => :list)

(define-type (BitplaneFastweightProcType @ Type.)
  identity: 'decode-bitplane-fastweight/procedure
  .element?: procedure?)

(define-type (BitplaneFastweightProtoType @ Type.)
  identity: 'decode-bitplane-fastweight/prototype
  .element?: (lambda (x) (and x #t)))

(define-type DecodeBitplaneFastweightFeatureContract
  (.cc (Record feature: [(Exactly 'bitplane-fastweight)]
               make-bitplane-fastweight-regime-iface: [BitplaneFastweightProcType]
               make-live-symbolic-fastweight-store-iface: [BitplaneFastweightProcType]
               select-bitplane-precision-fast: [BitplaneFastweightProcType]
               admit-moe-expert-prune?-fast: [BitplaneFastweightProcType]
               anti-unify-prompt-pair: [BitplaneFastweightProcType]
               default-engine: [BitplaneFastweightProtoType]
               telemetry-collector: [BitplaneFastweightProtoType])
       identity: 'decode-bitplane-fastweight/feature-contract))
