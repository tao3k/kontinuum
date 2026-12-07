;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Platform POO Tile-IR Lowering Backends
;;; (`kernel/tile-pipeline/portable-tile-lowering.ss`, ADR-0158 Anti-C-Escape Rule 3).
;;;
;;; SOLE authorized home for GPU vendor syntax mappings across:
;;;   - Apple Metal 3 MSL      (`MetalTileLowering.`)
;;;   - NVIDIA CUDA C++        (`CudaTileLowering.`)
;;;   - AMD ROCm / HIP         (`RocmTileLowering.`, `.+` child of CUDA!)
;;;   - Huawei Ascend CANN/C   (`AscendTileLowering.`)
;;;   - Vulkan Compute / GLSL  (`VulkanTileLowering.`)
;;;
;;; Portable Quant-Tile modules (e.g. `graph-ast/batch-mv-wide.ss`) import ONLY
;;; these abstract POO lowering combinators — ZERO raw vendor tokens permitted
;;; in portable tile IR (mechanically enforced by `dev/check-actuator-boundary.ss`!).

(import (only-in :clan/poo/object .def .@ .call))

(export
  TileLoweringBase.
  MetalTileLowering.
  CudaTileLowering.
  RocmTileLowering.
  AscendTileLowering.
  VulkanTileLowering.
  resolve-tile-lowering
  all-tile-lowerings)

;; Abstract vendor-neutral GPU tile lowering protocol.
(.def (TileLoweringBase. self)
  backend-id:   "abstract"
  warp-size:    32
  warp-shift:   5
  warp-mask:    31
  .gptr-ro:     (lambda (elem) `(global-const ,elem *))
  .gptr-rw:     (lambda (elem) `(global-mut ,elem *))
  .priv-ptr:    (lambda (elem) `(private ,elem *))
  .buf-arg:     (lambda (ptr-ty name slot) (list ptr-ty name `(slot ,slot)))
  .const-arg:   (lambda (ty name slot) (list `(const ,ty &) name `(slot ,slot)))
  .ld-ro:       (lambda (elem ptr) `(deref-cast ,(.call self .gptr-ro elem) ,ptr))
  .ld-f16:      (lambda (ptr) `(call float ,(.call self .ld-ro 'half ptr)))
  .cast-ro:     (lambda (elem ptr) `(cast ,(.call self .gptr-ro elem) ,ptr))
  .local-arr:   (lambda (ty name len) `(local-array ,ty ,name ,len))
  .local-sync:  (lambda () '(local-barrier))
  .warp-sum:    (lambda (expr) `(call warp_sum ,expr))
  .warp-max:    (lambda (expr) `(call warp_max ,expr))
  .warp-min:    (lambda (expr) `(call warp_min ,expr))
  .u16-as-f16:  (lambda (u16-expr) `(call float (call-t as_type (half) ,u16-expr)))
  .dot:         (lambda (a b) `(call dot ,a ,b))
  .gid-1d:      (lambda () 'tgid)
  .gid-x:       (lambda () '(field tgid x))
  .gid-y:       (lambda () '(field tgid y))
  .inline-fn:   (lambda (ret name params body) `(inline-fn ,ret ,name ,params ,@body))
  .kernel-1d:   (lambda (name args body) `(kernel ,name ,args ,@body))
  .kernel-2d:   (lambda (name args body) `(kernel ,name ,args ,@body)))

;; 1. Apple Silicon Metal 3 MSL Lowering (emits canonical `compiler/abi/c-ast` nodes).
(.def (MetalTileLowering. self [TileLoweringBase.])
  backend-id:   "metal"
  warp-size:    32
  warp-shift:   5
  warp-mask:    31
  .gptr-ro:     (lambda (elem) `(device const ,elem *))
  .gptr-rw:     (lambda (elem) `(device ,elem *))
  .priv-ptr:    (lambda (elem) `(thread ,elem *))
  .buf-arg:     (lambda (ptr-ty name slot) `(,ptr-ty ,name (buffer ,slot)))
  .const-arg:   (lambda (ty name slot) `((constant ,ty &) ,name (buffer ,slot)))
  .local-arr:   (lambda (ty name len) `(tg-array ,ty ,name ,len))
  .local-sync:  (lambda () '(tg-barrier))
  .warp-sum:    (lambda (expr) `(call simd_sum ,expr))
  .warp-max:    (lambda (expr) `(call simd_max ,expr))
  .warp-min:    (lambda (expr) `(call simd_min ,expr))
  .u16-as-f16:  (lambda (u16-expr) `(call float (call-t as_type (half) ,u16-expr)))
  .kernel-1d:
   (lambda (name args body)
     `(kernel ,name
        (,@args
         (uint tgid threadgroup_position_in_grid)
         (uint sg simdgroup_index_in_threadgroup)
         (uint lane thread_index_in_simdgroup))
        ,@body))
  .kernel-2d:
   (lambda (name args body)
     `(kernel ,name
        (,@args
         (uint2 tgid threadgroup_position_in_grid)
         (uint sg simdgroup_index_in_threadgroup)
         (uint lane thread_index_in_simdgroup))
        ,@body)))

;; 2. NVIDIA CUDA C++ Lowering (32-lane warp shuffle + __shared__ + __syncthreads).
(.def (CudaTileLowering. self [TileLoweringBase.])
  backend-id:   "cuda"
  warp-size:    32
  warp-shift:   5
  warp-mask:    31
  .gptr-ro:     (lambda (elem) `(const ,elem *))
  .gptr-rw:     (lambda (elem) `(,elem *))
  .priv-ptr:    (lambda (elem) `(,elem *))
  .buf-arg:     (lambda (ptr-ty name _slot) `(,ptr-ty ,name))
  .const-arg:   (lambda (ty name _slot) `(,ty ,name))
  .ld-f16:      (lambda (ptr) `(call __half2float (deref-cast (const __half *) ,ptr)))
  .local-arr:   (lambda (ty name len) `(cuda-shared-array ,ty ,name ,len))
  .local-sync:  (lambda () '(call-stmt __syncthreads))
  .warp-sum:    (lambda (expr) `(call kont_cuda_warp_sum ,expr))
  .warp-max:    (lambda (expr) `(call kont_cuda_warp_max ,expr))
  .warp-min:    (lambda (expr) `(call kont_cuda_warp_min ,expr))
  .u16-as-f16:  (lambda (u16-expr) `(call __half2float (call __ushort_as_half ,u16-expr)))
  .dot:         (lambda (a b) `(call kont_cuda_dot ,a ,b))
  .gid-1d:      (lambda () '(field blockIdx x))
  .gid-x:       (lambda () '(field blockIdx x))
  .gid-y:       (lambda () '(field blockIdx y))
  .kernel-1d:
   (lambda (name args body)
     `(cuda-global-kernel ,name ,args
        (decl uint tgid (field blockIdx x))
        (decl uint sg   (shr (field threadIdx x) (int ,(.@ self warp-shift))))
        (decl uint lane (bit-and (field threadIdx x) (u ,(.@ self warp-mask))))
        ,@body))
  .kernel-2d:
   (lambda (name args body)
     `(cuda-global-kernel ,name ,args
        (decl uint sg   (shr (field threadIdx x) (int ,(.@ self warp-shift))))
        (decl uint lane (bit-and (field threadIdx x) (u ,(.@ self warp-mask))))
        ,@body)))

;; 3. AMD ROCm / HIP Lowering (incremental delta over CUDA: 64-lane wavefront!).
(.def (RocmTileLowering. @ [CudaTileLowering.])
  backend-id:   "rocm"
  warp-size:    64
  warp-shift:   6
  warp-mask:    63
  .warp-sum:    (lambda (expr) `(call kont_hip_wave_sum ,expr))
  .warp-max:    (lambda (expr) `(call kont_hip_wave_max ,expr))
  .warp-min:    (lambda (expr) `(call kont_hip_wave_min ,expr)))

;; 4. Huawei Ascend CANN / AscendC Lowering (GM + UB + PipeBarrier + Vector reduce).
(.def (AscendTileLowering. self [TileLoweringBase.])
  backend-id:   "ascend"
  warp-size:    32
  warp-shift:   5
  warp-mask:    31
  .gptr-ro:     (lambda (elem) `(__gm__ const ,elem *))
  .gptr-rw:     (lambda (elem) `(__gm__ ,elem *))
  .priv-ptr:    (lambda (elem) `(,elem *))
  .buf-arg:     (lambda (ptr-ty name _slot) `(,ptr-ty ,name))
  .const-arg:   (lambda (ty name _slot) `(,ty ,name))
  .local-arr:   (lambda (ty name len) `(ascend-ub-array ,ty ,name ,len))
  .local-sync:  (lambda () '(call-stmt kont_ascend_pipe_barrier))
  .warp-sum:    (lambda (expr) `(call kont_ascend_vec_sum ,expr))
  .warp-max:    (lambda (expr) `(call kont_ascend_vec_max ,expr))
  .warp-min:    (lambda (expr) `(call kont_ascend_vec_min ,expr))
  .u16-as-f16:  (lambda (u16-expr) `(call kont_ascend_u16_to_f32 ,u16-expr))
  .gid-1d:      (lambda () '(call GetBlockIdx))
  .gid-x:       (lambda () '(call GetBlockIdxX))
  .gid-y:       (lambda () '(call GetBlockIdxY))
  .kernel-1d:
   (lambda (name args body)
     `(ascend-aicore-kernel ,name ,args
        (decl uint tgid (call GetBlockIdx))
        (decl uint sg   (call kont_ascend_subblock_id))
        (decl uint lane (call kont_ascend_lane_id))
        ,@body))
  .kernel-2d:
   (lambda (name args body)
     `(ascend-aicore-kernel ,name ,args
        (decl uint sg   (call kont_ascend_subblock_id))
        (decl uint lane (call kont_ascend_lane_id))
        ,@body)))

;; 5. Vulkan Compute / SPIR-V Lowering (subgroupAdd + shared + barrier).
(.def (VulkanTileLowering. self [TileLoweringBase.])
  backend-id:   "vulkan"
  warp-size:    32
  warp-shift:   5
  warp-mask:    31
  .gptr-ro:     (lambda (elem) `(vk-ssbo-ro ,elem *))
  .gptr-rw:     (lambda (elem) `(vk-ssbo-rw ,elem *))
  .priv-ptr:    (lambda (elem) `(,elem *))
  .buf-arg:     (lambda (ptr-ty name slot) `(,ptr-ty ,name (binding ,slot)))
  .const-arg:   (lambda (ty name slot) `((vk-push ,ty) ,name (offset ,(* slot 4))))
  .local-arr:   (lambda (ty name len) `(vk-shared-array ,ty ,name ,len))
  .local-sync:  (lambda () '(call-stmt barrier))
  .warp-sum:    (lambda (expr) `(call subgroupAdd ,expr))
  .warp-max:    (lambda (expr) `(call subgroupMax ,expr))
  .warp-min:    (lambda (expr) `(call subgroupMin ,expr))
  .u16-as-f16:  (lambda (u16-expr) `(call unpackHalf2x16_lo ,u16-expr))
  .gid-1d:      (lambda () '(field gl_WorkGroupID x))
  .gid-x:       (lambda () '(field gl_WorkGroupID x))
  .gid-y:       (lambda () '(field gl_WorkGroupID y))
  .kernel-1d:
   (lambda (name args body)
     `(vk-compute-kernel ,name ,args
        (decl uint tgid (field gl_WorkGroupID x))
        (decl uint sg   gl_SubgroupID)
        (decl uint lane gl_SubgroupInvocationID)
        ,@body))
  .kernel-2d:
   (lambda (name args body)
     `(vk-compute-kernel ,name ,args
        (decl uint sg   gl_SubgroupID)
        (decl uint lane gl_SubgroupInvocationID)
        ,@body)))

(def (all-tile-lowerings)
  (list MetalTileLowering.
        CudaTileLowering.
        RocmTileLowering.
        AscendTileLowering.
        VulkanTileLowering.))

(def (resolve-tile-lowering backend-id)
  (cond
    ((string=? backend-id "metal")  MetalTileLowering.)
    ((string=? backend-id "cuda")   CudaTileLowering.)
    ((string=? backend-id "rocm")   RocmTileLowering.)
    ((string=? backend-id "ascend") AscendTileLowering.)
    ((string=? backend-id "vulkan") VulkanTileLowering.)
    (else (error "resolve-tile-lowering: unsupported GPU backend" backend-id))))
