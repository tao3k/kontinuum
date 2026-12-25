;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `(server/wire +http-framework)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" HttpFrameworkFeatureContract)
        (only-in "./objects.ss" EnableHttpFramework))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableHttpFramework
  contract: HttpFrameworkFeatureContract)
