;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language: Multi-Platform POO Tile-IR Lowering Backends
;;; (`kernel/s-tile-lang/lowering.ss`, ADR-0158 Anti-C-Escape Rule 3).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/s-tile-lang`; never import directly.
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

(import (only-in :clan/poo/object .def .@ .call .has? object?)
        "./npu-memory.ss")

(export
  TileLoweringBase.
  SimtTileLoweringBase.
  BulkPipeTileLoweringBase.
  MetalTileLowering.
  CudaTileLowering.
  RocmTileLowering.
  AscendTileLowering.
  AscendPipeTileLowering.
  VulkanTileLowering.
  tile-lowering-valid?
  resolve-tile-lowering
  resolve-npu-tile-lowering
  all-tile-lowerings)

(def (%check-lowering-slot! who slot)
  (unless (and (fixnum? slot) (fx>= slot 0) (fx<= slot 64))
    (error (string-append who ": buffer/const slot must be fixnum in [0, 64]") slot))
  slot)

(def (%check-lowering-len! who len)
  (unless (and (fixnum? len) (fx> len 0))
    (error (string-append who ": local array length must be a positive fixnum") len))
  len)

(def (%check-lowering-stride! who stride)
  (when (and (number? stride) (not (and (fixnum? stride) (fx> stride 0))))
    (error (string-append who ": MMA matrix stride must be a positive fixnum") stride))
  stride)

(def (%unwrap-tile-ptr spec)
  (if (and (pair? spec) (npu-tile-desc? (car spec)))
    (cdr spec)
    spec))

;; Abstract vendor-neutral GPU/NPU tile lowering protocol.
;; Execution-model-specific slots live strictly in `SimtTileLoweringBase.` vs
;; `BulkPipeTileLoweringBase.` (Theorem 16d: ZERO SIMT `warp-size` leakage into
;; NPU Bulk-Pipe lowerings!).
(.def (TileLoweringBase. self)
  backend-id:             "abstract"
  backend-sym:            'abstract
  has-vendor-dense-blas?: #f
  execution-model:        'simt-warp
  warp-size:              32
  warp-shift:             5
  warp-mask:              31
  cube-fractal-shape:     '(8 8 8)
  dma-align-bytes:        16
  fractal-align-bytes:    16
  sram-pools-bytes:       '((shared . 32768))
  .gptr-ro:     (lambda (elem) `(global-const ,elem *))
  .gptr-rw:     (lambda (elem) `(global-mut ,elem *))
  .gptr-coherent-rw: (lambda (elem) `(global-mut ,elem *))
  .atomic-u32-ptr: (lambda () '(global-atomic uint *))
  .atomic-add-u32: (lambda (ptr val) `(call atomic_add_u32 ,ptr ,val))
  .atomic-max-u32: (lambda (ptr val) `(call atomic_max_u32 ,ptr ,val))
  .atomic-load-u32:(lambda (ptr) `(call atomic_load_u32 ,ptr))
  .atomic-store-u32:(lambda (ptr val) `(call-stmt atomic_store_u32 ,ptr ,val))
  .device-fence:   (lambda () '(call-stmt device_memory_fence))
  .lptr-ro:     (lambda (elem) `(local-const ,elem *))
  .lptr-rw:     (lambda (elem) `(local-mut ,elem *))
  .priv-ptr:    (lambda (elem) `(private ,elem *))
  .buf-arg:     (lambda (ptr-ty name slot)
                  (%check-lowering-slot! "TileLoweringBase.buf-arg" slot)
                  (list ptr-ty name `(slot ,slot)))
  .const-arg:   (lambda (ty name slot)
                  (%check-lowering-slot! "TileLoweringBase.const-arg" slot)
                  (list `(const ,ty &) name `(slot ,slot)))
  .ld-ro:       (lambda (elem ptr) `(deref-cast ,(.call self .gptr-ro elem) ,ptr))
  .ld-f16:      (lambda (ptr) `(call float ,(.call self .ld-ro 'half ptr)))
  .ld-f16-raw:  (lambda (ptr) (.call self .ld-ro 'half ptr))
  .ld-local:    (lambda (elem ptr) `(deref-cast ,(.call self .lptr-ro elem) ,ptr))
  .st-local:    (lambda (elem ptr val) `(set! (deref-cast ,(.call self .lptr-rw elem) ,ptr) ,val))
  .f32x4->f16x4:(lambda (expr) `(call half4 ,expr))
  .f32x2->f16x2:(lambda (expr) `(call half2 ,expr))
  .f16x4->f32x4:(lambda (expr) `(call float4 ,expr))
  .f16->f32:    (lambda (expr) `(call float ,expr))
  .f16-lit:     (lambda (v) `(half ,v))
  .lcast:       (lambda (elem ptr) `(cast ,(.call self .lptr-rw elem) ,ptr))
  .mma-acc-decl:(lambda (name) `(decl mma_acc_f32_8x8 ,name (call mma_zero_8x8)))
  .mma-acc-h-decl:(lambda (name) `(decl mma_frag_f16_8x8 ,name (call mma_zero_h_8x8)))
  .mma-frag-decl:(lambda (name) `(decl mma_frag_f16_8x8 ,name))
  .mma-load:    (lambda (frag ptr stride col row trans?)
                  (%check-lowering-stride! "TileLoweringBase.mma-load" stride)
                  `(call-stmt mma_load_8x8 ,frag ,ptr (int ,stride) ,col ,row ,(if trans? 'true 'false)))
  .mma-acc:     (lambda (dst a b) `(call-stmt mma_acc_8x8 ,dst ,a ,b ,dst))
  .mma-store:   (lambda (acc ptr stride col row)
                  (%check-lowering-stride! "TileLoweringBase.mma-store" stride)
                  `(call-stmt mma_store_8x8 ,acc ,ptr (int ,stride) ,col ,row))
  .cast-ro:     (lambda (elem ptr) `(cast ,(.call self .gptr-ro elem) ,ptr))
  .local-arr:   (lambda (ty name len)
                  (%check-lowering-len! "TileLoweringBase.local-arr" len)
                  `(local-array ,ty ,name ,len))
  .local-sync:  (lambda () '(local-barrier))
  .warp-sum:    (lambda (expr) `(call warp_sum ,expr))
  .warp-max:    (lambda (expr) `(call warp_max ,expr))
  .warp-min:    (lambda (expr) `(call warp_min ,expr))
  .warp-xor:    (lambda (expr mask) `(call warp_shuffle_xor ,expr ,mask))
  .u16-as-f16:  (lambda (u16-expr) `(call float (call-t as_type (half) ,u16-expr)))
  .u16-as-f16r: (lambda (u16-expr) `(call-t as_type (half) ,u16-expr))
  .u32-as-f16x2:(lambda (u32-expr) `(call-t as_type (half2) ,u32-expr))
  .dot:         (lambda (a b) `(call dot ,a ,b))
  .gid-1d:      (lambda () 'tgid)
  .gid-x:       (lambda () '(field tgid x))
  .gid-y:       (lambda () '(field tgid y))
  .inline-fn:   (lambda (ret name params body) `(inline-fn ,ret ,name ,params ,@body))
  .kernel-1d:   (lambda (name args body) `(kernel ,name ,args ,@body))
  .kernel-1d-tid:(lambda (name args body) `(kernel ,name ,args ,@body))
  .kernel-2d:   (lambda (name args body) `(kernel ,name ,args ,@body))
  .kernel-2d-tid:(lambda (name args body) `(kernel ,name ,args ,@body))
  ;; First-class Bulk-Tile + Directed Pipe-Channel IR primitives (vendor-neutral).
  ;; GPU backends expand these onto SIMT cooperative loads, MMA fragments, and
  ;; threadgroup barriers; NPU backends lower 1:1 to DMA engines, 16x16x16 Cube
  ;; fractals, 256B Vector SIMD, and directed ping-pong event queues.
  .tile-alloc:
    (lambda (space elem name len)
      (%check-lowering-len! "TileLoweringBase.tile-alloc" len)
      (.call self .local-arr elem name len))
  .tile-dma-copy:
    (lambda (dst-desc src-desc dst-ptr src-ptr byte-len)
      (unless (and (fixnum? byte-len) (fx> byte-len 0))
        (error "TileLoweringBase.tile-dma-copy: byte-len must be positive fixnum" byte-len))
      `(call-stmt tile_bulk_copy ,dst-ptr ,src-ptr (u ,byte-len)))
  .tile-mma:
    (lambda (dst-spec a-spec b-spec m k n init-zero?)
      (unless (and (fixnum? m) (fx> m 0) (fixnum? k) (fx> k 0) (fixnum? n) (fx> n 0))
        (error "TileLoweringBase.tile-mma: matrix dims must be positive fixnums" m k n))
      (.call self .mma-acc (%unwrap-tile-ptr dst-spec) (%unwrap-tile-ptr a-spec) (%unwrap-tile-ptr b-spec)))
  .tile-vec-map:
    (lambda (op dst-spec src-spec count)
      (unless (and (symbol? op) (fixnum? count) (fx> count 0))
        (error "TileLoweringBase.tile-vec-map: op must be symbol and count positive" op count))
      `(call-stmt tile_vec_map ,op ,(%unwrap-tile-ptr dst-spec) ,(%unwrap-tile-ptr src-spec) (u ,count)))
  .tile-vec-reduce:
    (lambda (op dst-spec src-spec count)
      (unless (and (symbol? op) (fixnum? count) (fx> count 0))
        (error "TileLoweringBase.tile-vec-reduce: op must be symbol and count positive" op count))
      `(call-stmt tile_vec_reduce ,op ,(%unwrap-tile-ptr dst-spec) ,(%unwrap-tile-ptr src-spec) (u ,count)))
  .pipe-acquire:
    (lambda (que-name tensor-name)
      `(call-stmt tile_pipe_acquire ,que-name ,tensor-name))
  .pipe-release:
    (lambda (que-name tensor-name)
      `(call-stmt tile_pipe_release ,que-name ,tensor-name))
  .pipe-flag-set:
    (lambda (src-pipe dst-pipe ev-id)
      (assert-npu-pipe-event-legal! src-pipe dst-pipe ev-id)
      (.call self .local-sync))
  .pipe-flag-wait:
    (lambda (src-pipe dst-pipe ev-id)
      (assert-npu-pipe-event-legal! src-pipe dst-pipe ev-id)
      '(block))
  .cube-mmad-16x16:
    (lambda (l0c-dst l0a-src l0b-src m k n init-zero?)
      (unless (and (fixnum? m) (fx> m 0) (fixnum? k) (fx> k 0) (fixnum? n) (fx> n 0))
        (error "TileLoweringBase.cube-mmad-16x16: dims must be positive fixnums" m k n))
      (.call self .mma-acc l0c-dst l0a-src l0b-src))
  .cross-core-flag-set:
    (lambda (mode flag-id)
      (unless (and (fixnum? mode) (fx>= mode 0) (fixnum? flag-id) (fx>= flag-id 0) (fx<= flag-id 15))
        (error "TileLoweringBase.cross-core-flag-set: invalid mode or flag-id" mode flag-id))
      (.call self .device-fence))
  .cross-core-flag-wait:
    (lambda (mode flag-id)
      (unless (and (fixnum? mode) (fx>= mode 0) (fixnum? flag-id) (fx>= flag-id 0) (fx<= flag-id 15))
        (error "TileLoweringBase.cross-core-flag-wait: invalid mode or flag-id" mode flag-id))
      (.call self .local-sync))
  .aic-aiv-split:
    (lambda (aic-stmts aiv-stmts)
      ;; GPU SIMT backends execute Cube+Vector roles fused in one threadgroup.
      `(block ,@aic-stmts ,@aiv-stmts))
  .tri-core-split:
    (lambda (aiv0-stmts aic-stmts aiv1-stmts)
      ;; GPU SIMT backends execute Prologue+Mainloop+Epilogue fused in one threadgroup.
      `(block ,@aiv0-stmts ,@aic-stmts ,@aiv1-stmts))
  .kernel-npu-bulk:
    (lambda (name args body)
      (.call self .kernel-1d name args body)))

;; Execution-Model Split (Lean 4 Theorem 16d):
;;   - `SimtTileLoweringBase.`: 32/64-lane SIMT threadgroup backends (Metal/CUDA/ROCm/Vulkan/Ascend-SIMT).
;;   - `BulkPipeTileLoweringBase.`: Scalar-issue + decoupled async DMA/Cube/Vector NPU backends
;;     with ZERO SIMT `warp-size` / `warp-mask` slots (`#f`) and mandatory 16x16x16 fractal / 5-tier SRAM.
(.def (SimtTileLoweringBase. self [TileLoweringBase.])
  execution-model: 'simt-warp
  warp-size:       32
  warp-shift:      5
  warp-mask:       31)

(.def (BulkPipeTileLoweringBase. self [TileLoweringBase.])
  execution-model:     'npu-bulk-pipe
  warp-size:           #f
  warp-shift:          #f
  warp-mask:           #f
  cube-fractal-shape:  '(16 16 16)
  dma-align-bytes:     32
  fractal-align-bytes: 512
  sram-pools-bytes:    +ascend-910b-sram-pools-bytes+)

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

;; 4b. Huawei Ascend DaVinci Native Bulk-Tile + Directed 5-Pipeline Lowering.
;;     Inherits `BulkPipeTileLoweringBase.` directly (ZERO SIMT `warp-size`, ZERO
;;     pseudo-SIMT `kont_ascend_lane_id`, ZERO global `pipe_barrier(PIPE_ALL)`).
;;     Enforces compile-time 5-tier memory routing (`gm -> l1 -> l0a/l0b -> l0c -> fix -> ub`),
;;     32B/512B/1024B alignment, 16x16x16 Cube fractal Mmad, and `1 AIC : 2 AIV` spatial split.
(.def (AscendPipeTileLowering. self [BulkPipeTileLoweringBase.])
  backend-id:             "ascend"
  backend-sym:            'ascend
  has-vendor-dense-blas?: #t
  .gptr-ro:               (lambda (elem) `(__gm__ const ,elem *))
  .gptr-rw:               (lambda (elem) `(__gm__ ,elem *))
  .gptr-coherent-rw:      (lambda (elem) `(__gm__ volatile ,elem *))
  .lptr-ro:               (lambda (elem) `(__ubuf__ const ,elem *))
  .lptr-rw:               (lambda (elem) `(__ubuf__ ,elem *))
  .priv-ptr:              (lambda (elem) `(,elem *))
  .buf-arg:               (lambda (ptr-ty name slot)
                            (%check-lowering-slot! "AscendPipeTileLowering.buf-arg" slot)
                            `(,ptr-ty ,name))
  .const-arg:             (lambda (ty name slot)
                            (%check-lowering-slot! "AscendPipeTileLowering.const-arg" slot)
                            `(,ty ,name))
  .tile-alloc:
    (lambda (space elem name len)
      (%check-lowering-len! "AscendPipeTileLowering.tile-alloc" len)
      (unless (and (npu-mem-space? space) (not (eq? space 'gm)))
        (error "AscendPipeTileLowering.tile-alloc: space must be on-chip NPU tier (ub/l1/l0a/l0b/l0c)" space))
      `(ascend-mem-array ,(npu-space->c-qualifier space) ,elem ,name ,len))
  .tile-dma-copy:
    (lambda (dst-desc src-desc dst-ptr src-ptr byte-len)
      (let ((pipe (assert-npu-dma-route-legal! src-desc dst-desc byte-len)))
        (case pipe
          ((PIPE_MTE2) `(call-stmt DataCopyPad ,dst-ptr ,src-ptr (u ,byte-len)))
          ((PIPE_MTE1) `(call-stmt LoadData2D  ,dst-ptr ,src-ptr (u ,byte-len)))
          ((PIPE_MTE3) `(call-stmt DataCopyPad ,dst-ptr ,src-ptr (u ,byte-len)))
          ((PIPE_FIX)  `(call-stmt Fixpipe     ,dst-ptr ,src-ptr (u ,byte-len)))
          (else        (error "AscendPipeTileLowering.tile-dma-copy: unexpected pipe" pipe)))))
  .cube-mmad-16x16:
    (lambda (l0c-dst l0a-src l0b-src m k n init-zero?)
      (unless (and (fixnum? m) (fx> m 0) (fx= (fxmodulo m 16) 0)
                   (fixnum? k) (fx> k 0) (fx= (fxmodulo k 16) 0)
                   (fixnum? n) (fx> n 0) (fx= (fxmodulo n 16) 0))
        (error "AscendPipeTileLowering.cube-mmad-16x16: requires 16x16x16 fractal multiples" m k n))
      `(call-stmt Mmad ,l0c-dst ,l0a-src ,l0b-src
                  (int ,m) (int ,k) (int ,n) ,(if init-zero? 'true 'false)))
  .tile-mma:
    (lambda (dst-spec a-spec b-spec m k n init-zero?)
      (let ((dst-desc (if (pair? dst-spec) (car dst-spec) #f))
            (a-desc   (if (pair? a-spec)   (car a-spec)   #f))
            (b-desc   (if (pair? b-spec)   (car b-spec)   #f))
            (dst-ptr  (if (pair? dst-spec) (cdr dst-spec) dst-spec))
            (a-ptr    (if (pair? a-spec)   (cdr a-spec)   a-spec))
            (b-ptr    (if (pair? b-spec)   (cdr b-spec)   b-spec)))
        (when (and dst-desc a-desc b-desc)
          (assert-npu-cube-operands-legal! dst-desc a-desc b-desc m k n))
        (.call self .cube-mmad-16x16 dst-ptr a-ptr b-ptr m k n init-zero?)))
  .tile-vec-map:
    (lambda (op dst-spec src-spec count)
      (let ((dst-desc (if (pair? dst-spec) (car dst-spec) #f))
            (src-desc (if (pair? src-spec) (car src-spec) #f))
            (dst-ptr  (if (pair? dst-spec) (cdr dst-spec) dst-spec))
            (src-ptr  (if (pair? src-spec) (cdr src-spec) src-spec)))
        (when dst-desc (assert-npu-vec-space-legal! dst-desc "AscendPipeTileLowering.tile-vec-map(dst)"))
        (when src-desc (assert-npu-vec-space-legal! src-desc "AscendPipeTileLowering.tile-vec-map(src)"))
        (unless (and (fixnum? count) (fx> count 0) (fx= (fxmodulo count 16) 0))
          (error "AscendPipeTileLowering.tile-vec-map: vector count must be positive multiple of 16 (32B aligned)" count))
        (let ((fn (case op
                    ((add) 'Add) ((mul) 'Mul) ((exp) 'Exp) ((silu) 'Silu)
                    ((rsqrt) 'Rsqrt) ((shr) 'ShiftRight) ((bit-and) 'And)
                    ((cast-f16) 'Cast) ((unpack-q2) 'ShiftRight) ((unpack-q4) 'ShiftRight)
                    (else (error "AscendPipeTileLowering.tile-vec-map: unsupported vector op" op)))))
          `(call-stmt ,fn ,dst-ptr ,src-ptr (u ,count)))))
  .tile-vec-reduce:
    (lambda (op dst-spec src-spec count)
      (let ((dst-desc (if (pair? dst-spec) (car dst-spec) #f))
            (src-desc (if (pair? src-spec) (car src-spec) #f))
            (dst-ptr  (if (pair? dst-spec) (cdr dst-spec) dst-spec))
            (src-ptr  (if (pair? src-spec) (cdr src-spec) src-spec)))
        (when dst-desc (assert-npu-vec-space-legal! dst-desc "AscendPipeTileLowering.tile-vec-reduce(dst)"))
        (when src-desc (assert-npu-vec-space-legal! src-desc "AscendPipeTileLowering.tile-vec-reduce(src)"))
        (unless (and (fixnum? count) (fx> count 0) (fx= (fxmodulo count 16) 0))
          (error "AscendPipeTileLowering.tile-vec-reduce: count must be positive multiple of 16" count))
        (let ((fn (case op
                    ((sum) 'ReduceSum) ((max) 'ReduceMax) ((min) 'ReduceMin)
                    (else (error "AscendPipeTileLowering.tile-vec-reduce: unsupported reduce op" op)))))
          `(call-stmt ,fn ,dst-ptr ,src-ptr (u ,count)))))
  .pipe-acquire:
    (lambda (que-name tensor-name)
      `(call-stmt AllocTensor ,que-name ,tensor-name))
  .pipe-release:
    (lambda (que-name tensor-name)
      `(call-stmt FreeTensor ,que-name ,tensor-name))
  .pipe-flag-set:
    (lambda (src-pipe dst-pipe ev-id)
      (assert-npu-pipe-event-legal! src-pipe dst-pipe ev-id)
      `(call-stmt SetFlag ,src-pipe ,dst-pipe (int ,ev-id)))
  .pipe-flag-wait:
    (lambda (src-pipe dst-pipe ev-id)
      (assert-npu-pipe-event-legal! src-pipe dst-pipe ev-id)
      `(call-stmt WaitFlag ,src-pipe ,dst-pipe (int ,ev-id)))
  .cross-core-flag-set:
    (lambda (mode flag-id)
      (unless (and (fixnum? mode) (fx>= mode 0) (fixnum? flag-id) (fx>= flag-id 0) (fx<= flag-id 15))
        (error "AscendPipeTileLowering.cross-core-flag-set: invalid mode or flag-id" mode flag-id))
      `(call-stmt CrossCoreSetFlag (int ,mode) (int ,flag-id)))
  .cross-core-flag-wait:
    (lambda (mode flag-id)
      (unless (and (fixnum? mode) (fx>= mode 0) (fixnum? flag-id) (fx>= flag-id 0) (fx<= flag-id 15))
        (error "AscendPipeTileLowering.cross-core-flag-wait: invalid mode or flag-id" mode flag-id))
      `(call-stmt CrossCoreWaitFlag (int ,mode) (int ,flag-id)))
  .aic-aiv-split:
    (lambda (aic-stmts aiv-stmts)
      `(block
         (if (call ASCEND_IS_AIC) ,aic-stmts)
         (if (call ASCEND_IS_AIV) ,aiv-stmts)))
  .tri-core-split:
    (lambda (aiv0-stmts aic-stmts aiv1-stmts)
      ;; Maps 1:1 to physical 1 AIC : 2 AIV silicon:
      ;; AIV sub-core 0 (Prologue) <-> AIC (Cube) <-> AIV sub-core 1 (Epilogue).
      `(block
         (if (call ASCEND_IS_AIV)
           ((if (== (call GetSubBlockIdx) (int 0))
              ,aiv0-stmts
              ,aiv1-stmts)))
         (if (call ASCEND_IS_AIC)
           ,aic-stmts)))
  .kernel-npu-bulk:
    (lambda (name args body)
      `(ascend-aicore-kernel ,name ,args
         (decl uint block_idx (call GetBlockIdx))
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

(def (tile-lowering-valid? lo) => :boolean
  (if (and (object? lo)
           (.has? lo backend-id)
           (let ((bid (.@ lo backend-id)))
             (and (string? bid) (fx> (string-length bid) 0)))
           (let ((em (if (.has? lo execution-model) (.@ lo execution-model) 'simt-warp)))
             (cond
               ((eq? em 'npu-bulk-pipe)
                ;; Theorem 16d: Bulk-Pipe NPU lowering MUST NOT carry SIMT warp-size,
                ;; and MUST declare 16x16x16 Cube fractal, 32B DMA, 512B fractal alignment.
                (and (or (not (.has? lo warp-size)) (not (.@ lo warp-size)))
                     (.has? lo cube-fractal-shape)
                     (equal? (.@ lo cube-fractal-shape) '(16 16 16))
                     (.has? lo dma-align-bytes)
                     (fixnum? (.@ lo dma-align-bytes))
                     (fx>= (.@ lo dma-align-bytes) 32)
                     (.has? lo fractal-align-bytes)
                     (fixnum? (.@ lo fractal-align-bytes))
                     (fx>= (.@ lo fractal-align-bytes) 512)
                     (.has? lo sram-pools-bytes)
                     (pair? (.@ lo sram-pools-bytes))))
               (else
                (and (.has? lo warp-size) (.has? lo warp-shift) (.has? lo warp-mask)
                     (let ((ws (.@ lo warp-size))
                           (sh (.@ lo warp-shift))
                           (mk (.@ lo warp-mask)))
                       (and (fixnum? ws) (fixnum? sh) (fixnum? mk)
                            (or (fx= ws 32) (fx= ws 64))
                            (fx>= sh 5) (fx<= sh 6)
                            (fx= ws (fxarithmetic-shift-left 1 sh))
                            (fx= mk (fx- ws 1)))))))))
    #t
    #f))

(def (all-tile-lowerings)
  (list MetalTileLowering.
        CudaTileLowering.
        RocmTileLowering.
        AscendTileLowering.
        VulkanTileLowering.))

(def (resolve-tile-lowering backend-id)
  (unless (string? backend-id)
    (error "resolve-tile-lowering: backend-id must be a string" backend-id))
  (cond
    ((string=? backend-id "metal")  MetalTileLowering.)
    ((string=? backend-id "cuda")   CudaTileLowering.)
    ((string=? backend-id "rocm")   RocmTileLowering.)
    ((string=? backend-id "ascend") AscendTileLowering.)
    ((string=? backend-id "vulkan") VulkanTileLowering.)
    (else (error "resolve-tile-lowering: unsupported GPU backend" backend-id))))

(def (resolve-npu-tile-lowering backend-id)
  (unless (string? backend-id)
    (error "resolve-npu-tile-lowering: backend-id must be a string" backend-id))
  (cond
    ((or (string=? backend-id "ascend")
         (string=? backend-id "ascend-pipe")
         (string=? backend-id "ascend-910b")
         (string=? backend-id "ascend-910c"))
     AscendPipeTileLowering.)
    (else (resolve-tile-lowering backend-id))))
