;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native `:clan/poo/type` `Record` Scope Contract for `Runtime.wave-pipeline`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Exactly))

(export WavePipelineScopeType)

(define-type (WavePipelineProcedureType @ Type.)
  identity: 'wave-pipeline/procedure
  .element?: procedure?)

(define-type WavePipelineScopeType
  (.cc (Record library: [(Exactly 'tao3k/kontinuum/runtime/wave-pipeline/interface)]
               create-worker-slab-pool: [WavePipelineProcedureType]
               dynamic-wave-execute-smp!: [WavePipelineProcedureType]
               dynamic-wave-execute-async!: [WavePipelineProcedureType]
               dynamic-wave-await!: [WavePipelineProcedureType])
       identity: 'wave-pipeline/scope))
