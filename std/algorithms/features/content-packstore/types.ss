;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdContentPackStoreFeatureContract)

(def StdContentPackStoreFeatureContract
  (make-feature-scope-contract
    'std/algorithms/content-packstore-feature
    'content-packstore
    'content-packstore
    'crc32c-cas-cartridge-and-dred-packstore
    required-export-slot: 'prototype))
