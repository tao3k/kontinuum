;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Typed Contracts, Structs & `:std/interface` Boundaries for
;;; `(emmu-kv +short-circuit-serving)`
;;; (`runtime/emmu-kv/features/short-circuit-serving/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        :tao3k/kontinuum/std/algorithms/epistemic-governor)

(export
  (struct-out %sp-pending-item)
  (struct-out epistemic-serving-plane)
  (interface-out EpistemicBootBarrierIface)
  (interface-out ShortCircuitServingPlaneIface)
  EmmuKvShortCircuitServingFeatureContract)

;; Per-item completion envelope preventing cross-tenant elevator hijack,
;; wrong-slot L0 poisoning, and lost completions under concurrent slow-path calls.
(defstruct %sp-pending-item
  ((payload     : :t)
   (resolve-fn  : :t)
   (target-slot : :fixnum)
   (drained-b   : :t)
   (done-comp   : :t))
  final: #t)

;; Authoritative epistemic short-circuit serving plane record.
(defstruct epistemic-serving-plane
  ((module-id         : :string)
   (model-id          : :string)
   (grammar-id        : :string)
   (abi-id            : :string)
   (store-dir         : :string)
   (emmu              : :t)       ;; `ShortCircuitEmmu.` POO instance
   (slab              : :t)       ;; cached `gambit-emmu-slab` (0 POO overhead on fast path)
   (tx-ring           : :t)       ;; cached immortal `still` tx ring
   (online-flag       : :t)       ;; atomic-fxbox (1 once boot barrier open & not closed)
   (closed-flag       : :t)       ;; atomic-fxbox (0=open, 1=closed; exact-once freeze)
   (coord             : :t)       ;; `long-horizon-coordinator`
   (frame-bank        : frame-quantum-bank)
   (effect-ledger     : :t)       ;; immortal 128B `still` ToolEffectLedger
   (handoff-firewall  : :t)       ;; immortal 128B `still` CausalHandoffFirewall
   (config-fence      : :t)       ;; immortal 128B `still` TurnQuiescentConfigFence
   (perm-dfa-box      : :t)       ;; SRFI-230 atomic-box holding optional `perm-byte-dfa`
   (perm-dfa-ver-box  : :t)       ;; SRFI-230 monotonic version counter for `perm-dfa` mounts
   (elevator-mu       : :t)       ;; protects elevator enqueue/drain + `frame-bank` transitions
   (telemetry-u64     : :vector)  ;; 10 SRFI-230 `atomic-fxbox` counters
   (fast-hit-stripes  : :vector)  ;; 16-way 128B-separated per-CPU fast L0 hit counters
   (fast-hit-pads     : :vector)  ;; retained 128B `still` spacers
   (fast-ent-stripes  : :vector)  ;; 16-way 128B-separated per-CPU fast entropy deltas
   (fast-ent-pads     : :vector)) ;; retained 128B `still` spacers
  final: #t)

(interface EpistemicBootBarrierIface
  (ready? emmu) => :boolean
  (hydrate-and-open! emmu (store-dir : :string) live-seal resolve-morphism)
  (commit-slab! emmu (store-dir : :string) live-seal simulate-crash-stage))

(interface ShortCircuitServingPlaneIface
  (online? (sp : epistemic-serving-plane)) => :boolean
  (closed? (sp : epistemic-serving-plane)) => :boolean
  (close! (sp : epistemic-serving-plane)) => :boolean
  (boot! (sp : epistemic-serving-plane) (policy-epoch : :fixnum) resolve-morphism)
  (metrics (sp : epistemic-serving-plane) (elapsed-sec : :flonum)))

(def EmmuKvShortCircuitServingFeatureContract
  (make-feature-scope-contract
    'emmu-kv/short-circuit-serving-feature
    'short-circuit-serving
    'emmu-kv-short-circuit-serving
    'emmu-kv-boot-barrier-and-short-circuit-serving-plane
    required-export-slot: 'serving-plane-iface))
