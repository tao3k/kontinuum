;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(decode +epistemic-coupling)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" DecodeEpistemicBridgeFeatureContract)
        (only-in "./objects.ss" EnableDecodeEpistemicBridge))

(export Feature)

(.def Feature
  requires: '(epistemic-collapse/epistemic-orchestrator)
  implied-modules: '()
  refine: EnableDecodeEpistemicBridge
  contract: DecodeEpistemicBridgeFeatureContract)
