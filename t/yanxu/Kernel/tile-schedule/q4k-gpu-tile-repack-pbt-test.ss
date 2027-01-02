;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based tests for Lossless K-Major `Q4_K_GPU` Tile Repacking,
;;; AST Emission, Multi-Batch Dispatch Routing, and Split-K Safety.

(import :std/test
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q4k-gpu-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/q4k-gpu-weight-arena)

(export q4k-gpu-tile-repack-pbt-test)

(def q4k-gpu-tile-repack-pbt-test
  (test-suite "q4k-gpu-tile-repack-pbt"
    (test-case "tile geometry and cache-line alignment"
      (check +q4kgpu-tile-q-bytes+ => 1024)
      (check +q4kgpu-tile-ds-bytes+ => 128)
      (check +q4kgpu-tile-ndm-bytes+ => 128)
      (check +q4kgpu-tile-total-bytes+ => 1280)
      (check (modulo +q4kgpu-tile-total-bytes+ 128) => 0)
      (check +q4kgpu-wire-dtype+ => 12)
      (check +q4kgpu-tile-bytes+ => 1280))

    (test-case "dispatch batch routing matches Lean 4 theorem"
      (check (q4kgpu-dispatch-route 1) => 'bypass)
      (check (q4kgpu-dispatch-route 2) => 'bypass)
      (check (q4kgpu-dispatch-route 3) => 'tile-m8)
      (check (q4kgpu-dispatch-route 8) => 'tile-m8)
      (check (q4kgpu-dispatch-route 9) => 'tile-m16)
      (check (q4kgpu-dispatch-route 16) => 'tile-m16)
      (check (q4kgpu-dispatch-route 64) => 'tile-m16)
      (check (q4kgpu-dispatch-route 65) => 'bypass))

    (test-case "split-k scratch bound enforces 1 MiB cap"
      (check (q4kgpu-splitk-scratch-admissible? 4 8 2816) => #t)
      (check (q4kgpu-splitk-scratch-admissible? 4 16 4096) => #t)
      (check (q4kgpu-splitk-scratch-admissible? 4 16 8192) => #f)
      (check (q4kgpu-splitk-scratch-admissible? 0 8 2816) => #f))

    (test-case "all 9 Q4_K_GPU kernels emit cleanly and are KMSL-sealed"
      (let ((asts (emit-q4k-gpu-tiles-ast MetalTileLowering.))
            (syms (kmsl-required-batch-symbols)))
        (check (length asts) => 9)
        (for-each
          (lambda (nm)
            (check (and (member nm syms) #t) => #t))
          '("mg_pack_q4k_gpu_tile"
            "mg_qmm_q4kgpu_m8" "mg_qmm_q4kgpu_m16"
            "mg_glu_q4kgpu_m8" "mg_glu_q4kgpu_m16"
            "mg_qmm_q4kgpu_multi3_m8" "mg_qmm_q4kgpu_multi3_m16"
            "mg_qmm_q4kgpu_sk_m8" "mg_qmm_q4kgpu_sk_m16"))))))
