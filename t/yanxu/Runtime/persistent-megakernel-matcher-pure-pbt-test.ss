;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Mutation-Killing Test Suite for
;;; `runtime/wavefront/persistent-megakernel-matcher.ss`
;;; (Target: `persistent-megakernel-matcher`).

(import :std/test
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/persistent-megakernel-matcher)

(export persistent-megakernel-matcher-pure-pbt-test)

(def (%mk-op pairs)
  (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
    (for-each (lambda (p) (u32vector-set! v (car p) (cdr p))) pairs)
    v))

(def (%vec-reader ops) (lambda (i) (vector-ref ops i)))

(def persistent-megakernel-matcher-pure-pbt-test
  (test-suite "persistent-megakernel-matcher pure PBT"
    (test-case "valid-buf, dim alignment predicates, and conservative liveness analysis"
      (check (pvm-valid-buf? 0) => #t)
      (check (pvm-valid-buf? #x0FFFFFFE) => #t)
      (check (pvm-valid-buf? -1) => #f)
      (check (pvm-valid-buf? #x0FFFFFFF) => #f)
      (check (pvm-valid-buf? 'bad) => #f)
      (check (pvm-dim-valid? 32) => #t)
      (check (pvm-dim-valid? 0) => #f)
      (check (pvm-dim-valid? 31) => #f)
      (check (pvm-dim-valid-64? 64) => #t)
      (check (pvm-dim-valid-64? 32) => #f)
      (check (pvm-dim-valid-64? 0) => #f)
      ;; Liveness checks: overwritten vs read vs RMW
      (let* ((op-over-rms (%mk-op '((0 . 1) (1 . 9) (2 . 4))))
             (op-over-glu (%mk-op '((0 . 5) (1 . 9) (2 . 4))))
             (op-over-lin (%mk-op '((0 . 4) (1 . 9) (2 . 4) (27 . 0))))
             (op-rmw-lin  (%mk-op '((0 . 4) (1 . 9) (2 . 4) (27 . 1))))
             (op-read-b0  (%mk-op '((0 . 4) (1 . 4) (2 . 8) (27 . 0))))
             (op-read-b2  (%mk-op '((0 . 22) (1 . 9) (2 . 8) (3 . 4))))
             (op-res-b1   (%mk-op '((0 . 21) (1 . 9) (2 . 4))))
             (op-noop     (%mk-op '((0 . 4) (1 . 9) (2 . 8) (27 . 0)))))
        (check (pvm-scratch-buf-dead-after? (%vec-reader (vector op-noop)) 4 0 1) => #t)
        (check (pvm-scratch-buf-dead-after? (%vec-reader (vector op-noop op-over-rms op-read-b0)) 4 0 3) => #t)
        (check (pvm-scratch-buf-dead-after? (%vec-reader (vector op-over-glu op-read-b0)) 4 0 2) => #t)
        (check (pvm-scratch-buf-dead-after? (%vec-reader (vector op-over-lin op-read-b0)) 4 0 2) => #t)
        (check (pvm-scratch-buf-dead-after? (%vec-reader (vector op-rmw-lin)) 4 0 1) => #f)
        (check (pvm-scratch-buf-dead-after? (%vec-reader (vector op-read-b0)) 4 0 1) => #f)
        (check (pvm-scratch-buf-dead-after? (%vec-reader (vector op-read-b2)) 4 0 1) => #f)
        (check (pvm-scratch-buf-dead-after? (%vec-reader (vector op-res-b1)) 4 0 1) => #f)))

    (test-case "pvm-match-ffn-at matches 3-op and 4-op FFN subgraphs and rejects live y_down or invalid bounds"
      (let* ((ffn3 (vector
                     (%mk-op '((0 . 1) (1 . 1) (2 . 2) (9 . 10) (25 . 64) (33 . #x38D1B717)))
                     (%mk-op '((0 . 5) (1 . 2) (2 . 3) (9 . 11) (10 . 12) (17 . 2) (18 . 2) (25 . 128) (26 . 64) (27 . 1)))
                     (%mk-op '((0 . 4) (1 . 3) (2 . 1) (9 . 13) (17 . 2) (25 . 64) (26 . 128) (27 . 1) (28 . 1)))))
             (ffn4-dead (vector
                          (%mk-op '((0 . 1) (1 . 1) (2 . 2) (9 . #xFFFFFFFF) (25 . 64) (33 . #x38D1B717)))
                          (%mk-op '((0 . 5) (1 . 2) (2 . 3) (9 . 11) (10 . 12) (17 . 2) (18 . 0) (25 . 128) (26 . 64) (27 . 2)))
                          (%mk-op '((0 . 4) (1 . 3) (2 . 4) (9 . 13) (17 . 2) (25 . 64) (26 . 128) (27 . 0) (28 . 0)))
                          (%mk-op '((0 . 21) (1 . 1) (2 . 4) (25 . 64) (33 . #x3F800000)))))
             (ffn4-live (vector
                          (vector-ref ffn4-dead 0) (vector-ref ffn4-dead 1)
                          (vector-ref ffn4-dead 2) (vector-ref ffn4-dead 3)
                          (%mk-op '((0 . 4) (1 . 4) (2 . 5) (9 . 14) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))))
             (m3 (pvm-match-ffn-at (%vec-reader ffn3) 0 3))
             (m4 (pvm-match-ffn-at (%vec-reader ffn4-dead) 0 4)))
        (check (pvm-ffn-match? m3) => #t)
        (check (pvm-ffn-match-ops-consumed m3) => 3)
        (check (pvm-ffn-match-has-wn m3) => 1)
        (check (pvm-ffn-match-is-res4 m3) => 0)
        (check (pvm-ffn-match? m4) => #t)
        (check (pvm-ffn-match-ops-consumed m4) => 4)
        (check (pvm-ffn-match-has-wn m4) => 0)
        (check (pvm-ffn-match-is-res4 m4) => 1)
        ;; Short window and live y-down rejected
        (check (pvm-match-ffn-at (%vec-reader ffn3) 0 2) => #f)
        (check (pvm-match-ffn-at (%vec-reader ffn4-dead) 0 3) => #f)
        (check (pvm-match-ffn-at (%vec-reader ffn4-live) 0 5) => #f)))

    (test-case "pvm-match-qkv-at, pvm-match-wide-rmsnorm-qkv-at, and pvm-match-wide-rmsnorm-qk-at enforce alignment and anti-aliasing"
      (let* ((qkv64 (vector
                      (%mk-op '((0 . 1) (1 . 1) (2 . 2) (9 . 10) (25 . 64) (33 . #x38D1B717)))
                      (%mk-op '((0 . 4) (1 . 2) (2 . 3) (9 . 11) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))
                      (%mk-op '((0 . 4) (1 . 2) (2 . 4) (9 . 12) (17 . 2) (25 . 32) (26 . 64) (27 . 0) (28 . 1)))
                      (%mk-op '((0 . 4) (1 . 2) (2 . 5) (9 . 13) (17 . 2) (25 . 32) (26 . 64) (27 . 0) (28 . 1)))))
             (qkv32 (vector
                      (%mk-op '((0 . 1) (1 . 1) (2 . 2) (9 . 10) (25 . 32) (33 . #x38D1B717)))
                      (%mk-op '((0 . 4) (1 . 2) (2 . 3) (9 . 11) (17 . 2) (25 . 32) (26 . 32) (27 . 0) (28 . 1)))
                      (%mk-op '((0 . 4) (1 . 2) (2 . 4) (9 . 12) (17 . 2) (25 . 32) (26 . 32) (27 . 0) (28 . 1)))
                      (%mk-op '((0 . 4) (1 . 2) (2 . 5) (9 . 13) (17 . 2) (25 . 32) (26 . 32) (27 . 0) (28 . 1)))))
             (qkv-alias-xin (vector
                              (vector-ref qkv64 0)
                              (%mk-op '((0 . 4) (1 . 2) (2 . 1) (9 . 11) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))
                              (vector-ref qkv64 2)
                              (vector-ref qkv64 3)))
             (qkv-live-xnorm (vector
                               (vector-ref qkv64 0) (vector-ref qkv64 1)
                               (vector-ref qkv64 2) (vector-ref qkv64 3)
                               (%mk-op '((0 . 4) (1 . 2) (2 . 6) (9 . 14) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))))
             (mq (pvm-match-qkv-at (%vec-reader qkv32) 0 4))
             (mw (pvm-match-wide-rmsnorm-qkv-at (%vec-reader qkv64) 0 4))
             (mqk (pvm-match-wide-rmsnorm-qk-at (%vec-reader qkv64) 0 3)))
        ;; H=32 works for B=1 qkv, REJECTED for wide-rmsnorm-qkv and wide-rmsnorm-qk
        (check (pvm-qkv-match? mq) => #t)
        (check (pvm-match-wide-rmsnorm-qkv-at (%vec-reader qkv32) 0 4) => #f)
        (check (pvm-match-wide-rmsnorm-qk-at (%vec-reader qkv32) 0 3) => #f)
        ;; Valid H=64 matches wide QKV and wide QK (Nv=0)
        (check (pvm-qkv-match? mw) => #t)
        (check (pvm-qkv-match-Nv mw) => 32)
        (check (pvm-qkv-match? mqk) => #t)
        (check (pvm-qkv-match-Nv mqk) => 0)
        ;; Anti-aliasing and dead-scratch checks on wide QKV/QK
        (check (pvm-match-wide-rmsnorm-qkv-at (%vec-reader qkv-alias-xin) 0 4) => #f)
        (check (pvm-match-wide-rmsnorm-qkv-at (%vec-reader qkv-live-xnorm) 0 5) => #f)
        (check (pvm-match-qkv-at (%vec-reader qkv64) 0 3) => #f)
        (check (pvm-match-wide-rmsnorm-qk-at (%vec-reader qkv64) 0 2) => #f)))

    (test-case "pvm-match-cat2-at, pvm-match-direct-qkv-at, and pvm-match-direct-cat2-at verify dead-scratch and 64-alignment"
      (let* ((cat2 (vector
                     (%mk-op '((0 . 1) (1 . 1) (2 . 2) (9 . 10) (25 . 64) (33 . #x38D1B717)))
                     (%mk-op '((0 . 4) (1 . 2) (2 . 3) (9 . 11) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))
                     (%mk-op '((0 . 4) (1 . 2) (2 . 4) (9 . 12) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))
                     (%mk-op '((0 . 22) (1 . 3) (2 . 4) (3 . 5) (25 . 64) (26 . 64) (27 . 2)))))
             (cat2-live-a (vector
                            (vector-ref cat2 0) (vector-ref cat2 1) (vector-ref cat2 2) (vector-ref cat2 3)
                            (%mk-op '((0 . 4) (1 . 3) (2 . 6) (9 . 13) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))))
             (dqkv (vector
                     (%mk-op '((0 . 4) (1 . 2) (2 . 3) (9 . 11) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))
                     (%mk-op '((0 . 4) (1 . 2) (2 . 4) (9 . 12) (17 . 2) (25 . 32) (26 . 64) (27 . 0) (28 . 1)))
                     (%mk-op '((0 . 4) (1 . 2) (2 . 5) (9 . 13) (17 . 2) (25 . 32) (26 . 64) (27 . 0) (28 . 1)))))
             (dcat2 (vector
                      (%mk-op '((0 . 4) (1 . 2) (2 . 3) (9 . 11) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))
                      (%mk-op '((0 . 4) (1 . 2) (2 . 4) (9 . 12) (17 . 2) (25 . 64) (26 . 64) (27 . 0) (28 . 1)))
                      (%mk-op '((0 . 22) (1 . 3) (2 . 4) (3 . 5) (25 . 64) (26 . 64) (27 . 2)))))
             (mc (pvm-match-cat2-at (%vec-reader cat2) 0 4))
             (mdq (pvm-match-direct-qkv-at (%vec-reader dqkv) 0 3))
             (mdc (pvm-match-direct-cat2-at (%vec-reader dcat2) 0 3)))
        (check (pvm-cat2-match? mc) => #t)
        (check (pvm-cat2-match-out-cat mc) => 5)
        (check (pvm-match-cat2-at (%vec-reader cat2-live-a) 0 5) => #f)
        (check (pvm-match-cat2-at (%vec-reader cat2) 0 3) => #f)
        (check (pvm-direct-qkv-match? mdq) => #t)
        (check (pvm-direct-qkv-match-K mdq) => 64)
        (check (pvm-match-direct-qkv-at (%vec-reader dqkv) 0 2) => #f)
        (check (pvm-direct-cat2-match? mdc) => #t)
        (check (pvm-direct-cat2-match-out-cat mdc) => 5)
        (check (pvm-match-direct-cat2-at (%vec-reader dcat2) 0 2) => #f)))))
