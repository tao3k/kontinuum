;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for Model-Blind Global Attention Topology & NeoX
;;; Frequency-Split Discovery (`runtime/wavefront/super-topm-topology.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/super-topm-topology)

(export super-topm-topology-pure-pbt-test)

(def (%mk-mock-prog ops-list buf-bytes-vec)
  (let ((ops-vec (list->vector ops-list)))
    (make-gpu-program
      #f #f 4096 32000 0
      (make-vector (vector-length buf-bytes-vec) 0)
      buf-bytes-vec
      (make-vector (vector-length buf-bytes-vec) 0)
      (vector-length buf-bytes-vec)
      '#() 0
      '() ops-vec #f
      -1 -1 -1
      -1 -1 -1 -1 0
      (make-hash-table) (make-hash-table)
      #f '() '#() '#() -1 -1 -1
      #f 0 0 (make-s32vector 1 0) (make-hash-table)
      #f #f 0.0
      #f
      (make-u32vector 1 0) (make-u8vector 64 0) (make-u32vector 1 0)
      (make-f32vector 1 0.0) (make-u32vector 20 0)
      #f 1
      -1 (make-u32vector 64 0) #f #f '#() (make-u32vector 1 0)
      -1 -1 -1 0 0 #f #f 1 1 1 0)))

(def (%mk-op kind pairs)
  (let ((u (make-u32vector +gpu-op-meta-u32s+ 0)))
    (u32vector-set! u 0 kind)
    (for-each (lambda (kv) (u32vector-set! u (car kv) (cdr kv))) pairs)
    u))

(def super-topm-topology-pure-pbt-test
  (test-suite "Super-TopM Global Attention Topology & NeoX Frequency-Split Pure PBT"

    (test-case "super-topm-u32-bits->f32 decodes zero, subnormals, normals, signed inf, and NaN"
      (check (super-topm-u32-bits->f32 #x00000000) => 0.0)
      (check (super-topm-u32-bits->f32 #x80000000) => 0.0)
      (check (super-topm-u32-bits->f32 #x3F800000) => 1.0)
      (check (super-topm-u32-bits->f32 #xC0200000) => -2.5)
      (check (super-topm-u32-bits->f32 #x461C4000) => 10000.0)
      (check (super-topm-u32-bits->f32 #x49742400) => 1000000.0)
      ;; Subnormal positive and negative
      (check (> (super-topm-u32-bits->f32 #x00000001) 0.0) => #t)
      (check (< (super-topm-u32-bits->f32 #x80000001) 0.0) => #t)
      ;; +Inf, -Inf, NaN
      (check (infinite? (super-topm-u32-bits->f32 #x7F800000)) => #t)
      (check (> (super-topm-u32-bits->f32 #x7F800000) 0.0) => #t)
      (check (infinite? (super-topm-u32-bits->f32 #xFF800000)) => #t)
      (check (< (super-topm-u32-bits->f32 #xFF800000) 0.0) => #t)
      (check (nan? (super-topm-u32-bits->f32 #x7FC00000)) => #t))

    (test-case "super-topm-neox-split-pack enforces float4 alignment, NeoX pair closure, and parameter clamping"
      (let* ((p128  (super-topm-neox-split-pack 128 128 10000.0 32))
             (hr128 (arithmetic-shift p128 -16))
             (fc128 (bitwise-and p128 #xFFFF))
             (p256  (super-topm-neox-split-pack 256 64 1000000.0 32))
             (hr256 (arithmetic-shift p256 -16))
             (fc256 (bitwise-and p256 #xFFFF))
             ;; rotary-dim=0 defaults to head-dim; rope-theta<=1.0 defaults to 10000.0
             (pdef  (super-topm-neox-split-pack 128 0 0.5 32))
             ;; rotary-dim > head-dim clamps to head-dim
             (pclmp (super-topm-neox-split-pack 128 512 10000.0 32))
             ;; Huge block-width saturates f_cnt_v4 <= half_r_v4
             (psat  (super-topm-neox-split-pack 128 128 10000.0 100000))
             ;; block-width=1 shrinks fast pairs relative to block-width=32
             (pw1   (super-topm-neox-split-pack 128 128 10000.0 1)))
        (check hr128 => 16)
        (check (and (> fc128 0) (< fc128 hr128)) => #t)
        ;; Partial RoPE: rot_dim=64 -> half_r=32 -> half_r_v4=8
        (check hr256 => 8)
        (check (and (> fc256 0) (<= fc256 hr256)) => #t)
        (check pdef => p128)
        (check pclmp => p128)
        (check (bitwise-and psat #xFFFF) => 16)
        (check (< (bitwise-and pw1 #xFFFF) fc128) => #t)))

    (test-case "super-topm-discover-global-layers pairs RoPE metadata and filters SWA, non-FP16, and bad head dims"
      ;; Buf 2: global FP16 K cache for h_kv=4, d=128, kcap=64 -> 4*128*2*64 = 65536 B
      ;; Buf 6: global FP16 K cache for h_kv=2, d=256, kcap=32 (kv-rng=0 inferred!) -> 2*256*2*32 = 32768 B
      ;; Buf 10: SWA layer (must be skipped)
      ;; Buf 11: bad head-dim d=64 (must be skipped)
      ;; Buf 12: non-FP16 kbytes mismatch (must be skipped)
      (let* ((bufs (vector 0 0 65536 0 0 0 32768 0 0 0 65536 32768 100))
             ;; Op 0: qkv-prep for k_b=2 with rot_dim=128, theta=1000000.0 (#x49742400)
             (op0 (%mk-op +mg-op-qkv-prep+ '((4 . 2) (28 . 128) (33 . #x49742400))))
             ;; Op 1: valid Global FP16 GQA layer (d=128, explicit kv-rng=64)
             (op1 (%mk-op +mg-op-gqa-attn+
                    '((1 . 1) (2 . 2) (3 . 3) (4 . 4)
                      (25 . 8) (26 . 4) (27 . 128) (28 . 64) (29 . 1) (30 . 0) (33 . #x3D800000))))
             ;; Op 2: valid unpaired Global FP16 GQA layer (d=256, kv-rng=0 -> inferred kcap=32)
             (op2 (%mk-op +mg-op-gqa-attn+
                    '((1 . 5) (2 . 6) (3 . 7) (4 . 8)
                      (25 . 8) (26 . 2) (27 . 256) (28 . 0) (29 . 0) (30 . 0) (33 . #x3D000000))))
             ;; Op 3: SWA layer (swa=512 -> rejected)
             (op3 (%mk-op +mg-op-gqa-attn+
                    '((1 . 1) (2 . 10) (3 . 3) (4 . 4)
                      (25 . 8) (26 . 4) (27 . 128) (28 . 64) (29 . 0) (30 . 512))))
             ;; Op 4: unsupported d=64 (-> rejected)
             (op4 (%mk-op +mg-op-gqa-attn+
                    '((1 . 1) (2 . 11) (3 . 3) (4 . 4)
                      (25 . 8) (26 . 4) (27 . 64) (28 . 64) (29 . 0) (30 . 0))))
             ;; Op 5: non-FP16 size mismatch (-> rejected)
             (op5 (%mk-op +mg-op-gqa-attn+
                    '((1 . 1) (2 . 12) (3 . 3) (4 . 4)
                      (25 . 8) (26 . 4) (27 . 128) (28 . 64) (29 . 0) (30 . 0))))
             ;; Op 6: h_q not divisible by h_kv (7 % 4 != 0 -> rejected)
             (op6 (%mk-op +mg-op-gqa-attn+
                    '((1 . 1) (2 . 2) (3 . 3) (4 . 4)
                      (25 . 7) (26 . 4) (27 . 128) (28 . 64) (29 . 0) (30 . 0))))
             (prog (%mk-mock-prog (list op0 op1 op2 op3 op4 op5 op6) bufs))
             (found (super-topm-discover-global-layers prog)))
        (check (length found) => 2)
        (let ((s1 (car found))
              (s2 (cadr found)))
          (check (vector-ref s1 0) => 1)
          (check (vector-ref s1 7) => 128)
          (check (vector-ref s1 8) => 64)
          (check (vector-ref s1 11) => (super-topm-neox-split-pack 128 128 1000000.0 32))
          (check (vector-ref s2 0) => 2)
          (check (vector-ref s2 7) => 256)
          (check (vector-ref s2 8) => 32)
          (check (vector-ref s2 11) => (super-topm-neox-split-pack 256 256 10000.0 32)))))))
