;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang Lowering Base Prototypes (`kernel/s-tile-lang/lowering-base.ss`,
;;; split from `lowering.ss`).
;;; Defines `TileLoweringBase.`, `SimtTileLoweringBase.`, `BulkPipeTileLoweringBase.`,
;;; and shared slot/length/stride guard helpers.

(import (only-in :clan/poo/object .def .@ .call)
        "./features/ascend/memory.ss")

(export
  %check-lowering-slot!
  %check-lowering-len!
  %check-lowering-stride!
  %unwrap-tile-ptr
  TileLoweringBase.
  SimtTileLoweringBase.
  BulkPipeTileLoweringBase.)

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
  has-packed-char4?:      #f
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
  .atomic-or-u32:  (lambda (ptr val) `(call-stmt atomic_or_u32 ,ptr ,val))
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
  .ldg:         (lambda (ptr) `(deref ,ptr))
  .ldg-u4:      (lambda (ptr) `(deref-cast (const uint4 *) ,ptr))
  .s8-dp4a:     (lambda (a b acc) `(call s8_dp4a ,a ,b ,acc))
  .f32->f16-bits:(lambda (expr) `(call f32_to_f16_bits ,expr))
  .f16-bits->f32:(lambda (expr) `(f16-bits-to-f32 ,expr))
  .int-bits->f32:(lambda (expr) `(call int_bits_to_f32 ,expr))
  .f32->int-bits:(lambda (expr) `(call f32_to_int_bits ,expr))
  .fadd-rn-op:  (lambda (a b) `(fadd-rn ,a ,b))
  .ld-f16:      (lambda (ptr) `(call float ,(.call self .ld-ro 'half ptr)))
  .ld-f16-raw:  (lambda (ptr) (.call self .ld-ro 'half ptr))
  .ld-packed-s8x4-f16:
    (lambda (ptr) `(call half4 ,(.call self .ld-ro 'char ptr)
                               ,(.call self .ld-ro 'char `(+ ,ptr (u 1)))
                               ,(.call self .ld-ro 'char `(+ ,ptr (u 2)))
                               ,(.call self .ld-ro 'char `(+ ,ptr (u 3)))))
  .ld-packed-s8x4-f32:
    (lambda (ptr) `(call float4 (call float ,(.call self .ld-ro 'char ptr))
                                (call float ,(.call self .ld-ro 'char `(+ ,ptr (u 1))))
                                (call float ,(.call self .ld-ro 'char `(+ ,ptr (u 2))))
                                (call float ,(.call self .ld-ro 'char `(+ ,ptr (u 3))))))
  ;; 2B-aligned packed 32-bit / 64-bit loads for 210B Q6_K superblocks
  ;; (`Q6kContiguousBurstZeroModGqaAndB1TapeIsolationLaw.lean` Section 1).
  .ld-packed-u16x2:
    (lambda (ptr)
      `(bit-or (call uint ,(.call self .ld-ro 'ushort ptr))
               (shl (call uint ,(.call self .ld-ro 'ushort `(+ ,ptr (u 2)))) (u 16))))
  .ld-packed-u16x4:
    (lambda (ptr)
      `(call uint2 ,(.call self .ld-packed-u16x2 ptr)
                   ,(.call self .ld-packed-u16x2 `(+ ,ptr (u 4)))))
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
  .mma-mul:     (lambda (dst a b) `(call-stmt mma_mul_8x8 ,dst ,a ,b))
  .mma-store:   (lambda (acc ptr stride col row)
                  (%check-lowering-stride! "TileLoweringBase.mma-store" stride)
                  `(call-stmt mma_store_8x8 ,acc ,ptr (int ,stride) ,col ,row))
  .mma-s8-m16n8k32:
                (lambda (d0 d1 d2 d3 a0 a1 a2 a3 b0 b1 c0 c1 c2 c3)
                  `(call-stmt mma_s8_m16n8k32 ,d0 ,d1 ,d2 ,d3 ,a0 ,a1 ,a2 ,a3 ,b0 ,b1 ,c0 ,c1 ,c2 ,c3))
  .cast-ro:     (lambda (elem ptr) `(cast ,(.call self .gptr-ro elem) ,ptr))
  .local-arr:   (lambda (ty name len)
                  (%check-lowering-len! "TileLoweringBase.local-arr" len)
                  `(local-array ,ty ,name ,len))
  .local-sync:  (lambda () '(local-barrier))
  .warp-sync:   (lambda () (.call self .local-sync))
  .warp-sum:    (lambda (expr) `(call warp_sum ,expr))
  .warp-max:    (lambda (expr) `(call warp_max ,expr))
  .warp-min:    (lambda (expr) `(call warp_min ,expr))
  .warp-xor:    (lambda (expr mask) `(call warp_shuffle_xor ,expr ,mask))
  .warp-down:   (lambda (expr delta) `(warp-shfl-down ,expr ,delta))
  .warp-bcast-op:(lambda (expr lane) `(warp-bcast ,expr ,lane))
  .u16-as-f16:  (lambda (u16-expr) `(call float (call-t as_type (half) ,u16-expr)))
  .u16-as-f16r: (lambda (u16-expr) `(call-t as_type (half) ,u16-expr))
  .u32-as-f16x2:(lambda (u32-expr) `(call-t as_type (half2) ,u32-expr))
  .dot:         (lambda (a b) `(call dot ,a ,b))
  .gid-1d:      (lambda () 'tgid)
  .gid-x:       (lambda () '(field tgid x))
  .gid-y:       (lambda () '(field tgid y))
  .tid-x:       (lambda () '(field tid x))
  .tid-y:       (lambda () '(field tid y))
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
