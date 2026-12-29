;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export DelimitedControl)

(.def DelimitedControl
  identity: 'delimited-control
  tags: '(kontinuum
          kontinuum.layer.server
          kontinuum.cap.delimited-continuation
          kontinuum.cap.control
          kontinuum.cap.resilience)
  core: (.o admissions: (.o)
            scope-contract: DelimitedControlScopeType
            exports: (.o name: impl.module-name
                         runtime-plane: impl.module-runtime-plane
                         control-substrate: impl.control-substrate
                         capabilities: impl.capabilities
                         library-roots: impl.library-roots
                         formal-requirements: impl.formal-requirements))
  features: '(preemption tool-park epistemic-fork crash-recovery entropy-prune continuation-checkpoint streaming-emit http-sse ontology-dred-cone dusa-open-race))
