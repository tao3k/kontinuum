;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +escape-residency-wave)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuEscapeResidencyFeatureContract)
        (only-in "./objects.ss" EnableEmmuEscapeResidency))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuEscapeResidency
  contract: EmmuEscapeResidencyFeatureContract)
