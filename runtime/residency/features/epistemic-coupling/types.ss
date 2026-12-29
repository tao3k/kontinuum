;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/types
;;; Feature:   `(decode +epistemic-coupling)` Contracts, Platform-Agnostic
;;;            `:std/interface` Vtable, and Typed Disjoint Decision Panel Records.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO vendor
;;; names, ZERO C/FFI imports, ZERO `Any`, ZERO raw locks.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EpistemicDecodeBridgeIface)
  (struct-out structural-bifurcation-slot)
  (struct-out folded-decision-panel)
  DecodeEpistemicBridgeFeatureContract)

;; Platform-agnostic Byte-DFA forced-first hook adapter & disjoint decision panel contract.
(interface EpistemicDecodeBridgeIface
  (rank-closed-set! ranker-core ops dfa tok vocab-size dfa-state max-out out-s32 temp seed) => :vector
  (fold-panels slots recurrent? max-batch) => :list
  (pairwise-disjoint? panel) => :boolean
  (activate-bundle!) => :boolean)

(defstruct structural-bifurcation-slot
  ((slot-id       : :fixnum)
   (read-mask     : :fixnum)
   (write-mask    : :fixnum)
   (dep-depth     : :fixnum)
   (legal-choices : :fixnum)
   (payload       : :t))
  transparent: #t
  final: #t)

(defstruct folded-decision-panel
  ((slots                  : :list)
   (batch-size             : :fixnum)
   (union-read-mask        : :fixnum)
   (union-write-mask       : :fixnum)
   (wave-compression-ratio : :flonum))
  transparent: #t
  final: #t)

(def DecodeEpistemicBridgeFeatureContract
  (make-feature-scope-contract
    'decode/epistemic-bridge-feature
    'epistemic-coupling
    'byte-dfa-forced-first-epistemic-bridge
    'zero-copy-dfa-hook-panel-folder-and-srfi226-serving-pipeline
    required-export-slot: 'pipeline))
