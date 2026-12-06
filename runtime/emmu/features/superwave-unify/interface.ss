;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +superwave-unify)` (ADR-0109).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuSuperwaveUnifyFeatureContract)
        (only-in "./objects.ss" EnableEmmuSuperwaveUnify))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuSuperwaveUnify
  contract: EmmuSuperwaveUnifyFeatureContract)
