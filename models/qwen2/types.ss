;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Models.qwen2` (ZERO `Any` types).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Function. Record Object)
        "../spec/types.ss")
(export Qwen2ScopeType)

(define-type Qwen2ScopeType
  (.cc (Record Qwen2Spec.: [Object]
               Qwen25-0.5B-Instruct.: [Object]
               Qwen25-3B-Instruct.: [Object]
               qwen25-0.5b-config: [(.cc Function. inputs: [] outputs: [ModelArchConfigType])]
               qwen25-3b-config: [(.cc Function. inputs: [] outputs: [ModelArchConfigType])])
       identity: 'models-qwen2/scope
       sealed: #t))
