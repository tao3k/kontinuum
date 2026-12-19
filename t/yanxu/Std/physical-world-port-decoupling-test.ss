;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic POO CLOS-MOP Physical-World Port Decoupling Test Suite
;;; (`t/yanxu/Std/contracts/physical-world-port-decoupling-test.ss`).
;;;
;;; Verifies all 4 orthogonal physical-world capability slices
;;; (`device.blind-gpu`, `host.env`, `host.process`, `host.telemetry`):
;;;   1. All 13 BlindGpuDeviceCap. primitives fail closed when unregistered.
;;;   2. Virtual GPU injection via `with-blind-gpu-device-capability` + strict
;;;      LIFO restoration on both normal exit and exception unwind.
;;;   3. Hermetic HostEnvCap., HostProcessCap. (capture/spawn/signal/resolve),
;;;      and HostOsTelemetryCap. execute with zero physical OS side effects.
;;;   4. Cross-slice orthogonality: overriding any slice never clobbers another.

(import :std/test
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability)

(export physical-world-port-decoupling-test)

(def (%make-virtual-gpu-cap (calls-box : :box))
  (let ((rec! (lambda (op) (set-box! calls-box (cons op (unbox calls-box))))))
    (make-blind-gpu-device-capability
      'virtual-pure-scheme-gpu
      (lambda () (rec! 'create) 'virt-dev-1)
      (lambda (_d) (rec! 'close) (void))
      (lambda (_d nb _k) (rec! 'alloc) (if (> nb 0) 7 -1))
      (lambda (_d _p _o _l) (rec! 'bind) 9)
      (lambda (_d _b _o _s _n) (rec! 'write) 0)
      (lambda (_d _b _o _dst _n) (rec! 'read) 0)
      (lambda (_sd _sb _so _dd _db _do _n) (rec! 'copy) 0)
      (lambda (_d _s _src _fm) (rec! 'load-lib) 0)
      (lambda (_d _s _fn _h0 _c0 _h1 _c1) (rec! 'resolve-pso) 3)
      (lambda (_d _t _nd) (rec! 'submit) 42)
      (lambda (_d _tk) (rec! 'poll) 1)
      (lambda (_d _tk) (rec! 'wait) 0)
      (lambda (_d) (rec! 'release) (void)))))

(def physical-world-port-decoupling-test
  (test-suite "physical-world-port-decoupling"
    (test-case "unregistered BlindGpuDeviceCap. fails closed on all 13 primitives"
      (let ((saved (active-blind-gpu-device-capability)))
        (unwind-protect
          (begin
            (unregister-blind-gpu-device-capability!)
            (check (blind-gpu-dev-create) => #f)
            (check (void? (blind-gpu-dev-close! #f)) => #t)
            (check (blind-gpu-dev-alloc-buf! #f 64 0) => -1)
            (check (blind-gpu-dev-bind-file-range! #f "x" 0 64) => -1)
            (check (blind-gpu-dev-write-buf! #f 0 0 (make-u8vector 4 0) 4) => -1)
            (check (blind-gpu-dev-read-buf! #f 0 0 (make-u8vector 4 0) 4) => -1)
            (check (blind-gpu-dev-copy-buf! #f 0 0 #f 0 0 4) => -1)
            (check (blind-gpu-dev-load-library! #f 0 "" 0) => -1)
            (check (blind-gpu-dev-resolve-pso! #f 0 "fn" 0 0 0 0) => -1)
            (check (blind-gpu-dev-submit-tape! #f (make-u8vector 256 0) 1) => -1)
            (check (blind-gpu-dev-poll-ticket #f 1) => -1)
            (check (blind-gpu-dev-wait-ticket! #f 1) => -1)
            (check (void? (blind-gpu-dev-release-tickets! #f)) => #t))
          (when saved (register-blind-gpu-device-capability! saved)))))

    (test-case "virtual BlindGpuDeviceCap. override restores LIFO on return and exception"
      (let ((saved (active-blind-gpu-device-capability))
            (calls (box '())))
        (unwind-protect
          (let ((vcap (%make-virtual-gpu-cap calls)))
            (unregister-blind-gpu-device-capability!)
            (check (blind-gpu-device-capability? vcap) => #t)
            (check (blind-gpu-device-capability-id vcap) => 'virtual-pure-scheme-gpu)
            (with-blind-gpu-device-capability vcap
              (lambda ()
                (let ((d (blind-gpu-dev-create)))
                  (check d => 'virt-dev-1)
                  (check (blind-gpu-dev-alloc-buf! d 128 0) => 7)
                  (check (blind-gpu-dev-resolve-pso! d 0 "k" 0 0 0 0) => 3)
                  (let ((tk (blind-gpu-dev-submit-tape! d (make-u8vector 256 0) 1)))
                    (check tk => 42)
                    (check (blind-gpu-dev-poll-ticket d tk) => 1)
                    (check (blind-gpu-dev-wait-ticket! d tk) => 0))
                  (blind-gpu-dev-release-tickets! d)
                  (blind-gpu-dev-close! d))))
            ;; Exact LIFO restoration back to unregistered
            (check (active-blind-gpu-device-capability) => #f)
            (check (blind-gpu-dev-alloc-buf! #f 128 0) => -1)
            (check (length (unbox calls)) => 8)
            ;; Exception unwind restoration
            (let ((caught? #f))
              (with-catch
                (lambda (_e) (set! caught? #t))
                (lambda ()
                  (with-blind-gpu-device-capability vcap
                    (lambda ()
                      (check (blind-gpu-dev-alloc-buf! 'd 16 0) => 7)
                      (error "intentional-unwind")))))
              (check caught? => #t)
              (check (active-blind-gpu-device-capability) => #f)))
          (when saved (register-blind-gpu-device-capability! saved)))))

    (test-case "hermetic HostEnvCap., HostProcessCap. and HostOsTelemetryCap. are orthogonal"
      (let* ((proc-log (box '()))
             (sig-log  (box '()))
             (env-cap  (make-hermetic-host-env-capability
                         'hermetic-test-env
                         '(("KONTINUUM_TEST_FLAG" . "pure-scheme")
                           ("PATH" . ""))))
             (proc-cap (make-host-process-capability
                         'hermetic-test-proc
                         (lambda (exe args stdin-str _err _to)
                           (set-box! proc-log (cons (list exe args stdin-str) (unbox proc-log)))
                           (values 0 "VERIFICATION SUCCESSFUL\n" #f))
                         (lambda (exe args _i _o _e)
                           (list 'mock-proc exe args))
                         (lambda (pid sig)
                           (set-box! sig-log (cons (cons pid sig) (unbox sig-log)))
                           #t)))
             (tel-cap  (make-host-os-telemetry-capability
                         'hermetic-test-telemetry
                         (lambda () 'virtual-silicon)
                         (lambda () 65536)
                         (lambda () 123456))))
        (check (host-env-capability? env-cap) => #t)
        (check (host-process-capability? proc-cap) => #t)
        (check (host-os-telemetry-capability? tel-cap) => #t)
        (with-host-env-capability env-cap
          (lambda ()
            (with-host-process-capability proc-cap
              (lambda ()
                (with-host-os-telemetry-capability tel-cap
                  (lambda ()
                    (check (host-env-get "KONTINUUM_TEST_FLAG" #f) => "pure-scheme")
                    (check (host-env-get "KONTINUUM_MISSING" "fallback") => "fallback")
                    (check (host-process-resolve-executable "nonexistent-binary-xyz") => #f)
                    (let-values (((rc out to?)
                                  (host-process-run-capture "cbmc" '("--z3" "x.c"))))
                      (check rc => 0)
                      (check out => "VERIFICATION SUCCESSFUL\n")
                      (check to? => #f))
                    (check (host-process-spawn "worker" '("--port" "0")) => '(mock-proc "worker" ("--port" "0")))
                    (check (host-process-signal-pid! 4242 9) => #t)
                    (check (host-os-port-kind) => 'virtual-silicon)
                    (check (host-os-port-page-size) => 65536)
                    (check (host-os-port-footprint-kb) => 123456)))))))
        (check (length (unbox proc-log)) => 1)
        (check (unbox sig-log) => '((4242 . 9)))
        ;; After scope exit, hermetic env is gone
        (check (host-env-get "KONTINUUM_TEST_FLAG" #f) => #f)))))
