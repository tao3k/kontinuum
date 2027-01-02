;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Scope Contract for `Runtime.oopp` (`runtime/oopp/types.ss`).
;;; Top-level module is `oopp` (`Oopp`); `prefill` (`+prefill`) and
;;; `block-isolated-attention` (`+block-isolated-attention`) are sub-features.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export OoppScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(define-type OoppScopeType
  (.cc (Record OoppProto.:              [Object]
               oopp-engine-admissible?: [ProcedureType]
               oopp-supported-features: [ProcedureType])
       identity: 'oopp/scope))
