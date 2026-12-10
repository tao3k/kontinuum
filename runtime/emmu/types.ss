;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native `:clan/poo/type` `Record` Scope Contract for `Runtime.emmu`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Exactly Object))

(export EmmuScopeType)

(define-type (EmmuProcedureType @ Type.)
  identity: 'emmu/procedure
  .element?: procedure?)

(define-type EmmuScopeType
  (.cc (Record library: [(Exactly 'tao3k/kontinuum/runtime/emmu/interface)]
               substrate-has-emmu-super32-attn?: [EmmuProcedureType]
               substrate-has-emmu-strat-gdn-wy?: [EmmuProcedureType]
               substrate-has-emmu-batched-super32?: [EmmuProcedureType]
               substrate-has-emmu-fused-pipeline?: [EmmuProcedureType]
               federated-fabric: [Object optional: #t]
               serving-lifecycle-governor: [Object optional: #t])
       identity: 'emmu/scope))
