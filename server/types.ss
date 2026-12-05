;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu POO scope contract for the True-SMP Kontinuum Server module.
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Symbol String List))
(export ServerScopeType)

(define-type ServerScopeType
  (.cc (Record name: [Symbol]
               runtime-plane: [Symbol]
               entrypoint: [String]
               library-roots: [(List String)]
               forbidden-imports: [(List String)])
       identity: 'server/scope
       sealed: #t))
