;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/types
;;; Feature:   `(residency +epistemic-backbone)` Contracts, Platform-Agnostic
;;;            `:std/interface` Vtable, and Typed `epistemic-execution-backbone`
;;;            Twelve-Engine Still-Slab Record.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO vendor
;;; names, ZERO C/FFI imports, ZERO `Any`, ZERO raw locks.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine
        :tao3k/kontinuum/std/algorithms/epistemic-state-algebra
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/core)

(export
  +EEB-BACKED-ENGINES+
  +EEB-DEFAULT-AVOIDED-DRAM-BYTES+
  (interface-out EpistemicBackboneIface)
  (struct-out epistemic-execution-backbone)
  EpistemicBackboneFeatureContract)

(def +EEB-BACKED-ENGINES+ 12)
(def +EEB-DEFAULT-AVOIDED-DRAM-BYTES+ 20000000)

;; Platform-agnostic twelve-engine epistemic execution backbone contract.
(interface EpistemicBackboneIface
  (closed?) => :boolean
  (all-engines-safe?) => :boolean
  (dred-epoch) => :fixnum
  (repair-epoch) => :fixnum
  (fabric-rewind-epoch) => :fixnum
  (observe-lattice-turn! proj avoided-bytes) => :symbol
  (certify-depth-and-stream! layer z1 z2 check-us slice-us
                             layer-kib prefetch-us compute-us sev-state-id) => :vector
  (telemetry-hash) => :t)

(defstruct epistemic-execution-backbone
  ((mu                      : :t)
   (closed-b                : :t)        ;; atomic-fxbox: 0=open, 1=closed exact-once
   (frontier                : frontier-governance-coord)
   (mcde                    : mcde-store)
   (lowmem                  : lowmem-energy-store)
   (esa                     : esa-store)
   (efg                     : efg-store)
   ;; Monotonic lattice supersession epoch + certified silicon dred epoch
   (dred-epoch-b            : :t)
   (cert-dred-epoch         : :fixnum)
   ;; Lock-free atomic telemetry counters
   (zero-gpu-closures       : :t)
   (cold-escalations        : :t)
   (depth-exits-admitted    : :t)
   (lowmem-streams-admitted : :t)
   (silicon-tiles-fused     : :t)
   (residuals-folded        : :t)
   (stale-epoch-blocks      : :t)
   (supersession-shifts     : :t)
   (dram-bytes-saved        : :t))
  final: #t)

(def EpistemicBackboneFeatureContract
  (make-feature-scope-contract
    'residency/epistemic-backbone-feature
    'epistemic-backbone
    'epistemic-execution-backbone
    'twelve-engine-still-slab-lattice-algebra-fabric-and-silicon-backbone
    required-export-slot: 'engine))
