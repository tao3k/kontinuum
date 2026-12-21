;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Unboxed Types & Sealed POO Scope Contracts for `Std.Decoding`.
;;; Pure paper decoding algorithms (`DFlash`, `EAGLE-3`, `EAGLE-4`, `Jacobi`, `BPAT`)
;;; strictly confined to the `Std` architectural plane (zero upward imports, zero FFI).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType)
        :tao3k/kontinuum/std/protocols/decoding-contract)

(declare (block) (standard-bindings) (extended-bindings))

(export
  (struct-out decoding-plan-step)
  DecodingPlanStepType
  StdDecodingScopeType
  DecodingAlgorithmContract)

(defstruct decoding-plan-step
  ((algorithm-id : :symbol)
   (width        : :fixnum)
   (depth        : :fixnum)
   (lossless?    : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/decoding#decoding-plan-step)

(define-type (DecodingPlanStepType @ Type.)
  identity: 'std/decoding-plan-step
  .element?: decoding-plan-step?)

(define-type StdDecodingScopeType
  (.cc (Record decoding-spec-valid?:   [ProcedureType]
               decoding-ratio-bps:     [ProcedureType]
               decoding-step-4-to-8?:  [ProcedureType]
               eagle-adaptive-width:   [ProcedureType]
               bpat-renewal-admits?:   [ProcedureType]
               jacobi-window-width:    [ProcedureType]
               canonical-specs:        [ProcedureType])
       identity: 'std/decoding-scope
       sealed: #t))
