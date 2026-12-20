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

(import (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :clan/poo/object .def .@ .cc .has? object? force-object)
        :tao3k/kontinuum/compiler/abi/c/npu-audit)

(export
  NpuPhysicsBase.
  Ascend910BPhysics.
  Ascend910CPhysics.
  TpuV5ePhysics.
  Xdna2Physics.
  all-npu-physics-profiles
  resolve-npu-physics
  npu-physics-profile->hash)

(declare (block) (standard-bindings) (extended-bindings))

(.def (NpuPhysicsBase. self [])
  profile-id:         'npu-generic
  sram-pools-bytes:   +c-npu-910b-sram-pools-bytes+
  hbm-bw-gbps:        1600.0
  l1-bw-gbps:         8000.0
  ub-bw-gbps:         6400.0
  cube-tflops:        280.0
  vec-tflops:         35.0
  aic-to-aiv-ratio:   2
  flag-sync-us:       0.004
  cross-core-sync-us: 0.08
  pipe-all-drain-us:  0.45)

(.def (Ascend910BPhysics. self [NpuPhysicsBase.])
  profile-id:         'ascend-910b
  sram-pools-bytes:   +c-npu-910b-sram-pools-bytes+
  hbm-bw-gbps:        1600.0
  l1-bw-gbps:         8000.0
  ub-bw-gbps:         6400.0
  cube-tflops:        280.0
  vec-tflops:         35.0
  aic-to-aiv-ratio:   2)

(.def (Ascend910CPhysics. self [NpuPhysicsBase.])
  profile-id:         'ascend-910c
  sram-pools-bytes:   '((ub . 262144) (l1 . 1048576) (l0a . 65536) (l0b . 65536) (l0c . 262144))
  hbm-bw-gbps:        3200.0
  l1-bw-gbps:         16000.0
  ub-bw-gbps:         12800.0
  cube-tflops:        750.0
  vec-tflops:         80.0
  aic-to-aiv-ratio:   2)

(.def (TpuV5ePhysics. self [NpuPhysicsBase.])
  profile-id:         'tpu-v5e
  sram-pools-bytes:   '((ub . 1048576) (l1 . 2097152) (l0a . 131072) (l0b . 131072) (l0c . 262144))
  hbm-bw-gbps:        819.0
  l1-bw-gbps:         6400.0
  ub-bw-gbps:         4800.0
  cube-tflops:        197.0
  vec-tflops:         25.0
  aic-to-aiv-ratio:   1)

(.def (Xdna2Physics. self [NpuPhysicsBase.])
  profile-id:         'xdna2
  sram-pools-bytes:   '((ub . 65536) (l1 . 524288) (l0a . 32768) (l0b . 32768) (l0c . 65536))
  hbm-bw-gbps:        256.0
  l1-bw-gbps:         2048.0
  ub-bw-gbps:         1536.0
  cube-tflops:        50.0
  vec-tflops:         12.0
  aic-to-aiv-ratio:   1)

(def (all-npu-physics-profiles)
  (list Ascend910BPhysics. Ascend910CPhysics. TpuV5ePhysics. Xdna2Physics.))

(def (%phys-obj? v) => :boolean
  (or (hash-table? v) (WAList? v) (and (list? v) (or (null? v) (pair? (car v))))))

(def %phys-miss (gensym 'phys-miss))

(def (%phys-get tbl (kstr : :string) (ksym : :symbol) default)
  (cond
    ((WAList? tbl)
     (let* ((al (json->alist tbl)) (p1 (assoc kstr al)))
       (if p1 (cdr p1) (let ((p2 (assq ksym al))) (if p2 (cdr p2) default)))))
    ((hash-table? tbl)
     (let ((v1 (hash-ref tbl kstr %phys-miss)))
       (if (not (eq? v1 %phys-miss)) v1 (hash-ref tbl ksym default))))
    ((list? tbl)
     (let ((p1 (assoc kstr tbl)))
       (if p1 (cdr p1) (let ((p2 (assq ksym tbl))) (if p2 (cdr p2) default)))))
    (else default)))

(def (%merge-sram-override base-pools ov)
  (if (not (%phys-obj? ov))
    base-pools
    (map (lambda (kv)
           (let* ((p (car kv))
                  (v (%phys-get ov (symbol->string p) p (cdr kv))))
             (cons p (if (and (fixnum? v) (fx> v 0)) v (cdr kv)))))
         base-pools)))

;; Resolve a named NPU SKU physics prototype and optionally apply L1 Dynamic
;; Config overrides via `.cc` (fail-closed on unknown profile names).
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
    (if (not (%phys-obj? override))
      base
      (let* ((hbm  (%phys-get override "hbm_bw_gbps"        'hbm-bw-gbps        (.@ base hbm-bw-gbps)))
             (l1b  (%phys-get override "l1_bw_gbps"         'l1-bw-gbps         (.@ base l1-bw-gbps)))
             (ubb  (%phys-get override "ub_bw_gbps"         'ub-bw-gbps         (.@ base ub-bw-gbps)))
             (ctf  (%phys-get override "cube_tflops"        'cube-tflops        (.@ base cube-tflops)))
             (vtf  (%phys-get override "vec_tflops"         'vec-tflops         (.@ base vec-tflops)))
             (rat  (%phys-get override "aic_to_aiv_ratio"   'aic-to-aiv-ratio   (.@ base aic-to-aiv-ratio)))
             (flg  (%phys-get override "flag_sync_us"       'flag-sync-us       (.@ base flag-sync-us)))
             (xcs  (%phys-get override "cross_core_sync_us" 'cross-core-sync-us (.@ base cross-core-sync-us)))
             (pdr  (%phys-get override "pipe_all_drain_us"  'pipe-all-drain-us  (.@ base pipe-all-drain-us)))
             (sp0  (%phys-get override "sram_pools_bytes"   'sram-pools-bytes   #f))
             (sp   (%merge-sram-override (.@ base sram-pools-bytes) sp0)))
        (.cc base
             sram-pools-bytes:   sp
             hbm-bw-gbps:        (if (and (real? hbm) (> hbm 0)) (exact->inexact hbm) (.@ base hbm-bw-gbps))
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
          ("l1_bw_gbps"         (.@ phys l1-bw-gbps))
          ("ub_bw_gbps"         (.@ phys ub-bw-gbps))
          ("cube_tflops"        (.@ phys cube-tflops))
          ("vec_tflops"         (.@ phys vec-tflops))
          ("aic_to_aiv_ratio"   (.@ phys aic-to-aiv-ratio))
          ("flag_sync_us"       (.@ phys flag-sync-us))
          ("cross_core_sync_us" (.@ phys cross-core-sync-us))
          ("pipe_all_drain_us"  (.@ phys pipe-all-drain-us)))))

(for-each force-object
          (list NpuPhysicsBase. Ascend910BPhysics. Ascend910CPhysics. TpuV5ePhysics. Xdna2Physics.))
