;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +merkle-hybrid)` (ADR-0105).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuMerkleHybridFeatureContract)
        (only-in "./objects.ss" EnableEmmuMerkleHybrid))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuMerkleHybrid
  contract: EmmuMerkleHybridFeatureContract)
