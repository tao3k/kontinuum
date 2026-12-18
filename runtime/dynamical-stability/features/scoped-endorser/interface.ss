;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(dynamical-stability +scoped-endorser)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" ScopedEndorserFeatureContract)
        (only-in "./objects.ss" EnableScopedEndorser))

(declare (block) (standard-bindings) (extended-bindings))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableScopedEndorser
  contract: ScopedEndorserFeatureContract)
