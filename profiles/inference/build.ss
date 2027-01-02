;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Profiles.Inference`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("json-proto-codec"
        (gxc: "wave-execution-governor"
              (extra-inputs: ("profiles/inference/specs/wave-execution-governor-default.json")))
        (gxc: "chat-wave-convergence"
              (extra-inputs: ("profiles/inference/specs/chat-wave-convergence-default.json")))
        (gxc: "epistemic-collapse-think-oopp"
              (extra-inputs: ("profiles/inference/specs/residency-slab-policy-default.json"
                              "profiles/inference/specs/think-oopp-policy-default.json"
                              "profiles/inference/specs/dflash-draft-policy-default.json")))
        (gxc: "concurrency-core"
              (extra-inputs: ("profiles/inference/specs/concurrency-default.json"
                              "profiles/inference/specs/memory-envelope-unbounded.json"
                              "profiles/inference/specs/memory-envelope-tight-low.json"
                              "profiles/inference/specs/memory-envelope-tight-high.json")))
        (gxc: "headroom-overclock"
              (extra-inputs: ("profiles/inference/specs/headroom-dtype-rates.json"
                              "profiles/inference/specs/headroom-overclock-base.json"
                              "profiles/inference/specs/headroom-overclock-moe.json"
                              "profiles/inference/specs/headroom-overclock-dense.json"
                              "profiles/inference/specs/expert-slab-hot-reload-default.json")))
        (gxc: "model-graph-contract"
              (extra-inputs: ("profiles/inference/specs/model-graph-qwen4.json")))
        (gxc: "model-graph-families"
              (extra-inputs: ("profiles/inference/specs/model-graph-qwen2.json"
                              "profiles/inference/specs/model-graph-qwen3.json"
                              "profiles/inference/specs/model-graph-qwen35.json"
                              "profiles/inference/specs/model-graph-qwen4.json"
                              "profiles/inference/specs/model-graph-gemma4.json")))
        "model-spec-contracts"
        (gxc: "openjev-compact"
              (extra-inputs: ("profiles/inference/specs/decision-router-single-host.json"
                              "profiles/inference/specs/decision-router-ensemble.json"
                              "profiles/inference/specs/openjev-decision-mxfp.json"
                              "profiles/inference/specs/openjev-decision-qfour.json"
                              "profiles/inference/specs/openjev-decision-qtwo.json")))
        "profile-records"
        "kernel-profile"
        "runtime-core"
        (gxc: "spec-profile"
              (extra-inputs: ("profiles/inference/specs/spec-policy-gqa-code-edit.json"
                              "profiles/inference/specs/spec-policy-hybrid-ssm.json"
                              "profiles/inference/specs/spec-policy-hybrid-ssm-moe.json"
                              "profiles/inference/specs/spec-policy-tight-mem.json")))
        "types"
        "configs"
        "kernel-capability-matrix"
        "weight-binding-core"
        (gxc: "deepseek-mla"
              (extra-inputs: ("profiles/inference/specs/deepseek-mla-base.json"
                              "profiles/inference/specs/deepseek-mla-qfour.json"
                              "profiles/inference/specs/deepseek-mla-mxfp.json"
                              "profiles/inference/specs/deepseek-mla-spec.json")))
        (gxc: "gemma-family"
              (extra-inputs: ("profiles/inference/specs/gemma-weight-bindings.json"
                              "profiles/inference/specs/gemma-moe-base.json"
                              "profiles/inference/specs/gemma-moe-q4km.json"
                              "profiles/inference/specs/gemma-moe-mxfp.json"
                              "profiles/inference/specs/gemma-moe-ptq.json"
                              "profiles/inference/specs/gemma-dense-base.json"
                              "profiles/inference/specs/gemma-dense-mxfp.json"
                              "profiles/inference/specs/gemma-family-spec.json")))
        (gxc: "llama-moe"
              (extra-inputs: ("profiles/inference/specs/llama-moe-base.json"
                              "profiles/inference/specs/llama-moe-fhalf.json"
                              "profiles/inference/specs/llama-moe-mxfp.json"
                              "profiles/inference/specs/llama-moe-spec.json")))
        (gxc: "qwen-moe"
              (extra-inputs: ("profiles/inference/specs/qwen-moe-base.json"
                              "profiles/inference/specs/qwen-moe-uncensored.json"
                              "profiles/inference/specs/qwen-moe-mxfp.json"
                              "profiles/inference/specs/qwen-moe-ptq.json"
                              "profiles/inference/specs/qwen-moe-spec.json")))
        "objects"
        "interface-queries"
        "interface")))
