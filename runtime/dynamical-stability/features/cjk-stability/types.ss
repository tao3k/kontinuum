;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Types & Scope Contract for `(dynamical-stability +cjk-stability)`
;;; (`runtime/dynamical-stability/features/cjk-stability/types.ss`, `SB-34b`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type.)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(declare (block) (standard-bindings) (extended-bindings))

(export
  (struct-out cjk-stability-policy)
  (struct-out cjk-stability-verdict)
  CjkStabilityPolicyType
  CjkStabilityVerdictType
  CjkStabilityFeatureContract)

;; Fail-closed dimensionless CJK + dual-band repetition guard policy (`SB-34b`).
(defstruct cjk-stability-policy
  ((enabled?                   : :boolean)
   (tail-window                : :fixnum)
   (short-max-period           : :fixnum)
   (short-min-repeats          : :fixnum)
   (short-min-span             : :fixnum)
   (long-max-period            : :fixnum)
   (long-min-repeats           : :fixnum)
   (long-min-span              : :fixnum)
   (cjk-clause-max-period      : :fixnum)
   (cjk-clause-min-repeats     : :fixnum)
   (cjk-clause-min-span        : :fixnum)
   (consec-long-halt-threshold : :fixnum)
   (cjk-density-threshold-pct  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#cjk-stability-policy)

;; Single-wave CJK + dual-band loop verdict (`extraForwardWaves == 0`).
(defstruct cjk-stability-verdict
  ((short-periodic?      : :boolean)
   (long-periodic?       : :boolean)
   (cjk-clause-periodic? : :boolean)
   (any-periodic?        : :boolean)
   (hard-stop?           : :boolean)
   (uniq16               : :fixnum)
   (cjk-density-pct      : :fixnum)
   (clause-breaks        : :fixnum)
   (sustained-periods    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#cjk-stability-verdict)

(define-type (CjkStabilityPolicyType @ Type.)
  .element?: cjk-stability-policy?)

(define-type (CjkStabilityVerdictType @ Type.)
  .element?: cjk-stability-verdict?)

(def CjkStabilityFeatureContract
  (make-feature-scope-contract
    'dynamical-stability/cjk-stability-feature
    'cjk-stability
    'dynamical-stability-cjk-stability
    'poo-cjk-clause-and-dual-band-stability-feature
    required-export-slot: 'cjk-stability-prototype))
