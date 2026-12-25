;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Backend-Agnostic POO Pre-Scaled Half-Weight Quant Prototypes (`sX[8][264]`)
;;; (`kernel/tile-pipeline/features/graph-ast/sxhalf-quant-formats.ss`, ADR-0165).
;;;
;;; ZERO raw vendor GPU tokens (enforced by `dev/check-actuator-boundary.ss`);
;;; lowers identically across Metal, CUDA, ROCm, Ascend CANN, and Vulkan.

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats)

(export
  +sx-stride+
  +sx-elems+
  %emit-sx-load-linear
  %emit-sx-load-moe
  %emit-sx-compute
  SxQuantBase.
  SxQ4Zero.
  SxQ5Zero.
  SxQ8Zero.
  SxQ4K.
  SxQ5K.
  SxIQ4XS.
  SxQ6K.
  SxBF16.
  SxPTQ1.)

(def +sx-stride+ 264)
(def +sx-elems+  2112) ;; 8 * 264 halfs = 4,224 bytes (bank-conflict-free!)

;; Cooperative 256-thread load of `sX[0..7][0..255]` from global FP32 `X[b0..b0+7][k0..k0+255]`.
;; Supports arbitrary `K` (multiple of 32) via `(k0 + a_off < K)` guard (Lean Thm 1).
(def (%emit-sx-load-linear L x-sym k-sym k0-sym b0-sym b-sym)
  `((if (and (< (+ ,b0-sym a_row) ,b-sym) (< (+ ,k0-sym a_off) ,k-sym))
      ((decl ,(.call L .gptr-ro 'float) xp
             (+ (+ ,x-sym (* (call ulong (+ ,b0-sym a_row)) (call ulong ,k-sym)))
                (+ ,k0-sym a_off)))
       (decl uint sd (+ (* a_row (u ,+sx-stride+)) a_off))
       ,(.call L .st-local 'half4 `(+ sX sd)        (.call L .f32x4->f16x4 (.call L .ld-ro 'float4 'xp)))
       ,(.call L .st-local 'half4 `(+ sX (+ sd (u 4))) (.call L .f32x4->f16x4 (.call L .ld-ro 'float4 `(+ xp (u 4)))))))
    ,(.call L .local-sync)))

;; Cooperative 256-thread load of `sX[0..7][0..255]` for indirect MoE bucket slots `[c0 .. min(cnt, c0+8))`.
(def (%emit-sx-load-moe L x-sym k-sym k0-sym idx-expr c0-sym cnt-sym)
  `((if (and (< (+ ,c0-sym a_row) ,cnt-sym) (< (+ ,k0-sym a_off) ,k-sym))
      ((decl uint mrow ,idx-expr)
       (decl ,(.call L .gptr-ro 'float) xp
             (+ (+ ,x-sym (* (call ulong mrow) (call ulong ,k-sym)))
                (+ ,k0-sym a_off)))
       (decl uint sd (+ (* a_row (u ,+sx-stride+)) a_off))
       ,(.call L .st-local 'half4 `(+ sX sd)        (.call L .f32x4->f16x4 (.call L .ld-ro 'float4 'xp)))
       ,(.call L .st-local 'half4 `(+ sX (+ sd (u 4))) (.call L .f32x4->f16x4 (.call L .ld-ro 'float4 `(+ xp (u 4)))))))
    ,(.call L .local-sync)))

;; Pre-scaled K-quant 32-bit aligned scale/min unpack (exact GGML Q4_K/Q5_K layout!).
(def (%sx-k-scale-stmts tag)
  (let ((w0 (%sym "sw0_" tag)) (w1 (%sym "sw1_" tag)) (w2 (%sym "sw2_" tag))
        (d (%sym "d_" tag)) (dm (%sym "dm_" tag)))
    `((decl uint sc0 (?: (< pair (u 2))
                         (bit-and (shr ,w0 sh_p) (u 63))
                         (bit-or (bit-and (shr ,w2 sh_p) (u 15))
                                 (shl (bit-and (shr ,w0 (+ sh_p (u 6))) (u 3)) (u 4)))))
      (decl uint m0  (?: (< pair (u 2))
                         (bit-and (shr ,w1 sh_p) (u 63))
                         (bit-or (bit-and (shr ,w2 (+ sh_p (u 4))) (u 15))
                                 (shl (bit-and (shr ,w1 (+ sh_p (u 6))) (u 3)) (u 4)))))
      (decl uint sc1 (?: (< pair (u 2))
                         (bit-and (shr ,w0 (+ sh_p (u 8))) (u 63))
                         (bit-or (bit-and (shr ,w2 (+ sh_p (u 8))) (u 15))
                                 (shl (bit-and (shr ,w0 (+ sh_p (u 14))) (u 3)) (u 4)))))
      (decl uint m1  (?: (< pair (u 2))
                         (bit-and (shr ,w1 (+ sh_p (u 8))) (u 63))
                         (bit-or (bit-and (shr ,w2 (+ sh_p (u 12))) (u 15))
                                 (shl (bit-and (shr ,w1 (+ sh_p (u 14))) (u 3)) (u 4)))))
      (decl float ds0 (* ,d  (call float sc0)))
      (decl float dm0 (* ,dm (call float m0)))
      (decl float ds1 (* ,d  (call float sc1)))
      (decl float dm1 (* ,dm (call float m1))))))

;;; =========================================================================
;;; 1. POO Pre-Scaled Half-Weight Quant Prototypes (`sX[8][264]` Readers)
;;;    Each prototype unpacks row `tag` directly into pre-scaled half vectors
;;;    so the inner `m = 0..7` loop does ZERO scale/min/xs overhead!
;;; =========================================================================

(.def (SxQuantBase. self)
  name:       "abstract"
  type-id:    0
  blk-shift:  8
  blk-bytes:  144
  sub-block?: #f ;; #t for 32-elem formats (Q4_0, Q8_0, BF16) that need `(b < nb)` tail guard
  two-half-blocks?: #f
  .lane-init: (lambda () '())
  .blk-expr:  (lambda (_k0) '(shr k0 (int 8)))
  .unpack-row:(lambda (_L _tag _row-ptr _blk-sym) '())
  .dot-m:     (lambda (_L _tag _m) '(f 0.0)))

;; Q4_0 (tt=2): 32 elems / 18B, 8 blocks/warp = 144B contiguous!
(.def (SxQ4Zero. self [SxQuantBase.])
  name:       "q4_0"
  type-id:    2
  blk-shift:  5
  blk-bytes:  18
  sub-block?: #t
  .lane-init: (lambda ()
                '((decl uint blk0 (shr lane (int 2)))
                  (decl uint off  (* (bit-and lane (u 3)) (u 4)))
                  (decl uint xoff (+ (* blk0 (u 32)) off))))
  .blk-expr:  (lambda (k0) `(+ (shr ,k0 (int 5)) blk0))
  .unpack-row:
   (lambda (L tag row-ptr blk-sym)
     (let ((bp (%sym "bp_" tag)) (d (%sym "dh_" tag)) (w0 (%sym "w0_" tag)) (w1 (%sym "w1_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,bp (+ ,row-ptr (* (call ulong ,blk-sym) (ul 18))))
         (decl half   ,d  ,(.call L .ld-f16-raw bp))
         (decl ushort ,w0 ,(.call L .ld-ro 'ushort `(+ (+ ,bp (u 2)) off)))
         (decl ushort ,w1 ,(.call L .ld-ro 'ushort `(+ (+ ,bp (u 4)) off)))
         (decl half4 ,(%sym "lo_" tag)
               (* (- (call half4 (bit-and ,w0 (u 15)) (bit-and (shr ,w0 (u 8)) (u 15))
                                 (bit-and ,w1 (u 15)) (bit-and (shr ,w1 (u 8)) (u 15)))
                     (half 8.0))
                  ,d))
         (decl half4 ,(%sym "hi_" tag)
               (* (- (call half4 (bit-and (shr ,w0 (u 4)) (u 15)) (shr ,w0 (u 12))
                                 (bit-and (shr ,w1 (u 4)) (u 15)) (shr ,w1 (u 12)))
                     (half 8.0))
                  ,d)))))
  .dot-m:
   (lambda (L tag m)
     (.call L .f16->f32
            `(+ ,(.call L .dot (%sym "lo_" tag) (%sym "xl_" m))
                ,(.call L .dot (%sym "hi_" tag) (%sym "xh_" m))))))

;; Q5_0 (tt=6): 32 elems / 22B (strict 2B-aligned), 8 blocks/warp = 176B contiguous!
;; Formally verified in `CoalescedIndirectSxHalfTileSafety.lean`: 4 lanes/block
;; (`blk0 = lane >> 2`, `off = (lane & 3) * 4`), lo at `xoff+0..3`, hi at `xoff+16..19`.
(.def (SxQ5Zero. self [SxQuantBase.])
  name:       "q5_0"
  type-id:    6
  blk-shift:  5
  blk-bytes:  22
  sub-block?: #t
  .lane-init: (lambda ()
                '((decl uint blk0 (shr lane (int 2)))
                  (decl uint off  (* (bit-and lane (u 3)) (u 4)))
                  (decl uint xoff (+ (* blk0 (u 32)) off))))
  .blk-expr:  (lambda (k0) `(+ (shr ,k0 (int 5)) blk0))
  .unpack-row:
   (lambda (L tag row-ptr blk-sym)
     (let ((bp (%sym "bp_" tag)) (d (%sym "dh_" tag))
           (qh (%sym "qh_" tag)) (hlo (%sym "hlo_" tag)) (hhi (%sym "hhi_" tag))
           (w0 (%sym "w0_" tag)) (w1 (%sym "w1_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,bp (+ ,row-ptr (* (call ulong ,blk-sym) (ul 22))))
         (decl half   ,d   ,(.call L .ld-f16-raw bp))
         (decl uint   ,qh  (bit-or (call uint ,(.call L .ld-ro 'ushort `(+ ,bp (u 2))))
                                   (shl (call uint ,(.call L .ld-ro 'ushort `(+ ,bp (u 4)))) (u 16))))
         (decl uint   ,hlo (shr ,qh off))
         (decl uint   ,hhi (shr ,qh (+ off (u 16))))
         (decl ushort ,w0  ,(.call L .ld-ro 'ushort `(+ (+ ,bp (u 6)) off)))
         (decl ushort ,w1  ,(.call L .ld-ro 'ushort `(+ (+ ,bp (u 8)) off)))
         (decl half4 ,(%sym "lo_" tag)
               (* (- (call half4
                       (bit-or (bit-and ,w0 (u 15))        (bit-and (shl ,hlo (u 4)) (u 16)))
                       (bit-or (bit-and (shr ,w0 (u 8)) (u 15)) (bit-and (shl ,hlo (u 3)) (u 16)))
                       (bit-or (bit-and ,w1 (u 15))        (bit-and (shl ,hlo (u 2)) (u 16)))
                       (bit-or (bit-and (shr ,w1 (u 8)) (u 15)) (bit-and (shl ,hlo (u 1)) (u 16))))
                     (half 16.0))
                  ,d))
         (decl half4 ,(%sym "hi_" tag)
               (* (- (call half4
                       (bit-or (bit-and (shr ,w0 (u 4)) (u 15)) (bit-and (shl ,hhi (u 4)) (u 16)))
                       (bit-or (shr ,w0 (u 12))                 (bit-and (shl ,hhi (u 3)) (u 16)))
                       (bit-or (bit-and (shr ,w1 (u 4)) (u 15)) (bit-and (shl ,hhi (u 2)) (u 16)))
                       (bit-or (shr ,w1 (u 12))                 (bit-and (shl ,hhi (u 1)) (u 16))))
                     (half 16.0))
                  ,d)))))
  .dot-m:
   (lambda (L tag m)
     (.call L .f16->f32
            `(+ ,(.call L .dot (%sym "lo_" tag) (%sym "xl_" m))
                ,(.call L .dot (%sym "hi_" tag) (%sym "xh_" m))))))

;; Q8_0 (tt=8): 32 elems / 34B, 8 blocks/warp = 272B contiguous per warp pass.
(.def (SxQ8Zero. self [SxQuantBase.])
  name:       "q8_0"
  type-id:    8
  blk-shift:  5
  blk-bytes:  34
  sub-block?: #t
  .lane-init: (lambda ()
                '((decl uint blk0 (shr lane (int 2)))
                  (decl uint off  (* (bit-and lane (u 3)) (u 8)))
                  (decl uint xoff (+ (* blk0 (u 32)) off))))
  .blk-expr:  (lambda (k0) `(+ (shr ,k0 (int 5)) blk0))
  .unpack-row:
   (lambda (L tag row-ptr blk-sym)
     (let ((bp (%sym "bp_" tag)) (d (%sym "dh_" tag)) (qs (%sym "qs_" tag)))
       (if (.@ L has-packed-char4?)
         `((decl ,(.call L .gptr-ro 'uchar) ,bp (+ ,row-ptr (* (call ulong ,blk-sym) (ul 34))))
           (decl half ,d ,(.call L .ld-f16-raw bp))
           (decl ,(.call L .gptr-ro 'uchar) ,qs (+ (+ ,bp (u 2)) off))
           (decl half4 ,(%sym "lo_" tag) (* ,(.call L .ld-packed-s8x4-f16 qs) ,d))
           (decl half4 ,(%sym "hi_" tag) (* ,(.call L .ld-packed-s8x4-f16 `(+ ,qs (u 4))) ,d)))
         `((decl ,(.call L .gptr-ro 'uchar) ,bp (+ ,row-ptr (* (call ulong ,blk-sym) (ul 34))))
           (decl half ,d ,(.call L .ld-f16-raw bp))
           (decl ,(.call L .gptr-ro 'char) ,qs ,(.call L .cast-ro 'char `(+ (+ ,bp (u 2)) off)))
           (decl half4 ,(%sym "lo_" tag)
                 (* (call half4 (ref ,qs (int 0)) (ref ,qs (int 1)) (ref ,qs (int 2)) (ref ,qs (int 3))) ,d))
           (decl half4 ,(%sym "hi_" tag)
                 (* (call half4 (ref ,qs (int 4)) (ref ,qs (int 5)) (ref ,qs (int 6)) (ref ,qs (int 7))) ,d))))))
  .dot-m:
   (lambda (L tag m)
     (.call L .f16->f32
            `(+ ,(.call L .dot (%sym "lo_" tag) (%sym "xl_" m))
                ,(.call L .dot (%sym "hi_" tag) (%sym "xh_" m))))))

;; Q4_K (tt=12): 256 elems / 144B, 1 superblock/warp! Pre-scaled `lo = q*ds0 - dm0`!
(.def (SxQ4K. self [SxQuantBase.])
  name:       "q4_k"
  type-id:    12
  blk-shift:  8
  blk-bytes:  144
  sub-block?: #f
  .lane-init: (lambda ()
                '((decl uint pair (shr lane (int 3)))
                  (decl uint off  (* (bit-and lane (u 7)) (u 4)))
                  (decl uint sh_p (* (bit-and pair (u 1)) (u 16)))
                  (decl uint xoff (+ (* pair (u 64)) off))))
  .blk-expr:  (lambda (k0) `(shr ,k0 (int 8)))
  .unpack-row:
   (lambda (L tag row-ptr blk-sym)
     (let ((p (%sym "bp_" tag)) (q32 (%sym "q32_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p (+ ,row-ptr (* (call ulong ,blk-sym) (ul 144))))
         (decl float ,(%sym "d_" tag)   ,(.call L .ld-f16 p))
         (decl float ,(%sym "dm_" tag)  ,(.call L .ld-f16 `(+ ,p (u 2))))
         (decl uint  ,(%sym "sw0_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 4))))
         (decl uint  ,(%sym "sw1_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 8))))
         (decl uint  ,(%sym "sw2_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 12))))
         (decl uint  ,q32 ,(.call L .ld-ro 'uint `(+ (+ (+ ,p (u 16)) (* pair (u 32))) off)))
         (decl float4 ,(%sym "lo_" tag))
         (decl float4 ,(%sym "hi_" tag))
         (scope
           ,@(%sx-k-scale-stmts tag)
           (set! ,(%sym "lo_" tag)
                 (- (* (call float4 (bit-and ,q32 (u 15)) (bit-and (shr ,q32 (u 8)) (u 15))
                                    (bit-and (shr ,q32 (u 16)) (u 15)) (bit-and (shr ,q32 (u 24)) (u 15)))
                       ds0)
                    dm0))
           (set! ,(%sym "hi_" tag)
                 (- (* (call float4 (bit-and (shr ,q32 (u 4)) (u 15)) (bit-and (shr ,q32 (u 12)) (u 15))
                                    (bit-and (shr ,q32 (u 20)) (u 15)) (bit-and (shr ,q32 (u 28)) (u 15)))
                       ds1)
                    dm1))))))
  .dot-m:
   (lambda (L tag m)
     `(+ ,(.call L .dot (%sym "lo_" tag) `(call float4 ,(%sym "xl_" m)))
         ,(.call L .dot (%sym "hi_" tag) `(call float4 ,(%sym "xh_" m))))))

;; Q5_K (tt=13): 256 elems / 176B, 1 superblock/warp! Pre-scaled `lo/hi`!
(.def (SxQ5K. self [SxQ4K.])
  name:       "q5_k"
  type-id:    13
  blk-bytes:  176
  .lane-init: (lambda ()
                '((decl uint pair (shr lane (int 3)))
                  (decl uint off  (* (bit-and lane (u 7)) (u 4)))
                  (decl uint sh_p (* (bit-and pair (u 1)) (u 16)))
                  (decl uint ib0  (* pair (u 2)))
                  (decl uint xoff (+ (* pair (u 64)) off))))
  .unpack-row:
   (lambda (L tag row-ptr blk-sym)
     (let ((p (%sym "bp_" tag)) (q32 (%sym "q32_" tag)) (qh (%sym "qh_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p (+ ,row-ptr (* (call ulong ,blk-sym) (ul 176))))
         (decl float ,(%sym "d_" tag)   ,(.call L .ld-f16 p))
         (decl float ,(%sym "dm_" tag)  ,(.call L .ld-f16 `(+ ,p (u 2))))
         (decl uint  ,(%sym "sw0_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 4))))
         (decl uint  ,(%sym "sw1_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 8))))
         (decl uint  ,(%sym "sw2_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 12))))
         (decl uint  ,qh  ,(.call L .ld-ro 'uint `(+ (+ ,p (u 16)) off)))
         (decl uint  ,q32 ,(.call L .ld-ro 'uint `(+ (+ (+ ,p (u 48)) (* pair (u 32))) off)))
         (decl float4 ,(%sym "lo_" tag))
         (decl float4 ,(%sym "hi_" tag))
         (scope
           ,@(%sx-k-scale-stmts tag)
           (decl uint qh0 (shr ,qh ib0))
           (decl uint qh1 (shr qh0 (u 1)))
           (set! ,(%sym "lo_" tag)
                 (- (* (call float4
                         (bit-or (bit-and ,q32 (u 15))             (shl (bit-and qh0 (u 1)) (u 4)))
                         (bit-or (bit-and (shr ,q32 (u 8)) (u 15)) (shl (bit-and (shr qh0 (u 8)) (u 1)) (u 4)))
                         (bit-or (bit-and (shr ,q32 (u 16)) (u 15)) (shl (bit-and (shr qh0 (u 16)) (u 1)) (u 4)))
                         (bit-or (bit-and (shr ,q32 (u 24)) (u 15)) (shl (bit-and (shr qh0 (u 24)) (u 1)) (u 4))))
                       ds0)
                    dm0))
           (set! ,(%sym "hi_" tag)
                 (- (* (call float4
                         (bit-or (bit-and (shr ,q32 (u 4)) (u 15))  (shl (bit-and qh1 (u 1)) (u 4)))
                         (bit-or (bit-and (shr ,q32 (u 12)) (u 15)) (shl (bit-and (shr qh1 (u 8)) (u 1)) (u 4)))
                         (bit-or (bit-and (shr ,q32 (u 20)) (u 15)) (shl (bit-and (shr qh1 (u 16)) (u 1)) (u 4)))
                         (bit-or (bit-and (shr ,q32 (u 28)) (u 15)) (shl (bit-and (shr qh1 (u 24)) (u 1)) (u 4))))
                       ds1)
                    dm1)))))))

;; IQ4_XS (tt=23): 256 elems / 136B, 1 superblock/warp! Zero 8x header re-decode!
(.def (SxIQ4XS. self [SxQuantBase.])
  name:       "iq4xs"
  type-id:    23
  blk-shift:  8
  blk-bytes:  136
  sub-block?: #f
  .lane-init: (lambda ()
                '((decl uint ib   (shr lane (int 2)))
                  (decl uint off  (* (bit-and lane (u 3)) (u 4)))
                  (decl uint xoff (+ (* ib (u 32)) off))))
  .blk-expr:  (lambda (k0) `(shr ,k0 (int 8)))
  .unpack-row:
   (lambda (L tag row-ptr blk-sym)
     (let ((p (%sym "bp_" tag)) (q32 (%sym "q32_" tag)) (hd (%sym "hd_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p (+ ,row-ptr (* (call ulong ,blk-sym) (ul 136))))
         (decl uint  ,q32 ,(.call L .ld-ro 'uint `(+ (+ (+ ,p (u 8)) (* ib (u 16))) off)))
         (decl uint2 ,hd  ,(.call L .ld-ro 'uint2 p))
         (decl half4 ,(%sym "lo_" tag))
         (decl half4 ,(%sym "hi_" tag))
         (scope
           (decl float d    ,(.call L .u16-as-f16 `(call ushort (field ,hd x))))
           (decl uint  sh   (shr (field ,hd x) (u 16)))
           (decl uint  sl32 (field ,hd y))
           (decl uint  s_lo (bit-and (shr sl32 (* ib (u 4))) (u 15)))
           (decl uint  s_hi (shl (bit-and (shr sh (* ib (u 2))) (u 3)) (u 4)))
           (decl half  dl   (call half (* d (call float (- (call int (bit-or s_lo s_hi)) (int 32))))))
           (set! ,(%sym "lo_" tag)
                 (* (call half4
                      (ref kMgIq4Nl (bit-and ,q32 (u 15)))
                      (ref kMgIq4Nl (bit-and (shr ,q32 (u 8)) (u 15)))
                      (ref kMgIq4Nl (bit-and (shr ,q32 (u 16)) (u 15)))
                      (ref kMgIq4Nl (bit-and (shr ,q32 (u 24)) (u 15))))
                    dl))
           (set! ,(%sym "hi_" tag)
                 (* (call half4
                      (ref kMgIq4Nl (bit-and (shr ,q32 (u 4)) (u 15)))
                      (ref kMgIq4Nl (bit-and (shr ,q32 (u 12)) (u 15)))
                      (ref kMgIq4Nl (bit-and (shr ,q32 (u 20)) (u 15)))
                      (ref kMgIq4Nl (bit-and (shr ,q32 (u 28)) (u 15))))
                    dl))))))
  .dot-m:
   (lambda (L tag m)
     (.call L .f16->f32
            `(+ ,(.call L .dot (%sym "lo_" tag) (%sym "xl_" m))
                ,(.call L .dot (%sym "hi_" tag) (%sym "xh_" m))))))

;; Q6_K (tt=14): 256 elems / 210B, 1 superblock/warp! 4 pre-scaled half2 vectors!
(.def (SxQ6K. self [SxQuantBase.])
  name:       "q6_k"
  type-id:    14
  blk-shift:  8
  blk-bytes:  210
  sub-block?: #f
  .lane-init: (lambda ()
                '((decl uint hi_i (shr lane (int 4)))
                  (decl uint sub  (bit-and lane (u 15)))
                  (decl uint off  (* sub (u 2)))
                  (decl uint is   (shr sub (int 3)))
                  (decl uint xoff (+ (* hi_i (u 128)) off))))
  .blk-expr:  (lambda (k0) `(shr ,k0 (int 8)))
  .unpack-row:
   (lambda (L tag row-ptr blk-sym)
     (let ((p (%sym "bp_" tag)) (ql (%sym "qlp_" tag)) (scp (%sym "scp_" tag))
           (ql0 (%sym "ql0_" tag)) (ql1 (%sym "ql1_" tag)) (qhb (%sym "qhb_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p (+ ,row-ptr (* (call ulong ,blk-sym) (ul 210))))
         (decl float  ,(%sym "d_" tag) ,(.call L .ld-f16 `(+ ,p (u 208))))
         (decl ,(.call L .gptr-ro 'uchar) ,ql (+ (+ ,p (* hi_i (u 64))) off))
         (decl ushort ,ql0 ,(.call L .ld-ro 'ushort ql))
         (decl ushort ,ql1 ,(.call L .ld-ro 'ushort `(+ ,ql (u 32))))
         (decl ushort ,qhb ,(.call L .ld-ro 'ushort `(+ (+ (+ ,p (u 128)) (* hi_i (u 32))) off)))
         (decl ,(.call L .gptr-ro 'char) ,scp ,(.call L .cast-ro 'char `(+ (+ (+ ,p (u 192)) (* hi_i (u 8))) is)))
         (decl float2 ,(%sym "q0_" tag)) (decl float2 ,(%sym "q1_" tag))
         (decl float2 ,(%sym "q2_" tag)) (decl float2 ,(%sym "q3_" tag))
         (scope
           (decl float d ,(%sym "d_" tag))
           (set! ,(%sym "q0_" tag)
                 (* (call float2
                      (- (call int (bit-or (bit-and ,ql0 (u 15)) (shl (bit-and (shr ,qhb (u 0)) (u 3)) (u 4)))) (int 32))
                      (- (call int (bit-or (bit-and (shr ,ql0 (u 8)) (u 15)) (shl (bit-and (shr ,qhb (u 8)) (u 3)) (u 4)))) (int 32)))
                    (* d (call float (ref ,scp (int 0))))))
           (set! ,(%sym "q1_" tag)
                 (* (call float2
                      (- (call int (bit-or (bit-and ,ql1 (u 15)) (shl (bit-and (shr ,qhb (u 2)) (u 3)) (u 4)))) (int 32))
                      (- (call int (bit-or (bit-and (shr ,ql1 (u 8)) (u 15)) (shl (bit-and (shr ,qhb (u 10)) (u 3)) (u 4)))) (int 32)))
                    (* d (call float (ref ,scp (int 2))))))
           (set! ,(%sym "q2_" tag)
                 (* (call float2
                      (- (call int (bit-or (bit-and (shr ,ql0 (u 4)) (u 15)) (shl (bit-and (shr ,qhb (u 4)) (u 3)) (u 4)))) (int 32))
                      (- (call int (bit-or (bit-and (shr ,ql0 (u 12)) (u 15)) (shl (bit-and (shr ,qhb (u 12)) (u 3)) (u 4)))) (int 32)))
                    (* d (call float (ref ,scp (int 4))))))
           (set! ,(%sym "q3_" tag)
                 (* (call float2
                      (- (call int (bit-or (bit-and (shr ,ql1 (u 4)) (u 15)) (shl (bit-and (shr ,qhb (u 6)) (u 3)) (u 4)))) (int 32))
                      (- (call int (bit-or (bit-and (shr ,ql1 (u 12)) (u 15)) (shl (bit-and (shr ,qhb (u 14)) (u 3)) (u 4)))) (int 32)))
                    (* d (call float (ref ,scp (int 6))))))))))
  .dot-m:
   (lambda (L tag m)
     `(+ (+ ,(.call L .dot (%sym "q0_" tag) `(call float2 ,(%sym "x0_" m)))
            ,(.call L .dot (%sym "q1_" tag) `(call float2 ,(%sym "x1_" m))))
         (+ ,(.call L .dot (%sym "q2_" tag) `(call float2 ,(%sym "x2_" m)))
            ,(.call L .dot (%sym "q3_" tag) `(call float2 ,(%sym "x3_" m)))))))

;; BF16 (tt=30): 2B/elem, 8 elems/lane = 256 elems/warp (`512B` contiguous!).
(.def (SxBF16. self [SxQuantBase.])
  name:       "bf16"
  type-id:    30
  blk-shift:  3
  blk-bytes:  16
  sub-block?: #t
  .lane-init: (lambda ()
                '((decl uint xoff (* lane (u 8)))))
  .blk-expr:  (lambda (k0) `(+ (shr ,k0 (int 3)) lane))
  .unpack-row:
   (lambda (L tag row-ptr blk-sym)
     (let ((p (%sym "bp_" tag)) (u0 (%sym "u0_" tag)) (u1 (%sym "u1_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p (+ ,row-ptr (* (call ulong ,blk-sym) (ul 16))))
         (decl ushort4 ,u0 ,(.call L .ld-ro 'ushort4 p))
         (decl ushort4 ,u1 ,(.call L .ld-ro 'ushort4 `(+ ,p (u 8))))
         (decl half4 ,(%sym "lo_" tag)
               ,(.call L .f32x4->f16x4
                       `(call float4
                          (call-t as_type (float) (shl (call uint (field ,u0 x)) (u 16)))
                          (call-t as_type (float) (shl (call uint (field ,u0 y)) (u 16)))
                          (call-t as_type (float) (shl (call uint (field ,u0 z)) (u 16)))
                          (call-t as_type (float) (shl (call uint (field ,u0 w)) (u 16))))))
         (decl half4 ,(%sym "hi_" tag)
               ,(.call L .f32x4->f16x4
                       `(call float4
                          (call-t as_type (float) (shl (call uint (field ,u1 x)) (u 16)))
                          (call-t as_type (float) (shl (call uint (field ,u1 y)) (u 16)))
                          (call-t as_type (float) (shl (call uint (field ,u1 z)) (u 16)))
                          (call-t as_type (float) (shl (call uint (field ,u1 w)) (u 16)))))))))
  .dot-m:
   (lambda (L tag m)
     (.call L .f16->f32
            `(+ ,(.call L .dot (%sym "lo_" tag) (%sym "xl_" m))
                ,(.call L .dot (%sym "hi_" tag) (%sym "xh_" m))))))

;; PTQ1_0 (tt=143): 128 ternary weights / 28B -> TWO 128-weight blocks per 256-elem sX tile!
(.def (SxPTQ1. self [SxQuantBase.])
  name:       "ptq1"
  type-id:    143
  blk-shift:  7
  blk-bytes:  28
  sub-block?: #t
  two-half-blocks?: #t
  .lane-init:
   (lambda ()
     '((decl uint b_off  (?: (< lane (u 26)) lane (u 0)))
       (decl uint x_base (?: (< lane (u 16)) lane
                             (?: (< lane (u 24)) (+ (u 80) (- lane (u 16)))
                                 (?: (< lane (u 26)) (+ (u 120) (- lane (u 24))) (u 0)))))
       (decl uint x_str  (?: (< lane (u 16)) (u 16) (?: (< lane (u 24)) (u 8) (u 2))))
       (decl float m_act (?: (< lane (u 26)) (f 1.0) (f 0.0)))
       (decl float m_5   (?: (< lane (u 24)) (f 1.0) (f 0.0)))))
  .blk-expr:  (lambda (k0) `(shr ,k0 (int 7)))
  .unpack-row:
   (lambda (L tag row-ptr blk-sym)
     (let ((p (%sym "bp_" tag)) (qb (%sym "qb_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p (+ ,row-ptr (* (call ulong ,blk-sym) (ul 28))))
         (decl float ,(%sym "d_" tag) ,(.call L .ld-f16 `(+ ,p (u 26))))
         (decl uint  ,qb (call uint (ref ,p b_off)))
         (decl float ,(%sym "t0_" tag) (* (call float (- (call int (shr (* ,qb (u 3)) (u 8))) (int 1))) m_act))
         (decl float ,(%sym "t1_" tag) (* (call float (- (call int (shr (* (bit-and (* ,qb (u 3))  (u 255)) (u 3)) (u 8))) (int 1))) m_act))
         (decl float ,(%sym "t2_" tag) (* (call float (- (call int (shr (* (bit-and (* ,qb (u 9))  (u 255)) (u 3)) (u 8))) (int 1))) m_act))
         (decl float ,(%sym "t3_" tag) (* (call float (- (call int (shr (* (bit-and (* ,qb (u 27)) (u 255)) (u 3)) (u 8))) (int 1))) m_act))
         (decl float ,(%sym "t4_" tag) (* (call float (- (call int (shr (* (bit-and (* ,qb (u 81)) (u 255)) (u 3)) (u 8))) (int 1))) m_5)))))
  .dot-m:
   (lambda (_L tag m)
     `(* ,(%sym "d_" tag)
         (+ (+ (+ (* ,(%sym "t0_" tag) ,(%sym "x0_" m)) (* ,(%sym "t1_" tag) ,(%sym "x1_" m)))
               (+ (* ,(%sym "t2_" tag) ,(%sym "x2_" m)) (* ,(%sym "t3_" tag) ,(%sym "x3_" m))))
            (* ,(%sym "t4_" tag) ,(%sym "x4_" m))))))

;; Load local `sX` slice for token slot `m` matching format `Q`'s layout.
(def (%emit-sx-read-m Q L m (sx-half-off 0))
  (let ((base `(+ sX (+ (* (u ,m) (u ,+sx-stride+)) ,(if (= sx-half-off 0) 'xoff `(+ xoff (u ,sx-half-off))))))
        (nm (.@ Q name)))
    (cond
      ((string=? nm "ptq1")
       (let ((pb `(+ (+ sX (+ (* (u ,m) (u ,+sx-stride+)) (u ,sx-half-off))) x_base)))
         `((decl float ,(%sym "x0_" m) ,(.call L .f16->f32 `(ref ,pb (u 0))))
           (decl float ,(%sym "x1_" m) ,(.call L .f16->f32 `(ref ,pb x_str)))
           (decl float ,(%sym "x2_" m) ,(.call L .f16->f32 `(ref ,pb (* x_str (u 2)))))
           (decl float ,(%sym "x3_" m) ,(.call L .f16->f32 `(ref ,pb (* x_str (u 3)))))
           (decl float ,(%sym "x4_" m) (?: (< lane (u 24)) ,(.call L .f16->f32 `(ref ,pb (* x_str (u 4)))) (f 0.0))))))
      ((string=? nm "q6_k")
       `((decl half2 ,(%sym "x0_" m) ,(.call L .ld-local 'half2 base))
         (decl half2 ,(%sym "x1_" m) ,(.call L .ld-local 'half2 `(+ ,base (u 32))))
         (decl half2 ,(%sym "x2_" m) ,(.call L .ld-local 'half2 `(+ ,base (u 64))))
         (decl half2 ,(%sym "x3_" m) ,(.call L .ld-local 'half2 `(+ ,base (u 96))))))
      ((or (string=? nm "q8_0") (string=? nm "bf16"))
       `((decl half4 ,(%sym "xl_" m) ,(.call L .ld-local 'half4 base))
         (decl half4 ,(%sym "xh_" m) ,(.call L .ld-local 'half4 `(+ ,base (u 4))))))
      ((or (string=? nm "q4_k") (string=? nm "q5_k"))
       `((decl half4 ,(%sym "xl_" m) ,(.call L .ld-local 'half4 base))
         (decl half4 ,(%sym "xh_" m) ,(.call L .ld-local 'half4 `(+ ,base (u 32))))))
      (else ;; q4_0, iq4xs: lo at +0, hi at +16
       `((decl half4 ,(%sym "xl_" m) ,(.call L .ld-local 'half4 base))
         (decl half4 ,(%sym "xh_" m) ,(.call L .ld-local 'half4 `(+ ,base (u 16)))))))))

;; Emit inner 256-elem compute body for `row-specs` (`(list (cons tag row-ptr) ...)`) across `m=0..7`.
(def (%emit-sx-compute Q L row-specs acc-map)
  (let* ((ms '(0 1 2 3 4 5 6 7))
         (mk-body
           (lambda (blk-sym sx-off)
             `(,@(apply append
                   (map (lambda (rs)
                          (.call Q .unpack-row L (car rs) (cdr rs) blk-sym))
                        row-specs))
               ,@(map (lambda (m)
                        `(scope
                           ,@(%emit-sx-read-m Q L m sx-off)
                           ,@(map (lambda (rs)
                                    (let* ((tag (car rs))
                                           (acc (acc-map tag m)))
                                      `(+= ,acc ,(.call Q .dot-m L tag m))))
                                  row-specs)))
                      ms)))))
    (cond
      ((.@ Q two-half-blocks?)
       `((decl uint b_idx0 ,(.call Q .blk-expr 'k0))
         (if (< b_idx0 nb) ,(mk-body 'b_idx0 0))
         (decl uint b_idx1 (+ b_idx0 (u 1)))
         (if (< b_idx1 nb) ,(mk-body 'b_idx1 128))))
      ((.@ Q sub-block?)
       `((decl uint b_idx ,(.call Q .blk-expr 'k0))
         (if (< b_idx nb) ,(mk-body 'b_idx 0))))
      (else
       `((decl uint b_idx ,(.call Q .blk-expr 'k0))
         ,@(mk-body 'b_idx 0))))))

