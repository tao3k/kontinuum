;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure c-ast S-exprs: Metal 3 B=1..64 core/EMMU-KV/router/AMX kernels .

(export
  emit-batch-qmm-glu-router-ast
)

(def (emit-batch-qmm-glu-router-ast)
  '(
    (inline-fn void mg_amx_w32_40 (((device const uchar *) W)
  (uint gr)
  (uint N)
  (uint K)
  (uint k0)
  (uint tt)
  (uint wt)
  ((threadgroup half *) dst))
      (decl uint off4 (* wt (u 4)))
      (decl uint off8 (* wt (u 8)))
      (if (>= gr N)
        ((set! (deref-cast (threadgroup half4 *) (+ dst off8)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4))) (call half4 (half 0.0)))
          (return)))
      (if (== tt (u 2))
        ((decl ulong rb (* (call ulong (shr K (int 5))) (ul 18)))
          (decl
            (device const uchar *)
            bp
            (+ (+ W (* (call ulong gr) rb)) (* (call ulong (shr k0 (int 5))) (ul 18))))
          (decl float d (call float (deref-cast (device const half *) bp)))
          (decl ushort w0 (deref-cast (device const ushort *) (+ (+ bp (u 2)) off4)))
          (decl ushort w1 (deref-cast (device const ushort *) (+ (+ bp (u 4)) off4)))
          (decl uchar q0 (call uchar w0))
          (decl uchar q1 (call uchar (shr w0 (int 8))))
          (decl uchar q2 (call uchar w1))
          (decl uchar q3 (call uchar (shr w1 (int 8))))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst off4))
            (call
              half4
              (*
                (-
                  (call
                    float4
                    (bit-and q0 (u 15))
                    (bit-and q1 (u 15))
                    (bit-and q2 (u 15))
                    (bit-and q3 (u 15)))
                  (f 8.0))
                d)))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ dst (u 16)) off4))
            (call
              half4
              (* (- (call float4 (shr q0 (u 4)) (shr q1 (u 4)) (shr q2 (u 4)) (shr q3 (u 4))) (f 8.0)) d))))
        ((if (== tt (u 6))
  ((decl ulong rb (* (call ulong (shr K (int 5))) (ul 22)))
    (decl (device const uchar *) bp (+ (+ W (* (call ulong gr) rb)) (* (call ulong (shr k0 (int 5))) (ul 22))))
    (decl float d (call float (deref-cast (device const half *) bp)))
    (decl uint qh (bit-or (call uint (deref-cast (device const ushort *) (+ bp (u 2))))
                          (shl (call uint (deref-cast (device const ushort *) (+ bp (u 4)))) (u 16))))
    (decl ushort w0 (deref-cast (device const ushort *) (+ (+ bp (u 6)) off4)))
    (decl ushort w1 (deref-cast (device const ushort *) (+ (+ bp (u 8)) off4)))
    (decl uchar q0 (call uchar w0))
    (decl uchar q1 (call uchar (shr w0 (int 8))))
    (decl uchar q2 (call uchar w1))
    (decl uchar q3 (call uchar (shr w1 (int 8))))
    (decl uint hlo (shr qh off4))
    (decl uint hhi (shr qh (+ off4 (u 16))))
    (set! (deref-cast (threadgroup half4 *) (+ dst off4))
      (call half4 (* (- (call float4
                          (bit-or (bit-and q0 (u 15)) (shl (bit-and hlo (u 1)) (u 4)))
                          (bit-or (bit-and q1 (u 15)) (shl (bit-and (shr hlo (u 1)) (u 1)) (u 4)))
                          (bit-or (bit-and q2 (u 15)) (shl (bit-and (shr hlo (u 2)) (u 1)) (u 4)))
                          (bit-or (bit-and q3 (u 15)) (shl (bit-and (shr hlo (u 3)) (u 1)) (u 4))))
                        (f 16.0)) d)))
    (set! (deref-cast (threadgroup half4 *) (+ (+ dst (u 16)) off4))
      (call half4 (* (- (call float4
                          (bit-or (shr q0 (u 4)) (shl (bit-and hhi (u 1)) (u 4)))
                          (bit-or (shr q1 (u 4)) (shl (bit-and (shr hhi (u 1)) (u 1)) (u 4)))
                          (bit-or (shr q2 (u 4)) (shl (bit-and (shr hhi (u 2)) (u 1)) (u 4)))
                          (bit-or (shr q3 (u 4)) (shl (bit-and (shr hhi (u 3)) (u 1)) (u 4))))
                        (f 16.0)) d))))
  ((if (== tt (u 8))
  ((decl ulong rb (* (call ulong (shr K (int 5))) (ul 34)))
    (decl
      (device const uchar *)
      bp
      (+ (+ W (* (call ulong gr) rb)) (* (call ulong (shr k0 (int 5))) (ul 34))))
    (decl float d (call float (deref-cast (device const half *) bp)))
    (decl (device const char *) qs (cast (device const char *) (+ (+ bp (u 2)) off8)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst off8))
      (call half4 (* d (call float4 (ref qs (int 0)) (ref qs (int 1)) (ref qs (int 2)) (ref qs (int 3))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4)))
      (call half4 (* d (call float4 (ref qs (int 4)) (ref qs (int 5)) (ref qs (int 6)) (ref qs (int 7)))))))
  ((if (== tt (u 12))
  ((decl ulong rb (* (call ulong (shr K (int 8))) (ul 144)))
    (decl uint ib (bit-and (shr k0 (int 5)) (u 7)))
    (decl
      (device const uchar *)
      p
      (+ (+ W (* (call ulong gr) rb)) (* (call ulong (shr k0 (int 8))) (ul 144))))
    (decl float d (call float (deref-cast (device const half *) p)))
    (decl float dm (call float (deref-cast (device const half *) (+ p (u 2)))))
    (decl float sc)
    (decl float mv)
    (call-stmt mg_k_scale_min (+ p (u 4)) ib sc mv)
    (decl float ds (* d sc))
    (decl float dmv (* dm mv))
    (decl (device const uchar *) qs (+ (+ (+ p (u 16)) (* (shr ib (int 1)) (u 32))) off8))
    (decl uint q0 (deref-cast (device const uint *) qs))
    (decl uint q1 (deref-cast (device const uint *) (+ qs (u 4))))
    (decl
      uint
      s0
      (?: (== (bit-and ib (u 1)) (u 0)) (bit-and q0 (u 252645135)) (bit-and (shr q0 (u 4)) (u 252645135))))
    (decl
      uint
      s1
      (?: (== (bit-and ib (u 1)) (u 0)) (bit-and q1 (u 252645135)) (bit-and (shr q1 (u 4)) (u 252645135))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst off8))
      (call
        half4
        (-
          (*
            ds
            (call
              float4
              (bit-and s0 (u 15))
              (bit-and (shr s0 (u 8)) (u 15))
              (bit-and (shr s0 (u 16)) (u 15))
              (bit-and (shr s0 (u 24)) (u 15))))
          dmv)))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4)))
      (call
        half4
        (-
          (*
            ds
            (call
              float4
              (bit-and s1 (u 15))
              (bit-and (shr s1 (u 8)) (u 15))
              (bit-and (shr s1 (u 16)) (u 15))
              (bit-and (shr s1 (u 24)) (u 15))))
          dmv))))
  ((if (== tt (u 13))
  ((decl ulong rb (* (call ulong (shr K (int 8))) (ul 176)))
    (decl uint ib (bit-and (shr k0 (int 5)) (u 7)))
    (decl
      (device const uchar *)
      p
      (+ (+ W (* (call ulong gr) rb)) (* (call ulong (shr k0 (int 8))) (ul 176))))
    (decl float d (call float (deref-cast (device const half *) p)))
    (decl float dm (call float (deref-cast (device const half *) (+ p (u 2)))))
    (decl float sc)
    (decl float mv)
    (call-stmt mg_k_scale_min (+ p (u 4)) ib sc mv)
    (decl float ds (* d sc))
    (decl float dmv (* dm mv))
    (decl (device const uchar *) qs (+ (+ (+ p (u 48)) (* (shr ib (int 1)) (u 32))) off8))
    (decl (device const uchar *) qh (+ (+ p (u 16)) off8))
    (decl uint q0 (deref-cast (device const uint *) qs))
    (decl uint q1 (deref-cast (device const uint *) (+ qs (u 4))))
    (decl uint h0 (deref-cast (device const uint *) qh))
    (decl uint h1 (deref-cast (device const uint *) (+ qh (u 4))))
    (decl
      uint
      s0
      (?: (== (bit-and ib (u 1)) (u 0)) (bit-and q0 (u 252645135)) (bit-and (shr q0 (u 4)) (u 252645135))))
    (decl
      uint
      s1
      (?: (== (bit-and ib (u 1)) (u 0)) (bit-and q1 (u 252645135)) (bit-and (shr q1 (u 4)) (u 252645135))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst off8))
      (call
        half4
        (-
          (*
            ds
            (call
              float4
              (bit-or (bit-and s0 (u 15)) (shl (bit-and (shr (shr h0 (u 0)) ib) (u 1)) (u 4)))
              (bit-or (bit-and (shr s0 (u 8)) (u 15)) (shl (bit-and (shr (shr h0 (u 8)) ib) (u 1)) (u 4)))
              (bit-or (bit-and (shr s0 (u 16)) (u 15)) (shl (bit-and (shr (shr h0 (u 16)) ib) (u 1)) (u 4)))
              (bit-or (bit-and (shr s0 (u 24)) (u 15)) (shl (bit-and (shr (shr h0 (u 24)) ib) (u 1)) (u 4)))))
          dmv)))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4)))
      (call
        half4
        (-
          (*
            ds
            (call
              float4
              (bit-or (bit-and s1 (u 15)) (shl (bit-and (shr (shr h1 (u 0)) ib) (u 1)) (u 4)))
              (bit-or (bit-and (shr s1 (u 8)) (u 15)) (shl (bit-and (shr (shr h1 (u 8)) ib) (u 1)) (u 4)))
              (bit-or (bit-and (shr s1 (u 16)) (u 15)) (shl (bit-and (shr (shr h1 (u 16)) ib) (u 1)) (u 4)))
              (bit-or (bit-and (shr s1 (u 24)) (u 15)) (shl (bit-and (shr (shr h1 (u 24)) ib) (u 1)) (u 4)))))
          dmv))))
  ((if (== tt (u 23))
  ((decl ulong rb (* (call ulong (shr K (int 8))) (ul 136)))
    (decl uint ib (bit-and (shr k0 (int 5)) (u 7)))
    (decl
      (device const uchar *)
      p
      (+ (+ W (* (call ulong gr) rb)) (* (call ulong (shr k0 (int 8))) (ul 136))))
    (decl float d (call float (deref-cast (device const half *) p)))
    (decl uint sl32 (deref-cast (device const uint *) (+ p (u 4))))
    (decl ushort sh (deref-cast (device const ushort *) (+ p (u 2))))
    (decl
      float
      dl
      (*
        d
        (call
          float
          (-
            (call
              int
              (bit-or
                (bit-and (shr sl32 (* ib (u 4))) (u 15))
                (shl (bit-and (shr sh (* (u 2) ib)) (u 3)) (u 4))))
            (int 32)))))
    (decl uint q32 (deref-cast (device const uint *) (+ (+ (+ p (u 8)) (* ib (u 16))) off4)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst off4))
      (call
        half4
        (*
          dl
          (call
            float4
            (ref kMgIq4Nl (bit-and q32 (u 15)))
            (ref kMgIq4Nl (bit-and (shr q32 (u 8)) (u 15)))
            (ref kMgIq4Nl (bit-and (shr q32 (u 16)) (u 15)))
            (ref kMgIq4Nl (bit-and (shr q32 (u 24)) (u 15)))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst (u 16)) off4))
      (call
        half4
        (*
          dl
          (call
            float4
            (ref kMgIq4Nl (bit-and (shr q32 (u 4)) (u 15)))
            (ref kMgIq4Nl (bit-and (shr q32 (u 12)) (u 15)))
            (ref kMgIq4Nl (bit-and (shr q32 (u 20)) (u 15)))
            (ref kMgIq4Nl (bit-and (shr q32 (u 28)) (u 15))))))))
  ((if (== tt (u 14))
  ((decl ulong rb (* (call ulong (shr K (int 8))) (ul 210)))
    (decl uint rem (bit-and k0 (u 255)))
    (decl uint hi_i (shr rem (int 7)))
    (decl uint qd (bit-and (shr rem (int 5)) (u 3)))
    (decl
      (device const uchar *)
      p
      (+ (+ W (* (call ulong gr) rb)) (* (call ulong (shr k0 (int 8))) (ul 210))))
    (decl float d (call float (deref-cast (device const half *) (+ p (u 208)))))
    (decl (device const uchar *) ql (+ (+ (+ p (* hi_i (u 64))) (?: (bit-and qd (u 1)) (u 32) (u 0))) off8))
    (decl (device const uchar *) qh (+ (+ (+ p (u 128)) (* hi_i (u 32))) off8))
    (decl
      float
      ds
      (*
        d
        (call
          float
          (ref
            (cast (device const char *) (+ (+ p (u 192)) (* hi_i (u 8))))
            (+ (shr off8 (int 4)) (* qd (u 2)))))))
    (decl ushort2 qlp0 (deref-cast (device const ushort2 *) ql))
    (decl ushort2 qlp1 (deref-cast (device const ushort2 *) (+ ql (u 4))))
    (decl ushort2 qhp0 (deref-cast (device const ushort2 *) qh))
    (decl ushort2 qhp1 (deref-cast (device const ushort2 *) (+ qh (u 4))))
    (decl uint ql0 (bit-or (call uint (field qlp0 x)) (shl (call uint (field qlp0 y)) (u 16))))
    (decl uint ql1 (bit-or (call uint (field qlp1 x)) (shl (call uint (field qlp1 y)) (u 16))))
    (decl uint qh0 (bit-or (call uint (field qhp0 x)) (shl (call uint (field qhp0 y)) (u 16))))
    (decl uint qh1 (bit-or (call uint (field qhp1 x)) (shl (call uint (field qhp1 y)) (u 16))))
    (decl uint qsh (* qd (u 2)))
    (decl uint lo0 (?: (< qd (u 2)) (bit-and ql0 (u 252645135)) (bit-and (shr ql0 (u 4)) (u 252645135))))
    (decl uint lo1 (?: (< qd (u 2)) (bit-and ql1 (u 252645135)) (bit-and (shr ql1 (u 4)) (u 252645135))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst off8))
      (call
        half4
        (*
          (call
            float4
            (- (call int (bit-or (bit-and lo0 (u 15)) (shl (bit-and (shr qh0 qsh) (u 3)) (u 4)))) (int 32))
            (-
              (call
                int
                (bit-or
                  (bit-and (shr lo0 (u 8)) (u 15))
                  (shl (bit-and (shr (shr qh0 (u 8)) qsh) (u 3)) (u 4))))
              (int 32))
            (-
              (call
                int
                (bit-or
                  (bit-and (shr lo0 (u 16)) (u 15))
                  (shl (bit-and (shr (shr qh0 (u 16)) qsh) (u 3)) (u 4))))
              (int 32))
            (-
              (call
                int
                (bit-or
                  (bit-and (shr lo0 (u 24)) (u 15))
                  (shl (bit-and (shr (shr qh0 (u 24)) qsh) (u 3)) (u 4))))
              (int 32)))
          ds)))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4)))
      (call
        half4
        (*
          (call
            float4
            (- (call int (bit-or (bit-and lo1 (u 15)) (shl (bit-and (shr qh1 qsh) (u 3)) (u 4)))) (int 32))
            (-
              (call
                int
                (bit-or
                  (bit-and (shr lo1 (u 8)) (u 15))
                  (shl (bit-and (shr (shr qh1 (u 8)) qsh) (u 3)) (u 4))))
              (int 32))
            (-
              (call
                int
                (bit-or
                  (bit-and (shr lo1 (u 16)) (u 15))
                  (shl (bit-and (shr (shr qh1 (u 16)) qsh) (u 3)) (u 4))))
              (int 32))
            (-
              (call
                int
                (bit-or
                  (bit-and (shr lo1 (u 24)) (u 15))
                  (shl (bit-and (shr (shr qh1 (u 24)) qsh) (u 3)) (u 4))))
              (int 32)))
          ds))))
  ((decl ulong idx (+ (* (call ulong gr) (call ulong K)) (call ulong (+ k0 off8))))
    (if (== tt (u 1))
      ((set!
  (deref-cast (threadgroup half4 *) (+ dst off8))
  (deref-cast (device const half4 *) (+ W (* idx (ul 2)))))
        (set!
          (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4)))
          (deref-cast (device const half4 *) (+ W (* (+ idx (ul 4)) (ul 2))))))
      ((if (== tt (u 30))
  ((set!
  (deref-cast (threadgroup half4 *) (+ dst off8))
  (call
    half4
    (call mg_load_bf16 (+ W (* idx (ul 2))))
    (call mg_load_bf16 (+ W (* (+ idx (ul 1)) (ul 2))))
    (call mg_load_bf16 (+ W (* (+ idx (ul 2)) (ul 2))))
    (call mg_load_bf16 (+ W (* (+ idx (ul 3)) (ul 2))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4)))
      (call
        half4
        (call mg_load_bf16 (+ W (* (+ idx (ul 4)) (ul 2))))
        (call mg_load_bf16 (+ W (* (+ idx (ul 5)) (ul 2))))
        (call mg_load_bf16 (+ W (* (+ idx (ul 6)) (ul 2))))
        (call mg_load_bf16 (+ W (* (+ idx (ul 7)) (ul 2)))))))
  ((set!
  (deref-cast (threadgroup half4 *) (+ dst off8))
  (call half4 (deref-cast (device const float4 *) (+ (cast (device const float *) W) idx))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4)))
      (call half4 (deref-cast (device const float4 *) (+ (+ (cast (device const float *) W) idx) (ul 4)))))))
        ))))
    ))
    ))
    ))
    ))
    ))
          )))
    (inline-fn void mg_amx_a32_40 (((device const float *) X) (uint ar) (uint B) (uint K) (uint k0) (uint wt) ((threadgroup half *) dst))
      (decl uint off8 (* wt (u 8)))
      (if (< ar B)
        ((set!
  (deref-cast (threadgroup half4 *) (+ dst off8))
  (call half4 (deref-cast (device const float4 *) (+ (+ (+ X (* ar K)) k0) off8))))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4)))
            (call half4 (deref-cast (device const float4 *) (+ (+ (+ (+ X (* ar K)) k0) off8) (u 4))))))
        ((set! (deref-cast (threadgroup half4 *) (+ dst off8)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst off8) (u 4))) (call half4 (half 0.0))))))
    (kernel mg_qmm_amx (((device const uchar *) W (buffer 0))
  ((device const float *) X (buffer 1))
  ((device float *) Y (buffer 2))
  ((constant uint &) N (buffer 3))
  ((constant uint &) K (buffer 4))
  ((constant uint &) B (buffer 5))
  ((constant uint &) add_y (buffer 6))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup))
      (decl uint tile_m (?: kMgB64 (u 16) (u 32)))
      (decl uint gx (/ (+ N (u 63)) (u 64)))
      (decl uint gy (/ (+ B (- tile_m (u 1))) tile_m))
      (decl uint lin (+ (* (field tgid y) gx) (field tgid x)))
      (decl uint n0 (* (/ lin gy) (u 64)))
      (decl uint b0 (* (% lin gy) tile_m))
      (if (or (>= n0 N) (>= b0 B)) ((return)))
      (decl uint bm (call min tile_m (- B b0)))
      (tg-array float4 rawA 160)
      (tg-array float4 rawB 320)
      (decl (threadgroup half *) sA (cast (threadgroup half *) rawA))
      (decl (threadgroup half *) sB (cast (threadgroup half *) rawB))
      (decl simdgroup_float8x8 c00 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 c01 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 c10 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 c11 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 c20 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 c21 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 c30 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 c31 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint lr (shr tid (int 2)))
      (decl uint wt (bit-and tid (u 3)))
      (for (decl uint k0 (int 0)) (< k0 K) (+= k0 (u 32))
        (if (or (not kMgB64) (< lr (u 16)))
          ((call-stmt mg_amx_a32_40 X (+ b0 lr) B K k0 wt (+ sA (* lr (u 40))))))
        (call-stmt mg_amx_w32_40 W (+ n0 lr) N K k0 kMgTT wt (+ sB (* lr (u 40))))
        (call-stmt mg_amx_w32_40 W (+ (+ n0 lr) (u 32)) N K k0 kMgTT wt (+ sB (* (+ lr (u 32)) (u 40))))
        (tg-barrier)
        (if kMgB64
          ((for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
  (decl simdgroup_half8x8 b0)
  (decl simdgroup_half8x8 b1)
  (decl simdgroup_half8x8 a0)
  (decl simdgroup_half8x8 a1)
  (call-stmt simdgroup_load b0 sB (int 40) (call ulong2 kk (+ (* sg (u 16)) (u 0))) true)
  (call-stmt simdgroup_load b1 sB (int 40) (call ulong2 kk (+ (* sg (u 16)) (u 8))) true)
  (call-stmt simdgroup_load a0 sA (int 40) (call ulong2 kk (int 0)) false)
  (call-stmt simdgroup_multiply_accumulate c00 a0 b0 c00)
  (call-stmt simdgroup_multiply_accumulate c01 a0 b1 c01)
  (if (> bm (u 8))
    ((call-stmt simdgroup_load a1 sA (int 40) (call ulong2 kk (int 8)) false)
      (call-stmt simdgroup_multiply_accumulate c10 a1 b0 c10)
      (call-stmt simdgroup_multiply_accumulate c11 a1 b1 c11))))
            )
          ((for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
  (decl simdgroup_half8x8 b0)
  (decl simdgroup_half8x8 b1)
  (decl simdgroup_half8x8 a0)
  (decl simdgroup_half8x8 a1)
  (call-stmt simdgroup_load b0 sB (int 40) (call ulong2 kk (+ (* sg (u 16)) (u 0))) true)
  (call-stmt simdgroup_load b1 sB (int 40) (call ulong2 kk (+ (* sg (u 16)) (u 8))) true)
  (call-stmt simdgroup_load a0 sA (int 40) (call ulong2 kk (int 0)) false)
  (call-stmt simdgroup_multiply_accumulate c00 a0 b0 c00)
  (call-stmt simdgroup_multiply_accumulate c01 a0 b1 c01)
  (if (> bm (u 8))
    ((call-stmt simdgroup_load a1 sA (int 40) (call ulong2 kk (int 8)) false)
      (call-stmt simdgroup_multiply_accumulate c10 a1 b0 c10)
      (call-stmt simdgroup_multiply_accumulate c11 a1 b1 c11)))
  (if (> bm (u 16))
    ((call-stmt simdgroup_load a0 sA (int 40) (call ulong2 kk (int 16)) false)
      (call-stmt simdgroup_multiply_accumulate c20 a0 b0 c20)
      (call-stmt simdgroup_multiply_accumulate c21 a0 b1 c21)))
  (if (> bm (u 24))
    ((call-stmt simdgroup_load a1 sA (int 40) (call ulong2 kk (int 24)) false)
      (call-stmt simdgroup_multiply_accumulate c30 a1 b0 c30)
      (call-stmt simdgroup_multiply_accumulate c31 a1 b1 c31))))
            ))
        (tg-barrier))
      (decl (threadgroup float *) sC (cast (threadgroup float *) rawB))
      (decl uint wr (shr tid (int 3)))
      (decl uint wc (* (bit-and tid (u 7)) (u 8)))
      (scope
        (call-stmt simdgroup_store c00 sC (int 64) (call ulong2 (+ (* sg (u 16)) (u 0)) (int 0)) false)
        (call-stmt simdgroup_store c01 sC (int 64) (call ulong2 (+ (* sg (u 16)) (u 8)) (int 0)) false)
        (if (> bm (+ (u 0) (u 8)))
          ((call-stmt simdgroup_store c10 sC (int 64) (call ulong2 (+ (* sg (u 16)) (u 0)) (int 8)) false)
            (call-stmt simdgroup_store c11 sC (int 64) (call ulong2 (+ (* sg (u 16)) (u 8)) (int 8)) false)))
        (tg-barrier)
        (decl uint bb (+ (+ b0 (u 0)) wr))
        (if (< bb B)
          ((for (decl uint j (int 0)) (< j (u 8)) (++ j)
  (decl uint r (+ (+ n0 wc) j))
  (if (< r N)
    ((decl uint idx (+ (* bb N) r))
      (decl float v (ref sC (+ (+ (* wr (u 64)) wc) j)))
      (set! (ref Y idx) (?: add_y (+ (ref Y idx) v) v)))))
            ))
        (tg-barrier))
      (if (and (not kMgB64) (> bm (u 16)))
        ((call-stmt simdgroup_store c20 sC (int 64) (call ulong2 (+ (* sg (u 16)) (u 0)) (int 0)) false)
          (call-stmt simdgroup_store c21 sC (int 64) (call ulong2 (+ (* sg (u 16)) (u 8)) (int 0)) false)
          (if (> bm (+ (u 16) (u 8)))
            ((call-stmt simdgroup_store c30 sC (int 64) (call ulong2 (+ (* sg (u 16)) (u 0)) (int 8)) false)
              (call-stmt
                simdgroup_store
                c31
                sC
                (int 64)
                (call ulong2 (+ (* sg (u 16)) (u 8)) (int 8))
                false)))
          (tg-barrier)
          (decl uint bb (+ (+ b0 (u 16)) wr))
          (if (< bb B)
            ((for (decl uint j (int 0)) (< j (u 8)) (++ j)
  (decl uint r (+ (+ n0 wc) j))
  (if (< r N)
    ((decl uint idx (+ (* bb N) r))
      (decl float v (ref sC (+ (+ (* wr (u 64)) wc) j)))
      (set! (ref Y idx) (?: add_y (+ (ref Y idx) v) v)))))
              ))
          (tg-barrier))))
    (kernel mg_glu_amx (((device const uchar *) Wg (buffer 0))
  ((device const uchar *) Wu (buffer 1))
  ((device const float *) X (buffer 2))
  ((device float *) Y (buffer 3))
  ((constant uint &) N (buffer 4))
  ((constant uint &) K (buffer 5))
  ((constant uint &) B (buffer 6))
  ((constant uint &) act_kind (buffer 7))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup))
      (decl uint gx (/ (+ N (u 63)) (u 64)))
      (decl uint gy (/ (+ B (u 15)) (u 16)))
      (decl uint lin (+ (* (field tgid y) gx) (field tgid x)))
      (decl uint n0 (* (/ lin gy) (u 64)))
      (decl uint b0 (* (% lin gy) (u 16)))
      (if (or (>= n0 N) (>= b0 B)) ((return)))
      (decl uint bm (call min (u 16) (- B b0)))
      (tg-array float4 rawA 80)
      (tg-array float4 rawB 320)
      (decl (threadgroup half *) sA (cast (threadgroup half *) rawA))
      (decl (threadgroup half *) sB (cast (threadgroup half *) rawB))
      (decl simdgroup_float8x8 g00 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 g01 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 g10 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 g11 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 u00 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 u01 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 u10 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 u11 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint lr (shr tid (int 2)))
      (decl uint wt (bit-and tid (u 3)))
      (for (decl uint k0 (int 0)) (< k0 K) (+= k0 (u 32))
        (if (< lr (u 16)) ((call-stmt mg_amx_a32_40 X (+ b0 lr) B K k0 wt (+ sA (* lr (u 40))))))
        (call-stmt mg_amx_w32_40 Wg (+ n0 lr) N K k0 kMgTT wt (+ sB (* lr (u 40))))
        (call-stmt mg_amx_w32_40 Wg (+ (+ n0 lr) (u 32)) N K k0 kMgTT wt (+ sB (* (+ lr (u 32)) (u 40))))
        (tg-barrier)
        (scope
          (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
            (decl simdgroup_half8x8 b0)
            (decl simdgroup_half8x8 b1)
            (decl simdgroup_half8x8 a0)
            (decl simdgroup_half8x8 a1)
            (call-stmt simdgroup_load b0 sB (int 40) (call ulong2 kk (+ (* sg (u 16)) (u 0))) true)
            (call-stmt simdgroup_load b1 sB (int 40) (call ulong2 kk (+ (* sg (u 16)) (u 8))) true)
            (call-stmt simdgroup_load a0 sA (int 40) (call ulong2 kk (int 0)) false)
            (call-stmt simdgroup_multiply_accumulate g00 a0 b0 g00)
            (call-stmt simdgroup_multiply_accumulate g01 a0 b1 g01)
            (if (> bm (u 8))
              ((call-stmt simdgroup_load a1 sA (int 40) (call ulong2 kk (int 8)) false)
                (call-stmt simdgroup_multiply_accumulate g10 a1 b0 g10)
                (call-stmt simdgroup_multiply_accumulate g11 a1 b1 g11)))))
        (tg-barrier)
        (call-stmt mg_amx_w32_40 Wu (+ n0 lr) N K k0 kMgTT wt (+ sB (* lr (u 40))))
        (call-stmt mg_amx_w32_40 Wu (+ (+ n0 lr) (u 32)) N K k0 kMgTT wt (+ sB (* (+ lr (u 32)) (u 40))))
        (tg-barrier)
        (scope
          (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
            (decl simdgroup_half8x8 b0)
            (decl simdgroup_half8x8 b1)
            (decl simdgroup_half8x8 a0)
            (decl simdgroup_half8x8 a1)
            (call-stmt simdgroup_load b0 sB (int 40) (call ulong2 kk (+ (* sg (u 16)) (u 0))) true)
            (call-stmt simdgroup_load b1 sB (int 40) (call ulong2 kk (+ (* sg (u 16)) (u 8))) true)
            (call-stmt simdgroup_load a0 sA (int 40) (call ulong2 kk (int 0)) false)
            (call-stmt simdgroup_multiply_accumulate u00 a0 b0 u00)
            (call-stmt simdgroup_multiply_accumulate u01 a0 b1 u01)
            (if (> bm (u 8))
              ((call-stmt simdgroup_load a1 sA (int 40) (call ulong2 kk (int 8)) false)
                (call-stmt simdgroup_multiply_accumulate u10 a1 b0 u10)
                (call-stmt simdgroup_multiply_accumulate u11 a1 b1 u11)))))
        (tg-barrier))
      (decl (threadgroup float *) sCg (cast (threadgroup float *) rawB))
      (decl (threadgroup float *) sCu (+ sCg (* (u 8) (u 64))))
      (decl uint wr (shr tid (int 4)))
      (decl uint wc (* (bit-and tid (u 15)) (u 4)))
      (scope
        (call-stmt simdgroup_store g00 sCg (int 64) (call ulong2 (+ (* sg (u 16)) (u 0)) (int 0)) false)
        (call-stmt simdgroup_store g01 sCg (int 64) (call ulong2 (+ (* sg (u 16)) (u 8)) (int 0)) false)
        (call-stmt simdgroup_store u00 sCu (int 64) (call ulong2 (+ (* sg (u 16)) (u 0)) (int 0)) false)
        (call-stmt simdgroup_store u01 sCu (int 64) (call ulong2 (+ (* sg (u 16)) (u 8)) (int 0)) false)
        (tg-barrier)
        (decl uint bb (+ (+ b0 (u 0)) wr))
        (if (< bb B)
          ((for (decl uint j (int 0)) (< j (u 4)) (++ j)
  (decl uint r (+ (+ n0 wc) j))
  (if (< r N)
    ((set!
  (ref Y (+ (* bb N) r))
  (* (call mg_act (ref sCg (+ (+ (* wr (u 64)) wc) j)) act_kind) (ref sCu (+ (+ (* wr (u 64)) wc) j))))
      )))
            ))
        (tg-barrier))
      (if (> bm (u 8))
        ((call-stmt simdgroup_store g10 sCg (int 64) (call ulong2 (+ (* sg (u 16)) (u 0)) (int 0)) false)
          (call-stmt simdgroup_store g11 sCg (int 64) (call ulong2 (+ (* sg (u 16)) (u 8)) (int 0)) false)
          (call-stmt simdgroup_store u10 sCu (int 64) (call ulong2 (+ (* sg (u 16)) (u 0)) (int 0)) false)
          (call-stmt simdgroup_store u11 sCu (int 64) (call ulong2 (+ (* sg (u 16)) (u 8)) (int 0)) false)
          (tg-barrier)
          (decl uint bb (+ (+ b0 (u 8)) wr))
          (if (< bb B)
            ((for (decl uint j (int 0)) (< j (u 4)) (++ j)
  (decl uint r (+ (+ n0 wc) j))
  (if (< r N)
    ((set!
  (ref Y (+ (* bb N) r))
  (* (call mg_act (ref sCg (+ (+ (* wr (u 64)) wc) j)) act_kind) (ref sCu (+ (+ (* wr (u 64)) wc) j))))
      )))
              ))
          (tg-barrier))))
    (struct MgMoeBuckets
      (uint indir_gu_1 3)
      (uint indir_dn_1 3)
      (uint indir_gu_a 3)
      (uint indir_dn_a 3)
      (uint indir_gu_pk 3)
      (uint pad0)
      (uint n_unique)
      (uint n_c1)
      (uint n_amx)
      (uint pad)
      (uint unique_exp 1024)
      (uint exp_off 1025)
      (uint pair_tok 16384)
      (uint pair_slot 16384)
      (uint idx_c1 1024)
      (uint idx_amx 1024))
    (kernel mg_router_norm_b (((device const float *) X (buffer 0))
  ((device const float *) r_scale (buffer 1))
  ((device float *) hr_all (buffer 2))
  ((constant MgRouterParams &) p (buffer 3))
  (uint b threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint tgs threads_per_threadgroup))
      ;; 2-barrier `float4` FMA `simd_sum` (`128 B` SRAM, literal `0-ULP` parity with
      ;; `mg_router_dual_norm_b`; replaces legacy 8-barrier `sh[256]` tree reduction).
      (tg-array float sh 32)
      (decl uint H (field p H))
      (decl (device const float *) x (+ X (* b H)))
      (decl (device float *) hr (+ hr_all (* b H)))
      (if (!= (bit-and (field p flags) (u 1)) (u 0))
        ((decl float s (f 0.0))
         (if (== (bit-and H (u 3)) (u 0))
           ((decl uint n4 (shr H (int 2)))
            (decl (device const float4 *) x4 (cast (device const float4 *) x))
            (decl float4 s4 (call float4 (f 0.0)))
            (for (decl uint i tid) (< i n4) (+= i tgs)
              (decl float4 v (ref x4 i))
              (set! s4 (fma v v s4)))
            (set! s (+ (+ (field s4 x) (field s4 y)) (+ (field s4 z) (field s4 w)))))
           ((for (decl uint i tid) (< i H) (+= i tgs)
              (decl float v (ref x i))
              (+= s (* v v)))))
         (set! s (call simd_sum s))
         (if (== (bit-and tid (u 31)) (u 0)) ((set! (ref sh (shr tid (int 5))) s)))
         (tg-barrier)
         (if (< tid (u 32))
           ((decl uint nw (shr (+ tgs (u 31)) (int 5)))
            (decl float wv (?: (< tid nw) (ref sh tid) (f 0.0)))
            (decl float tot (call simd_sum wv))
            (if (== tid (u 0))
              ((set! (ref sh (int 0))
                 (* (call rsqrt (+ (/ tot (call float H)) (field p eps)))
                    (call rsqrt (call float H))))))))
         (tg-barrier)
         (decl float inv_rms (ref sh (int 0)))
         (if (== (bit-and H (u 3)) (u 0))
           ((decl uint n4 (shr H (int 2)))
            (decl (device const float4 *) x4 (cast (device const float4 *) x))
            (decl (device const float4 *) rs4 (cast (device const float4 *) r_scale))
            (decl (device float4 *) hr4 (cast (device float4 *) hr))
            (decl float4 inv4 (call float4 inv_rms))
            (decl float4 z4 (call float4 (f 0.0)))
            (for (decl uint i tid) (< i n4) (+= i tgs)
              (set! (ref hr4 i) (fma (fma (ref x4 i) inv4 z4) (ref rs4 i) z4))))
           ((for (decl uint i tid) (< i H) (+= i tgs)
              (set! (ref hr i) (* (* (ref x i) inv_rms) (ref r_scale i)))))))
        ((for (decl uint i tid) (< i H) (+= i tgs)
           (set! (ref hr i) (ref x i)))))))
)

