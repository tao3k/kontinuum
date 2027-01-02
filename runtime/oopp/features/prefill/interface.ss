;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(oopp +prefill)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" OoppPrefillFeatureContract)
        (only-in "./objects.ss" EnableOoppPrefillFeature))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableOoppPrefillFeature
  contract: OoppPrefillFeatureContract)
