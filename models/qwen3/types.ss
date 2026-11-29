;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Models.qwen3` (ZERO `Any` types).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Function. Record Object)
        "../spec/types.ss")
(export Qwen3ScopeType)

(define-type Qwen3ScopeType
  (.cc (Record Qwen3Spec.: [Object]
               Qwen3-4B.: [Object]
               Qwen3-8B.: [Object]
               qwen3-4b-config: [(.cc Function. inputs: [] outputs: [ModelArchConfigType])]
               qwen3-8b-config: [(.cc Function. inputs: [] outputs: [ModelArchConfigType])])
       identity: 'models-qwen3/scope
       sealed: #t))
