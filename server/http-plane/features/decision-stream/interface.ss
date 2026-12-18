;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `(http-plane +decision-stream)` (`REQ-DELC-63`).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" DecisionStreamFeatureContract)
        (only-in "./objects.ss"
                 DecisionStreamExports
                 EnableDecisionStream))

(export Feature
        DecisionStreamExports
        EnableDecisionStream)

(.def Feature
  identity: 'decision-stream
  implementation: 'decoupled-lockfree-decision-stream
  tags: '(kontinuum
          kontinuum.layer.server
          kontinuum.feature.decision-stream
          kontinuum.cap.lockfree-sse-decoupling)
  requires: '()
  implied-modules: '()
  refine: EnableDecisionStream
  contract: DecisionStreamFeatureContract
  exports: DecisionStreamExports
  refinement: EnableDecisionStream)
