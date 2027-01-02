;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Vulkan Compute / SPIR-V Tile Lowering (`kernel/s-tile-lang/backends/vulkan/lowering.ss`).

(import (only-in :clan/poo/object .def)
        "../../lowering-base.ss")

(export VulkanTileLowering.)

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
  .mma-mul:     (lambda (dst a b) `(call-stmt kont_vk_coopmat_mul_8x8 ,dst ,a ,b))
  .mma-store:   (lambda (acc ptr stride col row)
                  (%check-lowering-stride! "VulkanTileLowering.mma-store" stride)
                  `(call-stmt kont_vk_coopmat_store_8x8 ,acc ,ptr (int ,stride) ,col ,row))
  .local-arr:   (lambda (ty name len)
                  (%check-lowering-len! "VulkanTileLowering.local-arr" len)
                  `(vk-shared-array ,ty ,name ,len))
  .local-sync:  (lambda () '(call-stmt barrier))
  .warp-sync:   (lambda () '(call-stmt subgroupMemoryBarrierShared))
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
