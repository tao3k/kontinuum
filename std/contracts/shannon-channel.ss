;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Cross-Silicon Shannon Source-Channel Realization POO Contract
;;; (`std/contracts/shannon-channel.ss`).
;;;
;;; Extends `RateDistortionContractMixin.` (Shannon First Law) with composable
;;; POO/CLOS-MOP source-channel physics (`ShannonSourceChannelContractMixin.`),
;;; bound 1-to-1 with:
;;;   - `BeyondTransformerEdvm/CrossSiliconShannonChannelLaw.lean` (`SIL-0a`, `SIL-F0`, `SIL-1..2`)
;;;   - `BeyondTransformerEdvm/ProgressiveBitplanePagingAndCompoundShannonGain.lean` (`TMBP-2a..2b`)
;;;
;;; Any downstream silicon/fabric profile, runtime engine, transport policy, or
;;; paper crucible inherits `ShannonSourceChannelContractMixin.` via standard
;;; POO C4 linearization — zero duplicated Shannon/channel equations, zero C/FFI,
;;; zero `Any`, and zero ASCII digits in exported `Std.Contracts` symbols!

(import (only-in :clan/poo/object .def .o .@ .call .mix force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Symbol element?)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "rate-distortion.ss")

(export
  ShannonSourceChannelContract
  ShannonSourceChannelContractMixin.
  PhysicalChannelBoundaryMixin.
  AppleSiliconUnifiedShannonChannelMixin.
  DiscreteGpuHbmShannonChannelMixin.
  AsymmetricCubeVectorShannonChannelMixin.
  shannon-source-channel-contract-valid?
  physical-channel-boundary-valid?
  shannon-conformal-risk-ledger-admit)

(declare (block) (standard-bindings) (extended-bindings))

(define-type ShannonSourceChannelContract
  (.mix (Record substrate-id:           [Symbol]
                interconnect-driver:    [Symbol]
                sram-budget-bytes:      [PositiveInt]
                tile-row-granularity:   [PositiveInt]
                matrix-wakeup-overhead: [PositiveInt]
                vector-cost-per-row:    [PositiveInt]
                matrix-cost-per-tile:   [PositiveInt]
                spill-penalty-mult:     [PositiveInt]
                channel-cost-per-byte:  [PositiveInt]
                eps-hw-milli:           [PositiveInt])
        EngineProtocolContract))

(def (shannon-source-channel-contract-valid? obj) => :boolean
  (if (and (rate-distortion-contract-valid? obj)
           (element? ShannonSourceChannelContract obj))
    #t #f))

;; `TMBP-2b`: Sequential multi-stage conformal risk conservation ledger:
;; returns `(values admitted-risk-mnats remaining-budget-mnats)`.
(def (shannon-conformal-risk-ledger-admit
       (tau-cert-mnats : :fixnum) (stage-risks : :list))
  (let lp ((rem tau-cert-mnats) (rs stage-risks) (adm 0))
    (if (null? rs)
      (values adm rem)
      (let ((r (:- (car rs) :fixnum)))
        (if (and (fx>= r 0) (fx<= r rem))
          (lp (fx- rem r) (cdr rs) (fx+ adm r))
          (lp rem (cdr rs) adm))))))

(.def (ShannonSourceChannelContractMixin. self [RateDistortionContractMixin.])
  feature-name:           'shannon-source-channel-first-law
  implementation-name:    'poo-shannon-rate-distortion-channel-realization
  zero-ulp-exact?:        #t
  substrate-id:           'abstract-shannon-channel
  interconnect-driver:    'universal-staging-ring
  sram-budget-bytes:      196608
  tile-row-granularity:   16
  matrix-wakeup-overhead: 128
  vector-cost-per-row:    12
  matrix-cost-per-tile:   28
  spill-penalty-mult:     8
  channel-cost-per-byte:  4
  eps-hw-milli:           8

  ;; `SIL-0a`: Degenerate `G_Shannon = 1` Roofline cost vs Shannon-compressed channel cost.
  degenerate-roofline-channel-cost:
    (lambda ((logical-bytes : :fixnum))
      (fx* (fxmax 0 logical-bytes) (:- (.@ self channel-cost-per-byte) :fixnum)))

  shannon-source-channel-cost:
    (lambda ((entropy-compressed-bytes : :fixnum) (framing-bytes : :fixnum))
      (fx* (fx+ (fxmax 0 entropy-compressed-bytes) (fxmax 0 framing-bytes))
           (:- (.@ self channel-cost-per-byte) :fixnum)))

  shannon-subsumes-degenerate-roofline?:
    (lambda ((logical-bytes : :fixnum)
             (entropy-compressed-bytes : :fixnum)
             (framing-bytes : :fixnum))
      (let ((phys (fx+ (fxmax 0 entropy-compressed-bytes) (fxmax 0 framing-bytes)))
            (deg  (.call self degenerate-roofline-channel-cost logical-bytes))
            (shan (.call self shannon-source-channel-cost entropy-compressed-bytes framing-bytes)))
        (if (and (fx= entropy-compressed-bytes logical-bytes) (fx= framing-bytes 0))
          (fx= shan deg)
          (if (fx< phys logical-bytes)
            (fx< shan deg)
            (fx<= deg shan)))))

  ;; `SIL-1`: Post-Shannon-pruning asymmetric Vector/AMX vs Matrix/Cube phase-transition router.
  padded-matrix-tile-count:
    (lambda ((m-eff : :fixnum))
      (let ((gran (:- (.@ self tile-row-granularity) :fixnum)))
        (if (fx<= gran 0) m-eff (fxquotient (fx+ m-eff (fx- gran 1)) gran))))

  vector-path-channel-cost:
    (lambda ((m-eff : :fixnum))
      (fx* (fxmax 0 m-eff) (:- (.@ self vector-cost-per-row) :fixnum)))

  matrix-path-channel-cost:
    (lambda ((m-eff : :fixnum))
      (fx+ (:- (.@ self matrix-wakeup-overhead) :fixnum)
           (fx* (.call self padded-matrix-tile-count (fxmax 0 m-eff))
                (:- (.@ self matrix-cost-per-tile) :fixnum))))

  route-post-shannon-compute-path:
    (lambda ((m-eff : :fixnum))
      (let ((vcost (.call self vector-path-channel-cost m-eff))
            (mcost (.call self matrix-path-channel-cost m-eff)))
        (if (fx<= vcost mcost)
          (values 'asymmetric-vector-or-amx vcost vcost mcost)
          (values 'ping-pong-matrix-or-cube mcost vcost mcost))))

  ;; `SIL-2`: Interval-colored Ping-Pong Super-Wave SRAM residency & zero-interstage-HBM law.
  plan-pingpong-superwave-sram:
    (lambda ((stages : :fixnum) (base-sram : :fixnum)
             (max-stage-sram : :fixnum) (act-bytes : :fixnum))
      (let* ((cap      (:- (.@ self sram-budget-bytes) :fixnum))
             (mult     (:- (.@ self spill-penalty-mult) :fixnum))
             (pp-sram  (fx+ base-sram (fx* 2 max-stage-sram)))
             (unc-sram (fx+ base-sram (fx* stages max-stage-sram)))
             (fits?    (fx<= pp-sram cap))
             (sw-hbm   (if fits? 0 (fx* (fx- pp-sram cap) mult)))
             (unf-hbm  (if (fx> stages 1) (fx* (fx* 2 (fx- stages 1)) act-bytes) 0)))
        (values (and fits? (fx= sw-hbm 0) (fx> unf-hbm 0))
                pp-sram unc-sram sw-hbm unf-hbm)))

  ;; `TMBP-2a`: Four-axis multiplicative compound Shannon source-coding gain.
  compound-dense-dram-bytes:
    (lambda ((agents : :fixnum) (span-tokens : :fixnum)
             (total-pages : :fixnum) (full-bitplane-bytes : :fixnum))
      (fx* agents (fx* span-tokens (fx* total-pages full-bitplane-bytes))))

  compound-shannon-dram-bytes:
    (lambda ((mounted-pages : :fixnum) (effective-bitplane-bytes : :fixnum))
      (fx* mounted-pages effective-bitplane-bytes))

  assert-shannon-source-channel-contract!:
    (lambda ()
      (unless (shannon-source-channel-contract-valid? self)
        (error "ShannonSourceChannelContractMixin.: invalid Shannon channel bounds" self))
      self))

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype ShannonSourceChannelContractMixin.)) _ctx)
      (qualifier (contract-and))
      (shannon-source-channel-contract-valid? m))

    (.defmethod (engine-capabilities (m (prototype ShannonSourceChannelContractMixin.)))
      (qualifier (policy-append))
      '(shannon-rate-distortion-source-channel-first-law
        degenerate-roofline-subsumption
        post-shannon-wakeup-knee-compute-routing
        interval-colored-pingpong-sram-zero-hbm
        compound-multiplicative-shannon-coding-gain))))

;; Declarative Tri-Substrate POO Channel Specializations (zero hardcoded kernel equations)
(.def (AppleSiliconUnifiedShannonChannelMixin. self [ShannonSourceChannelContractMixin.])
  substrate-id:           'apple-silicon-uma-interconnect
  interconnect-driver:    'librdma-uc-staging-ring
  sram-budget-bytes:      196608
  tile-row-granularity:   8
  matrix-wakeup-overhead: 96
  vector-cost-per-row:    10
  matrix-cost-per-tile:   24
  spill-penalty-mult:     6
  channel-cost-per-byte:  3
  eps-hw-milli:           6)

(.def (DiscreteGpuHbmShannonChannelMixin. self [ShannonSourceChannelContractMixin.])
  substrate-id:           'discrete-gpu-hbm-interconnect
  interconnect-driver:    'libibverbs-roce-staging-ring
  sram-budget-bytes:      233472
  tile-row-granularity:   16
  matrix-wakeup-overhead: 128
  vector-cost-per-row:    12
  matrix-cost-per-tile:   28
  spill-penalty-mult:     8
  channel-cost-per-byte:  4
  eps-hw-milli:           8)

(.def (AsymmetricCubeVectorShannonChannelMixin. self [ShannonSourceChannelContractMixin.])
  substrate-id:           'asymmetric-cube-vector-interconnect
  interconnect-driver:    'hixl-p2p-ib-staging-ring
  sram-budget-bytes:      180224
  tile-row-granularity:   16
  matrix-wakeup-overhead: 140
  vector-cost-per-row:    12
  matrix-cost-per-tile:   32
  spill-penalty-mult:     8
  channel-cost-per-byte:  5
  eps-hw-milli:           10)

(for-each
  (lambda (p)
    (force-object p)
    (.call p assert-shannon-source-channel-contract!))
  (list ShannonSourceChannelContractMixin.
        AppleSiliconUnifiedShannonChannelMixin.
        DiscreteGpuHbmShannonChannelMixin.
        AsymmetricCubeVectorShannonChannelMixin.))

;; -------------------------------------------------------------------------
;; Subordinate Physical Wire / Cache / Compute Channel Denominator (`G_Shannon = 1`)
;; -------------------------------------------------------------------------
(def (physical-channel-boundary-valid? obj) => :boolean
  (let ((bw  (exact->inexact (.@ obj peak-bandwidth-gb-s)))
        (l2  (exact->inexact (.@ obj peak-cache-bandwidth-gb-s)))
        (cap (exact->inexact (.@ obj cache-capacity-bytes)))
        (tf  (exact->inexact (.@ obj peak-tflops)))
        (eps (exact->inexact (.@ obj channel-headroom-eps))))
    (if (and (fl> bw 0.0) (fl>= l2 bw) (fl>= cap 0.0)
             (fl> tf 0.0) (fl>= eps 0.0) (fl<= eps 1.0))
      #t #f)))

(.def (PhysicalChannelBoundaryMixin. self [ContractProtocolMixin.])
  peak-bandwidth-gb-s:       150.0
  peak-cache-bandwidth-gb-s: 450.0
  cache-capacity-bytes:      4194304
  peak-tflops:               10.0
  workload-flops:            0
  channel-headroom-eps:      0.10

  hardware-ridge-point:
    (lambda ()
      (let ((bw (flmax 1e-6 (exact->inexact (.@ self peak-bandwidth-gb-s))))
            (tf (flmax 1e-6 (exact->inexact (.@ self peak-tflops)))))
        (fl/ (fl* tf 1000.0) bw)))

  arithmetic-intensity:
    (lambda (flops physical-bytes)
      (let ((fl (exact->inexact flops))
            (pb (max 0 physical-bytes)))
        (if (and (fl> fl 0.0) (> pb 0))
          (fl/ fl (exact->inexact pb))
          0.0)))

  achieved-tflops:
    (lambda (flops latency-us)
      (let ((fl  (exact->inexact flops))
            (lat (exact->inexact latency-us)))
        (if (and (fl> fl 0.0) (fl> lat 1e-6))
          (fl/ fl (fl* lat 1.0e6))
          0.0)))

  physical-channel-tier:
    (lambda (flops physical-bytes _achieved-gb-s)
      (let* ((fl    (exact->inexact flops))
             (pb    (max 0 physical-bytes))
             (ai    (.call self arithmetic-intensity fl pb))
             (ridge (.call self hardware-ridge-point))
             (cap   (exact->inexact (.@ self cache-capacity-bytes))))
        (cond
          ((and (fl> fl 0.0) (fl>= ai ridge))                 'compute-ridge)
          ((and (fl> cap 0.0) (> pb 0) (fl<= (exact->inexact pb) cap))
           'l2-cache-super-dram)
          (else                                               'dram-memory-bound))))

  hierarchical-channel-pct:
    (lambda (flops physical-bytes latency-us achieved-gb-s)
      (let* ((tier (.call self physical-channel-tier flops physical-bytes achieved-gb-s))
             (bw   (flmax 1e-6 (exact->inexact (.@ self peak-bandwidth-gb-s))))
             (l2   (flmax bw (exact->inexact (.@ self peak-cache-bandwidth-gb-s))))
             (tf   (flmax 1e-6 (exact->inexact (.@ self peak-tflops))))
             (ach  (exact->inexact achieved-gb-s))
             (raw  (case tier
                     ((compute-ridge)       (fl* 100.0 (fl/ (.call self achieved-tflops flops latency-us) tf)))
                     ((l2-cache-super-dram) (fl* 100.0 (fl/ ach l2)))
                     (else                  (fl* 100.0 (fl/ ach bw))))))
        (flmin 100.0 (flmax 0.0 raw))))

  physical-channel-headroom:
    (lambda (flops physical-bytes latency-us achieved-gb-s)
      (let ((pct (.call self hierarchical-channel-pct flops physical-bytes latency-us achieved-gb-s)))
        (flmax 0.0 (flmin 1.0 (fl- 1.0 (fl/ pct 100.0))))))

  assert-physical-channel-boundary!:
    (lambda ()
      (unless (physical-channel-boundary-valid? self)
        (error "PhysicalChannelBoundaryMixin.: invalid physical channel capacity bounds" self))
      self))

(force-object PhysicalChannelBoundaryMixin.)
(.call PhysicalChannelBoundaryMixin. assert-physical-channel-boundary!)
