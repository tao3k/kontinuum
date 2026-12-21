;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang Native NPU Bulk-Pipe Lowering (`kernel/s-tile-lang/lowering-npu.ss`,
;;; split from `lowering.ss`).
;;; Huawei Ascend DaVinci 910B/910C 5-tier SRAM, 16x16x16 Cube fractal, 256B Vector
;;; SIMD, directed SetFlag/WaitFlag, and 1 AIC : 2 AIV spatial disaggregation.

(import (only-in :clan/poo/object .def .call)
        "./npu-memory.ss"
        "./lowering-base.ss")

(export AscendPipeTileLowering.)

;; Huawei Ascend DaVinci Native Bulk-Tile + Directed 5-Pipeline Lowering.
;; Inherits `BulkPipeTileLoweringBase.` directly (ZERO SIMT `warp-size`, ZERO
;; pseudo-SIMT `kont_ascend_lane_id`, ZERO global `pipe_barrier(PIPE_ALL)`).
;; Enforces compile-time 5-tier memory routing (`gm -> l1 -> l0a/l0b -> l0c -> fix -> ub`),
;; 32B/512B/1024B alignment, 16x16x16 Cube fractal Mmad, and `1 AIC : 2 AIV` spatial split.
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
