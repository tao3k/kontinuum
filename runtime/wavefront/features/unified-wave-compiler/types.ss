;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(decode +unified-wave-compiler)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export DecodeUnifiedWaveCompilerFeatureContract)

(def DecodeUnifiedWaveCompilerFeatureContract
  (make-feature-scope-contract
    'decode/unified-wave-compiler-feature
    'unified-wave-compiler
    'decode-unified-wave-compiler
    'single-authority-parametric-tape-compiler
    required-export-slot: 'coordinator))
