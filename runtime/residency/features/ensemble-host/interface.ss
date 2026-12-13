;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature interface for `(residency +ensemble-host)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature)

(.def Feature
  requires: '(residency/ensemble-peer-tx residency/ensemble-peer-rx emmu-kv/slab-buffer-pool emmu-kv/wire-frame-codec)
  implied-modules: '()
  refine: EnableResidencyEnsembleHost
  contract: ResidencyEnsembleHostFeatureContract)
