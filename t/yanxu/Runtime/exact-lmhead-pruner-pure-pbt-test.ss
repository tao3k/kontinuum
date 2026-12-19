;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for Exact 0-ULP Bit-Plane + Cauchy-Schwarz +
;;; Coupled Max-Stable Gumbel-Max LM-Head Pruner (`runtime/wavefront/exact-lmhead-pruner.ss`).

(import :std/test
        (only-in :clan/poo/object .o .@ .mix .call)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner)

(export exact-lmhead-pruner-pure-pbt-test)

(def (%get-u32-le u off)
  (bitwise-ior (u8vector-ref u off)
               (arithmetic-shift (u8vector-ref u (+ off 1)) 8)
               (arithmetic-shift (u8vector-ref u (+ off 2)) 16)
               (arithmetic-shift (u8vector-ref u (+ off 3)) 24)))

(def (%mk-typed-hermetic-gpu-cap stats-box margin-box)
  (let ((next-buf 1)
        (next-pso 1)
        (next-tkt 0)
        (last-nd  0))
    (values
      (make-blind-gpu-device-capability
        'pruner-pbt-gpu
        (lambda () 'mock-gpu-dev)
        (lambda (_dev) (void))
        (lambda (_dev _nbytes _kind)
          (let ((id next-buf)) (set! next-buf (+ next-buf 1)) id))
        (lambda (_dev _path _off _len)
          (let ((id next-buf)) (set! next-buf (+ next-buf 1)) id))
        (lambda (_dev _bid _off _src _nbytes) 0)
        (lambda (_dev _bid _off dst _nbytes)
          (cond
            ((u32vector? dst)
             (let ((src (unbox stats-box)))
               (do ((i 0 (+ i 1))) ((>= i (min (u32vector-length dst) (u32vector-length src))) 0)
                 (u32vector-set! dst i (u32vector-ref src i)))))
            ((f32vector? dst)
             (let ((src (unbox margin-box)))
               (do ((i 0 (+ i 1))) ((>= i (min (f32vector-length dst) (f32vector-length src))) 0)
                 (f32vector-set! dst i (f32vector-ref src i)))))
            (else 0)))
        (lambda (_sd _sb _so _dd _db _do _n) 0)
        (lambda (_dev _slot _src _fm) 0)
        (lambda (_dev _slot _fn _hc0 _c0 _hc1 _c1)
          (let ((id next-pso)) (set! next-pso (+ next-pso 1)) id))
        (lambda (_dev _tape n-disp)
          (set! last-nd n-disp)
          (set! next-tkt (+ next-tkt 1))
          next-tkt)
        (lambda (_dev _tkt) 1)
        (lambda (_dev _tkt) 0)
        (lambda (_dev) (void)))
      (lambda () last-nd))))

(def (%mk-pruner-prog dev ops-list)
  (let ((ops-vec (list->vector ops-list)))
    (make-gpu-program
      dev #f 4096 1024 0
      (make-vector 64 0) (make-vector 64 0) (make-vector 64 0) 64
      '#() 0 '() ops-vec #f
      -1 -1 -1 -1 -1 -1 -1 0
      (make-hash-table) (make-hash-table)
      #f '() '#() '#() -1 -1 -1
      #f 0 0 (make-s32vector 1 0) (make-hash-table)
      #f #f 0.0 #f
      (make-u32vector 1 0) (make-u8vector 64 0) (make-u32vector 1 0)
      (make-f32vector 1 0.0) (make-u32vector 20 0)
      #f 1 -1 (make-u32vector 64 0) #f #f '#() (make-u32vector 1 0)
      -1 -1 -1 0 0 #f #f 1 1 1 0)))

(def (%mk-lm-op dt V H softcap)
  (let ((u (make-u32vector +gpu-op-meta-u32s+ 0)))
    (u32vector-set! u 0  +mg-op-lm-head-argmax+)
    (u32vector-set! u 1  2)
    (u32vector-set! u 5  3)
    (u32vector-set! u 6  4)
    (u32vector-set! u 9  7)
    (u32vector-set! u 17 dt)
    (u32vector-set! u 25 V)
    (u32vector-set! u 26 H)
    (u32vector-set! u 33 softcap)
    u))

(def exact-lmhead-pruner-pure-pbt-test
  (test-suite "Exact 0-ULP Bit-Plane LM-Head Pruner & Breaker Convergence Pure PBT"

    (test-case "exact-margin->conservative-entropy-bits enforces antitone fail-closed bounds"
      (check (exact-margin->conservative-entropy-bits +nan.0) => 16.0)
      (check (exact-margin->conservative-entropy-bits +inf.0) => 16.0)
      (check (exact-margin->conservative-entropy-bits -0.01) => 16.0)
      (check (exact-margin->conservative-entropy-bits 0.0) => 4.5)
      (check (exact-margin->conservative-entropy-bits 2.0) => 3.0)
      (check (exact-margin->conservative-entropy-bits 6.0) => 0.0)
      (check (exact-margin->conservative-entropy-bits 12.0) => 0.0))

    (test-case "pruner creation rejects non-Q6K or unaligned H and succeeds on valid Q6K"
      (let ((sb (box (u32vector 4 1 1 128 0)))
            (mb (box (f32vector 2.5 1.0))))
        (let-values (((cap get-nd) (%mk-typed-hermetic-gpu-cap sb mb)))
          (with-blind-gpu-device-capability cap
            (lambda ()
              (let ((dev (blind-gpu-dev-create)))
                ;; Non-Q6K (dtype=2) rejected
                (check (exact-lmhead-pruner-create (%mk-pruner-prog dev (list (%mk-lm-op 2 1024 512 0)))) => #f)
                ;; Unaligned H (not multiple of 256) rejected
                (check (exact-lmhead-pruner-create (%mk-pruner-prog dev (list (%mk-lm-op 14 1024 300 0)))) => #f)
                ;; Missing LM-Head op rejected
                (check (exact-lmhead-pruner-create (%mk-pruner-prog dev '())) => #f)
                (check (exact-lmhead-pruner-q6k? #f) => #f)
                ;; Valid Q6K creation + warmup + seeds + multi-batch submission
                (let* ((prog (begin (%mk-pruner-prog dev (list (%mk-lm-op 14 1024 512 #x41F00000)))))
                       (prn  (exact-lmhead-pruner-create prog)))
                  (check (exact-lmhead-pruner? prn) => #t)
                  (check (exact-lmhead-pruner-q6k? prn) => #t)
                  (check (exact-lmhead-pruner-wave-nonce prn) => 0)
                  (exact-lmhead-pruner-warmup-psos! prn)
                  ;; Seed update dedups, filters OOB tokens, AND backfills remainder from rolling hot-ring
                  (exact-lmhead-pruner-update-seeds! prn '(500 500 -1 9999 42 7))
                  (let ((sv (exact-lmhead-pruner-seed-u32-scratch prn)))
                    (check (u32vector-ref sv 0) => 500)
                    (check (u32vector-ref sv 1) => 42)
                    (check (u32vector-ref sv 2) => 7)
                    ;; Backfilled from hot-ring (initial hot-ring had 1,2,3,4...; slot 3 gets 4 after 0..2 overwritten)
                    (check (u32vector-ref sv 3) => 4)
                    ;; Verify seed backfill also overwrites a stale sentinel placed in slot 3
                    (u32vector-set! sv 3 999)
                    (exact-lmhead-pruner-update-seeds! prn '(600))
                    (check (u32vector-ref sv 0) => 600)
                    (check (not (= (u32vector-ref sv 3) 999)) => #t))
                  ;; Single-chunk B=1 (7 dispatches), B=4 (rpt=16 -> gx=64), B=8 (rpt=8 -> gx=128), B=20 (14 dispatches)
                  (let ((tk1 (exact-lmhead-pruner-submit! prn 1 0.0 0 #f 0.0)))
                    (check (> tk1 0) => #t)
                    (check (get-nd) => 7)
                    (check (%get-u32-le (exact-lmhead-pruner-tape-u8 prn) (+ 256 8)) => 32)
                    (check (exact-lmhead-pruner-wave-nonce prn) => 1))
                  (exact-lmhead-pruner-submit! prn 4 0.0 0 #f 0.0)
                  (check (%get-u32-le (exact-lmhead-pruner-tape-u8 prn) (+ 256 8)) => 64)
                  (exact-lmhead-pruner-submit! prn 8 0.0 0 #f 0.0)
                  (check (%get-u32-le (exact-lmhead-pruner-tape-u8 prn) (+ 256 8)) => 128)
                  (let ((tk2 (exact-lmhead-pruner-run! prn 20 0.7 123 0.0 1.5)))
                    (check (> tk2 1) => #t)
                    (check (get-nd) => 14)
                    (check (exact-lmhead-pruner-wave-nonce prn) => 4))
                  ;; Fused body+pruner tape growth (`%ensure-fused-tape!` grows past 2*cur when cur < need-bytes)
                  (let ((tenc (new-graph-tape-encoder
                                1
                                (lambda (i v) (gpu-prog-read-op prog i v))
                                (lambda (_l _f _sk _ht _tt _hb _b64) 1)
                                (lambda (_t _n) 1)
                                (lambda (ws) (u32vector-set! ws 0 0) (u32vector-set! ws 1 0)))))
                    (set! (exact-lmhead-pruner-fused-tape-u8 prn) (make-u8vector 256 0))
                    (let ((tkf (exact-lmhead-pruner-submit-fused! prn tenc 1 0)))
                      (check (> tkf 0) => #t)
                      (check (>= (u8vector-length (exact-lmhead-pruner-fused-tape-u8 prn)) (* 7 256)) => #t)))
                  ;; Clamping B=0 -> 1 chunk (7) and B=100 -> 64 (4 chunks = 28)
                  (exact-lmhead-pruner-submit! prn 0)
                  (check (get-nd) => 7)
                  (exact-lmhead-pruner-submit! prn 100)
                  (check (get-nd) => 28)
                  ;; Margin read & stats
                  (check (exact-lmhead-pruner-last-margin prn 0) => 2.5)
                  (let ((st (exact-lmhead-pruner-last-stats prn)))
                    (check (cdr (assq 'indirect-tgs st)) => 4)
                    (check (cdr (assq 'survivors st)) => 128)
                    (check (cdr (assq 'overflow-full st)) => #f)
                    (check (cdr (assq 'vocab-size st)) => 1024))
                  ;; POO AlgorithmEngineBase contract
                  (check (.@ ExactBitplaneLmHeadPruner. zero-ulp-exact?) => #t)
                  (check (pair? (.call ExactBitplaneLmHeadPruner. .last-stats prn)) => #t))))))))

    (test-case "Maxwell's Demon circuit breaker trips after 4 overflows and cools down for 32 steps"
      (let ((sb (box (u32vector 1 1 1 512 0)))
            (mb (box (f32vector 1.0))))
        (let-values (((cap _nd) (%mk-typed-hermetic-gpu-cap sb mb)))
          (with-blind-gpu-device-capability cap
            (lambda ()
              (let* ((dev  (blind-gpu-dev-create))
                     (prog (%mk-pruner-prog dev (list (%mk-lm-op 14 1024 512 0))))
                     (prn  (exact-lmhead-pruner-create prog)))
                ;; 3 overflows followed by 1 healthy step MUST reset consecutive streak
                (set-box! sb (u32vector 1 1 1 2048 0))
                (do ((i 0 (+ i 1))) ((>= i 3)) (exact-lmhead-pruner-record-outcome! prn))
                (check (exact-lmhead-pruner-should-use? prn) => #t)
                (set-box! sb (u32vector 1 1 1 256 0))
                (exact-lmhead-pruner-record-outcome! prn)
                (check (exact-lmhead-pruner-consec-overflows prn) => 0)
                ;; 4 consecutive overflows (mix of survivors>1024 and overflow-full=1) trips breaker to 32!
                (set-box! sb (u32vector 1 1 1 1025 0))
                (exact-lmhead-pruner-record-outcome! prn)
                (exact-lmhead-pruner-record-outcome! prn)
                (set-box! sb (u32vector 1 1 1 64 1))
                (exact-lmhead-pruner-record-outcome! prn)
                (check (exact-lmhead-pruner-bypass-rem prn) => 0)
                (exact-lmhead-pruner-record-outcome! prn)
                (check (exact-lmhead-pruner-bypass-rem prn) => +exact-lmhead-breaker-cooldown+)
                (check (exact-lmhead-pruner-consec-overflows prn) => 0)
                ;; Exactly 32 bypassed steps, then 33rd re-probes (#t)
                (let ((bypassed
                        (let lp ((k 0) (cnt 0))
                          (if (>= k +exact-lmhead-breaker-cooldown+)
                            cnt
                            (lp (+ k 1) (if (exact-lmhead-pruner-should-use? prn) cnt (+ cnt 1)))))))
                  (check bypassed => +exact-lmhead-breaker-cooldown+)
                  (check (exact-lmhead-pruner-should-use? prn) => #t))
                ;; Explicit reset clears both counters
                (set-box! sb (u32vector 1 1 1 64 1))
                (do ((i 0 (+ i 1))) ((>= i 4)) (exact-lmhead-pruner-record-outcome! prn))
                (check (> (exact-lmhead-pruner-bypass-rem prn) 0) => #t)
                (exact-lmhead-pruner-reset-breaker! prn)
                (check (exact-lmhead-pruner-bypass-rem prn) => 0)
                (check (exact-lmhead-pruner-consec-overflows prn) => 0)))))))))
