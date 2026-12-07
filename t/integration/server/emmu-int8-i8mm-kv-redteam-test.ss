;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0102 Red-Team / Blue-Team & True-SMP Invariance Qualification Suite:
;;;   EMMU Plane-B Q8_0 INT8 KV + ARM64 I8MM (SMMLA) 2D (`512x` DRAM cut)
;;;   & explicit `Runtime.emmu +int-matmul-kv` DI module.

(import :std/test
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/pipeline-compiler
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor)

(export emmu-int8-i8mm-kv-redteam-test)

(def +fp16-pos-half+  #x3800)
(def +fp16-neg-half+  #xB800)
(def +fp16-pos-small+ #x211E)
(def +fp16-neg-small+ #xA11E)

(def (%f32-exact-eq? (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :boolean
  (let lp ((i 0 :- :fixnum)) => :boolean
    (cond ((fx>= i n) #t)
          ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
          (else #f))))

(def (%f32-all-finite? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((flfinite? (f32vector-ref v i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%f32-cosine (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :flonum
  (let lp ((i 0 :- :fixnum) (dot 0.0 :- :flonum) (na 0.0 :- :flonum) (nb 0.0 :- :flonum)) => :flonum
    (if (fx>= i n)
      (fl/ dot (fl+ (fl* (flsqrt na) (flsqrt nb)) 1.0e-12))
      (let ((va (f32vector-ref a i))
            (vb (f32vector-ref b i)))
        (lp (fx+ i 1) (fl+ dot (fl* va vb)) (fl+ na (fl* va va)) (fl+ nb (fl* vb vb)))))))

(def (%raises? thunk) => :boolean
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def emmu-int8-i8mm-kv-redteam-test
  (test-suite "ADR-0102 EMMU INT8 I8MM SMMLA 2D KV & Red-Team Poison Traps"

    (test-case "C substrate advertises CAP_EMMU_INT8_I8MM_KV with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-int8-i8mm-kv?) => #t)))

    (test-case "Plan compiler proves exact 4x vs FP32 & 2x vs FP16 Plane-B footprint (Qwen4 & Gemma-4)"
      (let* ((rdoms (make-u32vector 16 7))
             (pq    (compile-emmu-int8-i8mm-kv-2d-plan 16 16 2 256 32 128 7 rdoms 4 12 0.25 8))
             (pg    (compile-emmu-int8-i8mm-kv-2d-plan 16 16 8 256 32 256 7 rdoms 4 12 0.25 8)))
        (check (emmu-int8-i8mm-kv-2d-plan-n-pairs pq) => 8)
        (check (* (emmu-int8-i8mm-kv-2d-plan-plane-b-int8-bytes pq) 4)
               => (emmu-int8-i8mm-kv-2d-plan-plane-b-fp32-bytes pq))
        (check (* (emmu-int8-i8mm-kv-2d-plan-plane-b-int8-bytes pq) 2)
               => (emmu-int8-i8mm-kv-2d-plan-plane-b-fp16-bytes pq))
        (check (* (emmu-int8-i8mm-kv-2d-plan-plane-b-int8-bytes pg) 4)
               => (emmu-int8-i8mm-kv-2d-plan-plane-b-fp32-bytes pg))))

    (test-case "Red-Team RT-1/RT-2/RT-3 fail-closed rejections (tenant, odd GQA, hd>256, unaligned, NaN quant)"
      (let ((bad-doms (make-u32vector 4 7))
            (ok-doms  (make-u32vector 4 7)))
        (u32vector-set! bad-doms 2 99)
        ;; RT-1: cross-tenant Weaver mismatch
        (check (%raises? (lambda () (compile-emmu-int8-i8mm-kv-2d-plan 4 16 2 32 32 128 7 bad-doms 2 2 0.25 4))) => #t)
        ;; RT-2: odd GQA ratio (6Q / 2KV = 3)
        (check (%raises? (lambda () (compile-emmu-int8-i8mm-kv-2d-plan 4 6 2 32 32 128 7 ok-doms 2 2 0.25 4))) => #t)
        ;; RT-3a: head_dim > 256 violates exact int32->FP32 (< 2^24) bound
        (check (%raises? (lambda () (compile-emmu-int8-i8mm-kv-2d-plan 4 16 2 32 32 512 7 ok-doms 2 2 0.25 4))) => #t)
        ;; RT-3b: head_dim not 16-byte aligned for SMMLA
        (check (%raises? (lambda () (compile-emmu-int8-i8mm-kv-2d-plan 4 16 2 32 32 120 7 ok-doms 2 2 0.25 4))) => #t)
        ;; RT-3c: non-finite input vector fails closed in Q8_0 slab quantizer
        (let ((src (make-f32vector 128 0.5))
              (dst (make-u8vector 128 0))
              (sc  (make-f32vector 1 0.0)))
          (f32vector-set! src 17 +nan.0)
          (check (%raises? (lambda () (quantize-emmu-int8-kv-slab! src 1 128 dst sc))) => #t))))

    (test-case "Red-Team RT-4/RT-5/RT-6: +nan.0 scale poison traps, 1W==8W 0-ULP, B=1==B=16 0-ULP, cosine > 0.997"
      (let* ((B 16) (nq 16) (nkv 2) (nb 64) (bt 32) (hd 128)
             (q-sz   (fx* B (fx* nq hd)))
             (m-sz   (fx* nkv nb))
             (tok-sz (fx* m-sz bt))
             (kv-sz  (fx* tok-sz hd))
             (q      (make-f32vector q-sz 0.0))
             (kf32   (make-f32vector kv-sz 0.0))
             (vf32   (make-f32vector kv-sz 0.0))
             (ki8    (make-u8vector kv-sz 0))
             (vi8    (make-u8vector kv-sz 0))
             (ksc    (make-f32vector tok-sz 0.0))
             (vsc    (make-f32vector tok-sz 0.0))
             (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
             (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
             (bdom   (make-u32vector m-sz 11))
             (bseq   (make-u32vector m-sz 4))
             (rdoms  (make-u32vector B 11))
             (rdom1  (make-u32vector 1 11))
             (o-f32  (make-f32vector q-sz 0.0))
             (o-1w   (make-f32vector q-sz 0.0))
             (o-8w   (make-f32vector q-sz 0.0))
             (o-b1   (make-f32vector (fx* nq hd) 0.0))
             (k-f32  (make-u32vector nq 0))
             (k-1w   (make-u32vector 8 0))
             (k-8w   (make-u32vector 8 0))
             (k-b1   (make-u32vector 8 0))
             (pool   (create-worker-slab-pool 9)))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i q-sz)
            (f32vector-set! q i (fl+ 0.06 (fl* 0.03 (flsin (fl* (exact->inexact i) 0.017)))))
            (lp (fx+ i 1))))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i kv-sz)
            (f32vector-set! kf32 i (fl* 0.04 (flcos (fl* (exact->inexact i) 0.013))))
            (f32vector-set! vf32 i (fl* 0.25 (flsin (fl* (exact->inexact i) 0.011))))
            (lp (fx+ i 1))))
        (check (quantize-emmu-int8-kv-slab! kf32 tok-sz hd ki8 ksc) => #t)
        (check (quantize-emmu-int8-kv-slab! vf32 tok-sz hd vi8 vsc) => #t)
        ;; Set hot interior blocks (blk 4, 8, 12, 16) + 2 sink (0,1) + 2 local (62,63)
        (let kh-lp ((kh 0 :- :fixnum))
          (when (fx< kh nkv)
            (for-each
              (lambda (blk)
                (let ((off (fx* (fx+ (fx* kh nb) blk) hd)))
                  (let i-lp ((i 0 :- :fixnum))
                    (when (fx< i hd)
                      (u16vector-set! kmin (fx+ off i) +fp16-neg-half+)
                      (u16vector-set! kmax (fx+ off i) +fp16-pos-half+)
                      (i-lp (fx+ i 1))))))
              '(0 1 4 8 12 16 62 63))
            ;; RT-4/RT-5 Poison Traps:
            ;; - blk=0 (sink!): mark DIRTY Seqlock (seq=5) + poison ksc/vsc with +nan.0
            ;; - blk=8 (hot!):  mark CROSS-TENANT (dom=99) + poison ksc/vsc with +nan.0
            ;; - blk=25 (cold pruned): eligible dom/seq, poison ksc/vsc with +nan.0
            (let ((mb0  (fx+ (fx* kh nb) 0))
                  (mb8  (fx+ (fx* kh nb) 8))
                  (mb25 (fx+ (fx* kh nb) 25)))
              (u32vector-set! bseq mb0 5)
              (u32vector-set! bdom mb8 99)
              (for-each
                (lambda (mb)
                  (let t-lp ((t 0 :- :fixnum))
                    (when (fx< t bt)
                      (f32vector-set! ksc (fx+ (fx* mb bt) t) +nan.0)
                      (f32vector-set! vsc (fx+ (fx* mb bt) t) +nan.0)
                      (t-lp (fx+ t 1)))))
                (list mb0 mb8 mb25)))
            (kh-lp (fx+ kh 1))))
        (let* ((pf32 (compile-emmu-fused-pipeline-plan B nq nkv nb bt hd 11 rdoms 2 2 0.25 8))
               (p1w  (compile-emmu-int8-i8mm-kv-2d-plan B nq nkv nb bt hd 11 rdoms 2 2 0.25 1))
               (p8w  (compile-emmu-int8-i8mm-kv-2d-plan B nq nkv nb bt hd 11 rdoms 2 2 0.25 8))
               (pb1  (compile-emmu-int8-i8mm-kv-2d-plan 1 nq nkv nb bt hd 11 rdom1 2 2 0.25 8)))
          (execute-emmu-fused-pipeline-smp! pf32 q kmin kmax bdom bseq kf32 vf32 rdoms o-f32 k-f32 pool)
          (check (execute-emmu-int8-i8mm-kv-2d-smp! p1w q kmin kmax bdom bseq ki8 ksc vi8 vsc rdoms o-1w k-1w pool) => 1)
          (check (execute-emmu-int8-i8mm-kv-2d-smp! p8w q kmin kmax bdom bseq ki8 ksc vi8 vsc rdoms o-8w k-8w pool) => 8)
          (check (execute-emmu-int8-i8mm-kv-2d-smp! pb1 q kmin kmax bdom bseq ki8 ksc vi8 vsc rdom1 o-b1 k-b1 pool) => 8)
          ;; Zero NaN leaks despite poisoned dirty sink, cross-tenant hot, and cold blocks!
          (check (%f32-all-finite? o-8w) => #t)
          (check (u32vector-ref k-8w 0) => 6) ;; 8 hot/pin minus dirty blk0 & cross-tenant blk8 = 6!
          ;; Exact 0-ULP 1W == 8W & B=1 == B=16 slot 0 invariance
          (check (%f32-exact-eq? o-1w o-8w q-sz) => #t)
          (check (%f32-exact-eq? o-b1 o-8w (fx* nq hd)) => #t)
          ;; High numerical fidelity vs FP32 reference
          (check (fl> (%f32-cosine o-f32 o-8w q-sz) 0.997) => #t))))))
