;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Zero-Copy Direct-File Metal 3 AMX MoE Executor
;;; (`server/idwr-mesh/zerocopy-file-moe.ss`, `REQ-IDWR-57`).
;;;   Gerbil-POO wrapper around `csrc/core/idwr_zerocopy_file_moe.c` executing
;;;   full 30L/40L MoE models directly out of `PROT_READ | MAP_SHARED`
;;;   `MTLBuffer(bytesNoCopy)` windows over `.gguf` files on NVMe:
;;;     - `mode = 0` (`ZC_MICRO_STREAM`): per-layer 16 KiB-aligned sub-file
;;;       `bytesNoCopy` strata (`mtlAlloc < 96 MiB`, `phys_footprint < 384 MiB`).
;;;     - `mode = 1` (`ZC_FULL_FILE_1CB`): 1 GiB + 16 MiB overlapping virtual
;;;       file strata executing ALL 30L/40L in 1 Metal 3 AMX CommandBuffer.

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh)

(export
  idwr-zerocopy-file-moe-admitted?
  ZeroCopyFileMoeExecutor.
  open-zerocopy-file-moe!
  close-zerocopy-file-moe!
  run-zerocopy-file-moe!)

(def (idwr-zerocopy-file-moe-admitted? anon-slab-b cpu-copy-b micro-phys-mb micro-mtl-mb
                                       full-1cb-ok parity-ppm layers max-ab nan-inf)
  (= 1 (c-kont-idwr-zerocopy-file-moe-admitted
         anon-slab-b cpu-copy-b micro-phys-mb micro-mtl-mb full-1cb-ok parity-ppm
         layers max-ab nan-inf)))

(.def (ZeroCopyFileMoeExecutor. self [EpistemicEngine.])
  engine-id:    'zerocopy-file-moe-executor
  role:         'direct-gguf-zerocopy-metal3-amx
  model-label:  ""
  total-layers: 0
  batch-tokens: 1
  top-k:        8
  mode:         0
  handle-box:   #f)

(def (open-zerocopy-file-moe! pager p-label p-layers p-batch p-top-k p-mode)
  (let ((h (c-kont-idwr-zerocopy-file-moe-open pager p-layers p-batch p-top-k p-mode)))
    (unless h
      (error "kont_idwr_zerocopy_file_moe_open failed" p-label p-mode))
    (.o (:: @ ZeroCopyFileMoeExecutor.)
      model-label:  p-label
      total-layers: p-layers
      batch-tokens: p-batch
      top-k:        p-top-k
      mode:         p-mode
      handle-box:   (box h))))

(def (close-zerocopy-file-moe! exec)
  (let ((h (unbox (.@ exec handle-box))))
    (when h
      (c-kont-idwr-zerocopy-file-moe-close h)
      (set-box! (.@ exec handle-box) #f))))

(def (run-zerocopy-file-moe! exec eids-u32 (release-pages? #t))
  (let* ((h   (unbox (.@ exec handle-box)))
         (_   (unless h (error "ZeroCopyFileMoeExecutor already closed" (.@ exec model-label))))
         (f6  (make-f64vector 6 0.0))
         (u12 (make-u64vector 12 0))
         (ok  (c-kont-idwr-zerocopy-file-moe-run
                h eids-u32 (.@ exec top-k) (if release-pages? 1 0) f6 u12)))
    (unless (= ok 1)
      (error "kont_idwr_zerocopy_file_moe_run failed" (.@ exec model-label) (.@ exec mode)))
    `((model-label            . ,(.@ exec model-label))
      (mode                   . ,(u64vector-ref u12 10))
      (layers-executed        . ,(u64vector-ref u12 0))
      (cmd-buffers            . ,(u64vector-ref u12 1))
      (peak-phys-mb           . ,(u64vector-ref u12 2))
      (peak-mtl-mb            . ,(u64vector-ref u12 3))
      (post-phys-mb           . ,(u64vector-ref u12 11))
      (anon-weight-slab-bytes . ,(u64vector-ref u12 4))
      (pread-weight-bytes     . ,(u64vector-ref u12 5))
      (cpu-copy-bytes         . ,(u64vector-ref u12 6))
      (total-weight-bytes     . ,(u64vector-ref u12 7))
      (nan-inf                . ,(u64vector-ref u12 8))
      (strata-count           . ,(u64vector-ref u12 9))
      (wall-ms                . ,(f64vector-ref f6 0))
      (gpu-ms                 . ,(f64vector-ref f6 1))
      (map-ms                 . ,(f64vector-ref f6 2))
      (l2-norm                . ,(f64vector-ref f6 3))
      (tok-per-sec            . ,(f64vector-ref f6 4))
      (eff-gb-per-sec         . ,(f64vector-ref f6 5)))))
