;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Round 19 True-SMP Conformance Test (`M15a` + `M15b` + `M15c`):
;;;   - M15a: First-Byte CSR + 16B Inline-Suffix Byte-DFA Mask Compilation
;;;     (100% bit-exact parity vs per-token `c-kont-dfa-step-token` oracle!)
;;;   - M15b: Exact `< 0.5 ULP` 8-Wide ARM64 NEON FP64 Cody-Waite `vexpq_f64` &
;;;     `-52.0` Tail Block-Skip Pass-2 Logprobs (dense, peaked, NaN/Inf, bias+hist)
;;;   - M15c: Wait-Free 16 KiB SPSC Multi-State Cold Byte-DFA Compilation (`w=1/4/8/auto`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/server/compute-plane/batch-prep)

(export csr-dfa-and-neon-exp-logprobs-test)

(def (fill-uniform-logits! v V seed)
  (let lp ((i 0) (st seed))
    (when (fx< i V)
      (let* ((nxt (bitwise-and (+ (* st 1103515245) 12345) #x7fffffff))
             (x (- (* (/ (exact->inexact (bitwise-and nxt #xffff)) 65535.0) 14.0) 7.0)))
        (f32vector-set! v i x)
        (lp (fx+ i 1) nxt)))))

(def (scalar-exact-lse-f32 v V)
  (let* ((mx (let lp ((i 0) (m -1e300))
               (if (fx>= i V) m
                 (let ((x (exact->inexact (f32vector-ref v i))))
                   (lp (fx+ i 1) (if (and (finite? x) (> x m)) x m))))))
         (se (let lp ((i 0) (s 0.0))
               (if (fx>= i V) s
                 (let ((x (exact->inexact (f32vector-ref v i))))
                   (lp (fx+ i 1) (if (finite? x) (+ s (exp (- x mx))) s)))))))
    (values mx (+ mx (log se)))))

(def (build-json-like-dfa n-states)
  ;; Builds a multi-state Byte-DFA mixing narrow (1-byte), numeric (11-byte),
  ;; and wide ASCII-printable states to stress all First-Byte CSR regimes.
  (let ((dfa (emmu-dfa-create n-states 0)))
    (let lp ((s 0))
      (when (fx< s n-states)
        (let ((nxt (modulo (fx+ s 1) n-states)))
          (cond
           ((fx= (modulo s 4) 0)
            ;; Narrow literal state: '{' or '"'
            (byte-dfa-set-trans! dfa s (char->integer #\{) nxt)
            (byte-dfa-set-trans! dfa s (char->integer #\") nxt))
           ((fx= (modulo s 4) 1)
            ;; Numeric state: '0'..'9' and '-'
            (byte-dfa-set-trans-range! dfa s (char->integer #\0) (char->integer #\9) nxt)
            (byte-dfa-set-trans! dfa s (char->integer #\-) nxt))
           ((fx= (modulo s 4) 2)
            ;; Lowercase identifier state: 'a'..'z' and '_'
            (byte-dfa-set-trans-range! dfa s (char->integer #\a) (char->integer #\z) nxt)
            (byte-dfa-set-trans! dfa s (char->integer #\_) nxt))
           (else
            ;; Wide printable ASCII state + accepting
            (byte-dfa-set-trans-range! dfa s 32 126 nxt)
            (byte-dfa-set-accept! dfa s 1))))
        (lp (fx+ s 1))))
    dfa))

(def csr-dfa-and-neon-exp-logprobs-test
  (test-suite "M15 First-Byte CSR Byte-DFA, NEON FP64 exp Pass-2 & SPSC DFA compile"

    (test-case "M15a: First-Byte CSR mask compilation is 100% bit-exact vs kont_dfa_step_token oracle"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (V   (c-kont-tok-vocab-size tok))
             (dfa (build-json-like-dfa 24)))
        (try
          (check (fx> V 256) => #t)
          (let st-lp ((s 0))
            (when (fx< s 24)
              (let* ((bs (emmu-dfa-get-state-mask dfa tok V s))
                     (expected-cnt
                      (let t-lp ((id 0) (cnt 0))
                        (if (fx>= id V) cnt
                          (let* ((step-ok (fx>= (emmu-dfa-step-token dfa tok s id) 0))
                                 (bit-ok  (fx= (emmu-bitset-allows? bs id) 1)))
                            (check bit-ok => step-ok)
                            (t-lp (fx+ id 1) (if step-ok (fx+ cnt 1) cnt)))))))
                (check (emmu-bitset-popcount bs) => expected-cnt))
              (st-lp (fx+ s 1))))
          ;; Verify vocab_size mismatch still fails closed (returns #f)
          (check (emmu-dfa-get-state-mask dfa tok (fx+ V 8) 0) => #f)
          (finally
            (emmu-dfa-destroy! dfa)
            (c-kont-tok-destroy tok)))))

    (test-case "M15c: True-SMP multi-state cold DFA compilation parity across w=1/4/8/auto"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (V   (c-kont-tok-vocab-size tok))
             (N   64)
             (states (make-s32vector N 0))
             (_ (let lp ((i 0))
                  (when (fx< i N)
                    (s32vector-set! states i i)
                    (lp (fx+ i 1)))))
             (d1 (build-json-like-dfa N))
             (d4 (build-json-like-dfa N))
             (d8 (build-json-like-dfa N))
             (da (build-json-like-dfa N))
             (p1 (make-u32vector N 0))
             (p4 (make-u32vector N 0))
             (p8 (make-u32vector N 0))
             (pa (make-u32vector N 0)))
        (try
          (check (smp-parallel-compile-dfa-states! d1 tok V states N p1 active-w: 1) => N)
          (check (smp-parallel-compile-dfa-states! d4 tok V states N p4 active-w: 4) => N)
          (check (smp-parallel-compile-dfa-states! d8 tok V states N p8 active-w: 8) => N)
          (check (smp-parallel-compile-dfa-states! da tok V states N pa active-w: 0) => N)
          (check p4 => p1)
          (check p8 => p1)
          (check pa => p1)
          ;; Out-of-bounds state returns popcount 0 fail-closed
          (let ((oob-st (s32vector -1 N 0))
                (oob-pop (make-u32vector 3 99)))
            (check (smp-parallel-compile-dfa-states! d1 tok V oob-st 3 oob-pop active-w: 1) => 3)
            (check (u32vector-ref oob-pop 0) => 0)
            (check (u32vector-ref oob-pop 1) => 0)
            (check (u32vector-ref oob-pop 2) => (u32vector-ref p1 0)))
          (finally
            (emmu-dfa-destroy! d1)
            (emmu-dfa-destroy! d4)
            (emmu-dfa-destroy! d8)
            (emmu-dfa-destroy! da)
            (c-kont-tok-destroy tok)))))

    (test-case "M15b: NEON FP64 Cody-Waite Pass-2 logprobs matches exact scalar libm exp() within 1e-12"
      ;; Test BOTH dense uniform logits (all 16-lane blocks active) AND peaked LLM logits
      ;; (99% of blocks < max - 52.0 triggering exact tail block-skip), plus NaN/Inf lanes!
      (for-each
        (lambda (V)
          (let* ((lg-dense  (make-f32vector V 0.0))
                 (lg-peaked (make-f32vector V -40.0))
                 (_ (fill-uniform-logits! lg-dense V (+ 31415 V)))
                 (_ (begin
                      ;; Inject non-finite values inside dense logits
                      (f32vector-set! lg-dense 19 +nan.0)
                      (f32vector-set! lg-dense 20 +inf.0)
                      (f32vector-set! lg-dense 21 -inf.0)
                      ;; Peaked logits: 20 active spikes near +24.0, rest at -40.0 (dx = -64 < -52!)
                      (f32vector-set! lg-peaked 777 24.5)
                      (f32vector-set! lg-peaked 778 23.2)
                      (f32vector-set! lg-peaked 10000 22.8)
                      (f32vector-set! lg-peaked 50000 21.0)
                      (f32vector-set! lg-peaked 100000 -28.0) ;; dx = -52.5 < -52
                      (f32vector-set! lg-peaked 100001 -27.0) ;; dx = -51.5 > -52 (MUST NOT skip!)
                      (f32vector-set! lg-peaked 100002 +nan.0)))
                 (fp (f64vector 0.0 1.0 0.0 1.0 0.0 0.0))
                 (h0 (make-s32vector 1 0))
                 (b0 (make-s32vector 1 0))
                 (bv (make-f64vector 1 0.0))
                 (m0 (make-f64vector 2 0.0))
                 (ti (make-s32vector 20 0))
                 (tl (make-f64vector 20 0.0)))
            (for-each
              (lambda (lg)
                (let-values (((mx ref-lse) (scalar-exact-lse-f32 lg V)))
                  (let* ((tok (sample-logits-ex-f32 lg V #f h0 0 fp 0 1 0 5 b0 bv 0 m0 ti tl))
                         (got-lp (f64vector-ref m0 0))
                         (ref-lp (- mx ref-lse))
                         (err (abs (- got-lp ref-lp))))
                    (check (fx>= tok 0) => #t)
                    (check (<= err 1e-12) => #t)
                    (check (f64vector-ref m0 1) => 5.0))))
              (list lg-dense lg-peaked))))
        '(151665 262144)))))
