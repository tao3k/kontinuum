;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Convergent POO Contract for Standard Exact Decoding Algorithms (`Std.Protocols`,
;;; `InramHeadroomQ4ArenaAndStdDecodingPurityLaw.lean` Theorems 9-13).
;;;
;;; Unifies `DFlash`, `EAGLE-3`, `EAGLE-4`, `Jacobi`, and `BPAT` under ONE disciplined
;;; open-recursive POO prototype base (`DecodingAlgorithmBase.`) and fail-closed
;;; contract (`DecodingAlgorithmContract`).
;;;
;;; Strictly ZERO C/FFI and ZERO upward imports (`Std` plane only).

(import (only-in :clan/poo/object .def .o .@ .cc .has? object?)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/type define-type Type. Record Symbol Bool element?)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.))

(declare (block) (standard-bindings) (extended-bindings))

(export
  DecodingAlgorithmContract
  DecodingAlgorithmBase.
  decoding-algorithm-spec-valid?
  validate-decoding-algorithm!)

(define-type DecodingAlgorithmContract
  (.cc (Record algorithm-id:      [Symbol]
               paper-family:      [Symbol]
               owner-plane:       [Symbol]
               verification-mode: [Symbol]
               lossless-exact?:   [Bool]
               zero-ffi?:         [Bool]
               max-draft-width:   [Integer])
       identity: 'std/decoding-algorithm-contract
       sealed: #f))

;; Pure Lean-bound contract soundness predicate (`decodingContractValid`):
;; guarantees `Std` plane purity, exact lossless target distribution, zero FFI,
;; and positive draft width bound (`max-draft-width >= 1`).
(def (decoding-algorithm-spec-valid? spec) => :boolean
  (and (object? spec)
       (element? DecodingAlgorithmContract spec)
       (eq? (.@ spec owner-plane) 'std)
       (and (.@ spec lossless-exact?) #t)
       (and (.@ spec zero-ffi?) #t)
       (fx>= (:- (.@ spec max-draft-width) :fixnum) 1)))

(def (validate-decoding-algorithm! spec)
  (unless (decoding-algorithm-spec-valid? spec)
    (error "DecodingAlgorithmContract violation"
           (if (and (object? spec) (.has? spec algorithm-id))
             (.@ spec algorithm-id)
             spec)))
  spec)

(.def (DecodingAlgorithmBase. self [AlgorithmEngineBase.])
  algorithm-id:      'decoding-algorithm-base
  paper-family:      'standard-exact-decoding
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  .contract:         DecodingAlgorithmContract
  .validate:         (lambda () (validate-decoding-algorithm! self)))
