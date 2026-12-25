;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export CpuSimdFrontierQuantDescriptor)

(.def CpuSimdFrontierQuantDescriptor
  model-id: 'cpu-simd-frontier-quant
  spec-file: "dev/proofs/quint/cpu-simd-frontier-quant/cpu_simd_frontier_quant.qnt"
  adversarial-file: "dev/proofs/quint/cpu-simd-frontier-quant/cpu_simd_frontier_quant_adversarial.qnt"
  invariants: '(invFp8BitUnpackExact
                invTileScaleIndexExact
                invBatch4x4ZeroUlpOrder
                invThreadSlicesDisjointComplete
                invWeightUnpackReuse4x
                invFrontierGeometrySound))
