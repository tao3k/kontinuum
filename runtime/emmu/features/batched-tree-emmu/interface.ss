;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +batched-tree-emmu)` (ADR-0108).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuBatchedTreeFeatureContract)
        (only-in "./objects.ss" EnableEmmuBatchedTree))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuBatchedTree
  contract: EmmuBatchedTreeFeatureContract)
