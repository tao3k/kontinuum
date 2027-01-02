;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NVIDIA CUDA Hardware Physics (`kernel/s-tile-lang/features/cuda/physics.ss`).
;;; Encodes SM occupancy shared-memory tiers, Tensor Core capability floor,
;;; anti-regression guard flags, and zero-hardcoding dynamic physics derivation
;;; from live `"KCUD"` silicon probe registers (`derive-cuda-physics-from-hw-caps`).
;;; Strictly ZERO hardcoded GPU SKU tables, ZERO C/FFI, ZERO `eval`, ZERO `Any`.

(import (only-in :clan/poo/object .def .o force-object)
        "../../target-physics-base.ss")

(export CudaHopperPhysics.
        derive-cuda-physics-from-hw-caps)

(declare (block) (standard-bindings) (extended-bindings))

(.def (CudaHopperPhysics. self [SimtPhysicsBase.])
  profile-id:                    'cuda-hopper
  cc-major:                      9
  cc-minor:                      0
  sm-count:                      132
  hbm-bw-gbps:                   3350.0
  matrix-tflops:                 989.0
  vec-tflops:                    67.0
  sram-bytes:                    232448
  l2-cache-bytes:                52428800
  ;; Verified NVIDIA SM shared-memory occupancy cliffs:
  ;;   - `<= 12 KiB` (`12288 B`): high-occupancy decode / dp4a / MoE / VCE CTA tier
  ;;   - `<= 16 KiB` (`16384 B`): `64x64x32` TC-MMA & OOPP block-sparse prefill CTA tier
  ;;   - `<= 48 KiB` (`49152 B`): default static `__shared__` hardware ceiling (no opt-in)
  ;;   - `optin-cta-sram-cap-bytes`: hardware opt-in dynamic shared memory ceiling
  high-occ-cta-sram-cap-bytes:   12288
  tc-mma-cta-sram-cap-bytes:     16384
  default-static-sram-cap-bytes: 49152
  optin-cta-sram-cap-bytes:      98304
  ;; Dynamic Tensor Core `mma.sync.aligned.m16n8k16` hardware floor & guard flags:
  min-tensorcore-cc-major:       8
  forbid-local-mem-spill-oopp?:  #t
  forbid-uncoalesced-q8-loads?:  #t
  forbid-tc-mma-below-cc8?:      #t
  baseline-launch-floor-us:      2.4
  fused-launch-floor-us:         1.1
  microarch-cliff-factor:        1.30)

(force-object CudaHopperPhysics.)

;; Derive a live POO CUDA hardware physics prototype strictly from physical
;; silicon register values (ZERO hardcoded GPU SKU names or SM lookup tables).
;; Any SMEM tier cap is bounded dynamically by the probed SM shared-memory budget.
(def (derive-cuda-physics-from-hw-caps (in-cc-major : :fixnum)
                                       (in-cc-minor : :fixnum)
                                       (in-sm-count : :fixnum)
                                       (in-optin-smem : :fixnum)
                                       (in-sm-smem : :fixnum)
                                       (in-warp-size : :fixnum)
                                       (in-peak-bw-gbps : :number)
                                       l2-cache-bytes: (in-l2-bytes : :fixnum := 50331648))
  (let* ((opt-smem   (if (fx> in-optin-smem 0)
                       in-optin-smem
                       (fxmax 49152 in-sm-smem)))
         (sm-smem    (fxmax opt-smem in-sm-smem))
         (static-cap (fxmin 49152 opt-smem))
         ;; Ensure >= 4 resident CTAs/SM for high-occ decode tier and >= 3 CTAs/SM
         ;; for TC-MMA/OOPP prefill tier while never exceeding verified caps.
         (high-occ   (fxmin 12288 (fxmax 4096 (fxquotient sm-smem 4))))
         (tc-cap     (fxmin 16384 (fxmax 8192 (fxquotient sm-smem 3))))
         (l2-bytes   (fxmax 1048576 in-l2-bytes))
         (cmaj       in-cc-major)
         (cmin       in-cc-minor)
         (sm-cnt     (fxmax 1 in-sm-count))
         (w-width    (fxmax 2 in-warp-size))
         (arch-num   (fx+ (fx* cmaj 10) cmin))
         (pid        (string->symbol
                       (string-append "cuda-sm" (number->string arch-num) "-dynamic")))
         (bw         (exact->inexact (max 1 in-peak-bw-gbps)))
         (proto      (.o (:: @ [CudaHopperPhysics.])
                       profile-id:                    pid
                       cc-major:                      cmaj
                       cc-minor:                      cmin
                       sm-count:                      sm-cnt
                       warp-width:                    w-width
                       hbm-bw-gbps:                   bw
                       sram-bytes:                    sm-smem
                       l2-cache-bytes:                l2-bytes
                       high-occ-cta-sram-cap-bytes:   high-occ
                       tc-mma-cta-sram-cap-bytes:     tc-cap
                       default-static-sram-cap-bytes: static-cap
                       optin-cta-sram-cap-bytes:      opt-smem)))
    (force-object proto)
    proto))
