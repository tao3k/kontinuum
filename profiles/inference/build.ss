;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Profiles.Inference`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("json-proto-codec"
        "wave-execution-governor"
        "epistemic-collapse-think-oopp"
        "chat-wave-convergence"
        "chat-ics-kv-memory"
        "chat-context-prefill"
        "concurrency-core"
        "headroom-overclock"
        "model-graph-contract"
        "model-graph-families"
        "model-spec-contracts"
        "openjev-compact"
        "profile-records"
        "kernel-profile"
        "runtime-core"
        "spec-profile"
        "types"
        "configs"
        "kernel-capability-matrix"
        "weight-binding-core"
        "deepseek-mla"
        "gemma-family"
        "llama-moe"
        "qwen-moe"
        "objects"
        "interface-queries"
        "interface")))
