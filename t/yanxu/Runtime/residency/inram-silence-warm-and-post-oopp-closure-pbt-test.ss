;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `InRamSilenceWarmAndPostOoppClosureLaw.lean`
;;; (`CE-SW-1`..`CE-SW-6`) & `inram_silence_warm_and_post_oopp_closure_spec.qnt`.

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/control-ops with-commit-barrier)
        (only-in :tao3k/kontinuum/runtime/residency/features/silence-warm/lifecycle
                 create-silence-warm-controller
                 silence-warm-enter-live-turn!
                 silence-warm-leave-live-turn!
                 silence-warm-should-yield-now?
                 silence-warm-execute-phases!
                 silence-warm-effective-inram-prime-batch
                 silence-warm-coherent-prime-token-id
                 silence-warm-bg-advise-layer-admissible?
                 +silence-warm-phase-yielded+
                 +silence-warm-phase-ready+)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
                 dflash-effective-post-chunk-window)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-post-chunk-sync-required?
                 scan-gpu-prog-oopp-meta
                 build-wave-protected-spine-mask!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 new-graph-tape-encoder
                 graph-tape-set-post-op-hook!
                 graph-tape-encoder-post-op-hook)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-register-post-tap-hook!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
                 create-kont-actor-scheduler
                 actor-exec-run-actor!
                 actor-exec-resume-actor!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-split-moe-ops
                 current-wave-actor-scheduler
                 pre-wired-split-stage-chunk-overlap-actor!))

(export inram-silence-warm-and-post-oopp-closure-pbt-test)

(def inram-silence-warm-and-post-oopp-closure-pbt-test
  (test-suite "In-RAM Silence-Warm, OOPP DFlash Window, and Live Delimited Overlap (CE-SW-1..6)"

    (test-case "CE-SW-1: preemptible In-RAM Phase-2b/2c stops immediately on live waiter"
      (let* ((ctrl     (create-silence-warm-controller))
             (sub-ran  0)
             (dfl-ran  0)
             (kv-pos   0)
             (tick     0)
             (now-us   (lambda () (set! tick (fx+ tick 1000)) tick)))
        (let-values (((_tt _tp _td yld? ph)
                      (silence-warm-execute-phases!
                        ctrl
                        (lambda () (void))
                        (lambda () (void))
                        (lambda ()
                          (set! sub-ran (fx+ sub-ran 1))
                          (set! kv-pos 8)
                          ;; Live user turn arrives right after sub-op 1!
                          (silence-warm-enter-live-turn! ctrl)
                          (if (silence-warm-should-yield-now? ctrl)
                            (begin (set! kv-pos 0) 'yielded)
                            (begin (set! sub-ran (fx+ sub-ran 1)) 'done)))
                        (lambda ()
                          (set! dfl-ran (fx+ dfl-ran 1)))
                        now-us)))
          (check yld? => #t)
          (check ph => +silence-warm-phase-yielded+)
          (check sub-ran => 1)
          (check dfl-ran => 0)
          (check kv-pos => 0))
        (silence-warm-leave-live-turn! ctrl)))

    (test-case "CE-SW-2: coherent minimal In-RAM prime bounds distinct routes <= cycle-len"
      (check (silence-warm-effective-inram-prime-batch 320 0 #t 8) => 8)
      (check (silence-warm-effective-inram-prime-batch 16  0 #t 8) => 8)
      (check (silence-warm-effective-inram-prime-batch 320 1 #f 8) => 8)
      (let ((seen (make-hash-table)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 16))
          (let ((tid (silence-warm-coherent-prime-token-id i 262144 4)))
            (check (fx>= tid 10) => #t)
            (check (fx< tid 2058) => #t)
            (hash-put! seen tid #t)))
        (check (hash-length seen) => 4)))

    (test-case "CE-SW-3: background wait-free MADV_WILLNEED fails closed on live turn or pressure"
      (check (silence-warm-bg-advise-layer-admissible? #t #f 0 0 0) => #t)
      (check (silence-warm-bg-advise-layer-admissible? #f #f 0 0 0) => #f)
      (check (silence-warm-bg-advise-layer-admissible? #t #t 0 0 0) => #f)
      (check (silence-warm-bg-advise-layer-admissible? #t #f 1 0 0) => #f)
      (check (silence-warm-bg-advise-layer-admissible? #t #f 0 1 0) => #f)
      (check (silence-warm-bg-advise-layer-admissible? #t #f 0 0 1) => #f))

    (test-case "CE-SW-4: OOPP-bounded DFlash post-chunk window preserves N=2 async 4K Chunk 2"
      (let ((flat-w (dflash-effective-post-chunk-window #f 1008 256))
            (oopp-w (dflash-effective-post-chunk-window #t 1008 256)))
        (check flat-w => 1008)
        (check oopp-w => 256)
        ;; Counterexample: unbounded 1008 falsely serializes 4K Chunk 2 [2048..3072)
        (check (oopp-post-chunk-sync-required? #t 2048 1024 3919 flat-w) => #t)
        ;; Fixed OOPP window 256 keeps Chunk 2 async while grounding final tail Chunk 3!
        (check (oopp-post-chunk-sync-required? #t 2048 1024 3919 oopp-w) => #f)
        (check (oopp-post-chunk-sync-required? #t 3072 847  3919 oopp-w) => #t)
        ;; 8K prompt (3 interior 2048/1024 waves + 1 trailing wave): only final wave syncs!
        (check (oopp-post-chunk-sync-required? #t 0    2048 8191 oopp-w) => #f)
        (check (oopp-post-chunk-sync-required? #t 2048 2048 8191 oopp-w) => #f)
        (check (oopp-post-chunk-sync-required? #t 4096 2048 8191 oopp-w) => #f)
        (check (oopp-post-chunk-sync-required? #t 6144 1024 8191 oopp-w) => #f)
        (check (oopp-post-chunk-sync-required? #t 7168 1023 8191 oopp-w) => #t)))

    (test-case "CE-SW-6: live current-wave-actor-scheduler yields cleanly outside commit barrier and stays sync inside"
      (let* ((sched (create-kont-actor-scheduler 'ce-sw-6-prompt))
             (done1 (make-atomic-fxbox 0))
             (done2 (make-atomic-fxbox 0)))
        ;; Outside commit barrier: suspends via delimited continuation and completes cleanly on resume
        (let-values (((st1 parked)
                      (actor-exec-run-actor!
                        sched 2
                        (lambda ()
                          (parameterize ((current-wave-actor-scheduler sched))
                            (pre-wired-split-stage-chunk-overlap-actor!
                              (current-wave-actor-scheduler) 8
                              (lambda (_tid _sc lo hi)
                                (do ((i lo (fx+ i 1))) ((fx>= i hi))
                                  (atomic-fxbox-fetch-add! done1 1 (memory-order relaxed))))
                              #f))))))
          (check st1 => 'suspended)
          (let-values (((rs _rv) (actor-exec-resume-actor! sched parked 'staging-ready)))
            (check rs => 'done))
          (check (atomic-fxbox-ref done1 (memory-order acquire)) => 8))
        ;; Inside commit barrier: MUST NOT suspend (zero duplicate SSE across commit barrier!)
        (let-values (((st2 _v2)
                      (actor-exec-run-actor!
                        sched 2
                        (lambda ()
                          (with-commit-barrier 'sse-commit
                            (lambda ()
                              (parameterize ((current-wave-actor-scheduler sched))
                                (pre-wired-split-stage-chunk-overlap-actor!
                                  (current-wave-actor-scheduler) 8
                                  (lambda (_tid _sc lo hi)
                                    (do ((i lo (fx+ i 1))) ((fx>= i hi))
                                      (atomic-fxbox-fetch-add! done2 1 (memory-order relaxed))))
                                  #f))))))))
          (check st2 => 'done)
          (check (atomic-fxbox-ref done2 (memory-order acquire)) => 8)))

    (test-case "SB-18 idempotent c4-register-post-tap-hook!: re-registering replaces tap wrapper without duplicate chaining"
      (let* ((tenc (new-graph-tape-encoder 1 void void void void))
             (base-calls 0)
             (tap1-calls 0)
             (tap2-calls 0)
             (tap3-calls 0))
        ;; Install a base post-op hook first (e.g., holographic router tap)
        (graph-tape-set-post-op-hook! tenc 'base-hook
          (lambda (_op-i _op _B _emit! _nd!) (set! base-calls (fx+ base-calls 1))))
        ;; Register DFlash tap 3 times with distinct tags (e.g. changing tids)
        (c4-register-post-tap-hook! tenc '(dflash-mtap 6 10 (1 6 11 17 22 27))
          (lambda (_op-i _op _B _emit! _nd!) (set! tap1-calls (fx+ tap1-calls 1))))
        (c4-register-post-tap-hook! tenc '(dflash-mtap 6 10 (0 5 10 16 21 26))
          (lambda (_op-i _op _B _emit! _nd!) (set! tap2-calls (fx+ tap2-calls 1))))
        (c4-register-post-tap-hook! tenc '(dflash-mtap 6 10 (1 6 11 17 22 27))
          (lambda (_op-i _op _B _emit! _nd!) (set! tap3-calls (fx+ tap3-calls 1))))
        (let ((hook (graph-tape-encoder-post-op-hook tenc)))
          (check (car hook) => '(c4-post-tap (dflash-mtap 6 10 (1 6 11 17 22 27)) base-hook))
          ((cdr hook) 0 '#u32() 8 void void))
        ;; Base hook runs once, superseded taps run 0 times, latest tap runs once!
        (check base-calls => 1)
        (check tap1-calls => 0)
        (check tap2-calls => 0)
        (check tap3-calls => 1)
        ;; Re-export parity from split `oopp-graph-scanner.ss`
        (check (procedure? scan-gpu-prog-oopp-meta) => #t)
        (check (procedure? build-wave-protected-spine-mask!) => #t)))))
  )

