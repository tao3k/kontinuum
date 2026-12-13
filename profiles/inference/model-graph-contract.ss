;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative POO Contract & Base Prototype for JSON-Extensible Model Profiles
;;; (`profiles/inference/model-graph-contract.ss`).
;;;
;;; Every model family (`models/qwen/`, `models/gemma/`, or any user-supplied
;;; JSON profile) composes over `ModelGraphBase.` via `json-proto` + POO
;;; inheritance:
;;;   (def Qwen4Json (json-proto ModelGraphContract "./qwen4.json"))
;;;   (.def (Qwen4Profile. @ [Qwen4Json QwenBase.]))

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/type define-type Record Bool String List)
        (only-in :clan/poo/number Integer Real))

(export ModelGraphContract
        ModelGraphBase.)

(define-type ModelGraphContract
  (Record
    arch:             [String  default: "qwen3"]
    family:           [String  default: "qwen"]
    metadata-prefix:  [String  default: "qwen3"]
    residual-mode:    [String  default: "standard"]       ;; "standard" | "hc-4stream"
    attention-mode:   [String  default: "gqa"]            ;; "gqa" | "swa-global" | "hybrid-gdn-qsa"
    ffn-mode:         [String  default: "dense-swiglu"]   ;; "dense-swiglu" | "parallel-dense-moe-geglu" | "moe-shexp-swiglu"
    embed-scale-mode: [String  default: "none"]           ;; "none" | "sqrt-h"
    tie-lm-head:      [Bool    default: #f]
    ple-enabled:      [Bool    default: #f]
    spm-clean:        [Bool    default: #f]
    default-softcap:  [Real    default: 0.0]
    chat-template:    [String  default: "chatml"]         ;; "chatml" | "qwen4-chatml" | "gemma4-turn"
    eos-ids:          [(List Integer) default: '()]
    template-tokens:  [(List Integer) default: '()]
    hc-streams:       [Integer default: 4]
    hc-low-rank:      [Integer default: 256]
    gdn-nk:           [Integer default: 16]
    gdn-nv:           [Integer default: 32]
    gdn-dk:           [Integer default: 128]
    ple-heads:        [Integer default: 16]
    ple-head-dim:     [Integer default: 128]
    ple-dilation:     [Integer default: 3]
    ple-tensor:       [String  default: "per_layer_token_embd.weight"]))

(.def ModelGraphBase.
  arch:             "qwen3"
  family:           "qwen"
  metadata-prefix:  "qwen3"
  residual-mode:    "standard"
  attention-mode:   "gqa"
  ffn-mode:         "dense-swiglu"
  embed-scale-mode: "none"
  tie-lm-head:      #f
  ple-enabled:      #f
  spm-clean:        #f
  default-softcap:  0.0
  chat-template:    "chatml"
  eos-ids:          '()
  template-tokens:  '()
  hc-streams:       4
  hc-low-rank:      256
  gdn-nk:           16
  gdn-nv:           32
  gdn-dk:           128
  ple-heads:        16
  ple-head-dim:     128
  ple-dilation:     3
  ple-tensor:       "per_layer_token_embd.weight")
