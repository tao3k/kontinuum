;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export DeltaStrata)

(.def DeltaStrata
  identity: 'delta-strata
  tags: '(kontinuum kontinuum.layer.server kontinuum.cap.delta-strata kontinuum.cap.epistemic-microkernel)
  core: (.o admissions: (.o)
            scope-contract: DeltaStrataScopeType
            exports: (.o name: impl.module-name
                         runtime-plane: impl.module-runtime-plane
                         library-roots: impl.library-roots
                         formal-requirements: impl.formal-requirements))
  features: (.o))
