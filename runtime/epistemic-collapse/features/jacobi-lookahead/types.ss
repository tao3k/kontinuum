;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract, typed plans, and platform-agnostic
;;; `:std/interface` protocols for `(decode +jacobi-lookahead)`.
;;;
;;; Implements zero-extra-pass disjoint parallel Jacobi lookahead partitioning,
;;; hardware zero-blit capacity conservation, zero-extra-expert-DRAM MoE reuse,
;;; online break-even ROI gating with canary probing, and pluggable sub-ms
;;; lookahead candidate slots.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving-layer imports, ZERO `Any`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  DecodeJacobiLookaheadFeatureContract
  (struct-out jacobi-wave-plan)
  (struct-out jacobi-moe-confinement)
  (struct-out jacobi-roi-snapshot)
  SubMsDraftSlotIface
  SubMsDraftSlotIface?
  SubMsDraftSlotIface-propose-lookahead!
  SubMsDraftSlotIface-observe-commit!
  SubMsDraftSlotIface-reset-slot!
  JacobiLookaheadPlannerIface
  JacobiLookaheadPlannerIface?
  JacobiLookaheadPlannerIface-plan-wave!
  JacobiLookaheadPlannerIface-observe-wave!
  JacobiLookaheadPlannerIface-confine-experts
  JacobiLookaheadPlannerIface-reset-planner!
  JacobiLookaheadPlannerIface-roi-snapshot)

;; Immutable wave-partition descriptor produced for a single coalesced wave.
;; Slots `[0, verify-count)` are strictly committable (`committable-mask[i] = 1`);
;; slots `[verify-count, total-slots)` are strictly non-committable parallel
;; lookahead probes (`committable-mask[i] = 0`).
(defstruct jacobi-wave-plan
  ((verify-count     : :fixnum)
   (lookahead-count  : :fixnum)
   (total-slots      : :fixnum)
   (capacity-cap     : :fixnum)
   (canary-probe?    : :boolean)
   (committable-mask : :u8vector)
   (slot-tokens      : :s32vector)
   (slot-parents     : :s32vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#jacobi-wave-plan)

;; Result of confining lookahead MoE expert proposals strictly inside the
;; already-loaded verification sub-tree expert union (`J_experts ⊆ V_experts`).
(defstruct jacobi-moe-confinement
  ((verification-experts : :list)
   (raw-lookahead-experts : :list)
   (confined-experts     : :list)
   (confined-weights     : :list)
   (dropped-count        : :fixnum)
   (extra-experts-count  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#jacobi-moe-confinement)

;; Immutable snapshot of online break-even ROI gate & lookahead pool telemetry.
(defstruct jacobi-roi-snapshot
  ((lookahead-budget       : :fixnum)
   (max-lookahead-slots    : :fixnum)
   (consecutive-neg-roi    : :fixnum)
   (waves-since-shrink     : :fixnum)
   (roi-shrink-count       : :fixnum)
   (roi-canary-count       : :fixnum)
   (roi-reexpand-count     : :fixnum)
   (ewma-accept-len        : :flonum)
   (ewma-wave-overhead-rat : :flonum)
   (pool-hits              : :fixnum)
   (pool-inserts           : :fixnum)
   (planned-waves          : :fixnum)
   (contamination-blocks   : :fixnum)
   (confined-moe-drops     : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#jacobi-roi-snapshot)

;; Pluggable sub-millisecond neural/MTP/EAGLE/shadow-draft lookahead feeder.
;; Writes up to `max-j` candidate lookahead token IDs into `out-toks` starting
;; at index 0 and returns the number of proposed lookahead tokens.
(interface SubMsDraftSlotIface
  (propose-lookahead! (anchor-tok : :fixnum) (out-toks : :s32vector) (max-j : :fixnum))
  (observe-commit!    (committed-toks : :s32vector) (committed-len : :fixnum))
  (reset-slot!))

;; Runtime-owned disjoint parallel Jacobi lookahead planner contract.
(interface JacobiLookaheadPlannerIface
  (plan-wave!      (toks : :s32vector) (pars : :s32vector) (verify-n : :fixnum)
                   (cap : :fixnum) (recurrent-gdn? : :boolean))
  (observe-wave!   (accepted-k : :fixnum) (wave-us : :flonum) (baseline-us : :flonum)
                   (lookahead-emitted : :s32vector) (lookahead-n : :fixnum)
                   (anchor-tok : :fixnum))
  (confine-experts (v-experts : :list) (j-experts-raw : :list) (j-weights-raw : :list))
  (reset-planner!)
  (roi-snapshot))

(def DecodeJacobiLookaheadFeatureContract
  (make-feature-scope-contract
    'decode/jacobi-lookahead-feature
    'jacobi-lookahead
    'decode-disjoint-parallel-jacobi-lookahead
    'decode-zero-extra-pass-jacobi-roi-and-moe-reuse-engine
    required-export-slot: 'jacobi-lookahead-engine))
