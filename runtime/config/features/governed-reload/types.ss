;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(config +governed-reload)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ConfigGovernedReloadFeatureContract)

(def ConfigGovernedReloadFeatureContract
  (make-feature-scope-contract
    'config/governed-reload-feature
    'governed-reload
    'config-single-authority-governed-reload
    'config-native-sync-governed-reload
    required-export-slot: 'governance-coordinator))
