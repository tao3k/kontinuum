;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu-kv +dram-residency)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuKvDramResidencyFeatureContract)
        (only-in "./objects.ss" EnableEmmuKvDramResidency))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuKvDramResidency
  contract: EmmuKvDramResidencyFeatureContract)
