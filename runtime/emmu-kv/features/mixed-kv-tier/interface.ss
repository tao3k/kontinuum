;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +mixed-kv-tier)` (ADR-0103).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuMixedKvTierFeatureContract)
        (only-in "./objects.ss" EnableEmmuMixedKvTier))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuMixedKvTier
  contract: EmmuMixedKvTierFeatureContract)
