;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/actor-race-quorum-stream/direct_reply_quorum_and_fence_spec.qnt`
;;; directly to the REAL production Gerbil module:
;;;   - `runtime/concurrency/race-coordinator.ss`
;;;
;;; Replays every Quint-generated ITF trace against live `stream-race-arbiter`,
;;; `calm-quorum-collector`, and `race-cancel-fence` instances; plus executes
;;; live red-team boundary (`> 58` overflow bitmask shards, monotone vs
;;; non-monotone quorum, wake-thread delivery) and multi-thread concurrency
;;; probes emitting `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/race-coordinator)

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (jset-ints v)
  (let* ((raw (cond
               ((or (hash-table? v) (pair? v) (object? v))
                (or (jref v "#set") '()))
               ((vector? v) (vector->list v))
               ((list? v) v)
               (else '())))
         (lst (if (vector? raw) (vector->list raw) (if (list? raw) raw '()))))
    (map jint lst)))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (alist-ref xs key)
  (let ((p (assq key xs)))
    (if p (cdr p) #f)))

(def (set-diff new-xs old-xs)
  (filter (lambda (x) (not (member x old-xs))) new-xs))

(def +TOTAL-SHARDS+ 3)
(def +QUORUM-K+ 2)
(def +RACE-EPOCH+ 10)

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let ((arb       (new-stream-race-arbiter "itf-race" +RACE-EPOCH+ +TOTAL-SHARDS+))
          (col       (new-calm-quorum-collector +QUORUM-K+ +TOTAL-SHARDS+ #f))
          (rf        (new-race-cancel-fence 32))
          (prev-claim -1)
          (prev-stale 0)
          (prev-settled '())
          (prev-ok   '())
          (prev-err  '())
          (prev-dup  0)
          (prev-fgen 0)
          (prev-fep  0)
          (prev-fcw  0)
          (prev-fsi  0))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st        (car xs))
                 (q-claim   (jint (jref st "claimSlot")))
                 (q-win     (jint (jref st "winnerSlot")))
                 (q-wpost   (and (jref st "winCompPosted") #t))
                 (q-dpost   (and (jref st "drainCompPosted") #t))
                 (q-settled (jset-ints (jref st "settledMask")))
                 (q-done    (jint (jref st "doneCount")))
                 (q-stale   (jint (jref st "staleRejects")))
                 (q-torn    (and (jref st "awaitObservedTorn") #t))
                 (q-masked  (and (jref st "awaitMaskedWin") #t))
                 (q-ok      (jset-ints (jref st "calmOkSet")))
                 (q-err     (jset-ints (jref st "calmErrSet")))
                 (q-dup     (jint (jref st "calmDupReplays")))
                 (q-crdy    (and (jref st "calmReadyPosted") #t))
                 (q-cprem   (and (jref st "calmPrematureWake") #t))
                 (q-fgen    (jint (jref st "fenceLiveGen")))
                 (q-fep     (jint (jref st "fenceEpoch")))
                 (q-fcw     (jint (jref st "fenceCancelWins")))
                 (q-fsi     (jint (jref st "fenceStaleIgnored")))
                 (q-forph   (and (jref st "fenceOrphanedCancel") #t)))
            (assert-eq! 'quint-zero-torn q-torn #f)
            (assert-eq! 'quint-zero-masked q-masked #f)
            (assert-eq! 'quint-zero-premature q-cprem #f)
            (assert-eq! 'quint-zero-orphan q-forph #f)
            (assert-eq! 'quint-done-eq-settled q-done (length q-settled))
            (when (fx> idx 0)
              ;; 1. Replay race winner claim
              (when (and (fx= prev-claim -1) (fx>= q-claim 0))
                (assert-eq! 'race-propose-win
                            (stream-race-propose! arb q-claim +RACE-EPOCH+ (list 'payload q-claim))
                            #t)
                ;; Second proposal must lose cleanly
                (assert-eq! 'race-second-loses
                            (stream-race-propose! arb (fxremainder (fx+ q-claim 1) +TOTAL-SHARDS+) +RACE-EPOCH+ 'late)
                            #f))
              ;; 2. Replay stale / OOB rejections
              (let ((d-stale (fx- q-stale prev-stale)))
                (when (fx> d-stale 0)
                  (do ((i 0 (fx+ i 1))) ((fx= i d-stale))
                    (assert-eq! 'race-oob-reject (stream-race-propose! arb +TOTAL-SHARDS+ +RACE-EPOCH+ 'oob) #f))))
              ;; 3. Replay exact-once DirectReply shard settlement + duplicate replay guard
              (for-each
                (lambda (s)
                  (assert-eq! 'race-settle-first (stream-race-record-shard-done-once! arb s) #t)
                  (assert-eq! 'race-settle-dup (stream-race-record-shard-done-once! arb s) #f))
                (set-diff q-settled prev-settled))
              ;; 4. Replay CALM non-monotone ok / err / duplicate submissions
              (for-each
                (lambda (s)
                  (assert-eq! 'calm-ok-admit (calm-quorum-submit! col s (list 'ok s)) #t))
                (set-diff q-ok prev-ok))
              (for-each
                (lambda (s)
                  (assert-eq! 'calm-err-admit (calm-quorum-record-error! col s 'err) #t))
                (set-diff q-err prev-err))
              (let ((d-dup (fx- q-dup prev-dup)))
                (when (fx> d-dup 0)
                  (let ((dup-id (cond
                                 ((pair? q-ok) (car q-ok))
                                 ((pair? q-err) (car q-err))
                                 (else +TOTAL-SHARDS+))))
                    (do ((i 0 (fx+ i 1))) ((fx= i d-dup))
                      (assert-eq! 'calm-dup-reject (calm-quorum-submit! col dup-id 'dup) #f)))))
              ;; 5. Replay race-cancel-fence cancel / stale / clear
              (when (fx> q-fcw prev-fcw)
                (assert-eq! 'fence-cancel-step (fx- q-fcw prev-fcw) 1)
                (assert-eq! 'fence-cancel-win (race-cancel-with-epoch! rf "itf-race" q-fep) #t))
              (when (fx> q-fsi prev-fsi)
                (assert-eq! 'fence-stale-step (fx- q-fsi prev-fsi) 1)
                (assert-eq! 'fence-stale-rej (race-cancel-with-epoch! rf "itf-race" q-fep) #f))
              (when (and (fx> prev-fgen 0) (fx= q-fgen 0))
                (assert-eq! 'fence-clear-ok (race-clear-fence! rf "itf-race" prev-fep) #t)))
            ;; Assert live stats parity with Quint state
            (let ((rs (stream-race-stats arb))
                  (cs (calm-quorum-stats col))
                  (fs (race-fence-stats rf)))
              (assert-eq! 'race-settled-parity (alist-ref rs 'settled_shards) q-done)
              (assert-eq! 'race-stale-parity (alist-ref rs 'stale_proposal_rejects) q-stale)
              (when (fx>= q-win 0)
                (assert-eq! 'race-winner-parity (stream-race-winner-idx arb) q-win))
              (when (and q-wpost (or (fx>= q-win 0) (fx= q-claim -1)))
                (let-values (((status widx payload ep) (stream-race-await-winner! arb 0.05)))
                  (if (fx>= q-win 0)
                    (begin
                      (assert-eq! 'await-status-won status 'won)
                      (assert-eq! 'await-winner-idx widx q-win)
                      (assert-eq! 'await-payload payload (list 'payload q-win))
                      (assert-eq! 'await-epoch ep +RACE-EPOCH+))
                    (begin
                      (assert-eq! 'await-status-nowin status 'no-winner)
                      (assert-eq! 'await-nowin-idx widx -1)))))
              (when q-dpost
                (assert-eq! 'await-drained (stream-race-await-drained! arb 0.05) +TOTAL-SHARDS+))
              (assert-eq! 'calm-ok-parity (alist-ref cs 'distinct_ok) (length q-ok))
              (assert-eq! 'calm-err-parity (alist-ref cs 'distinct_err) (length q-err))
              (assert-eq! 'calm-dup-parity (alist-ref cs 'duplicate_replays_rejected) q-dup)
              (when q-crdy
                (let-values (((st-q res-q cl-q) (calm-quorum-await! col 0.05)))
                  (assert-eq! 'calm-frontier-closed cl-q #t)
                  (assert-eq! 'calm-status-parity st-q
                              (if (fx>= (length q-ok) +QUORUM-K+) 'quorum-met 'quorum-impossible))
                  (assert-eq! 'calm-res-len (length res-q) (length q-ok))))
              (assert-eq! 'fence-active-parity (alist-ref fs 'active_fences) (if (fx> q-fgen 0) 1 0))
              (assert-eq! 'fence-cancels-parity (alist-ref fs 'cancels_total) q-fcw)
              (assert-eq! 'fence-stale-parity (alist-ref fs 'stale_cancels_ignored) q-fsi)
              (assert-eq! 'fence-cancelled-parity
                          (and (race-cancelled-at-epoch? rf "itf-race" (fxmax 1 q-fep)) #t)
                          (fx> q-fep 0)))
            (set! prev-claim q-claim)
            (set! prev-stale q-stale)
            (set! prev-settled q-settled)
            (set! prev-ok q-ok)
            (set! prev-err q-err)
            (set! prev-dup q-dup)
            (set! prev-fgen q-fgen)
            (set! prev-fep q-fep)
            (set! prev-fcw q-fcw)
            (set! prev-fsi q-fsi)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Red-team Probe 1: Overflow `> 58` shards, stale proposal epoch, monotone early-wake +
;; cancel-fn firing, non-positive fence epoch rejection, and wake-thread delivery.
(def (probe-oob-overflow-and-monotone-quorum!)
  ;; 1. Overflow shard bitmask (`total-shards = 72`, indices 0, 57, 58, 71) + stale epoch
  (let* ((on-win (make-atomic-fxbox 0))
         (arb    (new-stream-race-arbiter "overflow-race" 20 72
                   (lambda (idx _p) (atomic-fxbox-set! on-win (fx+ idx 1) (memory-order release))))))
    (assert-eq! 'stale-epoch-rej (stream-race-propose! arb 0 19 'stale) #f)
    (assert-eq! 'neg-shard-rej (stream-race-propose! arb -1 20 'neg) #f)
    (assert-eq! 'oob-shard-rej (stream-race-propose! arb 72 20 'oob) #f)
    (assert-eq! 'oob-settle-rej (stream-race-record-shard-done-once! arb 72) #f)
    (assert-eq! 'neg-settle-rej (stream-race-record-shard-done-once! arb -1) #f)
    (assert-eq! 'win-shard-65 (stream-race-propose! arb 65 20 'winner-65) #t)
    (assert-eq! 'on-win-cb (atomic-fxbox-ref on-win (memory-order acquire)) 66)
    (assert-eq! 'settle-58-first (stream-race-record-shard-done-once! arb 58) #t)
    (assert-eq! 'settle-58-dup (stream-race-record-shard-done-once! arb 58) #f)
    (assert-eq! 'settle-71-first (stream-race-record-shard-done-once! arb 71) #t)
    (assert-eq! 'settle-71-dup (stream-race-record-shard-done-once! arb 71) #f)
    (assert-eq! 'overflow-settled-2 (alist-ref (stream-race-stats arb) 'settled_shards) 2))
  ;; 2. Zero-shard arbiter immediately ready
  (let ((arb0 (new-stream-race-arbiter "zero-race" 5 0)))
    (let-values (((st idx _p ep) (stream-race-await-winner! arb0 0.05)))
      (assert-eq! 'zero-race-nowin st 'no-winner)
      (assert-eq! 'zero-race-idx idx -1)
      (assert-eq! 'zero-race-ep ep 5)))
  ;; 2b. Unsettled race must return `'timeout` (not `'no-winner`), while settling all shards
  ;;     without a winner while awaiting must wake and return `'no-winner`.
  (let ((arb-to (new-stream-race-arbiter "timeout-race" 6 2)))
    (let-values (((st idx _p ep) (stream-race-await-winner! arb-to 0.005)))
      (assert-eq! 'unsettled-race-timeout st 'timeout)
      (assert-eq! 'unsettled-race-idx idx -1)
      (assert-eq! 'unsettled-race-ep ep 6)))
  (let* ((arb-nw (new-stream-race-arbiter "nowin-race" 7 2))
         (waiter (spawn (lambda ()
                          (let-values (((st idx _p ep) (stream-race-await-winner! arb-nw 0.5)))
                            (list st idx ep))))))
    (thread-yield!)
    (assert-eq! 'nowin-settle-0 (stream-race-record-shard-done-once! arb-nw 0) #t)
    (assert-eq! 'nowin-settle-1 (stream-race-record-shard-done-once! arb-nw 1) #t)
    (assert-eq! 'nowin-await-result (thread-join! waiter) '(no-winner -1 7)))
  ;; 3. Monotone CALM `2-of-4` early wakeup + straggler cancel-fn + impossible early wakeup
  (let* ((cancelled (make-atomic-fxbox 0))
         (col       (new-calm-quorum-collector 2 4 #t
                      (lambda (_k) (atomic-fxbox-fetch-add! cancelled 1 (memory-order release))))))
    (assert-eq! 'mono-early-allow (calm-quorum-early-wake-allowed? #t 2 2 2 4) #t)
    (assert-eq! 'nonmono-early-block (calm-quorum-early-wake-allowed? #f 2 2 2 4) #f)
    (assert-eq! 'mono-sub-0 (calm-quorum-submit! col 'a 10) #t)
    (assert-eq! 'mono-sub-1 (calm-quorum-submit! col 'b 20) #t)
    (assert-eq! 'mono-cancel-fired (atomic-fxbox-ref cancelled (memory-order acquire)) 1)
    (let-values (((st res cl?) (calm-quorum-await! col 0.05)))
      (assert-eq! 'mono-met st 'quorum-met)
      (assert-eq! 'mono-not-closed cl? #f)
      (assert-eq! 'mono-res-order res '((a . 10) (b . 20)))))
  (let ((col-imp (new-calm-quorum-collector 3 4 #t)))
    (assert-eq! 'imp-err-0 (calm-quorum-record-error! col-imp 'x 'e1) #t)
    (assert-eq! 'imp-err-1 (calm-quorum-record-error! col-imp 'y 'e2) #t)
    (let-values (((st _r cl?) (calm-quorum-await! col-imp 0.05)))
      (assert-eq! 'imp-early-status st 'quorum-impossible)
      (assert-eq! 'imp-early-not-closed cl? #f)))
  ;; 4. Fence non-positive epoch fail-closed + live waiter wakeup + already-cancelled wakeup
  (let* ((rf   (new-race-cancel-fence 16))
         (self (current-thread)))
    (assert-eq! 'cancel-zero-rej (race-cancel-with-epoch! rf "r-bad" 0) #f)
    (assert-eq! 'clear-zero-rej (race-clear-fence! rf "r-bad" 0) #f)
    (assert-eq! 'reg-zero-rej (race-register-wake-thread! rf "r-bad" 0 self) #f)
    (assert-eq! 'reg-zero-no-leak (alist-ref (race-fence-stats rf) 'active_fences) 0)
    (let* ((woke (make-atomic-fxbox 0))
           (wt   (spawn (lambda ()
                          (let ((m (thread-receive 0.5 'timeout)))
                            (when (and (pair? m) (eq? (car m) 'kont-race-cancel))
                              (atomic-fxbox-set! woke (caddr m) (memory-order release))))))))
      (assert-eq! 'reg-waiter (race-register-wake-thread! rf "r-wake" 3 wt) #f)
      ;; Clear at lower epoch 2 must keep waiter at epoch 3
      (assert-eq! 'clear-lower-blocked (race-clear-fence! rf "r-wake" 2) #f)
      ;; Cancel at epoch 3 wakes `wt`
      (assert-eq! 'cancel-wakes-waiter (race-cancel-with-epoch! rf "r-wake" 3) #t)
      (thread-join! wt)
      (assert-eq! 'waiter-got-epoch-3 (atomic-fxbox-ref woke (memory-order acquire)) 3)
      ;; Registering after cancel wakes immediately and returns `#t`
      (let ((wt2 (spawn (lambda () (thread-receive 0.5 'timeout)))))
        (assert-eq! 'reg-already-cancelled (race-register-wake-thread! rf "r-wake" 2 wt2) #t)
        (let ((m2 (thread-join! wt2)))
          (assert-eq! 'already-cancelled-msg m2 '(kont-race-cancel "r-wake" 3))))
      ;; Now clearing at epoch 3 deletes the fence cleanly
      (assert-eq! 'clear-at-3 (race-clear-fence! rf "r-wake" 3) #t)
      (assert-eq! 'clear-leaves-zero (alist-ref (race-fence-stats rf) 'active_fences) 0)))
  (displayln "[REFUTE-PROBE] kind=boundary id=direct-reply-quorum-and-fence:oob-overflow-and-monotone-quorum"))

;; Red-team Probe 2: 6-thread concurrent stress over `stream-race-arbiter`,
;; `calm-quorum-collector`, and `race-cancel-fence` verifying single winner,
;; exact-once settlement, zero masked wins, and `calm-quorum-run!`.
(def (probe-concurrent-race-calm-and-fence!)
  (let ((wins-tot (make-atomic-fxbox 0)))
    (do ((round 0 (fx+ round 1))) ((fx= round 20))
      (let* ((arb (new-stream-race-arbiter "stress-race" 10 4))
             (rf  (new-race-cancel-fence 16))
             (won (make-atomic-fxbox 0))
             (ts  (list
                    (spawn (lambda ()
                             (when (stream-race-propose! arb 0 10 'p0)
                               (atomic-fxbox-fetch-add! won 1 (memory-order release)))
                             (stream-race-record-shard-done-once! arb 0)
                             (stream-race-record-shard-done-once! arb 0)))
                    (spawn (lambda ()
                             (when (stream-race-propose! arb 1 10 'p1)
                               (atomic-fxbox-fetch-add! won 1 (memory-order release)))
                             (stream-race-record-shard-done-once! arb 1)
                             (stream-race-record-shard-done-once! arb 1)))
                    (spawn (lambda ()
                             (when (stream-race-propose! arb 2 10 'p2)
                               (atomic-fxbox-fetch-add! won 1 (memory-order release)))
                             (stream-race-record-shard-done-once! arb 2)))
                    (spawn (lambda ()
                             (stream-race-record-shard-done-once! arb 3)
                             (race-cancel-with-epoch! rf "stress-race" 2)
                             (race-clear-fence! rf "stress-race" 1)))
                    (spawn (lambda ()
                             (let-values (((st idx _p ep) (stream-race-await-winner! arb 1.0)))
                               (assert-eq! 'stress-never-masked st 'won)
                               (assert-eq! 'stress-valid-idx (and (fx>= idx 0) (fx< idx 3)) #t)
                               (assert-eq! 'stress-ep ep 10)))))))
        (for-each thread-join! ts)
        (assert-eq! 'stress-single-winner (atomic-fxbox-ref won (memory-order acquire)) 1)
        (assert-eq! 'stress-all-4-settled (stream-race-await-drained! arb 1.0) 4)
        (atomic-fxbox-fetch-add! wins-tot 1 (memory-order relaxed))))
    (assert-eq! 'stress-20-rounds (atomic-fxbox-ref wins-tot (memory-order acquire)) 20))
  ;; Also verify `calm-quorum-run!` structured runner end-to-end
  (let-values (((st res _cl? cleanup st-alist)
                (calm-quorum-run! 2 #t
                  `((s1 . ,(lambda (_cb) 101))
                    (s2 . ,(lambda (_cb) 202))
                    (s3 . ,(lambda (_cb) (error "boom"))))
                  2.0)))
    (cleanup)
    (assert-eq! 'run-quorum-met st 'quorum-met)
    (assert-eq! 'run-res-count (length res) 2)
    (assert-eq! 'run-stats-req (alist-ref st-alist 'required_k) 2))
  (displayln "[REFUTE-PROBE] kind=concurrency id=direct-reply-quorum-and-fence:concurrent-race-calm-and-fence-stress"))

(def (main . args)
  (when (null? args)
    (fail! "usage: gxi t/conformance/direct-reply-quorum-and-fence-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-oob-overflow-and-monotone-quorum!)
  (probe-concurrent-race-calm-and-fence!)
  (display "CONFORMANCE-OK direct-reply-quorum-and-fence\n"))
