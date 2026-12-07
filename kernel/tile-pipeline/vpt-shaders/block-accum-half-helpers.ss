;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (block-accum-half-helpers) (ZERO raw MSL strings).

(export emit-vpt-block-accum-half-helpers-ast)

(def (emit-vpt-block-accum-half-helpers-ast)
  '(
    (inline-fn void sw8_blk32_accum_h4x (((const device uchar *) mat_base)
  (uint dt)
  (uint row)
  (uint bb)
  (uint bk)
  (uint n_blk)
  (uint sl)
  ((const device half *) m0)
  ((const device half *) m1)
  ((const device half *) m2)
  ((const device half *) m3)
  (uint cnt)
  ((thread float &) a0)
  ((thread float &) a1)
  ((thread float &) a2)
  ((thread float &) a3))
      (decl uint k0 (shl bk (u 5)))
      (if (== dt (u 1))
        ((decl
  (const device ushort *)
  b16
  (cast
    (const device ushort *)
    (+ mat_base (* (+ (* (call ulong row) (call ulong n_blk)) (call ulong bk)) (ul 10)))))
          (decl float d (call float (call-t as_type (half) (ref b16 (int 0)))))
          (decl uint lo32 (bit-or (call uint (ref b16 (int 1))) (shl (call uint (ref b16 (int 2))) (u 16))))
          (decl uint hi32 (bit-or (call uint (ref b16 (int 3))) (shl (call uint (ref b16 (int 4))) (u 16))))
          (decl half4 w0 (call sw8_u4_to_q2h lo32))
          (decl half4 w1 (call sw8_u4_to_q2h (shr lo32 (u 8))))
          (decl half4 w2 (call sw8_u4_to_q2h (shr lo32 (u 16))))
          (decl half4 w3 (call sw8_u4_to_q2h (shr lo32 (u 24))))
          (decl (const device half4 *) p0 (cast (const device half4 *) (+ m0 k0)))
          (decl
            half
            d0
            (+
              (+
                (+ (call dot w0 (ref p0 (int 0))) (call dot w1 (ref p0 (int 1))))
                (call dot w2 (ref p0 (int 2))))
              (call dot w3 (ref p0 (int 3)))))
          (decl half d1 (half 0.0))
          (decl half d2 (half 0.0))
          (decl half d3 (half 0.0))
          (if (> cnt (u 1))
            ((decl (const device half4 *) p1 (cast (const device half4 *) (+ m1 k0)))
              (set!
                d1
                (+
                  (+
                    (+ (call dot w0 (ref p1 (int 0))) (call dot w1 (ref p1 (int 1))))
                    (call dot w2 (ref p1 (int 2))))
                  (call dot w3 (ref p1 (int 3)))))))
          (if (> cnt (u 2))
            ((decl (const device half4 *) p2 (cast (const device half4 *) (+ m2 k0)))
              (set!
                d2
                (+
                  (+
                    (+ (call dot w0 (ref p2 (int 0))) (call dot w1 (ref p2 (int 1))))
                    (call dot w2 (ref p2 (int 2))))
                  (call dot w3 (ref p2 (int 3)))))))
          (if (> cnt (u 3))
            ((decl (const device half4 *) p3 (cast (const device half4 *) (+ m3 k0)))
              (set!
                d3
                (+
                  (+
                    (+ (call dot w0 (ref p3 (int 0))) (call dot w1 (ref p3 (int 1))))
                    (call dot w2 (ref p3 (int 2))))
                  (call dot w3 (ref p3 (int 3)))))))
          (set! w0 (call sw8_u4_to_q2h hi32))
          (set! w1 (call sw8_u4_to_q2h (shr hi32 (u 8))))
          (set! w2 (call sw8_u4_to_q2h (shr hi32 (u 16))))
          (set! w3 (call sw8_u4_to_q2h (shr hi32 (u 24))))
          (+=
            d0
            (+
              (+
                (+ (call dot w0 (ref p0 (int 4))) (call dot w1 (ref p0 (int 5))))
                (call dot w2 (ref p0 (int 6))))
              (call dot w3 (ref p0 (int 7)))))
          (+= a0 (* (call float d0) d))
          (if (> cnt (u 1))
            ((decl (const device half4 *) p1 (cast (const device half4 *) (+ m1 k0)))
              (+=
                d1
                (+
                  (+
                    (+ (call dot w0 (ref p1 (int 4))) (call dot w1 (ref p1 (int 5))))
                    (call dot w2 (ref p1 (int 6))))
                  (call dot w3 (ref p1 (int 7)))))
              (+= a1 (* (call float d1) d))))
          (if (> cnt (u 2))
            ((decl (const device half4 *) p2 (cast (const device half4 *) (+ m2 k0)))
              (+=
                d2
                (+
                  (+
                    (+ (call dot w0 (ref p2 (int 4))) (call dot w1 (ref p2 (int 5))))
                    (call dot w2 (ref p2 (int 6))))
                  (call dot w3 (ref p2 (int 7)))))
              (+= a2 (* (call float d2) d))))
          (if (> cnt (u 3))
            ((decl (const device half4 *) p3 (cast (const device half4 *) (+ m3 k0)))
              (+=
                d3
                (+
                  (+
                    (+ (call dot w0 (ref p3 (int 4))) (call dot w1 (ref p3 (int 5))))
                    (call dot w2 (ref p3 (int 6))))
                  (call dot w3 (ref p3 (int 7)))))
              (+= a3 (* (call float d3) d)))))
        ((if (== dt (u 0))
  ((decl
  (const device ushort *)
  b16
  (cast
    (const device ushort *)
    (+ mat_base (* (+ (* (call ulong row) (call ulong n_blk)) (call ulong bk)) (ul 18)))))
    (decl float d (call float (call-t as_type (half) (ref b16 (int 0)))))
    (decl uint q0 (bit-or (call uint (ref b16 (int 1))) (shl (call uint (ref b16 (int 2))) (u 16))))
    (decl uint q1 (bit-or (call uint (ref b16 (int 3))) (shl (call uint (ref b16 (int 4))) (u 16))))
    (decl uint q2 (bit-or (call uint (ref b16 (int 5))) (shl (call uint (ref b16 (int 6))) (u 16))))
    (decl uint q3 (bit-or (call uint (ref b16 (int 7))) (shl (call uint (ref b16 (int 8))) (u 16))))
    (decl half4 w0 (call sw8_u4_to_q4_lo q0))
    (decl half4 w1 (call sw8_u4_to_q4_lo q1))
    (decl half4 w2 (call sw8_u4_to_q4_lo q2))
    (decl half4 w3 (call sw8_u4_to_q4_lo q3))
    (decl (const device half4 *) p0 (cast (const device half4 *) (+ m0 k0)))
    (decl
      half
      d0
      (+
        (+ (+ (call dot w0 (ref p0 (int 0))) (call dot w1 (ref p0 (int 1)))) (call dot w2 (ref p0 (int 2))))
        (call dot w3 (ref p0 (int 3)))))
    (decl half d1 (half 0.0))
    (decl half d2 (half 0.0))
    (decl half d3 (half 0.0))
    (if (> cnt (u 1))
      ((decl (const device half4 *) p1 (cast (const device half4 *) (+ m1 k0)))
        (set!
          d1
          (+
            (+
              (+ (call dot w0 (ref p1 (int 0))) (call dot w1 (ref p1 (int 1))))
              (call dot w2 (ref p1 (int 2))))
            (call dot w3 (ref p1 (int 3)))))))
    (if (> cnt (u 2))
      ((decl (const device half4 *) p2 (cast (const device half4 *) (+ m2 k0)))
        (set!
          d2
          (+
            (+
              (+ (call dot w0 (ref p2 (int 0))) (call dot w1 (ref p2 (int 1))))
              (call dot w2 (ref p2 (int 2))))
            (call dot w3 (ref p2 (int 3)))))))
    (if (> cnt (u 3))
      ((decl (const device half4 *) p3 (cast (const device half4 *) (+ m3 k0)))
        (set!
          d3
          (+
            (+
              (+ (call dot w0 (ref p3 (int 0))) (call dot w1 (ref p3 (int 1))))
              (call dot w2 (ref p3 (int 2))))
            (call dot w3 (ref p3 (int 3)))))))
    (set! w0 (call sw8_u4_to_q4_hi q0))
    (set! w1 (call sw8_u4_to_q4_hi q1))
    (set! w2 (call sw8_u4_to_q4_hi q2))
    (set! w3 (call sw8_u4_to_q4_hi q3))
    (+=
      d0
      (+
        (+ (+ (call dot w0 (ref p0 (int 4))) (call dot w1 (ref p0 (int 5)))) (call dot w2 (ref p0 (int 6))))
        (call dot w3 (ref p0 (int 7)))))
    (+= a0 (* (call float d0) d))
    (if (> cnt (u 1))
      ((decl (const device half4 *) p1 (cast (const device half4 *) (+ m1 k0)))
        (+=
          d1
          (+
            (+
              (+ (call dot w0 (ref p1 (int 4))) (call dot w1 (ref p1 (int 5))))
              (call dot w2 (ref p1 (int 6))))
            (call dot w3 (ref p1 (int 7)))))
        (+= a1 (* (call float d1) d))))
    (if (> cnt (u 2))
      ((decl (const device half4 *) p2 (cast (const device half4 *) (+ m2 k0)))
        (+=
          d2
          (+
            (+
              (+ (call dot w0 (ref p2 (int 4))) (call dot w1 (ref p2 (int 5))))
              (call dot w2 (ref p2 (int 6))))
            (call dot w3 (ref p2 (int 7)))))
        (+= a2 (* (call float d2) d))))
    (if (> cnt (u 3))
      ((decl (const device half4 *) p3 (cast (const device half4 *) (+ m3 k0)))
        (+=
          d3
          (+
            (+
              (+ (call dot w0 (ref p3 (int 4))) (call dot w1 (ref p3 (int 5))))
              (call dot w2 (ref p3 (int 6))))
            (call dot w3 (ref p3 (int 7)))))
        (+= a3 (* (call float d3) d)))))
  ((if (== dt (u 2))
  ((decl uint n_sb (shr n_blk (u 3)))
    (decl
      (const device uchar *)
      sb
      (+ mat_base (* (+ (* (call ulong row) (call ulong n_sb)) (call ulong (shr bb (u 3)))) (ul 136))))
    (decl uint hdr (deref-cast (const device uint *) sb))
    (decl float d (call float (call-t as_type (half) (call ushort hdr))))
    (decl uint sh (shr hdr (u 16)))
    (decl uchar slb (ref sb (+ (u 4) (shr sl (u 1)))))
    (decl
      int
      ls
      (call
        int
        (bit-or
          (bit-and (shr slb (* (bit-and sl (u 1)) (u 4))) (u 15))
          (shl (bit-and (shr sh (* (u 2) sl)) (u 3)) (u 4)))))
    (decl float dl (* d (call float (- ls (int 32)))))
    (decl uint4 qv (deref-cast (const device uint4 *) (+ (+ sb (u 8)) (* sl (u 16)))))
    (decl
      half4
      w0
      (call
        half4
        (ref kKontIq4NlHalf (bit-and (field qv x) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv x) (u 8)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv x) (u 16)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv x) (u 24)) (u 15)))))
    (decl
      half4
      w1
      (call
        half4
        (ref kKontIq4NlHalf (bit-and (field qv y) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv y) (u 8)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv y) (u 16)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv y) (u 24)) (u 15)))))
    (decl
      half4
      w2
      (call
        half4
        (ref kKontIq4NlHalf (bit-and (field qv z) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv z) (u 8)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv z) (u 16)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv z) (u 24)) (u 15)))))
    (decl
      half4
      w3
      (call
        half4
        (ref kKontIq4NlHalf (bit-and (field qv w) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv w) (u 8)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv w) (u 16)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv w) (u 24)) (u 15)))))
    (decl
      half4
      w4
      (call
        half4
        (ref kKontIq4NlHalf (bit-and (shr (field qv x) (u 4)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv x) (u 12)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv x) (u 20)) (u 15)))
        (ref kKontIq4NlHalf (shr (field qv x) (u 28)))))
    (decl
      half4
      w5
      (call
        half4
        (ref kKontIq4NlHalf (bit-and (shr (field qv y) (u 4)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv y) (u 12)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv y) (u 20)) (u 15)))
        (ref kKontIq4NlHalf (shr (field qv y) (u 28)))))
    (decl
      half4
      w6
      (call
        half4
        (ref kKontIq4NlHalf (bit-and (shr (field qv z) (u 4)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv z) (u 12)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv z) (u 20)) (u 15)))
        (ref kKontIq4NlHalf (shr (field qv z) (u 28)))))
    (decl
      half4
      w7
      (call
        half4
        (ref kKontIq4NlHalf (bit-and (shr (field qv w) (u 4)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv w) (u 12)) (u 15)))
        (ref kKontIq4NlHalf (bit-and (shr (field qv w) (u 20)) (u 15)))
        (ref kKontIq4NlHalf (shr (field qv w) (u 28)))))
    (decl (const device half4 *) p0 (cast (const device half4 *) (+ m0 k0)))
    (+=
      a0
      (*
        (call
          float
          (+
            (+
              (+
                (+
                  (+
                    (+
                      (+ (call dot w0 (ref p0 (int 0))) (call dot w1 (ref p0 (int 1))))
                      (call dot w2 (ref p0 (int 2))))
                    (call dot w3 (ref p0 (int 3))))
                  (call dot w4 (ref p0 (int 4))))
                (call dot w5 (ref p0 (int 5))))
              (call dot w6 (ref p0 (int 6))))
            (call dot w7 (ref p0 (int 7)))))
        dl))
    (if (> cnt (u 1))
      ((decl (const device half4 *) p1 (cast (const device half4 *) (+ m1 k0)))
        (+=
          a1
          (*
            (call
              float
              (+
                (+
                  (+
                    (+
                      (+
                        (+
                          (+ (call dot w0 (ref p1 (int 0))) (call dot w1 (ref p1 (int 1))))
                          (call dot w2 (ref p1 (int 2))))
                        (call dot w3 (ref p1 (int 3))))
                      (call dot w4 (ref p1 (int 4))))
                    (call dot w5 (ref p1 (int 5))))
                  (call dot w6 (ref p1 (int 6))))
                (call dot w7 (ref p1 (int 7)))))
            dl))))
    (if (> cnt (u 2))
      ((decl (const device half4 *) p2 (cast (const device half4 *) (+ m2 k0)))
        (+=
          a2
          (*
            (call
              float
              (+
                (+
                  (+
                    (+
                      (+
                        (+
                          (+ (call dot w0 (ref p2 (int 0))) (call dot w1 (ref p2 (int 1))))
                          (call dot w2 (ref p2 (int 2))))
                        (call dot w3 (ref p2 (int 3))))
                      (call dot w4 (ref p2 (int 4))))
                    (call dot w5 (ref p2 (int 5))))
                  (call dot w6 (ref p2 (int 6))))
                (call dot w7 (ref p2 (int 7)))))
            dl))))
    (if (> cnt (u 3))
      ((decl (const device half4 *) p3 (cast (const device half4 *) (+ m3 k0)))
        (+=
          a3
          (*
            (call
              float
              (+
                (+
                  (+
                    (+
                      (+
                        (+
                          (+ (call dot w0 (ref p3 (int 0))) (call dot w1 (ref p3 (int 1))))
                          (call dot w2 (ref p3 (int 2))))
                        (call dot w3 (ref p3 (int 3))))
                      (call dot w4 (ref p3 (int 4))))
                    (call dot w5 (ref p3 (int 5))))
                  (call dot w6 (ref p3 (int 6))))
                (call dot w7 (ref p3 (int 7)))))
            dl)))))
  ((decl uint n_sb (shr n_blk (u 3)))
    (decl
      (const device uchar *)
      sb
      (+ mat_base (* (+ (* (call ulong row) (call ulong n_sb)) (call ulong (shr bb (u 3)))) (ul 144))))
    (decl uint hdr (deref-cast (const device uint *) sb))
    (decl float d (call float (call-t as_type (half) (call ushort hdr))))
    (decl float dm (call float (call-t as_type (half) (call ushort (shr hdr (u 16))))))
    (decl (const device uchar *) s (+ sb (u 4)))
    (decl
      uint
      sv
      (?:
        (< sl (u 4))
        (bit-and (ref s sl) (u 63))
        (bit-or (bit-and (ref s (+ sl (u 4))) (u 15)) (shl (shr (ref s (- sl (u 4))) (u 6)) (u 4)))))
    (decl
      uint
      mv
      (?:
        (< sl (u 4))
        (bit-and (ref s (+ sl (u 4))) (u 63))
        (bit-or (shr (ref s (+ sl (u 4))) (u 4)) (shl (shr (ref s sl) (u 6)) (u 4)))))
    (decl float dl (* d (call float sv)))
    (decl float ml (* (neg dm) (call float mv)))
    (decl
      (const device uint4 *)
      q4
      (cast (const device uint4 *) (+ (+ sb (u 16)) (* (shr sl (u 1)) (u 32)))))
    (decl uint4 qa (ref q4 (int 0)))
    (decl uint4 qb (ref q4 (int 1)))
    (decl uint shf (shl (bit-and sl (u 1)) (u 2)))
    (decl half4 w0 (call sw8_u4_to_q4k (field qa x) shf))
    (decl half4 w1 (call sw8_u4_to_q4k (field qa y) shf))
    (decl half4 w2 (call sw8_u4_to_q4k (field qa z) shf))
    (decl half4 w3 (call sw8_u4_to_q4k (field qa w) shf))
    (decl (const device half4 *) p0 (cast (const device half4 *) (+ m0 k0)))
    (decl
      half
      d0
      (+
        (+ (+ (call dot w0 (ref p0 (int 0))) (call dot w1 (ref p0 (int 1)))) (call dot w2 (ref p0 (int 2))))
        (call dot w3 (ref p0 (int 3)))))
    (decl half4 s0 (+ (+ (ref p0 (int 0)) (ref p0 (int 1))) (+ (ref p0 (int 2)) (ref p0 (int 3)))))
    (decl half d1 (half 0.0))
    (decl half d2 (half 0.0))
    (decl half d3 (half 0.0))
    (decl half4 s1 (half 0.0))
    (decl half4 s2 (half 0.0))
    (decl half4 s3 (half 0.0))
    (if (> cnt (u 1))
      ((decl (const device half4 *) p1 (cast (const device half4 *) (+ m1 k0)))
        (set!
          d1
          (+
            (+
              (+ (call dot w0 (ref p1 (int 0))) (call dot w1 (ref p1 (int 1))))
              (call dot w2 (ref p1 (int 2))))
            (call dot w3 (ref p1 (int 3)))))
        (set! s1 (+ (+ (ref p1 (int 0)) (ref p1 (int 1))) (+ (ref p1 (int 2)) (ref p1 (int 3)))))))
    (if (> cnt (u 2))
      ((decl (const device half4 *) p2 (cast (const device half4 *) (+ m2 k0)))
        (set!
          d2
          (+
            (+
              (+ (call dot w0 (ref p2 (int 0))) (call dot w1 (ref p2 (int 1))))
              (call dot w2 (ref p2 (int 2))))
            (call dot w3 (ref p2 (int 3)))))
        (set! s2 (+ (+ (ref p2 (int 0)) (ref p2 (int 1))) (+ (ref p2 (int 2)) (ref p2 (int 3)))))))
    (if (> cnt (u 3))
      ((decl (const device half4 *) p3 (cast (const device half4 *) (+ m3 k0)))
        (set!
          d3
          (+
            (+
              (+ (call dot w0 (ref p3 (int 0))) (call dot w1 (ref p3 (int 1))))
              (call dot w2 (ref p3 (int 2))))
            (call dot w3 (ref p3 (int 3)))))
        (set! s3 (+ (+ (ref p3 (int 0)) (ref p3 (int 1))) (+ (ref p3 (int 2)) (ref p3 (int 3)))))))
    (set! w0 (call sw8_u4_to_q4k (field qb x) shf))
    (set! w1 (call sw8_u4_to_q4k (field qb y) shf))
    (set! w2 (call sw8_u4_to_q4k (field qb z) shf))
    (set! w3 (call sw8_u4_to_q4k (field qb w) shf))
    (+=
      d0
      (+
        (+ (+ (call dot w0 (ref p0 (int 4))) (call dot w1 (ref p0 (int 5)))) (call dot w2 (ref p0 (int 6))))
        (call dot w3 (ref p0 (int 7)))))
    (+= s0 (+ (+ (ref p0 (int 4)) (ref p0 (int 5))) (+ (ref p0 (int 6)) (ref p0 (int 7)))))
    (+=
      a0
      (fma
        (call float d0)
        dl
        (* ml (call float (+ (+ (+ (field s0 x) (field s0 y)) (field s0 z)) (field s0 w))))))
    (if (> cnt (u 1))
      ((decl (const device half4 *) p1 (cast (const device half4 *) (+ m1 k0)))
        (+=
          d1
          (+
            (+
              (+ (call dot w0 (ref p1 (int 4))) (call dot w1 (ref p1 (int 5))))
              (call dot w2 (ref p1 (int 6))))
            (call dot w3 (ref p1 (int 7)))))
        (+= s1 (+ (+ (ref p1 (int 4)) (ref p1 (int 5))) (+ (ref p1 (int 6)) (ref p1 (int 7)))))
        (+=
          a1
          (fma
            (call float d1)
            dl
            (* ml (call float (+ (+ (+ (field s1 x) (field s1 y)) (field s1 z)) (field s1 w))))))))
    (if (> cnt (u 2))
      ((decl (const device half4 *) p2 (cast (const device half4 *) (+ m2 k0)))
        (+=
          d2
          (+
            (+
              (+ (call dot w0 (ref p2 (int 4))) (call dot w1 (ref p2 (int 5))))
              (call dot w2 (ref p2 (int 6))))
            (call dot w3 (ref p2 (int 7)))))
        (+= s2 (+ (+ (ref p2 (int 4)) (ref p2 (int 5))) (+ (ref p2 (int 6)) (ref p2 (int 7)))))
        (+=
          a2
          (fma
            (call float d2)
            dl
            (* ml (call float (+ (+ (+ (field s2 x) (field s2 y)) (field s2 z)) (field s2 w))))))))
    (if (> cnt (u 3))
      ((decl (const device half4 *) p3 (cast (const device half4 *) (+ m3 k0)))
        (+=
          d3
          (+
            (+
              (+ (call dot w0 (ref p3 (int 4))) (call dot w1 (ref p3 (int 5))))
              (call dot w2 (ref p3 (int 6))))
            (call dot w3 (ref p3 (int 7)))))
        (+= s3 (+ (+ (ref p3 (int 4)) (ref p3 (int 5))) (+ (ref p3 (int 6)) (ref p3 (int 7)))))
        (+=
          a3
          (fma
            (call float d3)
            dl
            (* ml (call float (+ (+ (+ (field s3 x) (field s3 y)) (field s3 z)) (field s3 w))))))))))
    ))
          )))
    (inline-fn float sw8_reduce ((float v))
      (+= v (call simd_shuffle_xor v (u 4)))
      (+= v (call simd_shuffle_xor v (u 2)))
      (+= v (call simd_shuffle_xor v (u 1)))
      (return v))))
