;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Gerbil-POO Scope Contract for `Models.gemma` (`models/gemma/types.ss`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Object))
(export GemmaScopeType)

(define-type GemmaScopeType
  (.cc (Record GemmaBase.:    [Object]
               Gemma4Profile.: [Object])
       identity: 'models-gemma/scope
       sealed: #t))
