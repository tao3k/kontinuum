;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.)
        (prefix-in "model-objects.ss" mdl.)
        (prefix-in "execution-engine.ss" eng.)
        (prefix-in "bpe-tokenizer.ss" tok.)
        (rename-in "./features/execution-policy/interface.ss" (Feature ExecutionPolicyFeature))
        (rename-in "./features/execution-residency/interface.ss" (Feature ExecutionResidencyFeature))
        (rename-in "./features/engine-state-index/interface.ss" (Feature EngineStateIndexFeature)))
(export InferenceEngine)

(.def InferenceEngine
  identity: 'inference-engine
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.continuation
          kontinuum.cap.fanout-tree-search
          kontinuum.cap.zero-c-core-engine)
  core:
  (.o admissions: (.o)
      scope-contract: InferenceEngineScopeType
      exports:
      (.o run-continuation-tree-search: impl.run-continuation-tree-search
          run-deep-continuation-tree: impl.run-deep-continuation-tree
          run-agent-suspend-lifecycle: impl.run-agent-suspend-lifecycle
          model-create: mdl.model-create
          engine-create: eng.engine-create
          engine-destroyed?: eng.engine-destroyed?
          engine-plans-created: eng.engine-plans-created
          engine-plans-reclaimed: eng.engine-plans-reclaimed
          engine-retired-pinned-plans: eng.engine-retired-pinned-plans
          engine-inflight-slots: eng.engine-inflight-slots
          batch-ctx-create: eng.batch-ctx-create
          tok-load: tok.tok-load
          tok-create-synthetic-bpe: tok.tok-create-synthetic-bpe))
  features: (.o execution-policy: ExecutionPolicyFeature
                execution-residency: ExecutionResidencyFeature
                engine-state-index: EngineStateIndexFeature))
