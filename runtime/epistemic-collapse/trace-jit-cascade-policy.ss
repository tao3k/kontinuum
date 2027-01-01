;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Open POO/CLOS-MOP Hierarchical Cascade Policy, `O(1)` `(object-revision gf)`
;;; Dispatchers & Hardware Wave-Cap Helpers for `trace-jit-wave-coupling.ss`
;;; (`runtime/epistemic-collapse/trace-jit-cascade-policy.ss`).
;;;
;;; Vyzo 26.02 pure policy module extracted from `trace-jit-wave-coupling.ss`
;;; while keeping `trace-jit-wave-bridge` strictly in-place for 100% `.o1` ABI parity.
;;; Pure Gerbil Scheme + POO/CLOS-MOP: ZERO C/FFI, ZERO `server/`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@ object-revision)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        "canonical-quotient-verifier.ss"
        :tao3k/kontinuum/runtime/wavefront/device-program)

(export
  TraceJitCascadePolicy.
  trace-jit-maxwell-admit-lo?          trace-jit-maxwell-admit-lo?$clos-generic
  trace-jit-maxwell-admit-lo?/fast
  trace-jit-select-cascade-proposal    trace-jit-select-cascade-proposal$clos-generic
  trace-jit-select-cascade-proposal/fast
  trace-jit-canonical-mode?            trace-jit-canonical-mode?$clos-generic
  trace-jit-canonical-mode?/fast
  trace-jit-normalize-token            trace-jit-normalize-token$clos-generic
  trace-jit-normalize-token/fast
  %trace-jit-canon-base-rev
  %trace-jit-norm-base-rev
  %trace-jit-admit-lo-base-rev
  %trace-jit-select-base-rev
  trace-jit-model-fingerprint-from-graph
  trace-jit-linear-wave-cap
  trace-jit-tile-aligned-wave-width
  trace-jit-tile-aligned-span-len)

(def +bridge-fnv-offset+ 1469598103934665603)
(def +bridge-fnv-mul+    1099511628211)

(def (%fnv63-mix (h : :integer) (v : :integer)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and v #xFFFFFFFF)) +bridge-fnv-mul+)
               #x7FFFFFFFFFFFFFFF))

;; Deterministically derive a 63-bit structural model fingerprint from a live
;; `gpu-program` (op count, vocab size, recurrent/MoE/PLE flags, and first 24 op
;; metadata headers). Zero hardcoded model names or host paths!
(def (trace-jit-model-fingerprint-from-graph prog) => :integer
  (if (not prog)
    #x4B4F4E5430303031
    (let* ((nops (gpu-prog-op-count prog))
           (voc  (gpu-prog-vocab-size prog))
           (rec  (if (gpu-prog-has-recurrent? prog) 1 0))
           (moe  (if (gpu-program-has-moe? prog) 1 0))
           (ple  (if (gpu-prog-has-ple? prog) 1 0))
           (h0   (%fnv63-mix
                   (%fnv63-mix
                     (%fnv63-mix
                       (%fnv63-mix (%fnv63-mix +bridge-fnv-offset+ nops) voc)
                       rec)
                     moe)
                   ple))
           (lim  (fxmin 24 nops))
           (meta (make-u32vector 40 0)))
      (let lp ((i 0 :- :fixnum) (h h0 :- :integer)) => :integer
        (if (fx>= i lim)
          h
          (begin
            (gpu-prog-read-op prog i meta)
            (let lp2 ((j 0 :- :fixnum) (hj h :- :integer)) => :integer
              (if (fx>= j 8)
                (lp (fx+ i 1) hj)
                (lp2 (fx+ j 1) (%fnv63-mix hj (u32vector-ref meta j)))))))))))

;; Exact Lean-proved hardware wave-cap for a promoted linear macro-draft chain:
;;   - MoE cold: `<= 8`; MoE hot: `<= 16`
;;   - GDN recurrent linear chain (`save-rec = 1`, zero replay on full accept): `<= 16`
;;   - Pure-attention dense AMX: `<= 32`
(def (trace-jit-linear-wave-cap (has-rec? : :boolean)
                                (has-moe? : :boolean)
                                (hot? : :boolean)
                                (room : :fixnum)) => :fixnum
  (let ((hw (cond
              (has-moe? (if hot? 16 8))
              (has-rec? 16)
              (else 32))))
    (fxmax 1 (fxmin hw room))))

;; AMX / Simdgroup `8x8` tile-aligned Trace-JIT wave width `B*`
;; (`TileAlignedTraceJitWarmupSafety.lean` Theorems 2 & 3):
;;   - Cold MoE: `8` (`mg_qmm_q4gpu_m8`, zero Coupon-Collector blowup)
;;   - Dense / GDN / Hot MoE: `16` (`mg_qmm_q4gpu_m16`, zero dark-row waste)
(def (trace-jit-tile-aligned-wave-width (has-rec? : :boolean)
                                        (has-moe? : :boolean)
                                        (hot? : :boolean := #f)) => :fixnum
  (cond
    (has-moe? (if hot? 16 8))
    (has-rec? 16)
    (else 16)))

;; Hardware-derived tile-aligned cartridge span length `L* = B* - 1`:
;; `15` for dense/GDN (`1 + 15 = B = 16`), `7` for cold MoE (`1 + 7 = B = 8`).
(def (trace-jit-tile-aligned-span-len (has-rec? : :boolean)
                                      (has-moe? : :boolean)
                                      (hot? : :boolean := #f)) => :fixnum
  (fx- (trace-jit-tile-aligned-wave-width has-rec? has-moe? hot?) 1))

;; ============================================================================
;; Open POO + CLOS-MOP Hierarchical Cascade Policy (`Lean Theorem 45`)
;; ============================================================================

(.def (TraceJitCascadePolicy. self [AlgorithmEngineBase. ReactiveConfigLensMixin.])
  feature-name:           'decode-trace-jit-hierarchical-cascade-policy
  implementation-name:    'longest-anchor-maxwell-gated-w6-w4-cascade
  zero-ulp-exact?:        #t
  hi-anchor-window:       6
  lo-anchor-window:       4
  lo-warmup-waves:        4
  min-lo-accept-per-wave: 1.5
  moe-allow-cold-lo4?:    #f)

(.defgeneric trace-jit-maxwell-admit-lo? (policy lo-waves-exec lo-draft-acc has-moe? hot?))
(.defgeneric trace-jit-select-cascade-proposal (policy hi-draft lo-draft maxwell-allow-lo?))
(.defgeneric trace-jit-canonical-mode? (policy quotient-opt))
(.defgeneric trace-jit-normalize-token (policy quotient-opt tok))

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (e (prototype TraceJitCascadePolicy.)))
      (qualifier policy-append)
      '(non-prefix-relocatable-w6-w4-cascade
        maxwell-demon-lo4-gate
        quotient-normalized-anchor-cascade
        mode-isolated-byzantine-gossip))

    (.defmethod (trace-jit-canonical-mode? (p (prototype TraceJitCascadePolicy.)) quotient-opt)
      (and (canonical-quotient-session? quotient-opt)
           (quotient-session-active? (:- quotient-opt canonical-quotient-session))))

    (.defmethod (trace-jit-normalize-token (p (prototype TraceJitCascadePolicy.)) quotient-opt tok)
      (let ((t (fxmax 0 (:- tok :fixnum))))
        (if (and (canonical-quotient-session? quotient-opt)
                 (quotient-session-active? (:- quotient-opt canonical-quotient-session)))
          (quotient-normalize-token (:- quotient-opt canonical-quotient-session) t)
          t)))

    (.defmethod (trace-jit-maxwell-admit-lo? (p (prototype TraceJitCascadePolicy.))
                                             lo-waves-exec lo-draft-acc has-moe? hot?)
      (if (and has-moe? (not hot?) (not (.@ p moe-allow-cold-lo4?)))
        #f
        (let ((warm (:- (.@ p lo-warmup-waves) :fixnum))
              (min-a (:- (.@ p min-lo-accept-per-wave) :flonum)))
          (or (fx< (:- lo-waves-exec :fixnum) warm)
              (fl>= (fl/ (exact->inexact (:- lo-draft-acc :fixnum))
                         (exact->inexact (fxmax 1 (:- lo-waves-exec :fixnum))))
                    min-a)))))
    (.defmethod (trace-jit-select-cascade-proposal (p (prototype TraceJitCascadePolicy.))
                                                   hi-draft lo-draft maxwell-allow-lo?)
      (cond
        ((u32vector? hi-draft) (values hi-draft 'hi6))
        ((and maxwell-allow-lo? (u32vector? lo-draft)) (values lo-draft 'lo4))
        (else (values #f 'miss))))))

;; O(1) `(object-revision gf)` guards (`DualChannelClosCoherenceAndDflashTicketLaw.lean`):
;; keep default policy hot paths `< 20 ns` (`0 B/op`) while instantly delegating to full
;; CLOS dispatch the moment ANY downstream `.defmethod` / `:around` mutates a generic.
(def %trace-jit-canon-base-rev    (:- (object-revision trace-jit-canonical-mode?$clos-generic) :fixnum))
(def %trace-jit-norm-base-rev     (:- (object-revision trace-jit-normalize-token$clos-generic) :fixnum))
(def %trace-jit-admit-lo-base-rev (:- (object-revision trace-jit-maxwell-admit-lo?$clos-generic) :fixnum))
(def %trace-jit-select-base-rev   (:- (object-revision trace-jit-select-cascade-proposal$clos-generic) :fixnum))

(def (trace-jit-canonical-mode?/fast policy quotient-opt) => :boolean
  (if (and (eq? policy TraceJitCascadePolicy.)
           (##fx= (object-revision trace-jit-canonical-mode?$clos-generic) %trace-jit-canon-base-rev))
    (and (canonical-quotient-session? quotient-opt)
         (quotient-session-active? (:- quotient-opt canonical-quotient-session)))
    (and (trace-jit-canonical-mode? policy quotient-opt) #t)))

(def (trace-jit-normalize-token/fast policy quotient-opt (tok : :fixnum)) => :fixnum
  (if (and (eq? policy TraceJitCascadePolicy.)
           (##fx= (object-revision trace-jit-normalize-token$clos-generic) %trace-jit-norm-base-rev))
    (let ((t (fxmax 0 tok)))
      (if (and (canonical-quotient-session? quotient-opt)
               (quotient-session-active? (:- quotient-opt canonical-quotient-session)))
        (quotient-normalize-token (:- quotient-opt canonical-quotient-session) t)
        t))
    (:- (trace-jit-normalize-token policy quotient-opt tok) :fixnum)))

(def (trace-jit-maxwell-admit-lo?/fast policy (lo-waves-exec : :fixnum) (lo-draft-acc : :fixnum)
                                       (has-moe? : :boolean) (hot? : :boolean)) => :boolean
  (if (and (eq? policy TraceJitCascadePolicy.)
           (##fx= (object-revision trace-jit-maxwell-admit-lo?$clos-generic) %trace-jit-admit-lo-base-rev))
    (if (and has-moe? (not hot?))
      #f
      (or (fx< lo-waves-exec 4)
          (fl>= (fl/ (exact->inexact lo-draft-acc)
                     (exact->inexact (fxmax 1 lo-waves-exec)))
                1.5)))
    (and (trace-jit-maxwell-admit-lo? policy lo-waves-exec lo-draft-acc has-moe? hot?) #t)))

(def (trace-jit-select-cascade-proposal/fast policy hi-draft lo-draft maxwell-allow-lo?)
  (if (and (eq? policy TraceJitCascadePolicy.)
           (##fx= (object-revision trace-jit-select-cascade-proposal$clos-generic) %trace-jit-select-base-rev))
    (cond
      ((u32vector? hi-draft) (values hi-draft 'hi6))
      ((and maxwell-allow-lo? (u32vector? lo-draft)) (values lo-draft 'lo4))
      (else (values #f 'miss)))
    (trace-jit-select-cascade-proposal policy hi-draft lo-draft maxwell-allow-lo?)))
