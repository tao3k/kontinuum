;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu qualification & adversarial test suite for:
;;;   1. Full 5-subsystem `reasoning/` closure below `runtime/` (`REASONING_IMPORTS_RUNTIME=0`):
;;;      `DecisionHeadGdnPoolCap.` + `DecisionHeadDeviceProgramCap.` CLOS-MOP contract
;;;      validation, unregistered fail-closed `#f` predicate (portable CPU mount),
;;;      imperative fail-closed rejection, and `unwind-protect` scoped override safety.
;;;   2. `AscentEffectDispatcherCap.` MOP elevation (`think-deduction.ss`):
;;;      contract rejection, custom handler dispatch, scoped override, and
;;;      deterministic passthrough revert on `#f` unregister.
;;;   3. `ProcessMajfltProbeCap.` MOP elevation (`platform-profile.ss`):
;;;      wait-free cross-actor visibility across spawned Gambit threads (zero
;;;      thread-local `make-parameter` drift), zero default, and isolated scoped overrides.

(import :std/test
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/decision-head-device-capability
        :tao3k/kontinuum/std/contracts/ascent-effect-capability
        :tao3k/kontinuum/std/contracts/platform-probe-capability
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        :tao3k/kontinuum/reasoning/decision-head/decision-head-backend)

(export decision-head-closure-and-di-mop-test)

(def (%raises? thunk)
  (with-catch (lambda (_) #t) (lambda () (thunk) #f)))

(def (%make-mock-gdn-cap id release-log)
  (make-decision-head-gdn-pool-capability
    id
    (lambda (pool sid) (set-box! release-log (cons (cons pool sid) (unbox release-log))))
    (lambda (_pool _sid) '((allocated? . #t) (epoch . 7)))
    (lambda (_pool) 8)
    (lambda (_pool _sid _floor) (values 0 0 7 1))
    (lambda (_pool) (void))
    (lambda (_pool _parent _tok _pos) 2)))

(def (%make-mock-dev-cap id tag-box)
  (make-decision-head-device-program-capability
    id
    (lambda (x) (eq? x 'mock-gpu-prog))
    (lambda (_prog _src _name) (set-box! tag-box 'compiled) 1)
    (lambda (_prog _nb _sk) 10)
    (lambda (_prog _buf _off _fv _cnt) (void))
    (lambda (_prog _tape _nd _flags) 42)
    (lambda (_prog _tk) (void))
    (lambda (_prog _buf _off _out _cnt) (void))))

(def decision-head-closure-and-di-mop-test
  (test-suite "Full Reasoning Closure (REASONING_IMPORTS_RUNTIME=0) & Authentic POO CLOS-MOP DI"

    (test-case "DecisionHeadGdnPoolCap. & DecisionHeadDeviceProgramCap. fail-closed unregistered & contract-gated"
      (let ((prev-gdn (active-decision-head-gdn-pool-capability))
            (prev-dev (active-decision-head-device-program-capability)))
        (unwind-protect
          (begin
            (unregister-decision-head-gdn-pool-capability!)
            (unregister-decision-head-device-program-capability!)
            ;; Unregistered predicate is strictly fail-closed `#f` (never crashes CPU mounts)
            (check (dh-gpu-program? 'mock-gpu-prog) => #f)
            (check (dh-gpu-program? #f) => #f)
            ;; Unregistered imperative calls fail closed explicitly
            (check (%raises? (lambda () (dh-gdn-pool-soft-slot-limit 'pool))) => #t)
            (check (%raises? (lambda () (dh-gpu-prog-submit-tape! 'p (make-u8vector 256 0) 1 0))) => #t)
            ;; Malformed registrations rejected by CLOS `contract-and`
            (check (%raises? (lambda ()
                               (make-decision-head-gdn-pool-capability 'bad 'not-proc void void void void void)))
                   => #t)
            (check (%raises? (lambda ()
                               (make-decision-head-device-program-capability 'bad 'not-proc void void void void void void)))
                   => #t)
            (check (%raises? (lambda () (register-decision-head-gdn-pool-capability! 'not-a-cap))) => #t)
            (check (%raises? (lambda () (register-decision-head-device-program-capability! 'not-a-cap))) => #t)
            ;; Valid MOP capabilities advertise CLOS capabilities and dispatch cleanly
            (let* ((rlog (box '()))
                   (tbox (box #f))
                   (gcap (%make-mock-gdn-cap 'test-gdn rlog))
                   (dcap (%make-mock-dev-cap 'test-dev tbox)))
              (check (memq 'clos-mop-decision-head-gdn-pool (engine-capabilities gcap)) ? pair?)
              (check (memq 'clos-mop-decision-head-device-program (engine-capabilities dcap)) ? pair?)
              (register-decision-head-gdn-pool-capability! gcap)
              (register-decision-head-device-program-capability! dcap)
              (check (dh-gpu-program? 'mock-gpu-prog) => #t)
              (check (dh-gpu-program? 'other) => #f)
              (check (dh-gdn-pool-soft-slot-limit 'p0) => 8)
              (dh-gdn-pool-release-slot! 'p0 3)
              (check (unbox rlog) => '((p0 . 3)))
              (check (dh-gpu-prog-compile-pso! 'mock-gpu-prog "" "k") => 1)
              (check (unbox tbox) => 'compiled)
              ;; Scoped override takes precedence and restores even on exception
              (let ((dcap2 (%make-mock-dev-cap 'scoped-dev (box #f))))
                (check (%raises?
                         (lambda ()
                           (with-decision-head-device-program-capability dcap2
                             (lambda ()
                               (check (dh-gpu-program? 'mock-gpu-prog) => #t)
                               (error "boom-unwind")))))
                       => #t)
                (check (eq? (active-decision-head-device-program-capability) dcap) => #t))))
          (begin
            (if prev-gdn
              (register-decision-head-gdn-pool-capability! prev-gdn)
              (unregister-decision-head-gdn-pool-capability!))
            (if prev-dev
              (register-decision-head-device-program-capability! prev-dev)
              (unregister-decision-head-device-program-capability!))))))

    (test-case "AscentEffectDispatcherCap. enforces contract, supports scoped override, and reverts to passthrough on #f"
      (let ((prev (active-ascent-effect-dispatcher-capability)))
        (unwind-protect
          (begin
            (set-ascent-think-effect-dispatcher! #f)
            (check (ascent-think-dispatch-effect! 'probe 'p (lambda () 'default-val)) => 'default-val)
            (check (%raises? (lambda () (set-ascent-think-effect-dispatcher! 12345))) => #t)
            (check (%raises? (lambda () (make-ascent-effect-dispatcher-capability 'bad 'not-proc))) => #t)
            (set-ascent-think-effect-dispatcher! (lambda (tag payload _d) (list 'handled tag payload)))
            (check (memq 'clos-mop-ascent-effect-dispatcher
                         (engine-capabilities (active-ascent-effect-dispatcher-capability)))
                   ? pair?)
            (check (ascent-think-dispatch-effect! 'subgoal 99 (lambda () 'fallback))
                   => '(handled subgoal 99))
            ;; Scoped override takes precedence and restores cleanly
            (let ((sc (make-ascent-effect-dispatcher-capability
                        'scoped-eff (lambda (tag _p _d) (cons 'scoped tag)))))
              (check (with-ascent-effect-dispatcher sc
                       (lambda () (ascent-think-dispatch-effect! 'subgoal 99 (lambda () 'fallback))))
                     => '(scoped . subgoal))
              (check (ascent-think-dispatch-effect! 'subgoal 99 (lambda () 'fallback))
                     => '(handled subgoal 99)))
            ;; Unregister `#f` reverts cleanly to `DefaultPassthroughAscentEffectDispatcher.`
            (set-ascent-think-effect-dispatcher! #f)
            (check (ascent-think-dispatch-effect! 'subgoal 99 (lambda () 'reverted)) => 'reverted))
          (if (eq? prev DefaultPassthroughAscentEffectDispatcher.)
            (unregister-ascent-effect-dispatcher-capability!)
            (register-ascent-effect-dispatcher-capability! prev)))))

    (test-case "ProcessMajfltProbeCap. gives wait-free cross-actor visibility and isolated scoped overrides"
      (let ((prev (active-process-majflt-probe-capability)))
        (unwind-protect
          (begin
            (unregister-process-majflt-probe-capability!)
            ;; Portable default returns 0 via both direct API and compat `((current-process-majflt-probe))`
            (check (sample-process-majflt) => 0)
            (check ((current-process-majflt-probe)) => 0)
            (check (%raises? (lambda () (register-process-majflt-probe! 'not-a-proc))) => #t)
            ;; Register on main thread; pre-spawned peer actor MUST observe immediately (no thread-local drift!)
            (let* ((peer (spawn (lambda ()
                                  (let ((go (thread-receive)))
                                    (thread-send go ((current-process-majflt-probe))))))))
              (register-process-majflt-probe! (lambda () 777))
              (check (memq 'cross-actor-wait-free-visibility
                           (engine-capabilities (active-process-majflt-probe-capability)))
                     ? pair?)
              (thread-send peer (current-thread))
              (check (thread-receive) => 777)
              (thread-join! peer))
            ;; Scoped override isolates the overriding actor without polluting a pre-spawned peer actor
            (let* ((sc (make-process-majflt-probe-capability 'scoped-probe (lambda () 999)))
                   (peer (spawn (lambda ()
                                  (let ((go (thread-receive)))
                                    (thread-send go (sample-process-majflt))))))
                   (res
                    (with-process-majflt-probe sc
                      (lambda ()
                        (thread-send peer (current-thread))
                        (let ((peer-v (thread-receive)))
                          (cons (sample-process-majflt) peer-v))))))
              (thread-join! peer)
              (check (car res) => 999)
              (check (cdr res) => 777)
              (check (sample-process-majflt) => 777)))
          (if (eq? prev DefaultZeroProcessMajfltProbe.)
            (unregister-process-majflt-probe-capability!)
            (register-process-majflt-probe-capability! prev)))))))
