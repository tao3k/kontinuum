;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: M-Cone Coalescing, Continuation & Strata Admission (`RT-28 .. RT-33`, `REQ-DELC-17`):
;;;   - RT-28a/b: M-Cone coalescer abort-fence before GPU wave + exception-safe waiter wake.
;;;   - RT-29a/b: Continuation double-park swap-detach (zero pin leak), dirty/backward reattach
;;;               rejection, and WATCH-ONLY clone QSBR epoch preservation (zero time-travel UAF).
;;;   - RT-30:    Lock-free `still-wire-ring` per-slot exclusive borrow + saturation fallback
;;;               under Actor-Fanout contention (zero mid-flight wraparound clobber).
;;;   - RT-31a/b: `epistemic-execution-backbone` serialized quadruple-epoch compose/fold/repair
;;;               under concurrent supersession + fail-closed graft/sink-tail after close.
;;;   - RT-32a/b: `decision-head-sanitize-max-tokens` non-finite/DoS clamp + atomic runtime box
;;;               + `MemoryFloorGovernor` fail-closed binding.
;;;   - RT-33:    `moe-strata-engine` accurate fence-vs-parked skip attribution + post-close freeze.

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/http-plane/decision-head-runtime
        :tao3k/kontinuum/server/http-plane/decision-head-eval)

(export mcone-coalescing-continuation-strata-admission-test)

(def (%capture-pending-ek reg epoch)
  (let ((captured #f))
    (with-continuation-registry reg
      (lambda ()
        (with-continuation-epoch epoch
          (lambda ()
            (with-effect-handlers
              (make-effect-handler-table
                (cons 'park-op
                      (lambda (_payload ek)
                        (set! captured ek)
                        'parked)))
              (lambda ()
                (perform! 'park-op 'req)))))))
    captured))

(def mcone-coalescing-continuation-strata-admission-test
  (test-suite "Adversarial Fixture: M-Cone Coalescing, Continuation & Strata Admission (REQ-DELC-17)"

    (test-case "RT-28a/b: M-Cone coalescer blocks GPU wave after concurrent abort and never deadlocks on pre-fire exception"
      (let* ((reg (make-parked-continuation-registry))
             (ek0 (%capture-pending-ek reg 1))
             (ek1 (%capture-pending-ek reg 1))
             (gpu-calls (make-atomic-fxbox 0))
             (coal #f)
             (req0 (make-mcone-wave-park-effect 0 1 (make-s32vector 1 0) 0 (make-s32vector 1 0) 0 #t 1))
             (req1 (make-mcone-wave-park-effect 1 2 (make-s32vector 1 0) 0 (make-s32vector 1 0) 0 #t 1)))
        ;; RT-28a: pre-fire hook injects concurrent abort-all! AFTER both holes popped into `to-fire`
        (set! coal
              (make-mcone-wave-coalescer-barrier
                2
                (lambda () 1)
                (lambda (cvec)
                  (atomic-fxbox-fetch-add! gpu-calls 1 (memory-order relaxed))
                  (let ((n (vector-length cvec))
                        (out (make-vector (vector-length cvec) #f)))
                    (let lp ((i 0))
                      (when (fx< i n)
                        (vector-set! out i (make-mcone-wave-hole-result i 'ok 1 7 0 #f #t))
                        (lp (fx+ i 1))))
                    out))
                #f
                (lambda (_svec)
                  (mcone-coalescer-abort-all! coal 'pressure-abort))))
        (let* ((t0 (spawn (lambda () (mcone-coalescer-submit-parked! coal req0 ek0))))
               (t1 (spawn (lambda () (mcone-coalescer-submit-parked! coal req1 ek1))))
               (r0 (thread-join! t0))
               (r1 (thread-join! t1)))
          (check (atomic-fxbox-ref gpu-calls (memory-order acquire)) => 0)
          (check (mcone-wave-hole-result-status r0) => 'pressure-abort)
          (check (mcone-wave-hole-result-status r1) => 'pressure-abort))
        ;; RT-28b: pre-fire hook throws exception -> both waiters wake with 'aborted (zero deadlock!)
        (let* ((gpu-calls2 (make-atomic-fxbox 0))
               (coal2
                (make-mcone-wave-coalescer-barrier
                  2
                  (lambda () 1)
                  (lambda (_cvec)
                    (atomic-fxbox-fetch-add! gpu-calls2 1 (memory-order relaxed))
                    (vector))
                  #f
                  (lambda (_svec) (error "injected pre-fire hook failure"))))
               (t2 (spawn (lambda () (mcone-coalescer-submit-parked! coal2 req0 ek0))))
               (t3 (spawn (lambda () (mcone-coalescer-submit-parked! coal2 req1 ek1))))
               (r2 (thread-join! t2))
               (r3 (thread-join! t3)))
          (check (atomic-fxbox-ref gpu-calls2 (memory-order acquire)) => 0)
          (check (mcone-wave-hole-result-status r2) => 'aborted)
          (check (mcone-wave-hole-result-status r3) => 'aborted))
        (abort-effect-k! ek0)
        (abort-effect-k! ek1)))

    (test-case "RT-29a/b: Double-park swap-detach prevents QSBR pin leak and WATCH-ONLY clone preserves non-pinned state"
      (let* ((reg (make-parked-continuation-registry))
             (ek  (%capture-pending-ek reg 10)))
        (check (registry-live-count reg) => 1)
        (check (registry-pinned-count reg) => 1)
        (check (registry-min-parked-epoch reg) => 10)
        ;; RT-29a: double-park same ek -> prior entry detached atomically (count stays 1!)
        (park-effect-k! reg ek 'branch-repark)
        (check (registry-live-count reg) => 1)
        (check (registry-pinned-count reg) => 1)
        ;; RT-29b: detach into WATCH-ONLY -> min-parked-epoch becomes #f (QSBR may reclaim epoch 10)
        (check (detach-effect-k-epoch-pin! ek) => #t)
        (check (registry-pinned-count reg) => 0)
        (check (registry-watch-only-count reg) => 1)
        (check (registry-min-parked-epoch reg) => #f)
        ;; Clone while WATCH-ONLY -> MUST NOT resurrect reclaimed epoch-10 pin!
        (let ((dup (clone-effect-k! ek)))
          (check (effect-continuation? dup) => #t)
          (check (registry-live-count reg) => 2)
          (check (registry-pinned-count reg) => 0)
          (check (registry-watch-only-count reg) => 2)
          (check (registry-min-parked-epoch reg) => #f)
          ;; Backward reattach (5 < 10) rejected; forward reattach (25 >= 10) succeeds and updates header epoch!
          (check (reattach-effect-k-epoch-pin! ek 5) => #f)
          (check (reattach-effect-k-epoch-pin! ek 25) => #t)
          (check (effect-continuation-epoch ek) => 25)
          (check (registry-pinned-count reg) => 1)
          (check (registry-min-parked-epoch reg) => 25)
          ;; Cloning after reattach inherits fresh pinned epoch 25
          (let ((dup2 (clone-effect-k! ek)))
            (check (effect-continuation? dup2) => #t)
            (check (effect-continuation-epoch dup2) => 25)
            (check (registry-pinned-count reg) => 2)
            (check (registry-min-parked-epoch reg) => 25)
            ;; Dirty continuation cannot re-attach a QSBR pin
            (check (invalidate-effect-k! dup) => #t)
            (check (reattach-effect-k-epoch-pin! dup 30) => #f)
            (check (abort-effect-k! ek) => #t)
            (check (abort-effect-k! dup) => #t)
            (check (abort-effect-k! dup2) => #t)
            (check (registry-live-count reg) => 0)
            (check (registry-pinned-count reg) => 0)))))

    (test-case "RT-30: Still-wire-ring exclusive atomic borrow prevents cross-thread wraparound clobber under saturation"
      (let ((ring (still-wire-ring-create 2 256)))
        ;; Deterministic saturation test: borrow both slots, 3rd borrow fails cleanly with fallback!
        (let-values (((i0 b0) (still-wire-ring-try-borrow-slot! ring))
                     ((i1 b1) (still-wire-ring-try-borrow-slot! ring)))
          (check (fx>= i0 0) => #t)
          (check (fx>= i1 0) => #t)
          (check (not (fx= i0 i1)) => #t)
          (check (still-wire-ring-active-borrows ring) => 2)
          (u8vector-set! b0 0 #xAA)
          (u8vector-set! b1 0 #xBB)
          (let-values (((i2 b2) (still-wire-ring-try-borrow-slot! ring)))
            (check i2 => -1)
            (check b2 => #f)
            (check (still-wire-ring-saturation-fallbacks ring) => 1)
            (check (u8vector-ref b0 0) => #xAA)
            (check (u8vector-ref b1 0) => #xBB))
          (check (still-wire-ring-release-slot! ring i0) => #t)
          (check (still-wire-ring-release-slot! ring i0) => #f) ;; idempotent double-release
          (check (still-wire-ring-release-slot! ring i1) => #t)
          (check (still-wire-ring-active-borrows ring) => 0))
        ;; Actor-Fanout 8-thread contention over 2 slots: zero byte clobbers!
        (let* ((corrupt (make-atomic-fxbox 0))
               (workers
                (let mk ((tid 1) (acc '()))
                  (if (fx> tid 8)
                    acc
                    (mk (fx+ tid 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let lp ((it 0))
                                (when (fx< it 60)
                                  (let-values (((idx buf) (still-wire-ring-try-borrow-slot! ring)))
                                    (when (fx>= idx 0)
                                      (unwind-protect
                                        (let ((pat (fxand (fx+ (fx* tid 17) it) #xFF)))
                                          (let wlp ((k 0))
                                            (when (fx< k 64)
                                              (u8vector-set! buf k pat)
                                              (wlp (fx+ k 1))))
                                          (thread-yield!)
                                          (let rlp ((k 0))
                                            (when (fx< k 64)
                                              (unless (fx= (u8vector-ref buf k) pat)
                                                (atomic-fxbox-fetch-add! corrupt 1 (memory-order relaxed)))
                                              (rlp (fx+ k 1)))))
                                        (still-wire-ring-release-slot! ring idx))))
                                  (lp (fx+ it 1))))))
                          acc))))))
          (for-each thread-join! workers)
          (check (atomic-fxbox-ref corrupt (memory-order acquire)) => 0)
          (check (still-wire-ring-active-borrows ring) => 0)
          (check (fx> (still-wire-ring-saturation-fallbacks ring) 0) => #t))))

    (test-case "RT-31a/b: Epistemic backbone serializes quadruple-epoch ops against supersession and rejects post-close grafts"
      (let* ((bb (epistemic-backbone-create))
             (t-sup (spawn
                      (lambda ()
                        (let lp ((i 0))
                          (when (fx< i 25)
                            (epistemic-backbone-on-supersession! bb)
                            (thread-yield!)
                            (lp (fx+ i 1)))))))
             (t-ops (spawn
                      (lambda ()
                        (let lp ((i 0))
                          (when (fx< i 25)
                            (let-values (((gep rep ggep dep) (epistemic-backbone-epochs bb)))
                              (epistemic-backbone-compose-affine-and-bridge!
                                bb 0 1 2 100 4 gep rep ggep dep (epistemic-backbone-repair-epoch bb)))
                            (thread-yield!)
                            (lp (fx+ i 1))))))))
        (thread-join! t-sup)
        (thread-join! t-ops)
        (check (epistemic-backbone-all-engines-safe? bb) => #t)
        (check (epistemic-backbone-close! bb) => #t)
        (check (epistemic-backbone-closed? bb) => #t)
        (let ((rcpt-g (epistemic-backbone-admit-peer-graft! bb (make-u8vector 284 0) (make-u8vector 32 7) 1 1 1 65536))
              (rcpt-s (epistemic-backbone-certify-sink-tail! bb 256 4 24 4 4096)))
          (check (efg-graft-receipt-admitted? rcpt-g) => #f)
          (check (efg-graft-receipt-reason rcpt-g) => 'reject-closed)
          (check (efg-sink-tail-receipt-admitted? rcpt-s) => #f)
          (check (efg-sink-tail-receipt-reason rcpt-s) => 'reject-closed))
        (let-values (((ok? ver _mc _dc _av)
                      (epistemic-backbone-compose-affine-and-bridge! bb 0 1 2 100 4 1 1 1 1 0)))
          (check ok? => #f)
          (check ver => 'reject-closed))))

    (test-case "RT-32a/b/c: DecisionHead finite max_tokens clamp, atomic runtime box, and floor-governor fail-closed binding"
      (check (decision-head-sanitize-max-tokens +inf.0 48) => 48)
      (check (decision-head-sanitize-max-tokens +nan.0 48) => 48)
      (check (decision-head-sanitize-max-tokens -inf.0 48) => 48)
      (check (decision-head-sanitize-max-tokens -10 48) => 48)
      (check (decision-head-sanitize-max-tokens 0 48) => 48)
      (check (decision-head-sanitize-max-tokens 99999999 48) => 4096)
      (check (decision-head-sanitize-max-tokens 128.9 48) => 128)
      ;; Atomic singleton runtime & floor-governor binding round-trip
      (let ((prev-rt (default-live-decision-head-runtime))
            (prev-fg (decision-head-runtime-floor-governor-binding)))
        (unwind-protect
          (let* ((fg (make-memory-floor-governor 16384 SingleMachineFiveGigFloorPolicy. live-avail-mib: 12000))
                 (spec (make-floor-model-spec 'aux-decision 'aux-decision 1024 512 256 2400)))
            (set-default-live-decision-head-runtime! 'rt-sentinel)
            (check (default-live-decision-head-runtime) => 'rt-sentinel)
            (check (floor-admission-verdict-admitted? (floor-governor-admit-model! fg spec)) => #t)
            (decision-head-runtime-attach-floor-governor! fg 'aux-decision)
            (check (pair? (decision-head-runtime-floor-governor-binding)) => #t)
            (check (floor-governor-acquire-wave-borrow! fg 'model 'aux-decision) => #t)
            (check (floor-governor-release-wave-borrow! fg 'model 'aux-decision) => #t)
            (floor-governor-close! fg))
          (set-default-live-decision-head-runtime! prev-rt)
          (decision-head-runtime-attach-floor-governor! (and (pair? prev-fg) (car prev-fg))))))

    (test-case "RT-33: Single-authority MoE strata engine attributes fence skips accurately and freezes reclaim after close"
      (let ((tbl (create-moe-strata-table 2 4 4096 16384 16384)))
        (let ((rcpt (moe-strata-pin-lookahead-receipt! tbl 0 (vector 0 1))))
          (check (vector-length rcpt) => 2)
          (moe-strata-unpin-receipt! tbl 0 rcpt))
        ;; GPU fence=0 blocks reclaim while NO continuation is parked -> parked-skip MUST remain 0!
        (check (moe-strata-reclaim-unpinned! tbl #f 100 0) => 0)
        (let ((st0 (moe-strata-stats tbl)))
          (check (fx> (hash-get st0 "reclaim_skipped_fence") 0) => #t)
          (check (hash-get st0 "reclaim_skipped_parked_pin") => 0)
          (check (hash-get st0 "hot_count") => 2))
        ;; Close freezes both set-quiescent-epochs! and reclaim-unpinned!
        (check (moe-strata-close! tbl) => #t)
        (check (moe-strata-close! tbl) => #f)
        (moe-strata-set-quiescent-epochs! tbl 999 999)
        (check (moe-strata-reclaim-unpinned! tbl #f 999 999) => 0)
        (let ((st1 (moe-strata-stats tbl)))
          (check (hash-get st1 "closed") => #t)
          (check (hash-get st1 "hot_count") => 2)
          (check (hash-get st1 "cpu_safe_epoch") => -1))))))
