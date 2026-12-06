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
  idwr-zerocopy-async-ring-admitted?
  ZeroCopyFileMoeExecutor.
  AdaptiveZeroCopyMoeController.
  open-zerocopy-file-moe!
  close-zerocopy-file-moe!
  run-zerocopy-file-moe!
  make-adaptive-zerocopy-moe-controller
  adaptive-zerocopy-step!
  adaptive-zerocopy-close!)

(def (idwr-zerocopy-file-moe-admitted? anon-slab-b cpu-copy-b micro-phys-mb micro-mtl-mb
                                       full-1cb-ok parity-ppm layers max-ab nan-inf)
  (= 1 (c-kont-idwr-zerocopy-file-moe-admitted
         anon-slab-b cpu-copy-b micro-phys-mb micro-mtl-mb full-1cb-ok parity-ppm
         layers max-ab nan-inf)))

(def (idwr-zerocopy-async-ring-admitted? anon-slab-b cpu-copy-b async-mtl-mb async-faster
                                         adaptive-ok parity-ppm layers max-ab nan-inf)
  (= 1 (c-kont-idwr-zerocopy-async-ring-admitted
         anon-slab-b cpu-copy-b async-mtl-mb async-faster adaptive-ok parity-ppm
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

;; Live Darwin VM-Pressure-Adaptive Zero-Copy Controller (`REQ-IDWR-58`):
;;   - Normal desktop RAM headroom -> Mode 1 (`ZC_FULL_FILE_1CB`, 1-CB 474–625 tok/s, 0 B MAP_ANON)
;;   - High Darwin VM pressure     -> closes Mode 1 (unload-before-load, `active_big <= 1`) and
;;     transparently switches to Mode 2 (`ZC_ASYNC_MICRO_RING`, <= 64 MiB mtlAlloc, 0 B copies)!
(.def (AdaptiveZeroCopyMoeController. self [EpistemicEngine.])
  engine-id:       'adaptive-zerocopy-moe-controller
  role:            'pressure-adaptive-zerocopy-executor
  pager:           #f
  model-label:     ""
  total-layers:    0
  batch-tokens:    1
  top-k:           8
  cur-mode-box:    #f
  cur-exec-box:    #f
  switches-box:    #f)

(def (make-adaptive-zerocopy-moe-controller p-pager p-label p-layers p-batch p-top-k)
  (.o (:: @ AdaptiveZeroCopyMoeController.)
    pager:         p-pager
    model-label:   p-label
    total-layers:  p-layers
    batch-tokens:  p-batch
    top-k:         p-top-k
    cur-mode-box:  (box -1)
    cur-exec-box:  (box #f)
    switches-box:  (box 0)))

(def (adaptive-zerocopy-close! ctrl)
  (let ((ex (unbox (.@ ctrl cur-exec-box))))
    (when ex
      (close-zerocopy-file-moe! ex)
      (set-box! (.@ ctrl cur-exec-box) #f)
      (set-box! (.@ ctrl cur-mode-box) -1))))

(def (adaptive-zerocopy-step! ctrl eids-u32 (min-headroom-mb 6144) (force-mode #f))
  (let* ((u5 (make-u32vector 5 0))
         (_  (c-kont-idwr-darwin-vm-pressure-probe min-headroom-mb u5))
         (throttle? (= 1 (u32vector-ref u5 4)))
         (want-mode (if (integer? force-mode) force-mode (if throttle? 2 1)))
         (cur-mode  (unbox (.@ ctrl cur-mode-box))))
    (unless (= cur-mode want-mode)
      ;; Strict unload-before-load (`active_big: 1 -> 0 -> 1`)
      (when (unbox (.@ ctrl cur-exec-box))
        (adaptive-zerocopy-close! ctrl)
        (set-box! (.@ ctrl switches-box) (+ (unbox (.@ ctrl switches-box)) 1)))
      (let ((nex (open-zerocopy-file-moe!
                   (.@ ctrl pager) (.@ ctrl model-label) (.@ ctrl total-layers)
                   (.@ ctrl batch-tokens) (.@ ctrl top-k) want-mode)))
        (set-box! (.@ ctrl cur-exec-box) nex)
        (set-box! (.@ ctrl cur-mode-box) want-mode)))
    (let ((res (run-zerocopy-file-moe! (unbox (.@ ctrl cur-exec-box)) eids-u32 (= want-mode 2))))
      (append res
              `((chosen-mode       . ,want-mode)
                (darwin-throttle   . ,throttle?)
                (darwin-avail-mb   . ,(u32vector-ref u5 1))
                (darwin-klevel     . ,(u32vector-ref u5 2))
                (mode-switches     . ,(unbox (.@ ctrl switches-box))))))))
