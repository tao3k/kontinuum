;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature descriptor for `(decode +bitplane-fastweight)`.

(import (only-in :clan/poo/object .def .o)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss" "./objects.ss"))

(.def Feature
  name: 'bitplane-fastweight
  requires: '(epistemic-collapse/serving-regime-mop epistemic-collapse/mcone-hole-mop)
  scope-contract: DecodeBitplaneFastweightFeatureContract
  exports:
  (.o bitplane-fastweight: BitplaneFastweightFeatureExports.))
