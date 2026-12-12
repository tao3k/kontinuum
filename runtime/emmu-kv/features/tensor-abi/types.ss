;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +tensor-abi)`
;;; (`runtime/emmu-kv/features/tensor-abi/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out TensorAbiIface)
  EmmuKvTensorAbiFeatureContract)

(interface TensorAbiIface
  (safetensors-read-header path)
  (openjev-extract-spans path)
  (openjev-verify-f32-spans path)
  (qwen-config-parse->wire json-text)
  (qwen-config-validate-via-wire json-text)
  (platform-catalog-find name)
  (platform-backend-id-from-name name)
  (platform-backend-vendor name)
  (platform-backend-runtime-api name)
  (platform-backend-device-class name)
  (platform-backend-os-mask name))

(def EmmuKvTensorAbiFeatureContract
  (make-feature-scope-contract
    'emmu-kv/tensor-abi-feature
    'tensor-abi
    'emmu-kv-tensor-abi
    'emmu-kv-safetensors-config-wire-and-platform-catalog-abi
    required-export-slot: 'tensor-abi-iface))
