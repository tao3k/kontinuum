;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Contract for `(http-plane +mcone-serving)`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export MconeServingScopeType)

(def MconeServingScopeType
  (make-feature-scope-contract
    'http-plane/mcone-serving
    'mcone-serving
    'mcone-serving
    'poo-prefix-mcone-and-l0-whitebox-serving
    required-export-slot: 'policy))
