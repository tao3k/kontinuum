;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Models.qwen35` (ZERO `Any` types).
;;; Binds `Qwen35Profile.` directly to `ModelProfileConfigType` (`ModelProfileContract`).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Function. Record)
        "../profile/types.ss")
(export Qwen35ScopeType)

(define-type Qwen35ScopeType
  (.cc (Record Qwen35Profile.: [ModelProfileConfigType]
               qwen35-weight-binding-table:
                 [(.cc Function. inputs: [] outputs: [CompiledWeightBindingTableType])])
       identity: 'models-qwen35/scope
       sealed: #t))
