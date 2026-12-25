;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification Suite for:
;;;   1. `ActiveDynamicConfigCap.` (`std/contracts/active-dynamic-config-capability.ss`):
;;;      - Authentic `:clan/poo/mop` prototype membership & `engine-capabilities`
;;;      - Fail-closed rejection of malformed scalar handles (ZERO `Any`)
;;;      - Admission of struct records & POO objects, explicit `#f` unregistration
;;;      - `with-active-dynamic-config-capability` exact restoration on normal exit & exception
;;;      - Multi-threaded concurrent atomic acquire/release stress
;;;   2. `runtime/config/cli-bridge.ss`:
;;;      - `install-active-serve-dynamic-config!`, `active-serve-dynamic-config-runtime`,
;;;        and `with-active-serve-dynamic-config` (normal & throwing unwind safety)

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/active-dynamic-config-capability
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot)

(export zero-raw-box-and-atomic-mop-test)

(defstruct mock-config-runtime (id tag) final: #t)

(def zero-raw-box-and-atomic-mop-test
  (test-suite "ActiveDynamicConfigCap POO CLOS-MOP & Zero Raw Box Runtime Bridge"

    (test-case "1. ActiveDynamicConfigCap CLOS-MOP protocol, admissibility, and fail-closed rejection"
      (let ((prev (active-dynamic-config-capability)))
        (unwind-protect
          (begin
            (unregister-active-dynamic-config-capability!)
            (check (active-dynamic-config-handle) => #f)
            ;; Reject malformed scalars fail-closed
            (check-exception (make-active-dynamic-config-capability 'bad-int 42) true)
            (check-exception (make-active-dynamic-config-capability 'bad-str "nope") true)
            (check-exception (make-active-dynamic-config-capability 'bad-sym 'oops) true)
            (check-exception (register-active-dynamic-config-capability! 'not-a-cap) true)
            ;; Prior state untouched after failed registrations
            (check (active-dynamic-config-handle) => #f)
            ;; Admit struct record handle
            (let* ((rt-s (make-mock-config-runtime 1 'struct-rt))
                   (cap-s (make-active-dynamic-config-capability 'struct-provider rt-s)))
              (check (active-dynamic-config-capability? cap-s) => #t)
              (check (pair? (memq 'clos-mop-active-dynamic-config
                                  (engine-capabilities cap-s))) => #t)
              (register-active-dynamic-config-capability! cap-s)
              (check (eq? (active-dynamic-config-handle) rt-s) => #t)
              ;; Admit POO object handle & verify scoped unwind on normal exit and exception
              (let* ((rt-o (.o kind: 'poo-runtime id: 2))
                     (cap-o (make-active-dynamic-config-capability 'poo-provider rt-o)))
                (check (active-dynamic-config-capability? cap-o) => #t)
                (check (with-active-dynamic-config-capability
                         cap-o
                         (lambda ()
                           (and (eq? (active-dynamic-config-handle) rt-o)
                                (.@ (active-dynamic-config-handle) id))))
                       => 2)
                (check (eq? (active-dynamic-config-handle) rt-s) => #t)
                (check-exception
                  (with-active-dynamic-config-capability
                    cap-o
                    (lambda ()
                      (error "forced-boom")))
                  true)
                ;; Exact prior handle restored on exception
                (check (eq? (active-dynamic-config-handle) rt-s) => #t)))
            (unregister-active-dynamic-config-capability!)
            (check (active-dynamic-config-handle) => #f))
          (if prev
            (register-active-dynamic-config-capability! prev)
            (unregister-active-dynamic-config-capability!)))))

    (test-case "2. cli-bridge atomic install, unregister, and unwind-safe scoped override"
      (let ((prev (active-serve-dynamic-config-runtime))
            (rt1  (make-dynamic-config-runtime DefaultConfigInterface.))
            (rt2  (make-dynamic-config-runtime DefaultConfigInterface.)))
        (unwind-protect
          (begin
            (install-active-serve-dynamic-config! #f)
            (check (active-serve-dynamic-config-runtime) => #f)
            (install-active-serve-dynamic-config! rt1)
            (check (eq? (active-serve-dynamic-config-runtime) rt1) => #t)
            ;; Scoped override returns body value and restores rt1
            (check (with-active-serve-dynamic-config
                     rt2
                     (lambda () (eq? (active-serve-dynamic-config-runtime) rt2)))
                   => #t)
            (check (eq? (active-serve-dynamic-config-runtime) rt1) => #t)
            ;; Scoped override restores rt1 even when body raises
            (check-exception
              (with-active-serve-dynamic-config
                rt2
                (lambda ()
                  (unless (eq? (active-serve-dynamic-config-runtime) rt2)
                    (error "override-missing"))
                  (error "simulated-config-failure")))
              true)
            (check (eq? (active-serve-dynamic-config-runtime) rt1) => #t)
            ;; Explicit #f teardown clears both capability and hot caches
            (install-active-serve-dynamic-config! #f)
            (check (active-serve-dynamic-config-runtime) => #f))
          (install-active-serve-dynamic-config! prev))))

    (test-case "3. Concurrent multi-thread acquire/release publication stress"
      (let* ((prev (active-dynamic-config-capability))
             (h1   (make-mock-config-runtime 10 'alpha))
             (h2   (make-mock-config-runtime 20 'beta))
             (c1   (make-active-dynamic-config-capability 'c1 h1))
             (c2   (make-active-dynamic-config-capability 'c2 h2))
             (errs (make-atomic-fxbox 0)))
        (unwind-protect
          (begin
            (register-active-dynamic-config-capability! c1)
            (let ((workers
                    (map (lambda (wid)
                           (spawn
                             (lambda ()
                               (let lp ((i 0))
                                 (when (fx< i 200)
                                   (register-active-dynamic-config-capability!
                                     (if (fx= (fxand (fx+ wid i) 1) 0) c1 c2))
                                   (let ((obs (active-dynamic-config-handle)))
                                     (unless (or (eq? obs h1) (eq? obs h2))
                                       (atomic-fxbox-fetch-add! errs 1 (memory-order release))))
                                   (lp (fx+ i 1)))))))
                         '(0 1 2 3))))
              (for-each thread-join! workers)
              (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)))
          (if prev
            (register-active-dynamic-config-capability! prev)
            (unregister-active-dynamic-config-capability!)))))))
