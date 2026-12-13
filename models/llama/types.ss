;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Models.llama` (ZERO `Any` types).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Function. Record Object)
        :tao3k/kontinuum/models/spec/types)
(export LlamaScopeType)

(define-type LlamaScopeType
  (.cc (Record LlamaSpec.: [Object]
               Llama31-8B-Instruct.: [Object]
               llama31-8b-config: [(.cc Function. inputs: [] outputs: [ModelArchConfigType])])
       identity: 'models-llama/scope
       sealed: #t))
