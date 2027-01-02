;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +tensor-abi)`.

(import (only-in :clan/poo/object .o object?)
        "./abi.ss")

(export EmmuKvTensorAbiExports
        EnableEmmuKvTensorAbi)

(def EmmuKvTensorAbiExports
  (.o (feature := 'emmu-kv-tensor-abi)
      (implementation := 'emmu-kv-safetensors-config-wire-and-platform-catalog-abi)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/tensor-abi/interface)
      (tensor-abi-iface := (make-tensor-abi-iface))
      (OpenJevHeadContract := OpenJevHeadContract)
      (QwenModelConfigContract := QwenModelConfigContract)
      (PlatformHardwareCatalogContract := PlatformHardwareCatalogContract)
      (safetensors-read-header := safetensors-read-header)
      (openjev-extract-spans := openjev-head-extract-spans)
      (openjev-verify-f32-spans := openjev-head-verify-f32-spans)
      (qwen-config-parse->wire := qwen-config-parse->wire)
      (qwen-config-validate-via-wire := qwen-config-validate-via-wire)
      (platform-catalog-find := platform-catalog-find)
      (platform-backend-id-from-name := platform-backend-id-from-name)))

(def (EnableEmmuKvTensorAbi (inherited :~ object?))
  (.o (:: self inherited)
      (tensor-abi := EmmuKvTensorAbiExports)))
