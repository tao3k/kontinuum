;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types, declarative tensor taxonomy, and `:std/interface` contracts for
;;; `(emmu-kv +gguf-tensor-index)`
;;; (`runtime/emmu-kv/features/gguf-tensor-index/types.ss`).

(import :std/interface
        (only-in :clan/poo/object .+)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  GgufTensorTaxonomyContract
  +default-gguf-taxonomy+
  (struct-out gguf-tensor)
  (struct-out gguf-index)
  (interface-out GgufTensorIndexIface)
  EmmuKvGgufTensorIndexFeatureContract)

(def GgufTensorTaxonomyContract
  (Record
    schema_version:          [Integer       default: 1]
    alignment_key:           [String        default: "general.alignment"]
    default_alignment:       [Integer       default: 32]
    block_prefix:            [String        default: "blk."]
    ple_substring:           [String        default: "per_layer_token_embd"]
    expert_substrings:       [(List String) default: '("exps" "experts")]
    shared_expert_exclude:   [String        default: "shexp"]
    role_gate_up_substring:  [String        default: "gate_up_exps"]
    role_gate_substring:     [String        default: "gate_exps"]
    role_up_substring:       [String        default: "up_exps"]
    role_down_substring:     [String        default: "down_exps"]
    router_suffix:           [String        default: "ffn_gate_inp.weight"]
    shared_gate_suffixes:    [(List String) default: '("ffn_gate_shexp.weight" "ffn_gate.weight")]
    shared_up_suffixes:      [(List String) default: '("ffn_up_shexp.weight" "ffn_up.weight")]
    shared_down_suffixes:    [(List String) default: '("ffn_down_shexp.weight" "ffn_down.weight")]
    token_embd_name:         [String        default: "token_embd.weight"]
    lm_head_name:            [String        default: "output.weight"]))

(def +default-gguf-taxonomy+
  (.+ (record-defaults GgufTensorTaxonomyContract)
      (json-proto GgufTensorTaxonomyContract "./protocols/gguf-tensor-taxonomy.json")))

;; Flat tensor descriptor struct compiled by Gambit-C as direct vector slots.
(defstruct gguf-tensor
  (name ndims d0 d1 d2 d3 dtype rel-off abs-off byte-len layer stratum role n-experts)
  final: #t)

(defstruct gguf-index
  (path file-bytes alignment data-base tensors by-name)
  final: #t)

(interface GgufTensorIndexIface
  (parse-header path taxonomy)
  (parse-header-cached path taxonomy)
  (find-tensor idx name)
  (read-f32-tensor idx tensor-name)
  (sparse-pager-rows idx)
  (dense-router-wire idx total-layers taxonomy)
  (embd-head-wire idx taxonomy)
  (bitplane-split idx tensor-name kbp-path))

(def EmmuKvGgufTensorIndexFeatureContract
  (make-feature-scope-contract
    'emmu-kv/gguf-tensor-index-feature
    'gguf-tensor-index
    'emmu-kv-gguf-tensor-index
    'emmu-kv-scheme-gguf-header-parser-and-wire-projection
    required-export-slot: 'gguf-tensor-index-iface))
