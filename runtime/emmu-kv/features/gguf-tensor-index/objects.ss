;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +gguf-tensor-index)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./parser.ss"
        "./wire.ss")

(export EmmuKvGgufTensorIndexExports
        EnableEmmuKvGgufTensorIndex)

(def EmmuKvGgufTensorIndexExports
  (.o (feature := 'emmu-kv-gguf-tensor-index)
      (implementation := 'emmu-kv-scheme-gguf-header-parser-and-wire-projection)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/interface)
      (gguf-tensor-index-iface := (make-gguf-tensor-index-iface))
      (parse-header := gguf-parse-header-scheme)
      (parse-header-cached := gguf-parse-header-scheme-cached)
      (find-tensor := gguf-index-find)
      (read-f32-tensor := gguf-index-read-f32-tensor)
      (jacobi-orthonormal-basis := scheme-jacobi-orthonormal-basis)
      (sparse-pager-rows := gguf-index->sparse-pager-rows)
      (dense-router-wire := gguf-index->dense-router-wire)
      (embd-head-wire := gguf-index->embd-head-wire)
      (bitplane-split := gguf-index->bitplane-split)))

(def (EnableEmmuKvGgufTensorIndex (inherited :~ object?))
  (.o (:: self inherited)
      (gguf-tensor-index := EmmuKvGgufTensorIndexExports)))
