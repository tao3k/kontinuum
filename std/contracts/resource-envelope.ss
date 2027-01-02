;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational On-Chip Resource & Pipeline Envelope POO Base Contract
;;; (`std/contracts/resource-envelope.ss`).
;;;
;;; Encodes on-chip working-set memory & pipeline bubble envelope physics ONCE
;;; in `Std.Contracts` as a composable POO mixin (`ResourceEnvelopeContractMixin.`)
;;; extending `ContractProtocolMixin.`, alongside `RateDistortionContractMixin.`,
;;; `PhysicalChannelBoundaryMixin.`, and `TailStabilityContractMixin.`.
;;; Any domain prototype (`OperatorVerificationSpec.`, kernel crucibles, or
;;; serving schedulers) composes it via standard POO C4 inheritance — proving
;;; open N>=4 bound composition with zero architectural changes to downstream
;;; ceiling assessors (`EfficiencyCeilingHaltingSafety.lean` Theorem 13).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO ASCII digits in
;;; exported `Std.*` symbols.

(import (only-in :clan/poo/object .def .@ .call force-object)
        "protocols.ss")

(export
  ResourceEnvelopeContractMixin.
  resource-envelope-contract-valid?)

(declare (block) (standard-bindings) (extended-bindings))

(def (resource-envelope-contract-valid? obj) => :boolean
  (let ((t-ws  (exact->inexact (.@ obj target-working-set-bytes)))
        (m-ws  (exact->inexact (.@ obj max-working-set-bytes)))
        (t-bub (exact->inexact (.@ obj target-pipe-bubble-pct)))
        (m-bub (exact->inexact (.@ obj max-pipe-bubble-pct)))
        (eps   (exact->inexact (.@ obj resource-envelope-headroom-eps))))
    (if (and (fl>= t-ws 1.0)
             (fl> m-ws t-ws)
             (fl>= t-bub 0.0)
             (fl> m-bub t-bub)
             (fl>= eps 0.0)
             (fl<= eps 1.0))
      #t #f)))

(.def (ResourceEnvelopeContractMixin. self [ContractProtocolMixin.])
  target-working-set-bytes:       8388608
  max-working-set-bytes:          268435456
  target-pipe-bubble-pct:         5.0
  max-pipe-bubble-pct:            25.0
  resource-envelope-headroom-eps: 0.10

  resource-envelope-admissible?:
    (lambda (working-set-bytes pipe-bubble-pct)
      (let ((ws    (exact->inexact working-set-bytes))
            (bub   (exact->inexact pipe-bubble-pct))
            (m-ws  (exact->inexact (.@ self max-working-set-bytes)))
            (m-bub (exact->inexact (.@ self max-pipe-bubble-pct))))
        (if (and (finite? ws) (finite? bub) (fl<= ws m-ws) (fl<= bub m-bub))
          #t #f)))

  resource-envelope-headroom:
    (lambda (working-set-bytes pipe-bubble-pct)
      (let* ((ws    (flmax 0.0 (exact->inexact working-set-bytes)))
             (t-ws  (flmax 1.0 (exact->inexact (.@ self target-working-set-bytes))))
             (m-ws  (flmax (fl+ t-ws 1.0) (exact->inexact (.@ self max-working-set-bytes))))
             (bub   (flmax 0.0 (exact->inexact pipe-bubble-pct)))
             (t-bub (flmax 0.0 (exact->inexact (.@ self target-pipe-bubble-pct))))
             (m-bub (flmax (fl+ t-bub 1e-3) (exact->inexact (.@ self max-pipe-bubble-pct)))))
        (if (or (fl> ws m-ws) (fl> bub m-bub))
          1.0
          (let ((ws-hr  (flmax 0.0 (flmin 1.0 (fl/ (flmax 0.0 (fl- ws t-ws)) (fl- m-ws t-ws)))))
                (bub-hr (flmax 0.0 (flmin 1.0 (fl/ (flmax 0.0 (fl- bub t-bub)) (fl- m-bub t-bub))))))
            (flmax ws-hr bub-hr)))))

  resource-envelope-pct:
    (lambda (working-set-bytes pipe-bubble-pct)
      (let ((hr (.call self resource-envelope-headroom working-set-bytes pipe-bubble-pct)))
        (fl* 100.0 (fl- 1.0 hr))))

  assert-resource-envelope-contract!:
    (lambda ()
      (unless (resource-envelope-contract-valid? self)
        (error "ResourceEnvelopeContractMixin.: invalid resource envelope bounds" self))
      self))

(force-object ResourceEnvelopeContractMixin.)
(.call ResourceEnvelopeContractMixin. assert-resource-envelope-contract!)
