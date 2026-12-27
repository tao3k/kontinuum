;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Tail-Latency & Queueing Stability POO Base Contract
;;; (`std/contracts/tail-stability.ss`).
;;;
;;; Encodes Tail-Latency Stability SLA physics ONCE in `Std.Contracts` as a
;;; composable POO mixin (`TailStabilityContractMixin.`) extending
;;; `ContractProtocolMixin.`, alongside `RateDistortionContractMixin.` and
;;; `PhysicalChannelBoundaryMixin.`. Any domain prototype (`OperatorVerificationSpec.`,
;;; serving schedulers, or operator benches) composes it via standard POO C4
;;; inheritance — demonstrating open N-theory composition with zero hardcoded
;;; pairs and zero procedural duplication.
;;;
;;; Bound 1-to-1 with `EfficiencyCeilingHaltingSafety.lean` (Theorems 4-6):
;;;   - Tail Jitter Ratio `J = max(1, tail-us / median-us)`
;;;   - Fail-closed SLA Admissibility: `J <= max-tail-jitter-ratio`
;;;   - Normalized Tail Stability Utilization `[0, 100]` & Headroom `[0, 1]`
;;;     above the steady hardware noise floor `target-tail-jitter-ratio`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO ASCII digits in
;;; exported `Std.*` symbols.

(import (only-in :clan/poo/object .def .@ .call force-object)
        "protocols.ss")

(export
  TailStabilityContractMixin.
  tail-stability-contract-valid?)

(declare (block) (standard-bindings) (extended-bindings))

(def (tail-stability-contract-valid? obj) => :boolean
  (let ((t-jr (exact->inexact (.@ obj target-tail-jitter-ratio)))
        (m-jr (exact->inexact (.@ obj max-tail-jitter-ratio)))
        (eps  (exact->inexact (.@ obj tail-stability-headroom-eps))))
    (if (and (fl>= t-jr 1.0)
             (fl> m-jr t-jr)
             (fl>= eps 0.0)
             (fl<= eps 1.0))
      #t #f)))

(.def (TailStabilityContractMixin. self [ContractProtocolMixin.])
  target-tail-jitter-ratio:    1.15
  max-tail-jitter-ratio:       1.50
  tail-stability-headroom-eps: 0.10

  tail-jitter-ratio:
    (lambda (median-us tail-us)
      (let* ((med  (exact->inexact median-us))
             (tail (let ((t (exact->inexact tail-us)))
                     (if (fl> t 0.0) (flmax med t) med))))
        (if (fl> med 1e-6)
          (flmax 1.0 (fl/ tail med))
          1.0)))

  tail-stability-admissible?:
    (lambda (median-us tail-us)
      (let ((jr   (.call self tail-jitter-ratio median-us tail-us))
            (m-jr (exact->inexact (.@ self max-tail-jitter-ratio))))
        (if (and (finite? jr) (fl<= jr m-jr)) #t #f)))

  tail-stability-headroom:
    (lambda (median-us tail-us)
      (let* ((jr     (.call self tail-jitter-ratio median-us tail-us))
             (t-jr   (flmax 1.0 (exact->inexact (.@ self target-tail-jitter-ratio))))
             (m-jr   (flmax (fl+ t-jr 1e-3) (exact->inexact (.@ self max-tail-jitter-ratio))))
             (excess (flmax 0.0 (fl- jr t-jr)))
             (budget (flmax 1e-6 (fl- m-jr t-jr))))
        (if (fl> jr m-jr)
          1.0
          (flmax 0.0 (flmin 1.0 (fl/ excess budget))))))

  tail-stability-pct:
    (lambda (median-us tail-us)
      (let ((hr (.call self tail-stability-headroom median-us tail-us)))
        (fl* 100.0 (fl- 1.0 hr))))

  assert-tail-stability-contract!:
    (lambda ()
      (unless (tail-stability-contract-valid? self)
        (error "TailStabilityContractMixin.: invalid tail jitter bounds" self))
      self))

(force-object TailStabilityContractMixin.)
(.call TailStabilityContractMixin. assert-tail-stability-contract!)
