;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Huawei Ascend CANN / AscendC Compatibility SIMT Tile Lowering
;;; (`kernel/s-tile-lang/features/ascend/lowering-simt.ss`).

(import (only-in :clan/poo/object .def)
        "../../lowering-base.ss")

(export AscendTileLowering.)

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
  .mma-mul:     (lambda (dst a b) `(call-stmt kont_ascend_cube_mul_8x8 ,dst ,a ,b))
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
