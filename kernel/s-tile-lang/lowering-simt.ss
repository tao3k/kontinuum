;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang SIMT Backend Lowerings (`kernel/s-tile-lang/lowering-simt.ss`,
;;; split from `lowering.ss`):
;;;   - Apple Metal 3 MSL      (`MetalTileLowering.`)
;;;   - NVIDIA CUDA C++        (`CudaTileLowering.`)
;;;   - AMD ROCm / HIP         (`RocmTileLowering.`)
;;;   - Huawei Ascend SIMT     (`AscendTileLowering.`)
;;;   - Vulkan Compute / GLSL  (`VulkanTileLowering.`)

(import (only-in :clan/poo/object .def .@ .call)
        "./lowering-base.ss")

(export
  MetalTileLowering.
  CudaTileLowering.
  RocmTileLowering.
  AscendTileLowering.
  VulkanTileLowering.)

;; 1. Apple Silicon Metal 3 MSL Lowering (emits canonical `compiler/abi/c-ast` nodes).
(.def (MetalTileLowering. self [SimtTileLoweringBase.])
  backend-id:             "metal"
  backend-sym:            'metal
  has-vendor-dense-blas?: #t
  .gptr-ro:     (lambda (elem) `(device const ,elem *))
  .gptr-rw:     (lambda (elem) `(device ,elem *))
  .gptr-coherent-rw: (lambda (elem) `(|coherent(device)| device ,elem *))
  .atomic-u32-ptr: (lambda () '(device atomic_uint *))
  .atomic-add-u32: (lambda (ptr val) `(call atomic_fetch_add_explicit ,ptr ,val memory_order_relaxed))
  .atomic-max-u32: (lambda (ptr val) `(call atomic_fetch_max_explicit ,ptr ,val memory_order_relaxed))
  .atomic-load-u32:(lambda (ptr) `(call atomic_load_explicit ,ptr memory_order_relaxed))
  .atomic-store-u32:(lambda (ptr val) `(call-stmt atomic_store_explicit ,ptr ,val memory_order_relaxed))
  .device-fence:   (lambda () '(call-stmt atomic_thread_fence mem_flags::mem_device memory_order_seq_cst thread_scope_device))
  .lptr-ro:     (lambda (elem) `(threadgroup const ,elem *))
  .lptr-rw:     (lambda (elem) `(threadgroup ,elem *))
  .priv-ptr:    (lambda (elem) `(thread ,elem *))
  .buf-arg:     (lambda (ptr-ty name slot)
                  (%check-lowering-slot! "MetalTileLowering.buf-arg" slot)
                  `(,ptr-ty ,name (buffer ,slot)))
  .const-arg:   (lambda (ty name slot)
                  (%check-lowering-slot! "MetalTileLowering.const-arg" slot)
                  `((constant ,ty &) ,name (buffer ,slot)))
  .local-arr:   (lambda (ty name len)
                  (%check-lowering-len! "MetalTileLowering.local-arr" len)
                  `(tg-array ,ty ,name ,len))
  .local-sync:  (lambda () '(tg-barrier))
  .warp-sum:    (lambda (expr) `(call simd_sum ,expr))
  .warp-max:    (lambda (expr) `(call simd_max ,expr))
  .warp-min:    (lambda (expr) `(call simd_min ,expr))
  .warp-xor:    (lambda (expr mask) `(call simd_shuffle_xor ,expr ,mask))
  .u16-as-f16:  (lambda (u16-expr) `(call float (call-t as_type (half) ,u16-expr)))
  .u16-as-f16r: (lambda (u16-expr) `(call-t as_type (half) ,u16-expr))
  .u32-as-f16x2:(lambda (u32-expr) `(call-t as_type (half2) ,u32-expr))
  .mma-acc-decl:(lambda (name) `(decl simdgroup_float8x8 ,name (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0))))
  .mma-acc-h-decl:(lambda (name) `(decl simdgroup_half8x8 ,name (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0))))
  .mma-frag-decl:(lambda (name) `(decl simdgroup_half8x8 ,name))
  .mma-load:    (lambda (frag ptr stride col row trans?)
                  (%check-lowering-stride! "MetalTileLowering.mma-load" stride)
                  `(call-stmt simdgroup_load ,frag ,ptr (int ,stride) (call ulong2 ,col ,row) ,(if trans? 'true 'false)))
  .mma-acc:     (lambda (dst a b) `(call-stmt simdgroup_multiply_accumulate ,dst ,a ,b ,dst))
  .mma-store:   (lambda (acc ptr stride col row)
                  (%check-lowering-stride! "MetalTileLowering.mma-store" stride)
                  `(call-stmt simdgroup_store ,acc ,ptr (int ,stride) (call ulong2 ,col ,row) false))
  .kernel-1d:
   (lambda (name args body)
     `(kernel ,name
        (,@args
         (uint tgid threadgroup_position_in_grid)
         (uint sg simdgroup_index_in_threadgroup)
         (uint lane thread_index_in_simdgroup))
        ,@body))
  .kernel-1d-tid:
   (lambda (name args body)
     `(kernel ,name
        (,@args
         (uint tgid threadgroup_position_in_grid)
         (uint tid thread_index_in_threadgroup)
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
        ,@body))
  .kernel-2d-tid:
   (lambda (name args body)
     `(kernel ,name
        (,@args
         (uint2 tgid threadgroup_position_in_grid)
         (uint tid thread_index_in_threadgroup)
         (uint sg simdgroup_index_in_threadgroup)
         (uint lane thread_index_in_simdgroup))
        ,@body))
  .tile-dma-copy:
    (lambda (_dst-desc _src-desc dst-ptr src-ptr byte-len)
      (unless (and (fixnum? byte-len) (fx> byte-len 0))
        (error "MetalTileLowering.tile-dma-copy: byte-len must be positive" byte-len))
      `(call-stmt simdgroup_async_copy ,dst-ptr ,src-ptr (u ,byte-len)))
  .tile-vec-reduce:
    (lambda (op dst-spec src-spec count)
      (unless (and (symbol? op) (fixnum? count) (fx> count 0))
        (error "MetalTileLowering.tile-vec-reduce: invalid op or count" op count))
      (let ((red (case op ((sum) 'simd_sum) ((max) 'simd_max) ((min) 'simd_min) (else 'simd_sum))))
        `(set! (ref ,(%unwrap-tile-ptr dst-spec) (u 0))
               (call ,red (ref ,(%unwrap-tile-ptr src-spec) (u 0)))))))

;; 2. NVIDIA CUDA C++ Lowering (32-lane warp shuffle + __shared__ + __syncthreads).
(.def (CudaTileLowering. self [SimtTileLoweringBase.])
  backend-id:             "cuda"
  backend-sym:            'cuda
  has-vendor-dense-blas?: #t
  .gptr-ro:     (lambda (elem) `(const ,elem *))
  .gptr-rw:     (lambda (elem) `(,elem *))
  .gptr-coherent-rw: (lambda (elem) `(volatile ,elem *))
  .atomic-u32-ptr: (lambda () '(uint *))
  .atomic-add-u32: (lambda (ptr val) `(call atomicAdd ,ptr ,val))
  .atomic-max-u32: (lambda (ptr val) `(call atomicMax ,ptr ,val))
  .atomic-load-u32:(lambda (ptr) `(call atomicAdd ,ptr (u 0)))
  .atomic-store-u32:(lambda (ptr val) `(call-stmt atomicExch ,ptr ,val))
  .device-fence:   (lambda () '(call-stmt __threadfence))
  .lptr-ro:     (lambda (elem) `(const ,elem *))
  .lptr-rw:     (lambda (elem) `(,elem *))
  .priv-ptr:    (lambda (elem) `(,elem *))
  .buf-arg:     (lambda (ptr-ty name slot)
                  (%check-lowering-slot! "CudaTileLowering.buf-arg" slot)
                  `(,ptr-ty ,name))
  .const-arg:   (lambda (ty name slot)
                  (%check-lowering-slot! "CudaTileLowering.const-arg" slot)
                  `(,ty ,name))
  .ld-f16:      (lambda (ptr) `(call __half2float (deref-cast (const __half *) ,ptr)))
  .ld-f16-raw:  (lambda (ptr) `(deref-cast (const __half *) ,ptr))
  .f32x4->f16x4:(lambda (expr) `(call kont_cuda_f32x4_to_f16x4 ,expr))
  .f32x2->f16x2:(lambda (expr) `(call kont_cuda_f32x2_to_f16x2 ,expr))
  .f16x4->f32x4:(lambda (expr) `(call kont_cuda_f16x4_to_f32x4 ,expr))
  .f16->f32:    (lambda (expr) `(call __half2float ,expr))
  .f16-lit:     (lambda (v) `(call __float2half (f ,v)))
  .mma-acc-decl:(lambda (name) `(decl kont_cuda_wmma_f32_8x8 ,name (call kont_cuda_wmma_zero_8x8)))
  .mma-acc-h-decl:(lambda (name) `(decl kont_cuda_wmma_f16_8x8 ,name (call kont_cuda_wmma_zero_h_8x8)))
  .mma-frag-decl:(lambda (name) `(decl kont_cuda_wmma_f16_8x8 ,name))
  .mma-load:    (lambda (frag ptr stride col row trans?)
                  (%check-lowering-stride! "CudaTileLowering.mma-load" stride)
                  `(call-stmt kont_cuda_wmma_load_8x8 ,frag ,ptr (int ,stride) ,col ,row ,(if trans? 'true 'false)))
  .mma-acc:     (lambda (dst a b) `(call-stmt kont_cuda_wmma_acc_8x8 ,dst ,a ,b ,dst))
  .mma-store:   (lambda (acc ptr stride col row)
                  (%check-lowering-stride! "CudaTileLowering.mma-store" stride)
                  `(call-stmt kont_cuda_wmma_store_8x8 ,acc ,ptr (int ,stride) ,col ,row))
  .local-arr:   (lambda (ty name len)
                  (%check-lowering-len! "CudaTileLowering.local-arr" len)
                  `(cuda-shared-array ,ty ,name ,len))
  .local-sync:  (lambda () '(call-stmt __syncthreads))
  .warp-sum:    (lambda (expr) `(call kont_cuda_warp_sum ,expr))
  .warp-max:    (lambda (expr) `(call kont_cuda_warp_max ,expr))
  .warp-min:    (lambda (expr) `(call kont_cuda_warp_min ,expr))
  .warp-xor:    (lambda (expr mask) `(call kont_cuda_warp_xor ,expr ,mask))
  .u16-as-f16:  (lambda (u16-expr) `(call __half2float (call __ushort_as_half ,u16-expr)))
  .u16-as-f16r: (lambda (u16-expr) `(call __ushort_as_half ,u16-expr))
  .u32-as-f16x2:(lambda (u32-expr) `(call __halves2half2 (call __ushort_as_half (bit-and ,u32-expr (u 65535))) (call __ushort_as_half (shr ,u32-expr (u 16)))))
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
  .kernel-1d-tid:
   (lambda (name args body)
     `(cuda-global-kernel ,name ,args
        (decl uint tgid (field blockIdx x))
        (decl uint tid  (field threadIdx x))
        (decl uint sg   (shr tid (int ,(.@ self warp-shift))))
        (decl uint lane (bit-and tid (u ,(.@ self warp-mask))))
        ,@body))
  .kernel-2d:
   (lambda (name args body)
     `(cuda-global-kernel ,name ,args
        (decl uint sg   (shr (field threadIdx x) (int ,(.@ self warp-shift))))
        (decl uint lane (bit-and (field threadIdx x) (u ,(.@ self warp-mask))))
        ,@body))
  .kernel-2d-tid:
   (lambda (name args body)
     `(cuda-global-kernel ,name ,args
        (decl uint tid  (field threadIdx x))
        (decl uint sg   (shr tid (int ,(.@ self warp-shift))))
        (decl uint lane (bit-and tid (u ,(.@ self warp-mask))))
        ,@body))
  .tile-dma-copy:
    (lambda (_dst-desc _src-desc dst-ptr src-ptr byte-len)
      (unless (and (fixnum? byte-len) (fx> byte-len 0))
        (error "CudaTileLowering.tile-dma-copy: byte-len must be positive" byte-len))
      `(call-stmt cp_async_bulk ,dst-ptr ,src-ptr (u ,byte-len)))
  .tile-vec-reduce:
    (lambda (op dst-spec src-spec count)
      (unless (and (symbol? op) (fixnum? count) (fx> count 0))
        (error "CudaTileLowering.tile-vec-reduce: invalid op or count" op count))
      (let* ((sptr (%unwrap-tile-ptr src-spec))
             (red (case op
                    ((sum) (.call self .warp-sum `(ref ,sptr (u 0))))
                    ((max) (.call self .warp-max `(ref ,sptr (u 0))))
                    ((min) (.call self .warp-min `(ref ,sptr (u 0))))
                    (else  (.call self .warp-sum `(ref ,sptr (u 0)))))))
        `(set! (ref ,(%unwrap-tile-ptr dst-spec) (u 0)) ,red))))

;; 3. AMD ROCm / HIP Lowering (incremental delta over CUDA: 64-lane wavefront!).
(.def (RocmTileLowering. @ [CudaTileLowering.])
  backend-id:             "rocm"
  backend-sym:            'rocm
  has-vendor-dense-blas?: #t
  warp-size:    64
  warp-shift:   6
  warp-mask:    63
  .warp-sum:    (lambda (expr) `(call kont_hip_wave_sum ,expr))
  .warp-max:    (lambda (expr) `(call kont_hip_wave_max ,expr))
  .warp-min:    (lambda (expr) `(call kont_hip_wave_min ,expr))
  .warp-xor:    (lambda (expr mask) `(call kont_hip_wave_xor ,expr ,mask)))

;; 4. Huawei Ascend CANN / AscendC Compatibility SIMT Lowering (GM + UB + PipeBarrier).
(.def (AscendTileLowering. self [SimtTileLoweringBase.])
  backend-id:             "ascend"
  backend-sym:            'ascend
  has-vendor-dense-blas?: #t
  .gptr-ro:     (lambda (elem) `(__gm__ const ,elem *))
  .gptr-rw:     (lambda (elem) `(__gm__ ,elem *))
  .gptr-coherent-rw: (lambda (elem) `(__gm__ ,elem *))
  .atomic-u32-ptr: (lambda () '(__gm__ uint *))
  .atomic-add-u32: (lambda (ptr val) `(call kont_ascend_atomic_add ,ptr ,val))
  .atomic-max-u32: (lambda (ptr val) `(call kont_ascend_atomic_max ,ptr ,val))
  .atomic-load-u32:(lambda (ptr) `(call kont_ascend_atomic_load ,ptr))
  .atomic-store-u32:(lambda (ptr val) `(call-stmt kont_ascend_atomic_store ,ptr ,val))
  .device-fence:   (lambda () '(call-stmt pipe_barrier PIPE_ALL))
  .lptr-ro:     (lambda (elem) `(__ubuf__ const ,elem *))
  .lptr-rw:     (lambda (elem) `(__ubuf__ ,elem *))
  .priv-ptr:    (lambda (elem) `(,elem *))
  .buf-arg:     (lambda (ptr-ty name slot)
                  (%check-lowering-slot! "AscendTileLowering.buf-arg" slot)
                  `(,ptr-ty ,name))
  .const-arg:   (lambda (ty name slot)
                  (%check-lowering-slot! "AscendTileLowering.const-arg" slot)
                  `(,ty ,name))
  .f32x4->f16x4:(lambda (expr) `(call kont_ascend_f32x4_to_f16x4 ,expr))
  .f32x2->f16x2:(lambda (expr) `(call kont_ascend_f32x2_to_f16x2 ,expr))
  .f16x4->f32x4:(lambda (expr) `(call kont_ascend_f16x4_to_f32x4 ,expr))
  .f16->f32:    (lambda (expr) `(call kont_ascend_f16_to_f32 ,expr))
  .f16-lit:     (lambda (v) `(call kont_ascend_f32_to_f16 (f ,v)))
  .mma-acc-decl:(lambda (name) `(decl kont_ascend_cube_f32_8x8 ,name (call kont_ascend_cube_zero_8x8)))
  .mma-acc-h-decl:(lambda (name) `(decl kont_ascend_cube_f16_8x8 ,name (call kont_ascend_cube_zero_h_8x8)))
  .mma-frag-decl:(lambda (name) `(decl kont_ascend_cube_f16_8x8 ,name))
  .mma-load:    (lambda (frag ptr stride col row trans?)
                  (%check-lowering-stride! "AscendTileLowering.mma-load" stride)
                  `(call-stmt kont_ascend_cube_load_8x8 ,frag ,ptr (int ,stride) ,col ,row ,(if trans? 'true 'false)))
  .mma-acc:     (lambda (dst a b) `(call-stmt kont_ascend_cube_mma_8x8 ,dst ,a ,b ,dst))
  .mma-store:   (lambda (acc ptr stride col row)
                  (%check-lowering-stride! "AscendTileLowering.mma-store" stride)
                  `(call-stmt kont_ascend_cube_store_8x8 ,acc ,ptr (int ,stride) ,col ,row))
  .local-arr:   (lambda (ty name len)
                  (%check-lowering-len! "AscendTileLowering.local-arr" len)
                  `(ascend-ub-array ,ty ,name ,len))
  .local-sync:  (lambda () '(call-stmt kont_ascend_pipe_barrier))
  .warp-sum:    (lambda (expr) `(call kont_ascend_vec_sum ,expr))
  .warp-max:    (lambda (expr) `(call kont_ascend_vec_max ,expr))
  .warp-min:    (lambda (expr) `(call kont_ascend_vec_min ,expr))
  .warp-xor:    (lambda (expr mask) `(call kont_ascend_vec_xor ,expr ,mask))
  .u16-as-f16:  (lambda (u16-expr) `(call kont_ascend_u16_to_f32 ,u16-expr))
  .u16-as-f16r: (lambda (u16-expr) `(call kont_ascend_u16_to_f16 ,u16-expr))
  .u32-as-f16x2:(lambda (u32-expr) `(call kont_ascend_u32_to_f16x2 ,u32-expr))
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
  .kernel-1d-tid:
   (lambda (name args body)
     `(ascend-aicore-kernel ,name ,args
        (decl uint tgid (call GetBlockIdx))
        (decl uint tid  (call kont_ascend_thread_id))
        (decl uint sg   (call kont_ascend_subblock_id))
        (decl uint lane (call kont_ascend_lane_id))
        ,@body))
  .kernel-2d:
   (lambda (name args body)
     `(ascend-aicore-kernel ,name ,args
        (decl uint sg   (call kont_ascend_subblock_id))
        (decl uint lane (call kont_ascend_lane_id))
        ,@body))
  .kernel-2d-tid:
   (lambda (name args body)
     `(ascend-aicore-kernel ,name ,args
        (decl uint tid  (call kont_ascend_thread_id))
        (decl uint sg   (call kont_ascend_subblock_id))
        (decl uint lane (call kont_ascend_lane_id))
        ,@body)))

;; 5. Vulkan Compute / SPIR-V Lowering (subgroupAdd + shared + barrier).
(.def (VulkanTileLowering. self [SimtTileLoweringBase.])
  backend-id:             "vulkan"
  backend-sym:            'vulkan
  has-vendor-dense-blas?: #f
  .gptr-ro:     (lambda (elem) `(vk-ssbo-ro ,elem *))
  .gptr-rw:     (lambda (elem) `(vk-ssbo-rw ,elem *))
  .gptr-coherent-rw: (lambda (elem) `(vk-ssbo-rw coherent ,elem *))
  .atomic-u32-ptr: (lambda () '(vk-ssbo-rw uint *))
  .atomic-add-u32: (lambda (ptr val) `(call atomicAdd ,ptr ,val))
  .atomic-max-u32: (lambda (ptr val) `(call atomicMax ,ptr ,val))
  .atomic-load-u32:(lambda (ptr) `(call atomicAdd ,ptr (u 0)))
  .atomic-store-u32:(lambda (ptr val) `(call-stmt atomicExchange ,ptr ,val))
  .device-fence:   (lambda () '(call-stmt memoryBarrierBuffer))
  .lptr-ro:     (lambda (elem) `(vk-shared-ro ,elem *))
  .lptr-rw:     (lambda (elem) `(vk-shared-rw ,elem *))
  .priv-ptr:    (lambda (elem) `(,elem *))
  .buf-arg:     (lambda (ptr-ty name slot)
                  (%check-lowering-slot! "VulkanTileLowering.buf-arg" slot)
                  `(,ptr-ty ,name (binding ,slot)))
  .const-arg:   (lambda (ty name slot)
                  (%check-lowering-slot! "VulkanTileLowering.const-arg" slot)
                  `((vk-push ,ty) ,name (offset ,(fx* slot 4))))
  .f32x4->f16x4:(lambda (expr) `(call f16vec4 ,expr))
  .f32x2->f16x2:(lambda (expr) `(call f16vec2 ,expr))
  .f16x4->f32x4:(lambda (expr) `(call vec4 ,expr))
  .f16-lit:     (lambda (v) `(call float16_t (f ,v)))
  .mma-acc-decl:(lambda (name) `(decl kont_vk_coopmat_f32_8x8 ,name (call kont_vk_coopmat_zero_8x8)))
  .mma-acc-h-decl:(lambda (name) `(decl kont_vk_coopmat_f16_8x8 ,name (call kont_vk_coopmat_zero_h_8x8)))
  .mma-frag-decl:(lambda (name) `(decl kont_vk_coopmat_f16_8x8 ,name))
  .mma-load:    (lambda (frag ptr stride col row trans?)
                  (%check-lowering-stride! "VulkanTileLowering.mma-load" stride)
                  `(call-stmt kont_vk_coopmat_load_8x8 ,frag ,ptr (int ,stride) ,col ,row ,(if trans? 'true 'false)))
  .mma-acc:     (lambda (dst a b) `(call-stmt kont_vk_coopmat_mma_8x8 ,dst ,a ,b ,dst))
  .mma-store:   (lambda (acc ptr stride col row)
                  (%check-lowering-stride! "VulkanTileLowering.mma-store" stride)
                  `(call-stmt kont_vk_coopmat_store_8x8 ,acc ,ptr (int ,stride) ,col ,row))
  .local-arr:   (lambda (ty name len)
                  (%check-lowering-len! "VulkanTileLowering.local-arr" len)
                  `(vk-shared-array ,ty ,name ,len))
  .local-sync:  (lambda () '(call-stmt barrier))
  .warp-sum:    (lambda (expr) `(call subgroupAdd ,expr))
  .warp-max:    (lambda (expr) `(call subgroupMax ,expr))
  .warp-min:    (lambda (expr) `(call subgroupMin ,expr))
  .warp-xor:    (lambda (expr mask) `(call subgroupShuffleXor ,expr ,mask))
  .u16-as-f16:  (lambda (u16-expr) `(call unpackHalf2x16_lo ,u16-expr))
  .u16-as-f16r: (lambda (u16-expr) `(call float16_t (call unpackHalf2x16_lo ,u16-expr)))
  .u32-as-f16x2:(lambda (u32-expr) `(call f16vec2 (call unpackHalf2x16 ,u32-expr)))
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
  .kernel-1d-tid:
   (lambda (name args body)
     `(vk-compute-kernel ,name ,args
        (decl uint tgid (field gl_WorkGroupID x))
        (decl uint tid  (field gl_LocalInvocationID x))
        (decl uint sg   gl_SubgroupID)
        (decl uint lane gl_SubgroupInvocationID)
        ,@body))
  .kernel-2d:
   (lambda (name args body)
     `(vk-compute-kernel ,name ,args
        (decl uint sg   gl_SubgroupID)
        (decl uint lane gl_SubgroupInvocationID)
        ,@body))
  .kernel-2d-tid:
   (lambda (name args body)
     `(vk-compute-kernel ,name ,args
        (decl uint tid  (field gl_LocalInvocationID x))
        (decl uint sg   gl_SubgroupID)
        (decl uint lane gl_SubgroupInvocationID)
        ,@body))
  .tile-dma-copy:
    (lambda (_dst-desc _src-desc dst-ptr src-ptr byte-len)
      (unless (and (fixnum? byte-len) (fx> byte-len 0))
        (error "VulkanTileLowering.tile-dma-copy: byte-len must be positive" byte-len))
      `(call-stmt vk_coop_copy ,dst-ptr ,src-ptr (u ,byte-len)))
  .tile-vec-reduce:
    (lambda (op dst-spec src-spec count)
      (unless (and (symbol? op) (fixnum? count) (fx> count 0))
        (error "VulkanTileLowering.tile-vec-reduce: invalid op or count" op count))
      (let ((red (case op ((sum) 'subgroupAdd) ((max) 'subgroupMax) ((min) 'subgroupMin) (else 'subgroupAdd))))
        `(set! (ref ,(%unwrap-tile-ptr dst-spec) (u 0))
               (call ,red (ref ,(%unwrap-tile-ptr src-spec) (u 0)))))))
