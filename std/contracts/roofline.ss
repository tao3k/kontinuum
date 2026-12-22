;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Hierarchical Roofline POO Base Contract
;;; (`std/contracts/roofline.ss`).
;;;
;;; Encodes Williams-Waterman-Patterson 3-Tier Hierarchical Roofline physics
;;; ONCE in `Std.Contracts` as a composable POO mixin (`RooflineContractMixin.`)
;;; extending `ContractProtocolMixin.`, alongside `RateDistortionContractMixin.`.
;;; Any domain prototype (`OperatorVerificationSpec.`, scheduling engines, or
;;; custom hardware profiles) inherits and extends it via standard POO C4
;;; linearization — zero hardcoded theory pairs and zero procedural duplication.
;;;
;;; Bound 1-to-1 with `EfficiencyCeilingHaltingSafety.lean` (Theorem 3):
;;;   - Hardware DRAM Ridge Point `I* = peak-tflops * 1000 / peak-bandwidth-gb-s`
;;;   - Exact 3-tier partition: `'compute-ridge` vs `'cache-super-dram` vs
;;;     `'dram-memory-bound`
;;;   - Normalized hierarchical utilization `[0, 100]` & headroom `[0, 1]`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO ASCII digits in
;;; exported `Std.*` symbols.

(import (only-in :clan/poo/object .def .@ .call force-object)
        "protocols.ss")

(export
  RooflineContractMixin.
  roofline-contract-valid?)

(declare (block) (standard-bindings) (extended-bindings))

(def (roofline-contract-valid? obj) => :boolean
  (let ((bw   (exact->inexact (.@ obj peak-bandwidth-gb-s)))
        (l2   (exact->inexact (.@ obj peak-cache-bandwidth-gb-s)))
        (cap  (exact->inexact (.@ obj cache-capacity-bytes)))
        (tf   (exact->inexact (.@ obj peak-tflops)))
        (eps  (exact->inexact (.@ obj roofline-headroom-eps))))
    (if (and (fl> bw 0.0)
             (fl>= l2 bw)
             (fl>= cap 0.0)
             (fl> tf 0.0)
             (fl>= eps 0.0)
             (fl<= eps 1.0))
      #t #f)))

(.def (RooflineContractMixin. self [ContractProtocolMixin.])
  peak-bandwidth-gb-s:       150.0
  peak-cache-bandwidth-gb-s: 450.0
  cache-capacity-bytes:      4194304
  peak-tflops:               10.0
  workload-flops:            0
  roofline-headroom-eps:     0.10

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

  ;; Working-Set-Gated Monotone Tiering (`EfficiencyCeilingHaltingSafety.lean` Thm 21):
  ;; Tier depends ONLY on `(flops, physical-bytes, cache-capacity-bytes)`, invariant
  ;; to achieved bandwidth `achieved-gb-s` so utilization is universally monotone!
  roofline-tier:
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

  hierarchical-roofline-pct:
    (lambda (flops physical-bytes latency-us achieved-gb-s)
      (let* ((tier  (.call self roofline-tier flops physical-bytes achieved-gb-s))
             (bw    (flmax 1e-6 (exact->inexact (.@ self peak-bandwidth-gb-s))))
             (l2    (flmax bw (exact->inexact (.@ self peak-cache-bandwidth-gb-s))))
             (tf    (flmax 1e-6 (exact->inexact (.@ self peak-tflops))))
             (ach   (exact->inexact achieved-gb-s))
             (raw   (case tier
                      ((compute-ridge)
                       (fl* 100.0 (fl/ (.call self achieved-tflops flops latency-us) tf)))
                      ((l2-cache-super-dram)
                       (fl* 100.0 (fl/ ach l2)))
                      (else
                       (fl* 100.0 (fl/ ach bw))))))
        (flmin 100.0 (flmax 0.0 raw))))

  roofline-headroom:
    (lambda (flops physical-bytes latency-us achieved-gb-s)
      (let ((pct (.call self hierarchical-roofline-pct flops physical-bytes latency-us achieved-gb-s)))
        (flmax 0.0 (flmin 1.0 (fl- 1.0 (fl/ pct 100.0))))))

  assert-roofline-contract!:
    (lambda ()
      (unless (roofline-contract-valid? self)
        (error "RooflineContractMixin.: invalid hardware roofline bounds" self))
      self))

(force-object RooflineContractMixin.)
(.call RooflineContractMixin. assert-roofline-contract!)
