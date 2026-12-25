;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Symbol String List))
(export DeltaStrataScopeType)

(define-type DeltaStrataScopeType
  (.cc (Record name: [Symbol]
               runtime-plane: [Symbol]
               library-roots: [(List String)]
               formal-requirements: [(List String)])
       identity: 'server/delta-strata/scope
       sealed: #t))
