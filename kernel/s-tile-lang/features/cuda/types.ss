;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export STileLangCudaFeatureScopeType)

(def STileLangCudaFeatureScopeType
  (make-feature-scope-contract
    'kernel/s-tile-lang/cuda-feature-scope
    'cuda
    's-tile-lang-cuda
    'nvidia-cuda-simt-wmma-tma-backend
    required-export-slot: 'CudaBackend.))
