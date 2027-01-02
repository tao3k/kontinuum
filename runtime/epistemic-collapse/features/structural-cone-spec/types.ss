;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/types
;;; Feature:   Typed `:std/interface` tree-speculation & structural-cone contracts
;;;            and `final: #t` structs for `(decode +structural-cone-spec)`.

(import :std/interface
        (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Exactly))

(export
  (interface-out TreeSpanDrafterIface)
  (interface-out TreeWaveActuatorIface)
  (interface-out StructuralConeOracleIface)

  (struct-out structural-forced-span-oracle)
  (struct-out subturn-causal-cone)
  (struct-out subturn-causal-cone-bank)
  (struct-out reactive-fence-oracle)
  (struct-out runtime-grammar-span-adapter)
  (struct-out structural-cone-oracle-adapter)

  DecodeStructuralConeSpecFeatureContract)

;; Multi-branch speculative tree drafter: writes topological tree with root
;; `root-tok` at slot 0 (`pars[0] = -1`, `0 <= pars[i] < i`) and returns `n-nodes`
;; (`1 <= n-nodes <= cap`; `n-nodes == 1` signals zero speculation).
(interface TreeSpanDrafterIface
  (draft-tree! root-tok out-toks-s32 out-pars-s32 cap) => :fixnum)

;; Tree-native coalesced device wave actuator: verifies `n-nodes` topological tree
;; in one wave and returns `#(accepted-draft next-tok entropy-cb depth-exited? dram-bytes accepted-s32-or-#f)`.
(interface TreeWaveActuatorIface
  (exec-tree-wave! sync-s32 sync-n toks-s32 pars-s32 n-nodes mcde-ok?) => :vector)

;; High-level `:std/interface` facade over the sub-turn causal cone bank and
;; auto-compiled structural span oracle.
(interface StructuralConeOracleIface
  (register-cones! obj encode-fn sd-opt engram-opt) => :list
  (compile-oracle obj encode-fn has-code-fences? decode-fn-opt asp-opt) => :t
  (bank-stats) => :list
  (telemetry-snapshot) => :list)

(defstruct structural-forced-span-oracle
  ((segments   : :vector)
   (seg-idx    : :fixnum)
   (tok-off    : :fixnum)
   (forced-cnt : :t))
  final: #t)

(defstruct subturn-causal-cone
  ((cone-hash  : :fixnum)
   (kind       : :symbol)
   (text       : :string)
   (tokens     : :list)
   (reuse-hits : :fixnum))
  final: #t)

(defstruct subturn-causal-cone-bank
  ((mu        : :t)
   (cap       : :fixnum)
   (tbl       : :t)
   (order-rev : :list)
   (inserts   : :fixnum)
   (reuses    : :fixnum))
  final: #t)

(defstruct reactive-fence-oracle
  ((trigger-tok    : :fixnum)
   (forced-tail    : :s32vector)
   (tail-pos       : :fixnum)
   (forced-count-b : :t))
  final: #t)

(defstruct runtime-grammar-span-adapter
  ((runtime-oracle : :t))
  final: #t)

(defstruct structural-cone-oracle-adapter
  ((bank : subturn-causal-cone-bank))
  final: #t)

(define-type (StructuralConeProcType @ Type.)
  identity: 'decode-structural-cone-spec/procedure
  .element?: procedure?)

(define-type (StructuralConeBankType @ Type.)
  identity: 'decode-structural-cone-spec/bank
  .element?: subturn-causal-cone-bank?)

(define-type DecodeStructuralConeSpecFeatureContract
  (.cc (Record feature: [(Exactly 'structural-cone-spec)]
               make-structural-cone-oracle-iface: [StructuralConeProcType]
               compile-request-structural-oracle: [StructuralConeProcType]
               extract-and-register-subturn-cones!: [StructuralConeProcType]
               build-disjoint-jacobi-augmented-tree!: [StructuralConeProcType]
               default-cone-bank: [StructuralConeBankType])
       identity: 'decode-structural-cone-spec/feature-contract))
