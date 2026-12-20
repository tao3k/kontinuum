;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Composable Multi-SKU NPU Hardware Physics Prototype Family (`kernel/s-tile-lang/npu-physics.ss`).
;;;
;;; Provides `:clan/poo` extensible hardware physics profiles (`Ascend 910B`,
;;; `Ascend 910C`, `TPU v5e`, `XDNA2`) and L1 Dynamic Config `.cc` resolution
;;; (`resolve-npu-physics`) for zero-hardware 5-Pipe Gantt simulation, static
;;; multi-pool SRAM budgeting, and certified Pareto tile auto-tuning.
;;;
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@ .cc .has? object? force-object)
        :tao3k/kontinuum/compiler/abi/c/npu-audit
        "receipt-base.ss")

(export
  TargetPhysicsBase.
  SimtPhysicsBase.
  MetalAppleSiliconPhysics.
  CudaHopperPhysics.
  RocmCdnaPhysics.
  VulkanSubgroupPhysics.
  NpuPhysicsBase.
  Ascend910BPhysics.
  Ascend910CPhysics.
  TpuV5ePhysics.
  Xdna2Physics.
  all-target-physics-profiles
  all-npu-physics-profiles
  resolve-target-physics
  resolve-npu-physics
  npu-physics-profile->hash)

(declare (block) (standard-bindings) (extended-bindings))

;; Universal backend-agnostic hardware physics root for all 5 S-Tile-Lang targets.
(.def (TargetPhysicsBase. self [])
  profile-id:               'target-generic
  device-class:             'generic
  hbm-bw-gbps:              800.0
  matrix-tflops:            100.0
  vec-tflops:               20.0
  sram-bytes:               65536
  baseline-launch-floor-us: 2.0
  fused-launch-floor-us:    1.0
  microarch-cliff-factor:   1.0)

;; GPU / SIMT hardware physics family (Metal, CUDA, ROCm, Vulkan)
(.def (SimtPhysicsBase. self [TargetPhysicsBase.])
  profile-id:               'simt-generic
  device-class:             'gpu
  warp-width:               32
  sram-bytes:               32768
  smem-bank-penalty:        1.85
  baseline-launch-floor-us: 2.2
  fused-launch-floor-us:    1.1
  microarch-cliff-factor:   1.25)

(.def (MetalAppleSiliconPhysics. self [SimtPhysicsBase.])
  profile-id:               'metal-apple-silicon
  hbm-bw-gbps:              546.0
  matrix-tflops:            54.0
  vec-tflops:               27.0
  sram-bytes:               32768
  baseline-launch-floor-us: 2.5
  fused-launch-floor-us:    1.2
  microarch-cliff-factor:   1.20)

(.def (CudaHopperPhysics. self [SimtPhysicsBase.])
  profile-id:               'cuda-hopper
  hbm-bw-gbps:              3350.0
  matrix-tflops:            989.0
  vec-tflops:               67.0
  sram-bytes:               232448
  baseline-launch-floor-us: 2.4
  fused-launch-floor-us:    1.1
  microarch-cliff-factor:   1.30)

(.def (RocmCdnaPhysics. self [SimtPhysicsBase.])
  profile-id:               'rocm-cdna
  warp-width:               64
  hbm-bw-gbps:              5300.0
  matrix-tflops:            1307.0
  vec-tflops:               163.0
  sram-bytes:               65536
  baseline-launch-floor-us: 2.8
  fused-launch-floor-us:    1.2
  microarch-cliff-factor:   1.30)

(.def (VulkanSubgroupPhysics. self [SimtPhysicsBase.])
  profile-id:               'vulkan-subgroup
  hbm-bw-gbps:              400.0
  matrix-tflops:            40.0
  vec-tflops:               16.0
  sram-bytes:               32768
  baseline-launch-floor-us: 3.0
  fused-launch-floor-us:    1.4
  microarch-cliff-factor:   1.25)

(.def (NpuPhysicsBase. self [TargetPhysicsBase.])
  profile-id:         'npu-generic
  device-class:       'npu
  sram-pools-bytes:   +c-npu-910b-sram-pools-bytes+
  sram-bytes:         (.@ self ub-static-hang-cap-bytes)
  hbm-bw-gbps:        1600.0
  l2-bw-gbps:         6400.0
  l1-bw-gbps:         8000.0
  ub-bw-gbps:         6400.0
  cube-tflops:        280.0
  matrix-tflops:      (.@ self cube-tflops)
  vec-tflops:         35.0
  aic-to-aiv-ratio:   2
  flag-sync-us:       0.004
  cross-core-sync-us: 0.08
  pipe-all-drain-us:  0.45
  ;; Empirical NPU microarchitecture laws (L1 Dynamic Config `.cc` overridable;
  ;; Ascend 910C defaults acknowledge iKernel, HITSZ 2026).
  l2-write-line-bytes:         512
  l2-sub512-rmw-factor:        1.667
  ub-bank-groups:              4
  ub-same-bank-penalty:        1.94
  dma-2d-strided-cliff-factor: 3.54
  ub-static-hang-cap-bytes:    180224
  bare-cce-launch-floor-us:    0.85
  tpipe-launch-floor-us:       1.80
  baseline-launch-floor-us:    (.@ self tpipe-launch-floor-us)
  fused-launch-floor-us:       (.@ self bare-cce-launch-floor-us)
  microarch-cliff-factor:      (.@ self l2-sub512-rmw-factor))

(.def (Ascend910BPhysics. self [NpuPhysicsBase.])
  profile-id:         'ascend-910b
  sram-pools-bytes:   +c-npu-910b-sram-pools-bytes+
  hbm-bw-gbps:        1600.0
  l2-bw-gbps:         6400.0
  l1-bw-gbps:         8000.0
  ub-bw-gbps:         6400.0
  cube-tflops:        280.0
  vec-tflops:         35.0
  aic-to-aiv-ratio:   2)

(.def (Ascend910CPhysics. self [NpuPhysicsBase.])
  profile-id:         'ascend-910c
  sram-pools-bytes:   '((ub . 262144) (l1 . 1048576) (l0a . 65536) (l0b . 65536) (l0c . 262144))
  hbm-bw-gbps:        3200.0
  l2-bw-gbps:         12800.0
  l1-bw-gbps:         16000.0
  ub-bw-gbps:         12800.0
  cube-tflops:        750.0
  vec-tflops:         80.0
  aic-to-aiv-ratio:   2)

(.def (TpuV5ePhysics. self [NpuPhysicsBase.])
  profile-id:         'tpu-v5e
  sram-pools-bytes:   '((ub . 1048576) (l1 . 2097152) (l0a . 131072) (l0b . 131072) (l0c . 262144))
  hbm-bw-gbps:        819.0
  l2-bw-gbps:         3200.0
  l1-bw-gbps:         6400.0
  ub-bw-gbps:         4800.0
  cube-tflops:        197.0
  vec-tflops:         25.0
  aic-to-aiv-ratio:   1
  l2-sub512-rmw-factor:        1.0
  ub-same-bank-penalty:        1.0
  dma-2d-strided-cliff-factor: 1.5
  ub-static-hang-cap-bytes:    1048576)

(.def (Xdna2Physics. self [NpuPhysicsBase.])
  profile-id:         'xdna2
  sram-pools-bytes:   '((ub . 65536) (l1 . 524288) (l0a . 32768) (l0b . 32768) (l0c . 65536))
  hbm-bw-gbps:        256.0
  l2-bw-gbps:         1024.0
  l1-bw-gbps:         2048.0
  ub-bw-gbps:         1536.0
  cube-tflops:        50.0
  vec-tflops:         12.0
  aic-to-aiv-ratio:   1
  l2-sub512-rmw-factor:        1.0
  ub-same-bank-penalty:        1.0
  dma-2d-strided-cliff-factor: 1.8
  ub-static-hang-cap-bytes:    65536)

(def (all-npu-physics-profiles)
  (list Ascend910BPhysics. Ascend910CPhysics. TpuV5ePhysics. Xdna2Physics.))

(def (all-target-physics-profiles)
  (list MetalAppleSiliconPhysics. CudaHopperPhysics. RocmCdnaPhysics.
        VulkanSubgroupPhysics. Ascend910BPhysics. Ascend910CPhysics.
        TpuV5ePhysics. Xdna2Physics.))

(def (resolve-target-physics profile-id (override #f))
  (let* ((psym (cond ((object? profile-id) #f)
                     ((symbol? profile-id) profile-id)
                     ((string? profile-id) (string->symbol profile-id))
                     (else (error "resolve-target-physics: profile-id must be symbol, string, or physics object" profile-id)))))
    (cond
      ((object? profile-id) profile-id)
      ((eq? psym 'metal-apple-silicon) MetalAppleSiliconPhysics.)
      ((eq? psym 'cuda-hopper)         CudaHopperPhysics.)
      ((eq? psym 'rocm-cdna)           RocmCdnaPhysics.)
      ((eq? psym 'vulkan-subgroup)     VulkanSubgroupPhysics.)
      (else (resolve-npu-physics profile-id override)))))

(def (%merge-sram-override base-pools ov)
  (if (not (npu-config-obj? ov))
    base-pools
    (map (lambda (kv)
           (let* ((p (car kv))
                  (v (npu-config-get ov (symbol->string p) p (cdr kv))))
             (cons p (if (and (fixnum? v) (fx> v 0)) v (cdr kv)))))
         base-pools)))

;; Resolve a named NPU SKU physics prototype and optionally apply L1 Dynamic
;; Config overrides via `.cc` (fail-closed on unknown profile names; Theorem 16c).
(def (resolve-npu-physics profile-id (override #f))
  (let* ((psym (cond ((object? profile-id) #f)
                     ((symbol? profile-id) profile-id)
                     ((string? profile-id) (string->symbol profile-id))
                     (else (error "resolve-npu-physics: profile-id must be symbol, string, or physics object" profile-id))))
         (base (cond
                 ((object? profile-id) profile-id)
                 ((eq? psym 'ascend-910b) Ascend910BPhysics.)
                 ((eq? psym 'ascend-910c) Ascend910CPhysics.)
                 ((eq? psym 'tpu-v5e)     TpuV5ePhysics.)
                 ((eq? psym 'xdna2)       Xdna2Physics.)
                 ((eq? psym 'npu-generic) NpuPhysicsBase.)
                 (else (error "resolve-npu-physics: unknown NPU SKU profile" profile-id)))))
    (if (not (npu-config-obj? override))
      base
      (let* ((hbm  (npu-config-get override "hbm_bw_gbps"        'hbm-bw-gbps        (.@ base hbm-bw-gbps)))
             (l2b  (npu-config-get override "l2_bw_gbps"         'l2-bw-gbps         (.@ base l2-bw-gbps)))
             (l1b  (npu-config-get override "l1_bw_gbps"         'l1-bw-gbps         (.@ base l1-bw-gbps)))
             (ubb  (npu-config-get override "ub_bw_gbps"         'ub-bw-gbps         (.@ base ub-bw-gbps)))
             (ctf  (npu-config-get override "cube_tflops"        'cube-tflops        (.@ base cube-tflops)))
             (vtf  (npu-config-get override "vec_tflops"         'vec-tflops         (.@ base vec-tflops)))
             (rat  (npu-config-get override "aic_to_aiv_ratio"   'aic-to-aiv-ratio   (.@ base aic-to-aiv-ratio)))
             (flg  (npu-config-get override "flag_sync_us"       'flag-sync-us       (.@ base flag-sync-us)))
             (xcs  (npu-config-get override "cross_core_sync_us" 'cross-core-sync-us (.@ base cross-core-sync-us)))
             (pdr  (npu-config-get override "pipe_all_drain_us"  'pipe-all-drain-us  (.@ base pipe-all-drain-us)))
             (sp0  (npu-config-get override "sram_pools_bytes"   'sram-pools-bytes   #f))
             (sp   (%merge-sram-override (.@ base sram-pools-bytes) sp0)))
        (.cc base
             sram-pools-bytes:   sp
             hbm-bw-gbps:        (if (and (real? hbm) (> hbm 0)) (exact->inexact hbm) (.@ base hbm-bw-gbps))
             l2-bw-gbps:         (if (and (real? l2b) (> l2b 0)) (exact->inexact l2b) (.@ base l2-bw-gbps))
             l1-bw-gbps:         (if (and (real? l1b) (> l1b 0)) (exact->inexact l1b) (.@ base l1-bw-gbps))
             ub-bw-gbps:         (if (and (real? ubb) (> ubb 0)) (exact->inexact ubb) (.@ base ub-bw-gbps))
             cube-tflops:        (if (and (real? ctf) (> ctf 0)) (exact->inexact ctf) (.@ base cube-tflops))
             vec-tflops:         (if (and (real? vtf) (> vtf 0)) (exact->inexact vtf) (.@ base vec-tflops))
             aic-to-aiv-ratio:   (if (and (fixnum? rat) (fx>= rat 1)) rat (.@ base aic-to-aiv-ratio))
             flag-sync-us:       (if (and (real? flg) (>= flg 0)) (exact->inexact flg) (.@ base flag-sync-us))
             cross-core-sync-us: (if (and (real? xcs) (>= xcs 0)) (exact->inexact xcs) (.@ base cross-core-sync-us))
             pipe-all-drain-us:  (if (and (real? pdr) (>= pdr 0)) (exact->inexact pdr) (.@ base pipe-all-drain-us)))))))

(def (npu-physics-profile->hash phys)
  (let ((sp-ht (make-hash-table)))
    (for-each (lambda (kv) (hash-put! sp-ht (symbol->string (car kv)) (cdr kv)))
              (.@ phys sram-pools-bytes))
    (hash ("profile_id"         (symbol->string (.@ phys profile-id)))
          ("sram_pools_bytes"   sp-ht)
          ("hbm_bw_gbps"        (.@ phys hbm-bw-gbps))
          ("l2_bw_gbps"         (.@ phys l2-bw-gbps))
          ("l1_bw_gbps"         (.@ phys l1-bw-gbps))
          ("ub_bw_gbps"         (.@ phys ub-bw-gbps))
          ("cube_tflops"        (.@ phys cube-tflops))
          ("vec_tflops"         (.@ phys vec-tflops))
          ("aic_to_aiv_ratio"   (.@ phys aic-to-aiv-ratio))
          ("flag_sync_us"       (.@ phys flag-sync-us))
          ("cross_core_sync_us" (.@ phys cross-core-sync-us))
          ("pipe_all_drain_us"  (.@ phys pipe-all-drain-us))
          ("l2_write_line_bytes"         (.@ phys l2-write-line-bytes))
          ("l2_sub512_rmw_factor"        (.@ phys l2-sub512-rmw-factor))
          ("ub_bank_groups"              (.@ phys ub-bank-groups))
          ("ub_same_bank_penalty"        (.@ phys ub-same-bank-penalty))
          ("dma_2d_strided_cliff_factor" (.@ phys dma-2d-strided-cliff-factor))
          ("ub_static_hang_cap_bytes"    (.@ phys ub-static-hang-cap-bytes))
          ("bare_cce_launch_floor_us"    (.@ phys bare-cce-launch-floor-us))
          ("tpipe_launch_floor_us"       (.@ phys tpipe-launch-floor-us)))))

(for-each force-object
          (list TargetPhysicsBase. SimtPhysicsBase.
                MetalAppleSiliconPhysics. CudaHopperPhysics.
                RocmCdnaPhysics. VulkanSubgroupPhysics.
                NpuPhysicsBase. Ascend910BPhysics. Ascend910CPhysics.
                TpuV5ePhysics. Xdna2Physics.))
