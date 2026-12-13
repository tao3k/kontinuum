;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Gerbil-POO Scope Contract for the unified `Models.qwen` family
;;; (`models/qwen/types.ss`). Consolidates Qwen2, Qwen2.5, Qwen3, Qwen3.5, and
;;; Qwen4 POO prototypes and JSON-decoded Metal graph profiles under ONE family
;;; module with ZERO `Any` types.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Function. Record Object)
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/profile/types)

(export QwenScopeType)

(define-type QwenScopeType
  (.cc (Record QwenBase.:                   [Object]
               Qwen2Spec.:                  [Object]
               Qwen25-3B-Instruct.:         [Object]
               Qwen3Spec.:                  [Object]
               Qwen3-4B.:                   [Object]
               Qwen3-8B.:                   [Object]
               Qwen35Profile.:              [ModelProfileConfigType]
               Qwen2Profile.:               [Object]
               Qwen3Profile.:               [Object]
               Qwen4Profile.:               [Object]
               qwen25-3b-config:
                 [(.cc Function. inputs: [] outputs: [ModelArchConfigType])]
               qwen3-4b-config:
                 [(.cc Function. inputs: [] outputs: [ModelArchConfigType])]
               qwen3-8b-config:
                 [(.cc Function. inputs: [] outputs: [ModelArchConfigType])]
               qwen35-weight-binding-table:
                 [(.cc Function. inputs: [] outputs: [CompiledWeightBindingTableType])])
       identity: 'models-qwen/scope
       sealed: #t))
