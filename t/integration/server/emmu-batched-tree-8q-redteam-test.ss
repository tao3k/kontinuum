;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0108 Red-Team / Blue-Team & 8-Query SMMLA Shared-KV GQA + Batched Q8 GDN
;;; Qualification Suite (`Runtime.emmu +batched-tree-emmu`).

(import :std/test
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/spec-tree-verify
        :tao3k/kontinuum/runtime/emmu/batched-tree-emmu)

(export emmu-batched-tree-8q-redteam-test)

(def +fp16-pos-half+  #x3800)
(def +fp16-neg-half+  #xB800)
(def +fp16-pos-small+ #x211E)
(def +fp16-neg-small+ #xA11E)

(def (%raises? thunk) => :boolean
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def (%f32-exact-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%f32-max-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum) (md 0.0 :- :flonum)) => :flonum
      (if (fx>= i n) md
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d md) d md)))))))

(def emmu-batched-tree-8q-redteam-test
  (test-suite "ADR-0108 8-Query SMMLA Shared-KV GQA & Multi-Request Batched Q8 GDN"

    (test-case "Extended EMMU batched-tree capability valid with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (emmu-has-batched-tree-8q-smmla?) => #t)))

    (test-case "Red-Team RT-1..3 & Parity: 8Q SMMLA GQA vs ADR-0103 2Q, 1W == 8W 0-ULP, fail-closed guards"
      (let* ((B 16) (nq 16) (nkv 2) (nb 32) (bt 32) (hd 128)
             (q-sz   (fx* B (fx* nq hd)))
             (m-sz   (fx* nkv nb))
             (tok-sz (fx* m-sz bt))
             (kv8-sz (fx* tok-sz hd))
             (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
             (q      (make-f32vector q-sz 0.0))
             (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
             (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
             (bdom   (make-u32vector m-sz 42))
             (bseq   (make-u32vector m-sz 4))
             (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
             (ks32   (make-f32vector kv8-sz 0.0))
             (vs32   (make-f32vector kv8-sz 0.0))
             (k8     (make-u8vector kv8-sz 0)) (v8 (make-u8vector kv8-sz 0))
             (k8s    (make-f32vector tok-sz 0.0)) (v8s (make-f32vector tok-sz 0.0))
             (k4     (make-u8vector kv4-sz 0)) (v4 (make-u8vector kv4-sz 0))
             (k4s    (make-f32vector tok-sz 0.0)) (v4s (make-f32vector tok-sz 0.0))
             (rdoms  (make-u32vector B 42))
             (o1     (make-f32vector q-sz 0.0))
             (o8     (make-f32vector q-sz 0.0))
             (o-ref  (make-f32vector q-sz 0.0))
             (ko1    (make-u32vector nq 0))
             (ko8    (make-u32vector nq 0))
             (ko-ref (make-u32vector 8 0))
             (pool   (create-worker-slab-pool 8)))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i q-sz)
            (f32vector-set! q i (fl+ 0.15 (fl* 0.05 (flsin (fl* (exact->inexact i) 0.017)))))
            (lp (fx+ i 1))))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i kv8-sz)
            (f32vector-set! ks32 i (fl* 0.10 (flcos (fl* (exact->inexact i) 0.013))))
            (f32vector-set! vs32 i (fl* 0.20 (flsin (fl* (exact->inexact i) 0.011))))
            (lp (fx+ i 1))))
        (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
        (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
        (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
        (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
        ;; Mark 4 interior blocks hot
        (for-each
          (lambda (blk)
            (let kh-lp ((kh 0 :- :fixnum))
              (when (fx< kh nkv)
                (let ((off (fx* (fx+ (fx* kh nb) blk) hd)))
                  (let i-lp ((i 0 :- :fixnum))
                    (when (fx< i hd)
                      (u16vector-set! kmin (fx+ off i) +fp16-neg-half+)
                      (u16vector-set! kmax (fx+ off i) +fp16-pos-half+)
                      (i-lp (fx+ i 1)))))
                (kh-lp (fx+ kh 1)))))
          '(6 12 18 24))
        (let ((p1    (compile-emmu-batched-tree-gqa-plan B nq nkv nb bt hd 42 2 2 0.25 1))
              (p8    (compile-emmu-batched-tree-gqa-plan B nq nkv nb bt hd 42 2 2 0.25 8))
              (p-ref (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 42 rdoms btier 2 2 0.25 8)))
          (execute-emmu-batched-tree-8q-gqa-smp! p1 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o1 ko1 pool)
          (execute-emmu-batched-tree-8q-gqa-smp! p8 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o8 ko8 pool)
          (execute-emmu-mixed-kv-2d-smp! p-ref q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o-ref ko-ref pool)
          ;; 1W == 8W 0-ULP bit-exact!
          (check (%f32-exact-eq? o1 o8) => #t)
          ;; Parity against ADR-0103 mixed-KV reference (tight float tolerance < 1e-4)
          (check (fl< (%f32-max-diff o8 o-ref) 1.0e-4) => #t)
          ;; RT-1: Sink block 0 downgraded to Q4_WARM rejected fail-closed
          (u8vector-set! btier 0 1)
          (check (%raises? (lambda ()
                             (execute-emmu-batched-tree-8q-gqa-smp! p1 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o1 ko1 pool))) => #t)
          (u8vector-set! btier 0 0)
          ;; RT-3: Cross-tenant request domain rejected fail-closed
          (u32vector-set! rdoms 5 99)
          (check (%raises? (lambda ()
                             (execute-emmu-batched-tree-8q-gqa-smp! p1 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o1 ko1 pool))) => #t)
          (u32vector-set! rdoms 5 42))))

    (test-case "Multi-Request Batched Q8_0 I8MM 8x2 GDN: 1W == 8W 0-ULP & Cross-Tenant Fail-Closed"
      (let* ((B-req 4) (nh 16) (K 8) (dk 128) (dv 128)
             (topo  (make-linear-spec-tree-topology K))
             (bh    (fx* B-req nh))
             (s-sz  (fx* bh (fx* dv dk)))
             (sc-sz (fx* bh dv))
             (q-sz  (fx* bh (fx* K dk)))
             (v-sz  (fx* bh (fx* K dv)))
             (ab-sz (fx* bh K))
             (sf32  (make-f32vector s-sz 0.05))
             (si8   (make-u8vector s-sz 0))
             (ssc   (make-f32vector sc-sz 0.0))
             (q     (make-f32vector q-sz 0.08))
             (k     (make-f32vector q-sz 0.07))
             (v     (make-f32vector v-sz 0.12))
             (al    (make-f32vector ab-sz 0.92))
             (be    (make-f32vector ab-sz 0.25))
             (rdoms (make-u32vector B-req 42))
             (o1    (make-f32vector v-sz 0.0))
             (o8    (make-f32vector v-sz 0.0))
             (pool  (create-worker-slab-pool 8))
             (p1    (compile-emmu-batched-tree-gdn-plan B-req nh K dk dv 42 1))
             (p8    (compile-emmu-batched-tree-gdn-plan B-req nh K dk dv 42 8)))
        (quantize-emmu-gdn-q8-state! sf32 bh dv dk si8 ssc)
        (execute-emmu-batched-tree-gdn-smp! p1 topo si8 ssc q k v al be rdoms o1 pool)
        (execute-emmu-batched-tree-gdn-smp! p8 topo si8 ssc q k v al be rdoms o8 pool)
        (check (%f32-exact-eq? o1 o8) => #t)
        ;; RT-3: Cross-tenant request rejected fail-closed
        (u32vector-set! rdoms 2 99)
        (check (%raises? (lambda ()
                           (execute-emmu-batched-tree-gdn-smp! p1 topo si8 ssc q k v al be rdoms o1 pool))) => #t)))))
