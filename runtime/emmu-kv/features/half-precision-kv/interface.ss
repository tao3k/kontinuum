;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +half-precision-kv)` (ADR-0101).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuHalfPrecisionKvFeatureContract)
        (only-in "./objects.ss" EnableEmmuHalfPrecisionKv))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuHalfPrecisionKv
  contract: EmmuHalfPrecisionKvFeatureContract)
