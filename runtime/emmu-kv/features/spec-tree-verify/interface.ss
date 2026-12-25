;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +spec-tree-verify)` (ADR-0106).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuSpecTreeVerifyFeatureContract)
        (only-in "./objects.ss" EnableEmmuSpecTreeVerify))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuSpecTreeVerify
  contract: EmmuSpecTreeVerifyFeatureContract)
