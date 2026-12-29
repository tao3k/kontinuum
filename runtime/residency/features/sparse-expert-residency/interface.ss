;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `(residency +sparse-expert-residency)` (`REQ-DELC-59`).

(import (only-in :clan/poo/object .def .o)
        "./types.ss"
        "./objects.ss")

(export Feature
        SparseExpertResidencyExports
        EnableSparseExpertResidency)

(.def Feature
  identity: 'sparse-expert-residency
  implementation: 'c4-micro-wave-sparse-expert-residency
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.feature.residency
          kontinuum.feature.sparse-expert-residency
          kontinuum.cap.unbounded-micro-wave-moe)
  requires: '(residency/execution-residency)
  exports: SparseExpertResidencyExports
  refinement: EnableSparseExpertResidency)
