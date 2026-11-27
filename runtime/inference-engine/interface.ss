;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export InferenceEngine)

(.def InferenceEngine
  identity: 'inference-engine
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.continuation
          kontinuum.cap.smp-tree-search)
  core:
  (.o admissions: (.o)
      scope-contract: InferenceEngineScopeType
      exports:
      (.o run-continuation-tree-search: impl.run-continuation-tree-search
          run-deep-continuation-tree: impl.run-deep-continuation-tree
          run-agent-suspend-lifecycle: impl.run-agent-suspend-lifecycle))
  features: (.o))
