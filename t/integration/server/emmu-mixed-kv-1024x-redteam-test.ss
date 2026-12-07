;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0103 Red-Team / Blue-Team & True-SMP Invariance Qualification Suite:
;;;   EMMU Plane-B Dual-Tier Mixed-Precision KV (`Q8_0` Hot Sink/Local +
;;;   Split-8 Nibble `Q4_0` Warm Interior, `1,024x` DRAM cut) &
;;;   explicit `Runtime.emmu +mixed-kv-tier` DI module.

(import :std/test
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor)

(export emmu-mixed-kv-1024x-redteam-test)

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

(def (%raises? thunk) => :boolean
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def emmu-mixed-kv-1024x-redteam-test
  (test-suite "ADR-0103 EMMU Dual-Tier Mixed KV (Q8_0 Hot + Q4_0 Warm) 1,024x & Red-Team Traps"

    (test-case "C substrate advertises CAP_EMMU_MIXED_KV_1024X with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-mixed-kv-1024x?) => #t)))

    (test-case "Plan compiler proves exact dual-tier footprint (~50.8% of Q8_0 / ~12.7% of FP32 on Qwen4 8K)"
      (let* ((rdoms (make-u32vector 16 7))
             (t-q   (make-emmu-mixed-kv-tier-table 2 256 2 2))
             (t-g   (make-emmu-mixed-kv-tier-table 8 256 2 2))
             (pq    (compile-emmu-mixed-kv-2d-plan 16 16 2 256 32 128 7 rdoms t-q 2 2 0.25 8))
             (pg    (compile-emmu-mixed-kv-2d-plan 16 16 8 256 32 256 7 rdoms t-g 2 2 0.25 8)))
        (check (emmu-mixed-kv-2d-plan-hot-blocks pq) => 8)     ;; 2 kv_heads * 4 pin
        (check (emmu-mixed-kv-2d-plan-warm-blocks pq) => 504)  ;; 2 kv_heads * 252 interior
        ;; 4*1 + 252*0.5 = 130 vs 256 (Q8_0) vs 1024 (FP32)
        (check (< (* (emmu-mixed-kv-2d-plan-plane-b-mixed-bytes pq) 100)
                  (* (emmu-mixed-kv-2d-plan-plane-b-q8-bytes pq) 52)) => #t)
        (check (< (* (emmu-mixed-kv-2d-plan-plane-b-mixed-bytes pg) 100)
                  (* (emmu-mixed-kv-2d-plan-plane-b-fp32-bytes pg) 13)) => #t)))

    (test-case "Red-Team RT-1/RT-2/RT-3 fail-closed rejections (sink/local Q4 downgrade, unknown tier, tenant, NaN)"
      (let ((ok-doms  (make-u32vector 4 7))
            (bad-doms (make-u32vector 4 7))
            (t-sink-q4 (make-emmu-mixed-kv-tier-table 2 32 2 2))
            (t-loc-q4  (make-emmu-mixed-kv-tier-table 2 32 2 2))
            (t-unk     (make-emmu-mixed-kv-tier-table 2 32 2 2)))
        (u32vector-set! bad-doms 1 99)
        (u8vector-set! t-sink-q4 0 +emmu-kv-tier-q4-warm+)  ;; RT-1: Q4 on sink blk=0
        (u8vector-set! t-loc-q4 31 +emmu-kv-tier-q4-warm+)  ;; RT-1: Q4 on local blk=31
        (u8vector-set! t-unk 10 2)                          ;; RT-2: unknown tier=2
        (check (%raises? (lambda () (compile-emmu-mixed-kv-2d-plan 4 16 2 32 32 128 7 ok-doms t-sink-q4 2 2 0.25 4))) => #t)
        (check (%raises? (lambda () (compile-emmu-mixed-kv-2d-plan 4 16 2 32 32 128 7 ok-doms t-loc-q4 2 2 0.25 4))) => #t)
        (check (%raises? (lambda () (compile-emmu-mixed-kv-2d-plan 4 16 2 32 32 128 7 ok-doms t-unk 2 2 0.25 4))) => #t)
        (check (%raises? (lambda () (compile-emmu-mixed-kv-2d-plan 4 16 2 32 32 128 7 bad-doms (make-emmu-mixed-kv-tier-table 2 32 2 2) 2 2 0.25 4))) => #t)
        ;; RT-3: non-finite input vector fails closed in Split-8 Q4_0 quantizer
        (let ((src (make-f32vector 128 0.5))
              (dst (make-u8vector 64 0))
              (sc  (make-f32vector 1 0.0)))
          (f32vector-set! src 19 +nan.0)
          (check (%raises? (lambda () (quantize-emmu-q4-kv-slab! src 1 128 dst sc))) => #t))))

    (test-case "Red-Team RT-4/RT-5: cross-slab + dirty sink + cross-tenant +nan.0 poison traps & 0-ULP invariance"
      (let* ((B 16) (nq 16) (nkv 2) (nb 64) (bt 32) (hd 128)
             (q-sz   (fx* B (fx* nq hd)))
             (m-sz   (fx* nkv nb))
             (tok-sz (fx* m-sz bt))
             (kv8-sz (fx* tok-sz hd))
             (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
             (q      (make-f32vector q-sz 0.0))
             (kf32   (make-f32vector kv8-sz 0.0))
             (vf32   (make-f32vector kv8-sz 0.0))
             (k8     (make-u8vector kv8-sz 0))
             (v8     (make-u8vector kv8-sz 0))
             (k8s    (make-f32vector tok-sz 0.0))
             (v8s    (make-f32vector tok-sz 0.0))
             (k4     (make-u8vector kv4-sz 0))
             (v4     (make-u8vector kv4-sz 0))
             (k4s    (make-f32vector tok-sz 0.0))
             (v4s    (make-f32vector tok-sz 0.0))
             (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
             (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
             (bdom   (make-u32vector m-sz 11))
             (bseq   (make-u32vector m-sz 4))
             (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
             (rdoms  (make-u32vector B 11))
             (rdom1  (make-u32vector 1 11))
             (o-1w   (make-f32vector q-sz 0.0))
             (o-8w   (make-f32vector q-sz 0.0))
             (o-b1   (make-f32vector (fx* nq hd) 0.0))
             (k-1w   (make-u32vector 8 0))
             (k-8w   (make-u32vector 8 0))
             (k-b1   (make-u32vector 8 0))
             (pool   (create-worker-slab-pool 9)))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i q-sz)
            (f32vector-set! q i (fl+ 0.06 (fl* 0.03 (flsin (fl* (exact->inexact i) 0.017)))))
            (lp (fx+ i 1))))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i kv8-sz)
            (f32vector-set! kf32 i (fl* 0.04 (flcos (fl* (exact->inexact i) 0.013))))
            (f32vector-set! vf32 i (fl* 0.25 (flsin (fl* (exact->inexact i) 0.011))))
            (lp (fx+ i 1))))
        (check (quantize-emmu-int8-kv-slab! kf32 tok-sz hd k8 k8s) => #t)
        (check (quantize-emmu-int8-kv-slab! vf32 tok-sz hd v8 v8s) => #t)
        (check (quantize-emmu-q4-kv-slab! kf32 tok-sz hd k4 k4s) => #t)
        (check (quantize-emmu-q4-kv-slab! vf32 tok-sz hd v4 v4s) => #t)
        ;; Hot interior blocks (4, 8, 12, 16) on Q4_WARM; sink(0,1)+local(62,63) on Q8_HOT
        (let kh-lp ((kh 0 :- :fixnum))
          (when (fx< kh nkv)
            (let blk-lp ((blk 0 :- :fixnum))
              (when (fx< blk nb)
                (let* ((mb     (fx+ (fx* kh nb) blk))
                       (is-pin (or (fx< blk 2) (fx>= blk (fx- nb 2))))
                       (is-hot (and (not is-pin) (memv blk '(4 8 12 16)))))
                  (when (or is-pin is-hot)
                    (let ((off (fx* mb hd)))
                      (let i-lp ((i 0 :- :fixnum))
                        (when (fx< i hd)
                          (u16vector-set! kmin (fx+ off i) +fp16-neg-half+)
                          (u16vector-set! kmax (fx+ off i) +fp16-pos-half+)
                          (i-lp (fx+ i 1))))))
                  ;; RT-4 Cross-slab poison + cold poison:
                  ;; - Pin blocks (Q8_HOT): poison Q4 scales with +nan.0
                  ;; - Hot interior (Q4_WARM): poison Q8 scales with +nan.0
                  ;; - Cold pruned blocks: poison BOTH Q8 & Q4 scales with +nan.0
                  (let t-lp ((t 0 :- :fixnum))
                    (when (fx< t bt)
                      (let ((ti (fx+ (fx* mb bt) t)))
                        (cond
                         (is-pin
                          (f32vector-set! k4s ti +nan.0) (f32vector-set! v4s ti +nan.0))
                         (is-hot
                          (f32vector-set! k8s ti +nan.0) (f32vector-set! v8s ti +nan.0))
                         (else
                          (f32vector-set! k8s ti +nan.0) (f32vector-set! v8s ti +nan.0)
                          (f32vector-set! k4s ti +nan.0) (f32vector-set! v4s ti +nan.0))))
                      (t-lp (fx+ t 1)))))
                (blk-lp (fx+ blk 1))))
            ;; Dirty sink blk=0 (seq=5) & cross-tenant hot interior blk=8 (dom=99): poison BOTH slabs!
            (let ((mb0 (fx+ (fx* kh nb) 0))
                  (mb8 (fx+ (fx* kh nb) 8)))
              (u32vector-set! bseq mb0 5)
              (u32vector-set! bdom mb8 99)
              (for-each
                (lambda (mb)
                  (let t-lp ((t 0 :- :fixnum))
                    (when (fx< t bt)
                      (let ((ti (fx+ (fx* mb bt) t)))
                        (f32vector-set! k8s ti +nan.0) (f32vector-set! v8s ti +nan.0)
                        (f32vector-set! k4s ti +nan.0) (f32vector-set! v4s ti +nan.0))
                      (t-lp (fx+ t 1)))))
                (list mb0 mb8)))
            (kh-lp (fx+ kh 1))))
        (let* ((p1w (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 11 rdoms btier 2 2 0.25 1))
               (p8w (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 11 rdoms btier 2 2 0.25 8))
               (pb1 (compile-emmu-mixed-kv-2d-plan 1 nq nkv nb bt hd 11 rdom1 btier 2 2 0.25 8)))
          (check (execute-emmu-mixed-kv-2d-smp! p1w q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o-1w k-1w pool) => 1)
          (check (execute-emmu-mixed-kv-2d-smp! p8w q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o-8w k-8w pool) => 8)
          (check (execute-emmu-mixed-kv-2d-smp! pb1 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdom1 o-b1 k-b1 pool) => 8)
          ;; Zero NaN leaks across BOTH slabs!
          (check (%f32-all-finite? o-8w) => #t)
          (check (u32vector-ref k-8w 0) => 6)
          ;; Exact 0-ULP 1W == 8W & B=1 == B=16 slot 0 invariance
          (check (%f32-exact-eq? o-1w o-8w q-sz) => #t)
          (check (%f32-exact-eq? o-b1 o-8w (fx* nq hd)) => #t))))))
