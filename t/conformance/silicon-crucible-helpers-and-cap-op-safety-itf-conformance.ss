;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF Conformance, Attack Replay, Boundary & 8-Thread Concurrency
;;; Oracle for `kernel/tile-crucible/silicon-crucible-helpers.ss`
;;; (Target: `silicon-crucible-helpers-and-cap-op-safety`).

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :tao3k/kontinuum/std/contracts/gpu-tape-capability
                 make-gpu-crucible-capability
                 with-gpu-crucible-capability)
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers)

(include "itf-harness.ss")

(def (itf-not-unsafe v msg) (when (eq? v #t) (error msg)))
(def (itf-assert-eq a b msg) (unless (equal? a b) (error msg a b)))
(def (itf-assert-true v msg) (unless v (error msg v)))
(def (itf-assert-false v msg) (when v (error msg v)))
(def (itf-rejects-error? thunk) (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))
(def (jstr obj key) (let ((v (jref obj key))) (if (string? v) v "")))

(def (verify-trace! path)
  (let ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (verify-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (itf-assert-true (pair? states) "trace must have at least one state")
        (for-each
          (lambda (st)
            (let ((sc (jint (jref st "seededCount")))
                  (pc (jint (jref st "packedCount")))
                  (rj (jint (jref st "rejectedCount")))
                  (nb (jint (jref st "lastBufCount")))
                  (ni (jint (jref st "lastImmCount")))
                  (un (jref st "unsafeCrucible")))
              (itf-not-unsafe un "unsafeCrucible must remain false")
              (itf-assert-true (>= sc 1) "seededCount >= 1")
              (itf-assert-true (>= pc 0) "packedCount >= 0")
              (itf-assert-true (>= rj 0) "rejectedCount >= 0")
              (itf-assert-true (and (>= nb 0) (<= nb 12)) "lastBufCount in [0,12]")
              (itf-assert-true (and (>= ni 0) (<= ni 10)) "lastImmCount in [0,10]")))
          states)))))

(def (run-boundary-tests!)
  ;; 1. Active GPU cores, IEEE-754 u32 bits, monotonic clock
  (itf-assert-true (> (crucible-active-gpu-cores) 0) "active gpu cores > 0")
  (itf-assert-eq (crucible-f32->u32-bits 1.0) #x3F800000 "1.0f == 0x3F800000")
  (itf-assert-eq (crucible-f32->u32-bits -0.0) #x80000000 "-0.0f == 0x80000000")
  (itf-assert-true (> (crucible-now-us) 0) "now-us > 0")

  ;; 2. xorshift32! zero-seed recovery (never returns 0 or traps at 0)
  (let* ((b0 (make-atomic-box 0))
         (r1 (crucible-xorshift32! b0))
         (r2 (crucible-xorshift32! b0)))
    (itf-assert-true (> r1 0) "xorshift from 0 returns non-zero")
    (itf-assert-true (> r2 0) "xorshift second step non-zero")
    (itf-assert-true (not (= r1 r2)) "xorshift progresses"))

  ;; 3. f32 vec & Q4_0 weights seeding + fail-closed invalid geometry
  (let* ((rng (make-atomic-box #x12345678))
         (v   (crucible-seed-f32-vec 16 0.5 rng))
         (w   (crucible-seed-q4-0-weights-u8 2 64 1.0 rng)))
    (itf-assert-eq (f32vector-length v) 16 "f32 len 16")
    (itf-assert-true (crucible-f32-all-finite-nonzero? v 16) "seeded f32 finite nonzero")
    (itf-assert-eq (u8vector-length w) (* 2 2 18) "q4_0 bytes = rows * (cols/32) * 18")
    (let blk-lp ((b 0))
      (when (fx< b 4)
        (let* ((off (* b 18))
               (nib-nonzero
                (let jlp ((j 0) (nz 0))
                  (if (fx>= j 16)
                    nz
                    (jlp (fx+ j 1)
                         (if (fx> (u8vector-ref w (fx+ off (fx+ 2 j))) 0)
                           (fx+ nz 1)
                           nz))))))
          (itf-assert-true (fx> nib-nonzero 0) "q4_0 block 16-byte nibble payload populated")
          (blk-lp (fx+ b 1)))))
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-seed-f32-vec -1 1.0 rng))) "neg n rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-seed-f32-vec 4 +nan.0 rng))) "NaN scale rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-seed-q4-0-weights-u8 2 31 1.0 rng))) "unaligned cols=31 rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-seed-q4-0-weights-u8 -1 32 1.0 rng))) "neg rows rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-seed-q4-0-weights-u8 1 32 -0.5 rng))) "neg scale rejected"))

  ;; 4. IEEE-754 max-abs-diff NaN propagation + range-bit-equal? + finite-nonzero?
  (let ((a (f32vector 1.0 2.0 3.0 4.0))
        (b (f32vector 1.0 2.5 3.0 4.0))
        (n (f32vector 1.0 +nan.0 3.0 4.0))
        (z (f32vector 0.0 0.0 0.0 0.0))
        (nz (f32vector -0.0 0.0 0.0 0.0))
        (inf (f32vector 1.0 +inf.0 3.0 4.0)))
    (itf-assert-true (< (abs (- (crucible-f32-max-abs-diff a b 4) 0.5)) 1e-6) "max-abs-diff = 0.5")
    (itf-assert-eq (crucible-f32-max-abs-diff a a 4) 0.0 "identical diff = 0.0")
    (itf-assert-true (nan? (crucible-f32-max-abs-diff a n 4)) "NaN propagates (never dropped!)")
    (itf-assert-true (nan? (crucible-f32-max-abs-diff n a 4)) "NaN in lhs propagates")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-f32-max-abs-diff a b 5))) "oob n rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-f32-max-abs-diff a b -1))) "neg n rejected")
    (itf-assert-true (crucible-f32-range-bit-equal? a b 2 4) "tail range bit-equal")
    (itf-assert-false (crucible-f32-range-bit-equal? a b 0 4) "full range differs")
    (itf-assert-false (crucible-f32-range-bit-equal? z nz 0 1) "+0.0 vs -0.0 bit-distinct")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-f32-range-bit-equal? a b 3 2))) "inverted range rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-f32-range-bit-equal? a b 0 5))) "oob end rejected")
    (itf-assert-false (crucible-f32-all-finite-nonzero? z 4) "all-zero -> #f")
    (itf-assert-false (crucible-f32-all-finite-nonzero? n 4) "NaN -> #f")
    (itf-assert-false (crucible-f32-all-finite-nonzero? inf 4) "Inf -> #f")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-f32-all-finite-nonzero? a 5))) "oob n rejected"))

  ;; 5. 32-word cap-op frame packing & slot/OOB overflow guards
  (let ((ops (make-u32vector 64 0))
        (b12 '(1 2 3 4 5 6 7 8 9 10 11 12))
        (i10 '(100 101 102 103 104 105 106 107 108 109)))
    (crucible-pack-cap-op! ops 0 7 4 2 1 32 1 1 b12 i10)
    (crucible-pack-cap-op! ops 1 9 1 1 1 64 1 1 '(50) '(999))
    (itf-assert-eq (u32vector-ref ops 0) 7 "op0 pso")
    (itf-assert-eq (u32vector-ref ops 1) 12 "op0 nb=12")
    (itf-assert-eq (u32vector-ref ops 2) 10 "op0 ni=10")
    (itf-assert-eq (u32vector-ref ops 21) 12 "op0 last buf slot 21")
    (itf-assert-eq (u32vector-ref ops 22) 100 "op0 first imm slot 22")
    (itf-assert-eq (u32vector-ref ops 31) 109 "op0 last imm slot 31")
    (itf-assert-eq (u32vector-ref ops 32) 9 "op1 pso untouched")
    (itf-assert-eq (u32vector-ref ops 54) 999 "op1 imm0")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-pack-cap-op! ops 0 7 1 1 1 32 1 1 (cons 0 b12) i10))) "13 bufs rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-pack-cap-op! ops 0 7 1 1 1 32 1 1 b12 (cons 0 i10)))) "11 imms rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-pack-cap-op! ops 2 7 1 1 1 32 1 1 '(1) '(2)))) "oob op-idx rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-pack-cap-op! ops -1 7 1 1 1 32 1 1 '(1) '(2)))) "neg op-idx rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-pack-cap-op! ops 0 7 -1 1 1 32 1 1 '(1) '(2)))) "neg gx rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-alloc-buf! 0))) "zero-byte alloc rejected")
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-alloc-buf! -64))) "neg-byte alloc rejected")
    ;; Unregistered GPU capability returns -1 -> crucible-alloc-buf! MUST raise on bid < 0
    (itf-assert-true (itf-rejects-error? (lambda () (crucible-alloc-buf! 64))) "unregistered -1 bid rejected")
    ;; Registered mock GPU capability returning bid >= 1 succeeds and RAII-frees in scope
    (let* ((freed '())
           (next-id 1)
           (mock-cap (make-gpu-crucible-capability
                       'mock-crucible
                       (lambda () 1)
                       (lambda (_s _e) 1)
                       (lambda (_b) (let ((id next-id)) (set! next-id (fx+ next-id 1)) id))
                       (lambda (bid) (set! freed (cons bid freed)) 0)
                       (lambda (_bid _off _vec _bytes _dir) 0)
                       (lambda (_ops _n) 0))))
      (with-gpu-crucible-capability mock-cap
        (lambda ()
          (with-crucible-buf-scope
            (lambda ()
              (let ((b1 (crucible-alloc-upload-f32! (f32vector 1.0 2.0)))
                    (b2 (crucible-alloc-upload-u8! (u8vector 1 2 3 4)))
                    (b3 (crucible-alloc-upload-u32! (u32vector 10 20))))
                (itf-assert-eq b1 1 "mock f32 bid=1")
                (itf-assert-eq b2 2 "mock u8 bid=2")
                (itf-assert-eq b3 3 "mock u32 bid=3"))))))
      (itf-assert-eq (length freed) 3 "all 3 scoped buffers freed")))

  (emit-refute-probe! "boundary" "silicon-crucible-helpers-and-cap-op-safety:xorshift-q4-nan-parity-and-32w-cap-op-bounds"))

(def (run-concurrency-tests!)
  (let* ((shared-rng (make-atomic-box 0))
         (n-threads 8)
         (threads
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid n-threads)
              (reverse acc)
              (let ((th (spawn
                          (lambda ()
                            (let ((ops (make-u32vector 64 0)))
                              (let ilp ((k 0))
                                (when (fx< k 16)
                                  (let ((r (crucible-xorshift32! shared-rng)))
                                    (when (= r 0) (error "xorshift returned zero under concurrency")))
                                  (let ((v (crucible-seed-f32-vec 8 1.0 shared-rng)))
                                    (unless (crucible-f32-all-finite-nonzero? v 8)
                                      (error "concurrent seeded f32 invalid")))
                                  (crucible-pack-cap-op! ops (fxmodulo k 2) tid 1 1 1 32 1 1 '(1 2 3) '(10 20))
                                  (ilp (fx+ k 1)))))
                            #t))))
                (lp (fx+ tid 1) (cons th acc)))))))
    (for-each (lambda (th) (itf-assert-true (thread-join! th) "worker succeeded")) threads))
  (emit-refute-probe! "concurrency" "silicon-crucible-helpers-and-cap-op-safety:concurrent-8thread-xorshift-seed-and-cap-op-storm"))

(def (verify-attack-doc! doc)
  (let* ((steps (jlist (jref doc "steps")))
         (final-st (jref (car (reverse steps)) "state"))
         (un (jref final-st "unsafeCrucible")))
    (itf-assert-true (eq? un #t) "attack trace final state must mark unsafeCrucible=true")
    (let ((a (f32vector 1.0 2.0))
          (n (f32vector 1.0 +nan.0))
          (ops (make-u32vector 32 0)))
      (itf-assert-true (nan? (crucible-f32-max-abs-diff a n 2)) "attack NaN drop blocked")
      (itf-assert-true (itf-rejects-error?
                         (lambda ()
                           (crucible-pack-cap-op! ops 0 1 1 1 1 32 1 1
                                                  '(1 2 3 4 5 6 7 8 9 10 11 12 13) '(1))))
                       "attack 13-buf overflow blocked"))
    (emit-refute-probe! "backward-refute" "silicon-crucible-helpers-and-cap-op-safety:attack:nan-parity-drop-or-cap-op-slot-overflow-bypass")
    (displayln "[ATTACK-REJECTED] silicon-crucible-helpers-and-cap-op-safety")
    (exit 1)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (verify-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each verify-trace! (cdr args))
    (run-boundary-tests!)
    (run-concurrency-tests!)
    (displayln "CONFORMANCE-OK silicon-crucible-helpers-and-cap-op-safety"))
   ((pair? args)
    (verify-trace! (car args))
    (run-boundary-tests!)
    (run-concurrency-tests!)
    (displayln "CONFORMANCE-OK silicon-crucible-helpers-and-cap-op-safety"))
   (else
    (run-boundary-tests!)
    (run-concurrency-tests!)
    (displayln "CONFORMANCE-OK silicon-crucible-helpers-and-cap-op-safety"))))
