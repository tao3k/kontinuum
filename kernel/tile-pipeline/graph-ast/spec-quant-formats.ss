;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Backend-Agnostic POO Hoisted Quant-Format Prototypes
;;; (`kernel/tile-pipeline/graph-ast/spec-quant-formats.ss`, ADR-0163).
;;;
;;; ANTI-C-ESCAPE GUARANTEE (enforced by `dev/check-actuator-boundary.ss`):
;;;   - ZERO raw vendor GPU tokens: ALL loads, casts, and dot products lower
;;;     strictly through `TileLoweringBase.` across Metal, CUDA, ROCm, Ascend, Vulkan.
;;;   - ZERO digits in filename.

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering)

(export
  %sym
  %iota
  SpecQuantBase.
  SpecQ4Zero.
  SpecQ8Zero.
  SpecQ4K.
  SpecQ5K.
  SpecIQ4XS.
  SpecQ6K.
  SpecPTQ1.)

(def (%sym . parts)
  (string->symbol
    (apply string-append
           (map (lambda (p)
                  (cond ((string? p) p)
                        ((symbol? p) (symbol->string p))
                        (else (number->string p))))
                parts))))

(def (%iota n)
  (let lp ((i 0) (acc '()))
    (if (= i n) (reverse acc) (lp (+ i 1) (cons i acc)))))

(def (%sum4 v)
  `(+ (+ (field ,v x) (field ,v y)) (+ (field ,v z) (field ,v w))))

(def (%sum4-pair a b)
  `(+ ,(%sum4 a) ,(%sum4 b)))

;;; =========================================================================
;;; 1. POO Quant-Format Prototypes (100% Backend-Neutral Hoisted Tile Specs)
;;;    Each prototype defines:
;;;      - `blk-shift`, `blk-bytes`, `k-step`, `row-ptrs`, `lane-setup`
;;;      - `.load-x`:   loads X slice for slot `m` given pointer expr `xp`
;;;      - `.hoist-w`:  hoists all weight loads for row tag `tag` at base `bp`
;;;      - `.unpack-w`: unpacks hoisted registers into local weight vars
;;;      - `.fma-one`:  returns scalar block contribution expr for `(tag, m)`
;;; =========================================================================

(.def (SpecQuantBase. self)
  name:       "abstract"
  type-id:    0
  blk-shift:  5
  blk-bytes:  18
  k-step:     8
  .lane-init: (lambda () '())
  .b-start:   (lambda () '(u 0))
  .b-offset:  (lambda () '(* b (u 32)))
  .load-x:    (lambda (_L _m _xp) '())
  .hoist-w:   (lambda (_L _tag _bp) '())
  .unpack-w:  (lambda (_L _tag) '())
  .fma-one:   (lambda (_L _tag _m) '(f 0.0)))

;; Q4_0 (tt=2): 32 elems / 18B (2B-aligned: half d + 2x ushort qs per lane).
(.def (SpecQ4Zero. self [SpecQuantBase.])
  name:       "q4_0"
  type-id:    2
  blk-shift:  5
  blk-bytes:  18
  k-step:     8
  .lane-init: (lambda ()
                '((decl uint blk0 (shr lane (int 2)))
                  (decl uint off  (* (bit-and lane (u 3)) (u 4)))))
  .b-start:   (lambda () 'blk0)
  .b-offset:  (lambda () '(+ (* b (u 32)) off))
  .load-x:
   (lambda (L m xp)
     (let ((xlo (%sym "xl_" m)) (xhi (%sym "xh_" m)) (xs (%sym "xs_" m)))
       `((decl float4 ,xlo ,(.call L .ld-ro 'float4 xp))
         (decl float4 ,xhi ,(.call L .ld-ro 'float4 `(+ ,xp (u 16))))
         (decl float  ,xs  ,(%sum4-pair xlo xhi)))))
  .hoist-w:
   (lambda (L tag bp)
     `((decl ,(.call L .gptr-ro 'uchar) ,(%sym "bp_" tag) ,bp)
       (decl float  ,(%sym "d_" tag)  ,(.call L .ld-f16 (%sym "bp_" tag)))
       (decl ushort ,(%sym "w0_" tag) ,(.call L .ld-ro 'ushort `(+ (+ ,(%sym "bp_" tag) (u 2)) off)))
       (decl ushort ,(%sym "w1_" tag) ,(.call L .ld-ro 'ushort `(+ (+ ,(%sym "bp_" tag) (u 4)) off)))))
  .unpack-w:
   (lambda (_L tag)
     (let ((w0 (%sym "w0_" tag)) (w1 (%sym "w1_" tag)))
       `((decl float4 lo (call float4
           (bit-and ,w0 (u 15)) (bit-and (shr ,w0 (u 8)) (u 15))
           (bit-and ,w1 (u 15)) (bit-and (shr ,w1 (u 8)) (u 15))))
         (decl float4 hi (call float4
           (bit-and (shr ,w0 (u 4)) (u 15)) (shr ,w0 (u 12))
           (bit-and (shr ,w1 (u 4)) (u 15)) (shr ,w1 (u 12)))))))
  .fma-one:
   (lambda (L tag m)
     `(* ,(%sym "d_" tag)
         (- (+ ,(.call L .dot 'lo (%sym "xl_" m))
               ,(.call L .dot 'hi (%sym "xh_" m)))
            (* (f 8.0) ,(%sym "xs_" m))))))

;; Q8_0 (tt=8): 32 elems / 34B (2B-aligned: half d + 4x ushort signed int8 qs).
(.def (SpecQ8Zero. self [SpecQuantBase.])
  name:       "q8_0"
  type-id:    8
  blk-shift:  5
  blk-bytes:  34
  k-step:     8
  .lane-init: (lambda ()
                '((decl uint blk0 (shr lane (int 2)))
                  (decl uint off  (* (bit-and lane (u 3)) (u 8)))))
  .b-start:   (lambda () 'blk0)
  .b-offset:  (lambda () '(+ (* b (u 32)) off))
  .load-x:
   (lambda (L m xp)
     (let ((x0 (%sym "x0_" m)) (x1 (%sym "x1_" m)))
       `((decl float4 ,x0 ,(.call L .ld-ro 'float4 xp))
         (decl float4 ,x1 ,(.call L .ld-ro 'float4 `(+ ,xp (u 4)))))))
  .hoist-w:
   (lambda (L tag bp)
     (let ((p (%sym "bp_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p ,bp)
         (decl float  ,(%sym "d_" tag)  ,(.call L .ld-f16 p))
         (decl ushort ,(%sym "u0_" tag) ,(.call L .ld-ro 'ushort `(+ (+ ,p (u 2)) off)))
         (decl ushort ,(%sym "u1_" tag) ,(.call L .ld-ro 'ushort `(+ (+ ,p (u 4)) off)))
         (decl ushort ,(%sym "u2_" tag) ,(.call L .ld-ro 'ushort `(+ (+ ,p (u 6)) off)))
         (decl ushort ,(%sym "u3_" tag) ,(.call L .ld-ro 'ushort `(+ (+ ,p (u 8)) off))))))
  .unpack-w:
   (lambda (_L tag)
     (let ((u0 (%sym "u0_" tag)) (u1 (%sym "u1_" tag))
           (u2 (%sym "u2_" tag)) (u3 (%sym "u3_" tag)))
       `((decl float4 q0 (call float4
           (call float (call int8_t (bit-and ,u0 (u 255))))
           (call float (call int8_t (shr ,u0 (u 8))))
           (call float (call int8_t (bit-and ,u1 (u 255))))
           (call float (call int8_t (shr ,u1 (u 8))))))
         (decl float4 q1 (call float4
           (call float (call int8_t (bit-and ,u2 (u 255))))
           (call float (call int8_t (shr ,u2 (u 8))))
           (call float (call int8_t (bit-and ,u3 (u 255))))
           (call float (call int8_t (shr ,u3 (u 8)))))))))
  .fma-one:
   (lambda (L tag m)
     `(* ,(%sym "d_" tag)
         (+ ,(.call L .dot 'q0 (%sym "x0_" m))
            ,(.call L .dot 'q1 (%sym "x1_" m))))))

;; Shared 32-bit aligned scale/min unpack for 16B-aligned Q4_K (144B) & Q5_K (176B).
(def (%k-scale-unpack-stmts tag)
  (let ((w0 (%sym "sw0_" tag)) (w1 (%sym "sw1_" tag)) (w2 (%sym "sw2_" tag)))
    `((decl uint sv0 (?: (< pair (u 2))
                         (bit-and (shr ,w0 sh_p) (u 63))
                         (bit-or (bit-and (shr ,w2 sh_p) (u 15))
                                 (shl (bit-and (shr ,w0 (+ sh_p (u 6))) (u 3)) (u 4)))))
      (decl uint mv0 (?: (< pair (u 2))
                         (bit-and (shr ,w1 sh_p) (u 63))
                         (bit-or (bit-and (shr ,w2 (+ sh_p (u 4))) (u 15))
                                 (shl (bit-and (shr ,w1 (+ sh_p (u 6))) (u 3)) (u 4)))))
      (decl uint sv1 (?: (< pair (u 2))
                         (bit-and (shr ,w0 (+ sh_p (u 8))) (u 63))
                         (bit-or (bit-and (shr ,w2 (+ sh_p (u 8))) (u 15))
                                 (shl (bit-and (shr ,w0 (+ sh_p (u 14))) (u 3)) (u 4)))))
      (decl uint mv1 (?: (< pair (u 2))
                         (bit-and (shr ,w1 (+ sh_p (u 8))) (u 63))
                         (bit-or (bit-and (shr ,w2 (+ sh_p (u 12))) (u 15))
                                 (shl (bit-and (shr ,w1 (+ sh_p (u 14))) (u 3)) (u 4)))))
      (decl float ds0 (* ,(%sym "d_" tag)  (call float sv0)))
      (decl float dm0 (* ,(%sym "dm_" tag) (call float mv0)))
      (decl float ds1 (* ,(%sym "d_" tag)  (call float sv1)))
      (decl float dm1 (* ,(%sym "dm_" tag) (call float mv1))))))

;; Q4_K (tt=12): 256 elems / 144B (16B-aligned: d, dm, 3x uint scales, uint q32).
(.def (SpecQ4K. self [SpecQuantBase.])
  name:       "q4_k"
  type-id:    12
  blk-shift:  8
  blk-bytes:  144
  k-step:     1
  .lane-init: (lambda ()
                '((decl uint pair (shr lane (int 3)))
                  (decl uint off  (* (bit-and lane (u 7)) (u 4)))
                  (decl uint sh_p (* (bit-and pair (u 1)) (u 16)))))
  .b-start:   (lambda () '(u 0))
  .b-offset:  (lambda () '(+ (+ (* b (u 256)) (* pair (u 64))) off))
  .load-x:
   (lambda (L m xp)
     (let ((x0 (%sym "x0_" m)) (x1 (%sym "x1_" m))
           (s0 (%sym "s0_" m)) (s1 (%sym "s1_" m)))
       `((decl float4 ,x0 ,(.call L .ld-ro 'float4 xp))
         (decl float4 ,x1 ,(.call L .ld-ro 'float4 `(+ ,xp (u 32))))
         (decl float  ,s0 ,(%sum4 x0))
         (decl float  ,s1 ,(%sum4 x1)))))
  .hoist-w:
   (lambda (L tag bp)
     (let ((p (%sym "bp_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p ,bp)
         (decl float ,(%sym "d_" tag)   ,(.call L .ld-f16 p))
         (decl float ,(%sym "dm_" tag)  ,(.call L .ld-f16 `(+ ,p (u 2))))
         (decl uint  ,(%sym "sw0_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 4))))
         (decl uint  ,(%sym "sw1_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 8))))
         (decl uint  ,(%sym "sw2_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 12))))
         (decl uint  ,(%sym "q32_" tag) ,(.call L .ld-ro 'uint `(+ (+ (+ ,p (u 16)) (* pair (u 32))) off))))))
  .unpack-w:
   (lambda (_L tag)
     (let ((q32 (%sym "q32_" tag)))
       (append
         (%k-scale-unpack-stmts tag)
         `((decl float4 lo (call float4
             (bit-and ,q32 (u 15)) (bit-and (shr ,q32 (u 8)) (u 15))
             (bit-and (shr ,q32 (u 16)) (u 15)) (bit-and (shr ,q32 (u 24)) (u 15))))
           (decl float4 hi (call float4
             (bit-and (shr ,q32 (u 4)) (u 15)) (bit-and (shr ,q32 (u 12)) (u 15))
             (bit-and (shr ,q32 (u 20)) (u 15)) (bit-and (shr ,q32 (u 28)) (u 15))))))))
  .fma-one:
   (lambda (L tag m)
     `(+ (- (* ds0 ,(.call L .dot 'lo (%sym "x0_" m))) (* dm0 ,(%sym "s0_" m)))
         (- (* ds1 ,(.call L .dot 'hi (%sym "x1_" m))) (* dm1 ,(%sym "s1_" m))))))

;; Q5_K (tt=13): 256 elems / 176B (16B-aligned: d, dm, 3x uint scales, qh32, q32).
(.def (SpecQ5K. self [SpecQ4K.])
  name:       "q5_k"
  type-id:    13
  blk-bytes:  176
  .lane-init: (lambda ()
                '((decl uint pair (shr lane (int 3)))
                  (decl uint off  (* (bit-and lane (u 7)) (u 4)))
                  (decl uint sh_p (* (bit-and pair (u 1)) (u 16)))
                  (decl uint ib0  (* pair (u 2)))))
  .hoist-w:
   (lambda (L tag bp)
     (let ((p (%sym "bp_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p ,bp)
         (decl float ,(%sym "d_" tag)   ,(.call L .ld-f16 p))
         (decl float ,(%sym "dm_" tag)  ,(.call L .ld-f16 `(+ ,p (u 2))))
         (decl uint  ,(%sym "sw0_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 4))))
         (decl uint  ,(%sym "sw1_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 8))))
         (decl uint  ,(%sym "sw2_" tag) ,(.call L .ld-ro 'uint `(+ ,p (u 12))))
         (decl uint  ,(%sym "qh_" tag)  ,(.call L .ld-ro 'uint `(+ (+ ,p (u 16)) off)))
         (decl uint  ,(%sym "q32_" tag) ,(.call L .ld-ro 'uint `(+ (+ (+ ,p (u 48)) (* pair (u 32))) off))))))
  .unpack-w:
   (lambda (_L tag)
     (let ((q32 (%sym "q32_" tag)) (qh (%sym "qh_" tag)))
       (append
         (%k-scale-unpack-stmts tag)
         `((decl uint qh0 (shr ,qh ib0))
           (decl uint qh1 (shr qh0 (u 1)))
           (decl float4 lo (call float4
             (bit-or (bit-and ,q32 (u 15))             (shl (bit-and qh0 (u 1)) (u 4)))
             (bit-or (bit-and (shr ,q32 (u 8)) (u 15)) (shl (bit-and (shr qh0 (u 8)) (u 1)) (u 4)))
             (bit-or (bit-and (shr ,q32 (u 16)) (u 15)) (shl (bit-and (shr qh0 (u 16)) (u 1)) (u 4)))
             (bit-or (bit-and (shr ,q32 (u 24)) (u 15)) (shl (bit-and (shr qh0 (u 24)) (u 1)) (u 4)))))
           (decl float4 hi (call float4
             (bit-or (bit-and (shr ,q32 (u 4)) (u 15))  (shl (bit-and qh1 (u 1)) (u 4)))
             (bit-or (bit-and (shr ,q32 (u 12)) (u 15)) (shl (bit-and (shr qh1 (u 8)) (u 1)) (u 4)))
             (bit-or (bit-and (shr ,q32 (u 20)) (u 15)) (shl (bit-and (shr qh1 (u 16)) (u 1)) (u 4)))
             (bit-or (bit-and (shr ,q32 (u 28)) (u 15)) (shl (bit-and (shr qh1 (u 24)) (u 1)) (u 4))))))))))

;; IQ4_XS (tt=23): 256 elems / 136B (8B-aligned uint2 header + 4B aligned q32).
(.def (SpecIQ4XS. self [SpecQuantBase.])
  name:       "iq4xs"
  type-id:    23
  blk-shift:  8
  blk-bytes:  136
  k-step:     1
  .lane-init: (lambda ()
                '((decl uint ib  (shr lane (int 2)))
                  (decl uint off (* (bit-and lane (u 3)) (u 4)))))
  .b-start:   (lambda () '(u 0))
  .b-offset:  (lambda () '(+ (+ (* b (u 256)) (* ib (u 32))) off))
  .load-x:
   (lambda (L m xp)
     `((decl float4 ,(%sym "xl_" m) ,(.call L .ld-ro 'float4 xp))
       (decl float4 ,(%sym "xh_" m) ,(.call L .ld-ro 'float4 `(+ ,xp (u 16))))))
  .hoist-w:
   (lambda (L tag bp)
     (let ((p (%sym "bp_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p ,bp)
         (decl uint  ,(%sym "q32_" tag) ,(.call L .ld-ro 'uint `(+ (+ (+ ,p (u 8)) (* ib (u 16))) off)))
         (decl uint2 ,(%sym "hd_" tag)  ,(.call L .ld-ro 'uint2 p)))))
  .unpack-w:
   (lambda (L tag)
     (let ((q32 (%sym "q32_" tag)) (hd (%sym "hd_" tag)))
       `((decl float d    ,(.call L .u16-as-f16 `(call ushort (field ,hd x))))
         (decl uint  sh   (shr (field ,hd x) (u 16)))
         (decl uint  sl32 (field ,hd y))
         (decl uint  s_lo (bit-and (shr sl32 (* ib (u 4))) (u 15)))
         (decl uint  s_hi (shl (bit-and (shr sh (* ib (u 2))) (u 3)) (u 4)))
         (decl float dl   (* d (call float (- (call int (bit-or s_lo s_hi)) (int 32)))))
         (decl float4 lo (call float4
           (ref kMgIq4Nl (bit-and ,q32 (u 15)))
           (ref kMgIq4Nl (bit-and (shr ,q32 (u 8)) (u 15)))
           (ref kMgIq4Nl (bit-and (shr ,q32 (u 16)) (u 15)))
           (ref kMgIq4Nl (bit-and (shr ,q32 (u 24)) (u 15)))))
         (decl float4 hi (call float4
           (ref kMgIq4Nl (bit-and (shr ,q32 (u 4)) (u 15)))
           (ref kMgIq4Nl (bit-and (shr ,q32 (u 12)) (u 15)))
           (ref kMgIq4Nl (bit-and (shr ,q32 (u 20)) (u 15)))
           (ref kMgIq4Nl (bit-and (shr ,q32 (u 28)) (u 15))))))))
  .fma-one:
   (lambda (L _tag m)
     `(* dl (+ ,(.call L .dot 'lo (%sym "xl_" m))
               ,(.call L .dot 'hi (%sym "xh_" m))))))

;; Q6_K (tt=14): 256 elems / 210B (2B-aligned hoisted ql0, ql1, qhb, sc, d).
(.def (SpecQ6K. self [SpecQuantBase.])
  name:       "q6_k"
  type-id:    14
  blk-shift:  8
  blk-bytes:  210
  k-step:     1
  .lane-init: (lambda ()
                '((decl uint hi_i (shr lane (int 4)))
                  (decl uint sub  (bit-and lane (u 15)))
                  (decl uint off  (* sub (u 2)))
                  (decl uint is   (shr sub (int 3)))))
  .b-start:   (lambda () '(u 0))
  .b-offset:  (lambda () '(+ (+ (* b (u 256)) (* hi_i (u 128))) off))
  .load-x:
   (lambda (L m xp)
     `((decl float2 ,(%sym "x0_" m) ,(.call L .ld-ro 'float2 xp))
       (decl float2 ,(%sym "x1_" m) ,(.call L .ld-ro 'float2 `(+ ,xp (u 32))))
       (decl float2 ,(%sym "x2_" m) ,(.call L .ld-ro 'float2 `(+ ,xp (u 64))))
       (decl float2 ,(%sym "x3_" m) ,(.call L .ld-ro 'float2 `(+ ,xp (u 96))))))
  .hoist-w:
   (lambda (L tag bp)
     (let ((p (%sym "bp_" tag)) (ql (%sym "qlp_" tag)) (scp (%sym "scp_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p ,bp)
         (decl float ,(%sym "d_" tag) ,(.call L .ld-f16 `(+ ,p (u 208))))
         (decl ,(.call L .gptr-ro 'uchar) ,ql (+ (+ ,p (* hi_i (u 64))) off))
         (decl ushort ,(%sym "ql0_" tag) ,(.call L .ld-ro 'ushort ql))
         (decl ushort ,(%sym "ql1_" tag) ,(.call L .ld-ro 'ushort `(+ ,ql (u 32))))
         (decl ushort ,(%sym "qhb_" tag) ,(.call L .ld-ro 'ushort `(+ (+ (+ ,p (u 128)) (* hi_i (u 32))) off)))
         (decl ,(.call L .gptr-ro 'char) ,scp ,(.call L .cast-ro 'char `(+ (+ (+ ,p (u 192)) (* hi_i (u 8))) is)))
         (decl float ,(%sym "sc0_" tag) (call float (ref ,scp (int 0))))
         (decl float ,(%sym "sc2_" tag) (call float (ref ,scp (int 2))))
         (decl float ,(%sym "sc4_" tag) (call float (ref ,scp (int 4))))
         (decl float ,(%sym "sc6_" tag) (call float (ref ,scp (int 6)))))))
  .unpack-w:
   (lambda (_L tag)
     (let ((ql0 (%sym "ql0_" tag)) (ql1 (%sym "ql1_" tag)) (qhb (%sym "qhb_" tag)))
       `((decl float2 q0 (call float2
           (- (call int (bit-or (bit-and ,ql0 (u 15)) (shl (bit-and (shr ,qhb (u 0)) (u 3)) (u 4)))) (int 32))
           (- (call int (bit-or (bit-and (shr ,ql0 (u 8)) (u 15)) (shl (bit-and (shr ,qhb (u 8)) (u 3)) (u 4)))) (int 32))))
         (decl float2 q1 (call float2
           (- (call int (bit-or (bit-and ,ql1 (u 15)) (shl (bit-and (shr ,qhb (u 2)) (u 3)) (u 4)))) (int 32))
           (- (call int (bit-or (bit-and (shr ,ql1 (u 8)) (u 15)) (shl (bit-and (shr ,qhb (u 10)) (u 3)) (u 4)))) (int 32))))
         (decl float2 q2 (call float2
           (- (call int (bit-or (bit-and (shr ,ql0 (u 4)) (u 15)) (shl (bit-and (shr ,qhb (u 4)) (u 3)) (u 4)))) (int 32))
           (- (call int (bit-or (bit-and (shr ,ql0 (u 12)) (u 15)) (shl (bit-and (shr ,qhb (u 12)) (u 3)) (u 4)))) (int 32))))
         (decl float2 q3 (call float2
           (- (call int (bit-or (bit-and (shr ,ql1 (u 4)) (u 15)) (shl (bit-and (shr ,qhb (u 6)) (u 3)) (u 4)))) (int 32))
           (- (call int (bit-or (bit-and (shr ,ql1 (u 12)) (u 15)) (shl (bit-and (shr ,qhb (u 14)) (u 3)) (u 4)))) (int 32)))))))
  .fma-one:
   (lambda (L tag m)
     `(* ,(%sym "d_" tag)
         (+ (+ (+ (* ,(%sym "sc0_" tag) ,(.call L .dot 'q0 (%sym "x0_" m)))
                  (* ,(%sym "sc2_" tag) ,(.call L .dot 'q1 (%sym "x1_" m))))
               (* ,(%sym "sc4_" tag) ,(.call L .dot 'q2 (%sym "x2_" m))))
            (* ,(%sym "sc6_" tag) ,(.call L .dot 'q3 (%sym "x3_" m)))))))

;; PTQ1_0 (tt=143): 128 ternary weights / 28B (26 packed trit bytes + FP16 scale d).
;; 1 byte/lane across lanes 0..25 (lanes 0..15: 5 trits stride 16; 16..23: 5 trits stride 8;
;; 24..25: 4 trits stride 2; 26..31: masked 0). Exact bit-for-bit match to `kont_dequant_ptq1_0_row`.
(.def (SpecPTQ1. self [SpecQuantBase.])
  name:       "ptq1"
  type-id:    143
  blk-shift:  7
  blk-bytes:  28
  k-step:     1
  .lane-init:
   (lambda ()
     '((decl uint b_off  (?: (< lane (u 26)) lane (u 0)))
       (decl uint x_base (?: (< lane (u 16)) lane
                             (?: (< lane (u 24)) (+ (u 80) (- lane (u 16)))
                                 (?: (< lane (u 26)) (+ (u 120) (- lane (u 24))) (u 0)))))
       (decl uint x_str  (?: (< lane (u 16)) (u 16) (?: (< lane (u 24)) (u 8) (u 2))))
       (decl float m_act (?: (< lane (u 26)) (f 1.0) (f 0.0)))
       (decl float m_5   (?: (< lane (u 24)) (f 1.0) (f 0.0)))))
  .b-start:   (lambda () '(u 0))
  .b-offset:  (lambda () '(+ (* b (u 128)) x_base))
  .load-x:
   (lambda (_L m xp)
     `((decl float ,(%sym "x0_" m) (ref ,xp (u 0)))
       (decl float ,(%sym "x1_" m) (ref ,xp x_str))
       (decl float ,(%sym "x2_" m) (ref ,xp (* x_str (u 2))))
       (decl float ,(%sym "x3_" m) (ref ,xp (* x_str (u 3))))
       (decl float ,(%sym "x4_" m) (?: (< lane (u 24)) (ref ,xp (* x_str (u 4))) (f 0.0)))))
  .hoist-w:
   (lambda (L tag bp)
     (let ((p (%sym "bp_" tag)))
       `((decl ,(.call L .gptr-ro 'uchar) ,p ,bp)
         (decl float ,(%sym "d_" tag)  ,(.call L .ld-f16 `(+ ,p (u 26))))
         (decl uint  ,(%sym "qb_" tag) (call uint (ref ,p b_off))))))
  .unpack-w:
   (lambda (_L tag)
     (let ((qb (%sym "qb_" tag)))
       `((decl float t0 (* (call float (- (call int (shr (* ,qb (u 3)) (u 8))) (int 1))) m_act))
         (decl float t1 (* (call float (- (call int (shr (* (bit-and (* ,qb (u 3))  (u 255)) (u 3)) (u 8))) (int 1))) m_act))
         (decl float t2 (* (call float (- (call int (shr (* (bit-and (* ,qb (u 9))  (u 255)) (u 3)) (u 8))) (int 1))) m_act))
         (decl float t3 (* (call float (- (call int (shr (* (bit-and (* ,qb (u 27)) (u 255)) (u 3)) (u 8))) (int 1))) m_act))
         (decl float t4 (* (call float (- (call int (shr (* (bit-and (* ,qb (u 81)) (u 255)) (u 3)) (u 8))) (int 1))) m_5)))))
  .fma-one:
   (lambda (_L tag m)
     `(* ,(%sym "d_" tag)
         (+ (+ (+ (* t0 ,(%sym "x0_" m)) (* t1 ,(%sym "x1_" m)))
               (+ (* t2 ,(%sym "x2_" m)) (* t3 ,(%sym "x3_" m))))
            (* t4 ,(%sym "x4_" m))))))

