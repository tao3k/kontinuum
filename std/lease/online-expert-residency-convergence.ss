;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Online Multi-Turn Cold/Hot Expert Residency Convergence Algebra
;;; (`std/lease/online-expert-residency-convergence.ss`).
;;;
;;; Executable Tier-1 Std SSOT mirroring:
;;;   - `dev/proofs/lean/InferenceContextSystem/OnlineExpertResidencyConvergenceSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsOnlineExpertResidencyConvergenceSpec.lean`
;;;
;;; Strictly pure Tier-1 Std: ZERO higher-layer imports, ZERO C/FFI, ZERO raw I/O,
;;; ZERO raw mutexes, ZERO model-name hardcodes.

(import (only-in :clan/poo/object .def .@ .has? .mix))

(export
  +batched-layer-expert-stride+
  +default-shift-decay-bits+
  +default-shift-boost-waves+
  +default-shift-promote-hyst+
  +default-shift-wave-promotes+
  +default-prefill-handoff-swaps+
  +default-prefill-handoff-advises+
  +default-prefill-handoff-min-hits+
  +default-prefill-handoff-max-vic-freq+
  +default-cluster-sig-max-hashes+
  (struct-out online-expert-residency-config)
  OnlineExpertResidencyPolicy.
  SameClusterRetainMixin.
  ShiftDecayPromoteMixin.
  PrefillDecodeHandoffMixin.
  ClusterContinuityMixin.
  resolve-online-expert-residency-config
  batched-layer-expert-key
  decode-batched-layer-idx
  decode-batched-expert-id
  same-cluster-reclaim-admissible?
  dynamic-victim-slot-admissible?
  victim-colder-than?
  dynamic-shift-decay-freq
  online-shift-promote-admissible?
  prefill-handoff-swap-admissible?
  consolidate-cluster-signature-hashes
  cluster-continuity-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def +batched-layer-expert-stride+        1024)
(def +default-shift-decay-bits+           2)
(def +default-shift-boost-waves+          16)
(def +default-shift-promote-hyst+         3)
(def +default-shift-wave-promotes+        8)
(def +default-prefill-handoff-swaps+      4)
(def +default-prefill-handoff-advises+    4)
(def +default-prefill-handoff-min-hits+   2)
(def +default-prefill-handoff-max-vic-freq+ 8)
(def +default-cluster-sig-max-hashes+     48)

(defstruct online-expert-residency-config
  ((forbid-same-cluster-reclaim?  : :boolean)
   (protect-incoming-on-reclaim?  : :boolean)
   (coldest-first-reclaim?        : :boolean)
   (shift-decay-bits              : :fixnum)
   (shift-boost-waves             : :fixnum)
   (shift-promote-hyst            : :fixnum)
   (shift-max-wave-promotes       : :fixnum)
   (prefill-handoff-max-swaps     : :fixnum)
   (prefill-handoff-max-advises   : :fixnum)
   (prefill-handoff-min-hits      : :fixnum)
   (prefill-handoff-max-vic-freq  : :fixnum)
   (cluster-sig-max-hashes        : :fixnum))
  transparent: #t
  final: #t)

;; Declarative C4 prototype hierarchy (no redundant prefix in prototype names).
(.def OnlineExpertResidencyPolicy.
  forbid-same-cluster-reclaim?:  #t
  protect-incoming-on-reclaim?:  #t
  coldest-first-reclaim?:        #t
  shift-decay-bits:              +default-shift-decay-bits+
  shift-boost-waves:             +default-shift-boost-waves+
  shift-promote-hyst:            +default-shift-promote-hyst+
  shift-max-wave-promotes:       +default-shift-wave-promotes+
  prefill-handoff-max-swaps:     +default-prefill-handoff-swaps+
  prefill-handoff-max-advises:   +default-prefill-handoff-advises+
  prefill-handoff-min-hits:      +default-prefill-handoff-min-hits+
  prefill-handoff-max-vic-freq:  +default-prefill-handoff-max-vic-freq+
  cluster-sig-max-hashes:        +default-cluster-sig-max-hashes+)

(.def (SameClusterRetainMixin. @ OnlineExpertResidencyPolicy.)
  forbid-same-cluster-reclaim?:  #t
  protect-incoming-on-reclaim?:  #t
  coldest-first-reclaim?:        #t)

(.def (ShiftDecayPromoteMixin. @ OnlineExpertResidencyPolicy.)
  shift-decay-bits:              +default-shift-decay-bits+
  shift-boost-waves:             +default-shift-boost-waves+
  shift-promote-hyst:            +default-shift-promote-hyst+
  shift-max-wave-promotes:       +default-shift-wave-promotes+)

(.def (PrefillDecodeHandoffMixin. @ OnlineExpertResidencyPolicy.)
  prefill-handoff-max-swaps:     +default-prefill-handoff-swaps+
  prefill-handoff-max-advises:   +default-prefill-handoff-advises+
  prefill-handoff-min-hits:      +default-prefill-handoff-min-hits+
  prefill-handoff-max-vic-freq:  +default-prefill-handoff-max-vic-freq+)

(.def (ClusterContinuityMixin. @ OnlineExpertResidencyPolicy.)
  cluster-sig-max-hashes:        +default-cluster-sig-max-hashes+)

(def (resolve-online-expert-residency-config policy) => online-expert-residency-config
  (let* ((eff (if (and policy (not (eq? policy OnlineExpertResidencyPolicy.)))
                (.mix policy OnlineExpertResidencyPolicy.)
                OnlineExpertResidencyPolicy.))
         (fsc? (if (.has? eff forbid-same-cluster-reclaim?) (and (.@ eff forbid-same-cluster-reclaim?) #t) #t))
         (pin? (if (.has? eff protect-incoming-on-reclaim?) (and (.@ eff protect-incoming-on-reclaim?) #t) #t))
         (cfr? (if (.has? eff coldest-first-reclaim?)       (and (.@ eff coldest-first-reclaim?) #t) #t))
         (sdb  (if (.has? eff shift-decay-bits)             (:- (.@ eff shift-decay-bits) :fixnum) +default-shift-decay-bits+))
         (sbw  (if (.has? eff shift-boost-waves)            (:- (.@ eff shift-boost-waves) :fixnum) +default-shift-boost-waves+))
         (sph  (if (.has? eff shift-promote-hyst)           (:- (.@ eff shift-promote-hyst) :fixnum) +default-shift-promote-hyst+))
         (smp  (if (.has? eff shift-max-wave-promotes)      (:- (.@ eff shift-max-wave-promotes) :fixnum) +default-shift-wave-promotes+))
         (phs  (if (.has? eff prefill-handoff-max-swaps)    (:- (.@ eff prefill-handoff-max-swaps) :fixnum) +default-prefill-handoff-swaps+))
         (pha  (if (.has? eff prefill-handoff-max-advises)  (:- (.@ eff prefill-handoff-max-advises) :fixnum) +default-prefill-handoff-advises+))
         (phm  (if (.has? eff prefill-handoff-min-hits)     (:- (.@ eff prefill-handoff-min-hits) :fixnum) +default-prefill-handoff-min-hits+))
         (phv  (if (.has? eff prefill-handoff-max-vic-freq) (:- (.@ eff prefill-handoff-max-vic-freq) :fixnum) +default-prefill-handoff-max-vic-freq+))
         (csm  (if (.has? eff cluster-sig-max-hashes)       (:- (.@ eff cluster-sig-max-hashes) :fixnum) +default-cluster-sig-max-hashes+)))
    (make-online-expert-residency-config
      fsc? pin? cfr?
      (fxmax 0 (fxmin 4 sdb))
      (fxmax 0 (fxmin 64 sbw))
      (fxmax 2 (fxmin 16 sph))
      (fxmax 1 (fxmin 16 smp))
      (fxmax 0 (fxmin 8 phs))
      (fxmax 0 (fxmin 8 pha))
      (fxmax 1 phm)
      (fxmax 1 phv)
      (fxmax 8 (fxmin 128 csm)))))

;; Bijective multi-layer `(layer, expert)` encoding for single-session batched Datalog arbitration.
(def (batched-layer-expert-key (layer-idx : :fixnum) (eid : :fixnum)
                               (stride : :fixnum := +batched-layer-expert-stride+)) => :fixnum
  (fx+ (fx* layer-idx stride) eid))

(def (decode-batched-layer-idx (key : :fixnum)
                               (stride : :fixnum := +batched-layer-expert-stride+)) => :fixnum
  (fxquotient key stride))

(def (decode-batched-expert-id (key : :fixnum)
                               (stride : :fixnum := +batched-layer-expert-stride+)) => :fixnum
  (fxremainder key stride))

;; Same-cluster zero-churn guard: never reclaim dynamic slots when returning to/continuing same cluster.
(def (same-cluster-reclaim-admissible?
       (prev-topic-hash : :integer)
       (matched-canon-hash : :integer)
       (topic-shift? : :boolean)
       (max-reclaim-per-layer : :fixnum)) => :boolean
  (and topic-shift?
       (not (= prev-topic-hash matched-canon-hash))
       (fx> max-reclaim-per-layer 0)))

;; Dynamic victim admission strictly protects Base-Core `[0..base-cap-1]`, incoming active experts,
;; and any in-flight GPU slot (`last-gpu-ep <= comp-ep` and `pin-wave-ep < next-wave-ep`).
(def (dynamic-victim-slot-admissible?
       (slot-idx : :fixnum) (base-cap : :fixnum) (cap : :fixnum) (live-slots : :fixnum)
       (is-floor? : :boolean) (is-pinned? : :boolean) (is-incoming-active? : :boolean)
       (last-gpu-ep : :fixnum) (comp-ep : :fixnum)
       (pin-wave-ep : :fixnum) (next-wave-ep : :fixnum)) => :boolean
  (and (fx>= slot-idx base-cap)
       (fx< slot-idx cap)
       (fx> live-slots 0)
       (not is-floor?)
       (not is-pinned?)
       (not is-incoming-active?)
       (fx<= last-gpu-ep comp-ep)
       (fx< pin-wave-ep next-wave-ep)))

;; Strict total preorder for coldest-first dynamic eviction.
(def (victim-colder-than? (freq-a : :fixnum) (tick-a : :fixnum)
                          (freq-b : :fixnum) (tick-b : :fixnum)) => :boolean
  (or (fx< freq-a freq-b)
      (and (fx= freq-a freq-b) (fx< tick-a tick-b))))

;; Monotone bit-shift dynamic frequency aging on cross-cluster topic shifts (floor 1).
(def (dynamic-shift-decay-freq (freq : :fixnum) (shift-bits : :fixnum)) => :fixnum
  (let* ((sb (fxmax 0 (fxmin 4 shift-bits)))
         (d  (fxarithmetic-shift-right (fxmax 1 freq) sb)))
    (fxmax 1 d)))

;; Responsive post-shift online promotion guard with strict Base-Core & GPU quiescence invariants.
(def (online-shift-promote-admissible?
       (is-prefill? : :boolean)
       (slot-idx : :fixnum) (base-cap : :fixnum) (cap : :fixnum)
       (layer-proms : :fixnum) (max-layer-proms : :fixnum)
       (wave-proms : :fixnum) (max-wave-proms : :fixnum)
       (decode-waves : :fixnum) (min-persist-waves : :fixnum)
       (ghost-freq : :fixnum) (vic-freq : :fixnum) (eff-hyst : :fixnum)
       (vic-gpu-ep : :fixnum) (comp-ep : :fixnum)
       (vic-pin-ep : :fixnum) (next-wave-ep : :fixnum)) => :boolean
  (and (not is-prefill?)
       (fx>= slot-idx base-cap)
       (fx< slot-idx cap)
       (fx< layer-proms max-layer-proms)
       (fx< wave-proms max-wave-proms)
       (fx>= decode-waves min-persist-waves)
       (fx>= ghost-freq (fx+ vic-freq eff-hyst))
       (fx<= vic-gpu-ep comp-ep)
       (fx< vic-pin-ep next-wave-ep)))

;; Bounded quiescent prefill-to-decode hot-expert promotion guard (runs before Decode Wave 0).
(def (prefill-handoff-swap-admissible?
       (shift-armed? : :boolean)
       (slot-idx : :fixnum) (base-cap : :fixnum) (cap : :fixnum)
       (swaps-done : :fixnum) (max-handoff-swaps : :fixnum)
       (cand-prefill-hits : :fixnum) (min-prefill-hits : :fixnum)
       (vic-freq : :fixnum) (max-vic-freq : :fixnum)
       (vic-gpu-ep : :fixnum) (comp-ep : :fixnum)
       (vic-pin-ep : :fixnum) (next-wave-ep : :fixnum)) => :boolean
  (and shift-armed?
       (fx>= slot-idx base-cap)
       (fx< slot-idx cap)
       (fx< swaps-done max-handoff-swaps)
       (fx>= cand-prefill-hits min-prefill-hits)
       (fx<= vic-freq max-vic-freq)
       (fx<= vic-gpu-ep comp-ep)
       (fx< vic-pin-ep next-wave-ep)))

;; Deterministic bounded signature-hash consolidation across multi-turn follow-ups (`<= max-hashes`).
(def (consolidate-cluster-signature-hashes
       (existing-hashes : :list)
       (incoming-hashes : :list)
       (max-hashes : :fixnum := +default-cluster-sig-max-hashes+)) => :list
  (let ((lim (fxmax 1 max-hashes))
        (seen (make-hash-table)))
    (let lp ((xs (append incoming-hashes existing-hashes)) (acc '()) (n 0))
      (cond
        ((or (null? xs) (fx>= n lim)) (reverse acc))
        (else
         (let ((h (car xs)))
           (if (or (not (integer? h)) (hash-key? seen h))
             (lp (cdr xs) acc n)
             (begin
               (hash-put! seen h #t)
               (lp (cdr xs) (cons h acc) (fx+ n 1))))))))))

;; Tenant, slot, epoch, and tombstone-fenced multi-turn cluster continuity check.
(def (cluster-continuity-admissible?
       (stored-tenant : :integer) (req-tenant : :integer)
       (stored-slot : :fixnum) (req-slot : :fixnum)
       (stored-epoch : :fixnum) (req-epoch : :fixnum)
       (tombstoned? : :boolean)
       (jaccard-q16 : :fixnum) (thresh-q16 : :fixnum)) => :boolean
  (and (= stored-tenant req-tenant)
       (fx= stored-slot req-slot)
       (fx= stored-epoch req-epoch)
       (not tombstoned?)
       (fx>= jaccard-q16 thresh-q16)))
