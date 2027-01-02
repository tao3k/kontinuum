;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple Silicon Metal 3 MSL Tile Lowering (`kernel/s-tile-lang/backends/metal/lowering.ss`).

(import (only-in :clan/poo/object .def .call)
        "../../lowering-base.ss")

(export MetalTileLowering.)

(.def (MetalTileLowering. self [SimtTileLoweringBase.])
  backend-id:             "metal"
  backend-sym:            'metal
  has-vendor-dense-blas?: #t
  has-packed-char4?:      #t
  .ld-packed-s8x4-f16: (lambda (ptr) `(call half4 (deref-cast (device const packed_char4 *) ,ptr)))
  .ld-packed-s8x4-f32: (lambda (ptr) `(call float4 (deref-cast (device const packed_char4 *) ,ptr)))
  .ld-packed-u16x2:    (lambda (ptr) `(call-t as_type (uint) (deref-cast (device const packed_ushort2 *) ,ptr)))
  .ld-packed-u16x4:    (lambda (ptr) `(call-t as_type (uint2) (deref-cast (device const packed_ushort4 *) ,ptr)))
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
  .warp-sync:   (lambda () '(call-stmt simdgroup_barrier mem_flags::mem_threadgroup))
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
  .mma-mul:     (lambda (dst a b) `(call-stmt simdgroup_multiply ,dst ,a ,b))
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
