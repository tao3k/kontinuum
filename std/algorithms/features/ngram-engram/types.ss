;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdNgramEngramFeatureContract)

(def StdNgramEngramFeatureContract
  (make-feature-scope-contract
    'std/algorithms/ngram-engram-feature
    'ngram-engram
    'open-addressed-engram-prior
    'zero-eviction-flat-fingerprint-ngram-prior
    required-export-slot: 'prototype))
