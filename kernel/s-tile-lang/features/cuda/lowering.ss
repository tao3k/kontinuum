;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NVIDIA CUDA C++ Tile Lowering (`kernel/s-tile-lang/backends/cuda/lowering.ss`).

(import (only-in :clan/poo/object .def .@ .call)
        "../../lowering-base.ss")

(export CudaTileLowering.)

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
  .mma-mul:     (lambda (dst a b) `(call-stmt kont_cuda_wmma_mul_8x8 ,dst ,a ,b))
  .mma-store:   (lambda (acc ptr stride col row)
                  (%check-lowering-stride! "CudaTileLowering.mma-store" stride)
                  `(call-stmt kont_cuda_wmma_store_8x8 ,acc ,ptr (int ,stride) ,col ,row))
  .local-arr:   (lambda (ty name len)
                  (%check-lowering-len! "CudaTileLowering.local-arr" len)
                  `(cuda-shared-array ,ty ,name ,len))
  .local-sync:  (lambda () '(call-stmt __syncthreads))
  .warp-sync:   (lambda () '(call-stmt __syncwarp))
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
