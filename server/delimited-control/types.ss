;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu POO scope contract for the `Server.delimited-control` explicit module.
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Symbol String List))
(export DelimitedControlScopeType)

(define-type DelimitedControlScopeType
  (.cc (Record name: [Symbol]
               runtime-plane: [Symbol]
               control-substrate: [Symbol]
               capabilities: [(List Symbol)]
               library-roots: [(List String)]
               formal-requirements: [(List String)])
       identity: 'server/delimited-control/scope))
