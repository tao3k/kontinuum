;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Verification suite for:
;;;   1. Complete direct + transitive closure of `reasoning/` below `models/mtl-graph`
;;;      and `runtime/` via `DecisionHeadModelSessionCap.` (`std/contracts/decision-head-session-capability.ss`),
;;;   2. Atomic coherent `:clan/poo/mop` elevation of `GpuProgStagingCap.` replacing
;;;      unsynchronized two-global `set!` hooks in `graph-amx-algebra.ss`,
;;;   3. Deduplicated CAS + actor-scoped `:clan/poo/mop` elevation of `DispatchCacheFlushCap.`
;;;      replacing raw `+dispatch-cache-flush-hooks-box+` in `profiles/platforms/funcs.ss`,
;;;   4. Declarative Yuanxu `build.ss` `SPEC` integrity across `profiles/*` and `std/*`.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/decision-head-session-capability
        :tao3k/kontinuum/std/contracts/gpu-prog-staging-capability
        :tao3k/kontinuum/std/contracts/dispatch-cache-flush-capability
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
        (only-in :tao3k/kontinuum/profiles/platforms/funcs
                 register-dispatch-cache-flush-hook!
                 invoke-dispatch-cache-flush-hooks!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/decision-head/decision-head)

(export transitive-closure-and-kernel-di-mop-test)

(def (%raises? thunk)
  (with-catch (lambda (_) #t) (lambda () (thunk) #f)))

(def (%make-mock-dh-session-cap id tag-box)
  (make-decision-head-model-session-capability
    id
    (lambda (_tok txt) (list (string-length txt)))
    (lambda (_sess wire _think?) (list (string-length wire)))
    (lambda (_sess _wire _think?) 7)
    (lambda (_sess pfx _wire _think?) (values (+ (length pfx) 3) (length pfx)))
    (lambda (_sess toks) (values #f (length toks) 4))
    (lambda (_sess _buf _row) 0)
    (lambda (_sess _row _dst _off) 0)
    (lambda (_sess) (unbox tag-box))
    (lambda (_sess) 'mock-pool)
    (lambda (_sess) (void))))

(def transitive-closure-and-kernel-di-mop-test
  (test-suite "transitive-closure-and-kernel-di-mop"

    (test-case "DecisionHeadModelSessionCap: CLOS-MOP docking, contract rejection, fail-closed & scoped unwind"
      (let ((orig (active-decision-head-model-session-capability)))
        (unwind-protect
          (begin
            ;; 1. Verify models/mtl-graph/dsl docked downward at module load time
            (check (decision-head-model-session-capability? orig) => #t)
            (check (.@ orig provider-id) => 'mtl-graph-model-session)
            (let ((caps (engine-capabilities orig)))
              (check (not (not (memq 'clos-mop-decision-head-model-session caps))) => #t)
              (check (not (not (memq 'fail-closed-unregistered-guard caps))) => #t))

            ;; 2. Fail-closed contract enforcement on malformed non-procedure slot
            (check (%raises?
                     (lambda ()
                       (make-decision-head-model-session-capability
                         'bad-session-cap
                         'not-a-proc values values values values values values values values values)))
                   => #t)
            (check (%raises?
                     (lambda ()
                       (register-decision-head-model-session-capability! 'not-a-cap)))
                   => #t)

            ;; 3. Fail-closed rejection when unregistered
            (unregister-decision-head-model-session-capability!)
            (check (active-decision-head-model-session-capability) => #f)
            (check (%raises? (lambda () (dh-session-hidden-size 'dummy))) => #t)
            (check (%raises? (lambda () (dh-session-reset! 'dummy))) => #t)
            (check (%raises? (lambda () (dh-session-tok-encode-list 'tok "hi"))) => #t)

            ;; 4. Valid registration + scoped override + unwind-protect restoration on error
            (let* ((g-dim (box 128))
                   (s-dim (box 256))
                   (g-cap (%make-mock-dh-session-cap 'global-dh-sess g-dim))
                   (s-cap (%make-mock-dh-session-cap 'scoped-dh-sess s-dim)))
              (register-decision-head-model-session-capability! g-cap)
              (check (dh-session-hidden-size 'sess) => 128)
              (check (dh-session-gdn-pool 'sess) => 'mock-pool)
              (check (with-decision-head-model-session-capability
                       s-cap
                       (lambda () (dh-session-hidden-size 'sess)))
                     => 256)
              (check (dh-session-hidden-size 'sess) => 128)
              (check (%raises?
                       (lambda ()
                         (with-decision-head-model-session-capability
                           s-cap
                           (lambda ()
                             (check (dh-session-hidden-size 'sess) => 256)
                             (error "forced-scoped-failure")))))
                     => #t)
              (check (dh-session-hidden-size 'sess) => 128)))
          (if orig
            (register-decision-head-model-session-capability! orig)
            (unregister-decision-head-model-session-capability!)))))

    (test-case "GpuProgStagingCap: atomic single-slice coherence (zero torn writes) & contract enforcement"
      (let ((orig (active-gpu-prog-staging-capability)))
        (unwind-protect
          (begin
            ;; 1. Verify runtime/wavefront/device-program docked downward into Std.Contracts
            (check (gpu-prog-staging-capability? orig) => #t)
            (check (.@ orig provider-id) => 'runtime-device-program-staging)
            (let ((caps (engine-capabilities orig)))
              (check (not (not (memq 'clos-mop-gpu-prog-staging caps))) => #t)
              (check (not (not (memq 'atomic-single-slice-publication caps))) => #t))

            ;; 2. Malformed providers rejected fail-closed
            (check (%raises? (lambda () (make-gpu-prog-staging-capability 'bad 'not-proc values))) => #t)
            (check (%raises? (lambda () (make-gpu-prog-staging-capability 'bad values 'not-proc))) => #t)
            (check (%raises? (lambda () (register-gpu-prog-staging-hooks! 'bad values))) => #t)

            ;; 3. Fail-closed when unregistered
            (unregister-gpu-prog-staging-capability!)
            (check (%raises? (lambda () (%invoke-gpu-prog-load-library! 'g 0 "src"))) => #t)
            (check (%raises? (lambda () (%invoke-gpu-prog-register-amx-pso! 'g 0 2 "src" "fn"))) => #t)

            ;; 4. Backward-compatible adapter publishes authentic GpuProgStagingCap & scoped override works
            (register-gpu-prog-staging-hooks!
              (lambda (_g _s _src) 'lib-ep-1)
              (lambda (_g _s _tt _src _fn) 'amx-ep-1))
            (check (%invoke-gpu-prog-load-library! 'g 0 "src") => 'lib-ep-1)
            (check (%invoke-gpu-prog-register-amx-pso! 'g 0 2 "src" "fn") => 'amx-ep-1)
            (let ((scoped (make-gpu-prog-staging-capability
                            'scoped-staging
                            (lambda (_g _s _src) 'scoped-lib)
                            (lambda (_g _s _tt _src _fn) 'scoped-amx))))
              (check (with-gpu-prog-staging-capability
                       scoped
                       (lambda ()
                         (cons (%invoke-gpu-prog-load-library! 'g 0 "s")
                               (%invoke-gpu-prog-register-amx-pso! 'g 0 2 "s" "f"))))
                     => '(scoped-lib . scoped-amx))
              (check (%invoke-gpu-prog-load-library! 'g 0 "src") => 'lib-ep-1))

            ;; 5. Concurrent single-slice publication: reader observing active cap NEVER sees torn epoch
            (register-gpu-prog-staging-capability!
              (make-gpu-prog-staging-capability
                'concurrent-epoch-0
                (lambda (_g _s _src) 0)
                (lambda (_g _s _tt _src _fn) 0)))
            (let* ((done-box (make-atomic-box #f))
                   (torn-box (make-atomic-box 0))
                   (reader
                    (spawn
                      (lambda ()
                        (let lp ((iters 0))
                          (when (and (not (atomic-box-ref done-box (memory-order acquire)))
                                     (< iters 2000))
                            (let ((cap (active-gpu-prog-staging-capability)))
                              (when cap
                                (let ((a ((.@ cap load-library!) 'g 0 "s"))
                                      (b ((.@ cap register-amx-pso!) 'g 0 2 "s" "f")))
                                  (unless (eqv? a b)
                                    (atomic-box-set! torn-box 1 (memory-order release))))))
                            (lp (+ iters 1))))))))
              (let lp ((ep 1))
                (when (<= ep 200)
                  (register-gpu-prog-staging-capability!
                    (make-gpu-prog-staging-capability
                      'concurrent-epoch
                      (lambda (_g _s _src) ep)
                      (lambda (_g _s _tt _src _fn) ep)))
                  (lp (+ ep 1))))
              (atomic-box-set! done-box #t (memory-order release))
              (thread-join! reader)
              (check (atomic-box-ref torn-box (memory-order acquire)) => 0)))
          (if orig
            (register-gpu-prog-staging-capability! orig)
            (unregister-gpu-prog-staging-capability!)))))

    (test-case "DispatchCacheFlushCap: deduplicated CAS hook set, scoped actor isolation & concurrent safety"
      (let* ((base-count (dispatch-cache-flush-hook-count))
             (fire-a (make-atomic-box 0))
             (fire-b (make-atomic-box 0))
             (hook-a (lambda ()
                       (atomic-box-set! fire-a (+ 1 (atomic-box-ref fire-a (memory-order acquire)))
                                        (memory-order release))))
             (hook-b (lambda ()
                       (atomic-box-set! fire-b (+ 1 (atomic-box-ref fire-b (memory-order acquire)))
                                        (memory-order release)))))
        (unwind-protect
          (begin
            ;; 1. Default capability & CLOS metadata
            (let ((def-cap (active-dispatch-cache-flush-capability)))
              (check (dispatch-cache-flush-capability? def-cap) => #t)
              (let ((caps (engine-capabilities def-cap)))
                (check (not (not (memq 'clos-mop-dispatch-cache-flush caps))) => #t)
                (check (not (not (memq 'deduplicated-cas-hook-registry caps))) => #t)))

            ;; 2. Fail-closed contract enforcement
            (check (%raises? (lambda () (make-dispatch-cache-flush-capability 'bad 'not-proc))) => #t)
            (check (%raises? (lambda () (register-dispatch-cache-flush-capability! 'not-cap))) => #t)

            ;; 3. Idempotent deduplicated CAS hook registration via profiles/platforms/funcs adapter
            (register-dispatch-cache-flush-hook! hook-a)
            (register-dispatch-cache-flush-hook! hook-a)
            (check (dispatch-cache-flush-hook-count) => (+ base-count 1))
            (register-dispatch-cache-flush-hook! hook-b)
            (check (dispatch-cache-flush-hook-count) => (+ base-count 2))

            ;; 4. Global invoke fires each registered hook exactly once
            (invoke-dispatch-cache-flush-hooks!)
            (check (atomic-box-ref fire-a (memory-order acquire)) => 1)
            (check (atomic-box-ref fire-b (memory-order acquire)) => 1)

            ;; 5. Scoped override isolates flushes without invoking global hooks and unwinds cleanly
            (let* ((scoped-fires (box 0))
                   (scoped-cap (make-dispatch-cache-flush-capability
                                 'scoped-test-flush
                                 (lambda () (set-box! scoped-fires (+ 1 (unbox scoped-fires)))))))
              (with-dispatch-cache-flush-capability
                scoped-cap
                (lambda ()
                  (invoke-dispatch-cache-flush-hooks!)
                  (invoke-dispatch-cache-flush-hooks!)))
              (check (unbox scoped-fires) => 2)
              (check (atomic-box-ref fire-a (memory-order acquire)) => 1)
              (check (atomic-box-ref fire-b (memory-order acquire)) => 1)
              (check (%raises?
                       (lambda ()
                         (with-dispatch-cache-flush-capability
                           scoped-cap
                           (lambda ()
                             (invoke-dispatch-cache-flush-hooks!)
                             (error "forced-flush-error")))))
                     => #t)
              ;; After exception unwind, global hooks resume cleanly
              (invoke-dispatch-cache-flush-hooks!)
              (check (atomic-box-ref fire-a (memory-order acquire)) => 2)
              (check (atomic-box-ref fire-b (memory-order acquire)) => 2)))
          (begin
            (unregister-dispatch-cache-flush-hook-cap! hook-a)
            (unregister-dispatch-cache-flush-hook-cap! hook-b)
            (check (dispatch-cache-flush-hook-count) => base-count)))))

    (test-case "Declarative Yuanxu build.ss SPEC files present across profiles/* and std/*"
      (for-each
        (lambda (rel)
          (check (file-exists? rel) => #t))
        '("profiles/config/build.ss"
          "profiles/inference/build.ss"
          "profiles/platforms/build.ss"
          "std/cache/build.ss"
          "std/codec/build.ss"
          "std/contracts/build.ss"
          "std/lease/build.ss"
          "std/ops/build.ss"
          "std/pipelines/build.ss"
          "std/protocols/build.ss"
          "std/telemetry/build.ss"
          "std/testing/build.ss"
          "std/types/build.ss")))))
