;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Unified 8D Endogenous Self-Gated Epistemic Runtime Controller
;;; (`server/idwr-mesh/unified-8d-runtime.ss`, `REQ-IDWR-71`, 200-Mutant Milestone!).

(export Unified8dRuntimeController.
        endogenous-self-gate!
        unified-8d-runtime-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu)

(.def (Unified8dRuntimeController. self)
  engine-id: 'unified-8d-runtime
  role:      'endogenous-self-gated-8d-epistemic-runtime-controller)

(def (endogenous-self-gate! sb x-f32 router-wts-f32 wave-tokens k-max
                            escape-thresh-milli: (escape-thresh-milli 450)
                            risk-thresh-milli: (risk-thresh-milli 650)
                            exit-conf-thresh-milli: (exit-conf-thresh-milli 600))
  (let* ((h   (unbox (.@ sb handle-box)))
         (_   (unless h (error "SpectralBank closed")))
         (esc (make-f32vector wave-tokens 0.0))
         (f4  (make-f64vector 4 0.0))
         (u8  (make-u64vector 8 0)))
    (unless (= (c-kont-idwr-endogenous-self-gate
                h x-f32 router-wts-f32 wave-tokens k-max
                escape-thresh-milli risk-thresh-milli exit-conf-thresh-milli
                esc f4 u8)
               1)
      (error "kont_idwr_endogenous_self_gate failed" wave-tokens k-max))
    (.o wall-us:             (f64vector-ref f4 0)
        mean-escape:         (f64vector-ref f4 1)
        max-escape:          (f64vector-ref f4 2)
        mean-router-entropy: (f64vector-ref f4 3)
        dirty-mask-u32:      (u64vector-ref u8 0)
        n-dirty-flagged:     (u64vector-ref u8 1)
        n-clean-passed:      (u64vector-ref u8 2)
        endo-conf-milli:     (u64vector-ref u8 3)
        early-exit-admitted: (= (u64vector-ref u8 4) 1)
        aux-router-ram-mb:   (u64vector-ref u8 5)
        anon-slab-bytes:     (u64vector-ref u8 6)
        nan-inf:             (u64vector-ref u8 7)
        per-tok-escape-f32:  esc)))

(def (unified-8d-runtime-contract-admitted?
      anon-bytes aux-ram-mb endo-us endo-ood wave-tokens
      co-models dual-phys-mb dual-mtl-mb darwin-hr-mb
      cegar-clean-ppm cegar-dirty-ppm cegar-cold-red-pct
      bp-p1-saving-pct bp-exact-argmax bp-parity-ppm
      spec-comp-x spec-ortho-ppm pred-mincore-pct nan-inf)
  (let ((v (u32vector anon-bytes aux-ram-mb endo-us endo-ood wave-tokens
                      co-models dual-phys-mb dual-mtl-mb darwin-hr-mb
                      cegar-clean-ppm cegar-dirty-ppm cegar-cold-red-pct
                      bp-p1-saving-pct bp-exact-argmax bp-parity-ppm
                      spec-comp-x spec-ortho-ppm pred-mincore-pct nan-inf)))
    (= (c-kont-idwr-unified-8d-runtime-admitted v) 1)))
