;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture for OffLockEscalationAndSpanStream (`REQ-DELC-66`).

(import (only-in :clan/poo/object .o)
        :tao3k/kontinuum/server/http-plane/features/decision-stream/types
        :tao3k/kontinuum/server/http-plane/features/decision-stream/objects
        :tao3k/kontinuum/server/http-plane/features/escalation-stream/types
        :tao3k/kontinuum/server/http-plane/features/escalation-stream/objects)

(def (check! cond? msg)
  (unless cond?
    (error (string-append "REQ-DELC-66 ADVERSARIAL FAILURE: " msg))))

(def (run-adversarial-off-lock-escalation-test!)
  ;; 1. Sliced L2 escalation MUST hold lock ONLY during begin/slice compute and NEVER during SSE emit.
  (let ((lock-held? #f)
        (io-under-lock 0)
        (max-slice-seen 0)
        (emitted-deltas '())
        (done-seen 0))
    (let-values (((ptoks saved steps ch)
                  (execute-off-lock-l2-escalation!
                    (lambda (thunk)
                      (set! lock-held? #t)
                      (dynamic-wind
                        void
                        thunk
                        (lambda () (set! lock-held? #f))))
                    (lambda ()
                      (check! lock-held? "begin-fn must execute under compute lock")
                      (values 64 32 10))
                    (lambda (channel cur-step slice-lim)
                      (check! lock-held? "step-slice-fn must execute under compute lock")
                      (when (fx> slice-lim max-slice-seen)
                        (set! max-slice-seen slice-lim))
                      (let lp ((k 0))
                        (if (fx>= k slice-lim)
                          (values #t #f k)
                          (begin
                            (decoupled-sse-enqueue-chunk!
                              channel 'delta (string-append "tok-" (number->string (fx+ cur-step k))))
                            (lp (fx+ k 1))))))
                    (lambda (chunk)
                      (when lock-held?
                        (set! io-under-lock (fx+ io-under-lock 1)))
                      (let ((kind (decoupled-sse-chunk-kind chunk))
                            (pay  (decoupled-sse-chunk-payload chunk)))
                        (cond
                          ((eq? kind 'delta) (set! emitted-deltas (cons pay emitted-deltas)))
                          ((eq? kind 'done)  (set! done-seen (fx+ done-seen 1)))))))))
      (check! (fx= ptoks 64) "prompt tokens mismatch")
      (check! (fx= saved 32) "saved tokens mismatch")
      (check! (fx= steps 10) "total steps mismatch")
      (check! (fx= io-under-lock 0) "SSE emission observed while compute lock held!")
      (check! (fx<= max-slice-seen 4) "compute slice exceeded stride 4")
      (check! (fx= (length emitted-deltas) 10) "must emit all 10 delta chunks")
      (check! (fx= done-seen 1) "DONE must be emitted exactly once")
      (check! (decoupled-sse-channel-closed? ch) "channel must be closed after escalation")))

  ;; 2. Wait-free CAS `lock-free-span-drain`: exact-once DONE, zero post-DONE writes, lock-held trap.
  (let ((sd (create-lock-free-span-drain 64))
        (written '())
        (done-runs 0))
    (check! (fx= (lock-free-span-drain-submit! sd 'delta (lambda () (set! written (cons "a" written)) 5)) 5)
            "first span delta write failed")
    (check! (fx= (lock-free-span-drain-submit! sd 'delta (lambda () (set! written (cons "b" written)) 7)) 7)
            "second span delta write failed")
    (check! (fx= (lock-free-span-drain-finish! sd (lambda () (set! done-runs (fx+ done-runs 1)) 12)) 12)
            "first DONE write failed")
    ;; Adversarial duplicate DONE & post-DONE writes MUST fail closed (0 bytes, thunk NOT executed).
    (check! (fx= (lock-free-span-drain-finish! sd (lambda () (set! done-runs (fx+ done-runs 1)) 99)) 0)
            "duplicate DONE must return 0")
    (check! (fx= (lock-free-span-drain-submit! sd 'delta (lambda () (set! written (cons "evil" written)) 99)) 0)
            "post-DONE submit must return 0")
    (check! (fx= done-runs 1) "DONE thunk must execute exactly once")
    (check! (equal? (reverse written) '("a" "b")) "FIFO span frames corrupted or post-DONE leaked")
    ;; Adversarial lock-held drain attempt MUST fail closed with an error.
    (let ((sd2 (create-lock-free-span-drain 16))
          (trapped? #f))
      (with-catch (lambda (_e) (set! trapped? #t))
        (lambda ()
          (lock-free-span-drain-submit! sd2 'delta (lambda () 1) #t)))
      (check! trapped? "lock-held span drain must trap fail-closed")))

  ;; 3. Portable backend-neutral tier labeling & profile session cap (>= 32).
  (check! (string=? (resolve-decision-tier-label #f #f 'cuda) "l1-cuda-decision-head")
          "CUDA tier label must not hardcode metal")
  (check! (string=? (resolve-decision-tier-label #f #f 'vulkan) "l1-vulkan-decision-head")
          "Vulkan tier label must not hardcode metal")
  (check! (string=? (resolve-decision-tier-label #f #f #f) "l1-device-decision-head")
          "default tier label must be device-neutral")
  (check! (string=? (resolve-decision-tier-label #t #t 'cuda) "l2-autoregressive-escalated")
          "L2 auto-escalated tier label mismatch")
  (check! (fx>= (profile-max-sessions 'generic) 32)
          "generic profile must support >= 32 sessions without legacy 16 clamp")

  (displayln "OFF_LOCK_ESCALATION_AND_SPAN_STREAM_ADVERSARIAL_OK"))

(run-adversarial-off-lock-escalation-test!)
