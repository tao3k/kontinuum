;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shannon Source-Channel Adaptive Framing & 120Hz VSync Harvest Policy for
;;; `(actor-protocol +staging-transport)` (`48.02`, `48.05`, `48.06`, `48.07`).
;;;
;;; Inherits `ShannonSourceChannelContractMixin.` (`RateDistortionContractMixin.`,
;;; Shannon First Law) as primary governing physics and `PhysicalChannelBoundaryMixin.`
;;; as the subordinate raw wire/ALU capacity denominator (`G_Shannon = 1` limit)
;;; via POO C4 linearization — ZERO duplicated physics formulas, ZERO C/FFI.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion
                 RateDistortionContractMixin. rate-distortion-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/roofline
                 PhysicalChannelBoundaryMixin. RooflineContractMixin. roofline-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+
                 +interconnect-max-harvest-budget+)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-law3-risk-cap-mnats+
                 staging-select-bucket-class)
        (only-in :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
                 vsync-pre-wave-guard
                 vsync-pre-wave-guard::t
                 vsync-pre-wave-guard?
                 vsync-pre-wave-closed?
                 vsync-pre-wave-ui-headroom-us)
        "./objects.ss")

(export
  +staging-vsync-safe-headroom-us+
  +staging-vsync-tight-harvest-cap+
  (struct-out staging-framing-plan)
  (struct-out staging-roofline-decision)
  StagingShannonRooflinePolicy.
  StagingLocalShmPolicy.
  StagingAppleTb5Policy.
  StagingLinuxRocev2Policy.
  StagingAscendHixlPolicy.
  staging-shannon-tighten-stratum
  staging-shannon-select-plan
  staging-roofline-evaluate
  staging-vsync-effective-harvest-budget
  staging-vsync-harvest-quantum!)

(def +staging-vsync-safe-headroom-us+  5333)
(def +staging-vsync-tight-harvest-cap+ 8)

(defstruct staging-framing-plan
  ((stratum                 : :symbol)   ; 'zero-ulp-exact | 'argmax-invariant | 'active | 'calm | 'ultra-calm
   (collapse-ratio          : :fixnum)   ; 1 | 5 | 10 | 19
   (effective-payload-bytes : :fixnum)
   (bucket-class            : :fixnum)   ; 0..3 or -1 if oversize
   (admitted-by-law3?       : :boolean))
  id: tao3k/kontinuum#staging-framing-plan
  final: #t)

(defstruct staging-roofline-decision
  ((tier          : :symbol)   ; 'compute-ridge | 'l2-cache-super-dram | 'dram-memory-bound
   (headroom      : :flonum)   ; [0.0, 1.0]
   (dispatch-mode : :symbol))  ; 'direct-post | 'coalesce-batch
  id: tao3k/kontinuum#staging-roofline-decision
  final: #t)

;; Unified POO prototype governed by Shannon Source-Channel First Law over subordinate wire capacity.
(.def (StagingShannonRooflinePolicy. self [ShannonSourceChannelContractMixin. PhysicalChannelBoundaryMixin.])
  backend-profile:           'local-shm-loopback
  qp-limit:                  +interconnect-max-uc-qps+
  min-align-bytes:           64
  coalesce-headroom-cutoff:  0.20
  active-collapse-ratio:     5
  calm-collapse-ratio:       10
  ultra-calm-collapse-ratio: 19

  collapse-ratio-for-stratum:
    (lambda ((stratum : :symbol))
      (case stratum
        ((zero-ulp-exact argmax-invariant) 1)
        ((ultra-calm) (:- (.@ self ultra-calm-collapse-ratio) :fixnum))
        ((calm)       (:- (.@ self calm-collapse-ratio) :fixnum))
        (else         (:- (.@ self active-collapse-ratio) :fixnum)))))

(.def (StagingLocalShmPolicy. self [StagingShannonRooflinePolicy.])
  backend-profile:           'local-shm-loopback
  peak-bandwidth-gb-s:       150.0
  peak-cache-bandwidth-gb-s: 450.0
  peak-tflops:               10.0
  min-align-bytes:           64)

(.def (StagingAppleTb5Policy. self [StagingShannonRooflinePolicy.])
  backend-profile:           'apple-tb5-librdma-uc
  peak-bandwidth-gb-s:       10.0
  peak-cache-bandwidth-gb-s: 450.0
  peak-tflops:               16.0
  qp-limit:                  +interconnect-max-uc-qps+
  min-align-bytes:           512)

(.def (StagingLinuxRocev2Policy. self [StagingShannonRooflinePolicy.])
  backend-profile:           'linux-rocev2-libibverbs-uc
  peak-bandwidth-gb-s:       50.0
  peak-cache-bandwidth-gb-s: 600.0
  peak-tflops:               100.0
  qp-limit:                  +interconnect-max-uc-qps+
  min-align-bytes:           512)

(.def (StagingAscendHixlPolicy. self [StagingShannonRooflinePolicy.])
  backend-profile:           'huawei-ascend-davinci-hixl
  peak-bandwidth-gb-s:       200.0
  peak-cache-bandwidth-gb-s: 1200.0
  peak-tflops:               280.0
  qp-limit:                  +interconnect-max-uc-qps+
  min-align-bytes:           512)

(force-object StagingShannonRooflinePolicy.)
(force-object StagingLocalShmPolicy.)
(force-object StagingAppleTb5Policy.)
(force-object StagingLinuxRocev2Policy.)
(force-object StagingAscendHixlPolicy.)

(unless (and (rate-distortion-contract-valid? StagingShannonRooflinePolicy.)
             (roofline-contract-valid? StagingLocalShmPolicy.)
             (roofline-contract-valid? StagingAppleTb5Policy.)
             (roofline-contract-valid? StagingLinuxRocev2Policy.)
             (roofline-contract-valid? StagingAscendHixlPolicy.))
  (error "StagingShannonRooflinePolicy.: invalid Shannon or Roofline base contract"))

;; Law-1 x Audit0ULP-preserving congestion tightening (`48.06` HPCC/ECN pricing):
;; `zero-ulp-exact` and `argmax-invariant` are strictly inviolable under congestion;
;; lossy strata (`active` -> `calm` -> `ultra-calm`) tighten one tier to halve wire bytes.
(def (staging-shannon-tighten-stratum
       (stratum : :symbol)
       (congestion-level : :fixnum := 0)) => :symbol
  (if (fx<= congestion-level 0)
    stratum
    (case stratum
      ((zero-ulp-exact argmax-invariant) stratum)
      ((active) 'calm)
      ((calm)   'ultra-calm)
      (else     'ultra-calm))))

;; Closed-loop Shannon First-Law framing planner:
;; Projects live silicon `(fresh?, live-h-mbits, margin-milli)` through the
;; margin-guarded `RateDistortionContractMixin.`, applies optional ECN/RTT
;; congestion tightening (strictly preserving `Audit0ULP`/`argmax-invariant`),
;; derives collapse ratio (1x..19x), picks the exact 4-bucket fixed-frame class,
;; and enforces Law-3 risk gate.
(def (staging-shannon-select-plan
       policy
       (raw-floor-q16 : :fixnum)
       (fresh? : :boolean)
       (live-h-mbits : :fixnum)
       (margin-milli : :fixnum)
       (raw-payload-bytes : :fixnum)
       (risk-mnats : :integer)
       congestion-level: (congestion-level : :fixnum := 0)) => staging-framing-plan
  (let* ((eff-h   (:- (.call policy effective-live-entropy-mbits fresh? live-h-mbits margin-milli) :fixnum))
         (base-st (:- (.call policy entropy-stratum raw-floor-q16 (fx>= eff-h 0) eff-h) :symbol))
         (stratum (staging-shannon-tighten-stratum base-st congestion-level))
         (ratio   (:- (.call policy collapse-ratio-for-stratum stratum) :fixnum))
         (eff-len (cond
                    ((fx<= raw-payload-bytes 0) 0)
                    ((fx<= ratio 1) raw-payload-bytes)
                    ((fx<= raw-payload-bytes 64) raw-payload-bytes)
                    (else (fxmax 64 (fxquotient (fx+ raw-payload-bytes (fx- ratio 1)) ratio)))))
         (b-cls   (staging-select-bucket-class eff-len))
         (ok-law3 (and (fx>= b-cls 0) (<= risk-mnats +staging-law3-risk-cap-mnats+))))
    (make-staging-framing-plan stratum ratio eff-len b-cls ok-law3)))

;; Hierarchical Roofline dispatch recommender over `RooflineContractMixin.`:
;; Coalesces small frames when memory-bandwidth-bound with low roofline headroom.
(def (staging-roofline-evaluate
       policy
       (flops : :integer)
       (wire-bytes : :fixnum)
       (latency-us : :flonum)
       (achieved-gb-s : :flonum)) => staging-roofline-decision
  (let* ((tier     (:- (.call policy roofline-tier flops wire-bytes achieved-gb-s) :symbol))
         (headroom (:- (.call policy roofline-headroom flops wire-bytes latency-us achieved-gb-s) :flonum))
         (cutoff   (exact->inexact (.@ policy coalesce-headroom-cutoff)))
         (mode     (if (and (eq? tier 'dram-memory-bound) (fl< headroom cutoff))
                     'coalesce-batch
                     'direct-post)))
    (make-staging-roofline-decision tier headroom mode)))

;; Compute 120Hz VSync-safe CQE harvest budget against `vsync-pre-wave-guard`.
(def (staging-vsync-effective-harvest-budget
       vsync-guard-opt
       (requested-budget : :fixnum := +interconnect-max-harvest-budget+)) => :fixnum
  (let ((capped (fxmin +interconnect-max-harvest-budget+ (fxmax 1 requested-budget))))
    (if (not (vsync-pre-wave-guard? vsync-guard-opt))
      capped
      (cond
        ((vsync-pre-wave-closed? vsync-guard-opt) 0)
        ((fx< (vsync-pre-wave-ui-headroom-us vsync-guard-opt) +staging-vsync-safe-headroom-us+)
         (fxmin +staging-vsync-tight-harvest-cap+ capped))
        (else capped)))))

;; VSync-aware bounded zero-alloc harvest quantum draining SRFI-226/230 tickets.
(def (staging-vsync-harvest-quantum!
       (ep : staging-transport-endpoint)
       vsync-guard-opt
       (requested-budget : :fixnum := +interconnect-max-harvest-budget+)) => :fixnum
  (let ((eff (staging-vsync-effective-harvest-budget vsync-guard-opt requested-budget)))
    (if (fx<= eff 0)
      0
      (staging-transport-harvest-quantum! ep eff))))
