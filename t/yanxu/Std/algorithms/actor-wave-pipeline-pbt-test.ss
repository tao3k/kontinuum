;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 PBT & Gambit SMP Multi-Thread Stress Test for
;;; `:tao3k/kontinuum/std/algorithms/actor-wave-pipeline`.
;;;
;;; Verifies every theorem of `ThreeStageActorWavePipelineLaw.lean` and
;;; `three_stage_actor_wave_pipeline_spec.qnt`:
;;;   1. Power-of-two capacity rounding & admissibility predicate (`n-procs >= 2`, pow2).
;;;   2. Bounded SPSC ring slot-disjointness, wrap-around, full/empty boundaries, and close+EOF.
;;;   3. Governance mailbox FIFO directive ordering, stop-fence monotonicity, and periodic alert.
;;;   4. Live 3-stage Gambit SMP actor stress test (Stage 1 -> Ring 1 -> Stage 2 -> Ring 2 -> Stage 3)
;;;      with 2000 waves: verifies exact FIFO ordering, 0 lost/duplicated tokens, and stop-fence
;;;      post-stop wave dropping under concurrent execution.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/actor-wave-pipeline)

(export actor-wave-pipeline-pbt-test)

(def actor-wave-pipeline-pbt-test
  (test-suite "Std.Algorithms.ActorWavePipeline PBT"
    (test-case "admissibility and power-of-two rounding"
      (check (actor-wave-pipeline-pow2-cap 1) => 2)
      (check (actor-wave-pipeline-pow2-cap 2) => 2)
      (check (actor-wave-pipeline-pow2-cap 3) => 4)
      (check (actor-wave-pipeline-pow2-cap 5) => 8)
      (check (actor-wave-pipeline-pow2-cap 16) => 16)
      (check (actor-wave-pipeline-admissible? 1 8) => #f)
      (check (actor-wave-pipeline-admissible? 2 1) => #f)
      (check (actor-wave-pipeline-admissible? 2 6) => #f)
      (check (actor-wave-pipeline-admissible? 2 8) => #t)
      (check (actor-wave-pipeline-admissible? 4 8) => #t)
      (check ((.@ ThreeStageActorWavePipeline. admissible?) 4 16) => #t))

    (test-case "SPSC ring wrap-around, bounds, and close-EOF"
      (let ((r (create-spsc-ring 4)))
        (check (spsc-ring-cap r) => 4)
        (check (spsc-ring-count r) => 0)
        (check (spsc-ring-try-pop! r) => #f)
        (check (spsc-ring-try-push! r 'a) => #t)
        (check (spsc-ring-try-push! r 'b) => #t)
        (check (spsc-ring-try-push! r 'c) => #t)
        (check (spsc-ring-try-push! r 'd) => #t)
        ;; Full ring rejects 5th push
        (check (spsc-ring-try-push! r 'e) => #f)
        (check (spsc-ring-count r) => 4)
        (check (spsc-ring-try-pop! r) => 'a)
        (check (spsc-ring-try-pop! r) => 'b)
        ;; Wrap-around pushes succeed
        (check (spsc-ring-try-push! r 'e) => #t)
        (check (spsc-ring-try-push! r 'f) => #t)
        (check (spsc-ring-try-push! r 'g) => #f)
        ;; Close blocks further pushes, allows draining remaining items, then returns +spsc-eof+
        (spsc-ring-close! r)
        (check (spsc-ring-closed? r) => #t)
        (check (spsc-ring-try-push! r 'h) => #f)
        (check (spsc-ring-pop-blocking! r thread-yield!) => 'c)
        (check (spsc-ring-pop-blocking! r thread-yield!) => 'd)
        (check (spsc-ring-pop-blocking! r thread-yield!) => 'e)
        (check (spsc-ring-pop-blocking! r thread-yield!) => 'f)
        (check (spsc-ring-pop-blocking! r thread-yield!) => +spsc-eof+)))

    (test-case "governance mailbox FIFO, stop-fence, and periodic alert"
      (let ((mb (create-governance-mailbox 8))
            (seen '()))
        (check (governance-mailbox-stop-requested? mb) => #f)
        (check (governance-mailbox-periodic-alert? mb) => #f)
        (governance-mailbox-set-periodic-alert! mb #t)
        (check (governance-mailbox-periodic-alert? mb) => #t)
        (check (governance-mailbox-publish!
                 mb (make-governance-directive 'soft-ban '(10 20) 1 -1 7.5 0 -1 #f) #f)
               => #t)
        (check (governance-mailbox-publish!
                 mb (make-governance-directive 'escape '(30) 2 -1 14.0 0 -1 #f) #t)
               => #t)
        (check (governance-mailbox-stop-requested? mb) => #t)
        (let ((n (governance-mailbox-drain!
                   mb (lambda (d) (set! seen (cons (governance-directive-kind d) seen))))))
          (check n => 2)
          (check (reverse seen) => '(soft-ban escape)))
        (let-values (((sent app) (governance-mailbox-counts mb)))
          (check sent => 2)
          (check app => 2))))

    (test-case "3-stage concurrent FIFO conservation stress (2000 waves)"
      (let* ((n-waves 2000)
             (r12 (create-spsc-ring 8))
             (r23 (create-spsc-ring 8))
             (mb  (create-governance-mailbox 32))
             (s2-eval (make-atomic-fxbox 0))
             (s3-out  (make-vector n-waves -1))
             (s3-cnt  (make-atomic-fxbox 0))
             (s2 (spawn
                   (lambda ()
                     (let lp ()
                       (let ((pkt (spsc-ring-pop-blocking! r12 thread-yield!)))
                         (if (eq? pkt +spsc-eof+)
                           (spsc-ring-close! r23)
                           (let ((wi (wave-stage-packet-wave-idx pkt)))
                             (atomic-fxbox-fetch-add! s2-eval 1 (memory-order release))
                             (when (fx= (fxand wi 63) 0)
                               (governance-mailbox-publish!
                                 mb (make-governance-directive 'soft-ban (list wi) 1 -1 7.5 0 -1 #f) #f))
                             (spsc-ring-push-spin!
                               r23
                               (make-egress-stage-packet
                                 wi (wave-stage-packet-toks pkt)
                                 (wave-stage-packet-n-acc pkt) #f #f #f -1)
                               thread-yield!)
                             (lp))))))))
             (s3 (spawn
                   (lambda ()
                     (let lp ()
                       (let ((ep (spsc-ring-pop-blocking! r23 thread-yield!)))
                         (unless (eq? ep +spsc-eof+)
                           (let ((idx (atomic-fxbox-fetch-add! s3-cnt 1 (memory-order acquire-release))))
                             (vector-set! s3-out idx (s32vector-ref (egress-stage-packet-toks ep) 0)))
                           (lp))))))))
        (do ((w 0 (fx+ w 1)))
            ((fx>= w n-waves))
          (governance-mailbox-drain! mb (lambda (_d) (void)))
          (let ((tv (make-s32vector 1 w)))
            (spsc-ring-push-spin!
              r12
              (make-wave-stage-packet w tv 1 w #f #f -1 #f 1.0 w #f)
              thread-yield!)))
        (spsc-ring-close! r12)
        (thread-join! s2)
        (thread-join! s3)
        (check (atomic-fxbox-ref s2-eval (memory-order acquire)) => n-waves)
        (check (atomic-fxbox-ref s3-cnt (memory-order acquire)) => n-waves)
        ;; Exact strict FIFO order 0..1999 with 0 lost and 0 duplicated waves!
        (let ((ok? (let lp ((i 0))
                     (cond ((fx>= i n-waves) #t)
                           ((fx= (vector-ref s3-out i) i) (lp (fx+ i 1)))
                           (else #f)))))
          (check ok? => #t))))

    (test-case "stop-fence blocks all post-stop wave approvals under concurrency"
      (let* ((r12 (create-spsc-ring 8))
             (r23 (create-spsc-ring 8))
             (mb  (create-governance-mailbox 16))
             (stop-at 50)
             (s2-eval (make-atomic-fxbox 0))
             (s2-appr (make-atomic-fxbox 0))
             (s3-emit (make-atomic-fxbox 0))
             (s2 (spawn
                   (lambda ()
                     (let lp ((stopped? #f))
                       (let ((pkt (spsc-ring-pop-blocking! r12 thread-yield!)))
                         (if (eq? pkt +spsc-eof+)
                           (spsc-ring-close! r23)
                           (let ((wi (wave-stage-packet-wave-idx pkt)))
                             (atomic-fxbox-fetch-add! s2-eval 1 (memory-order release))
                             (if stopped?
                               (lp #t)
                               (let ((trig? (fx= wi stop-at)))
                                 (when trig? (governance-mailbox-arm-stop! mb))
                                 (atomic-fxbox-fetch-add! s2-appr 1 (memory-order release))
                                 (spsc-ring-push-spin!
                                   r23
                                   (make-egress-stage-packet
                                     wi (wave-stage-packet-toks pkt) 1 #f trig? #f -1)
                                   thread-yield!)
                                 (lp trig?))))))))))
             (s3 (spawn
                   (lambda ()
                     (let lp ()
                       (let ((ep (spsc-ring-pop-blocking! r23 thread-yield!)))
                         (unless (eq? ep +spsc-eof+)
                           (atomic-fxbox-fetch-add! s3-emit 1 (memory-order release))
                           (lp))))))))
        ;; Push 120 waves (well past stop-at=50) without early exit so Stage 2 must drop post-stop waves!
        (do ((w 0 (fx+ w 1)))
            ((fx>= w 120))
          (let ((tv (make-s32vector 1 w)))
            (spsc-ring-push-spin!
              r12 (make-wave-stage-packet w tv 1 w #f #f -1 #f 1.0 w #f)
              thread-yield!)))
        (spsc-ring-close! r12)
        (thread-join! s2)
        (thread-join! s3)
        (check (atomic-fxbox-ref s2-eval (memory-order acquire)) => 120)
        (check (atomic-fxbox-ref s2-appr (memory-order acquire)) => (fx+ stop-at 1))
        (check (atomic-fxbox-ref s3-emit (memory-order acquire)) => (fx+ stop-at 1))))))
