;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Function. Record Exactly))
(export BootstrapBaselineScopeType)

(define-type BootstrapBaselineScopeType
  (.cc (Record run-phase0-verification:
               [(.cc Function. inputs: [] outputs: [(Exactly 'ok)])])
       identity: 'bootstrap-baseline/scope
       sealed: #t))
