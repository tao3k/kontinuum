;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Types for `(server/wire +http-framework)`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export HttpFrameworkFeatureContract)

(def HttpFrameworkFeatureContract
  (make-feature-scope-contract
    'wire/http-framework-feature
    'http-framework
    'http-framework
    'gerbil-stdlib-poo-http-framework
    required-export-slot: 'make-server))
