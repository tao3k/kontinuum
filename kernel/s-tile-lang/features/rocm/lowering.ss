;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; AMD ROCm / HIP Tile Lowering (`kernel/s-tile-lang/backends/rocm/lowering.ss`).
;;; Incremental 64-lane wavefront delta over `CudaTileLowering.`.

(import (only-in :clan/poo/object .def)
        "../cuda/lowering.ss")

(export RocmTileLowering.)

(.def (RocmTileLowering. @ [CudaTileLowering.])
  backend-id:             "rocm"
  backend-sym:            'rocm
  has-vendor-dense-blas?: #t
  warp-size:    64
  warp-shift:   6
  warp-mask:    63
  .warp-sync:   (lambda () '(call-stmt __syncthreads))
  .warp-sum:    (lambda (expr) `(call kont_hip_wave_sum ,expr))
  .warp-max:    (lambda (expr) `(call kont_hip_wave_max ,expr))
  .warp-min:    (lambda (expr) `(call kont_hip_wave_min ,expr))
  .warp-xor:    (lambda (expr mask) `(call kont_hip_wave_xor ,expr ,mask)))
