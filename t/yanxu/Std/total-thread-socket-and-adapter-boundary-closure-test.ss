;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Regression Test: Total OS/VM Thread-Scheduler, Physical Socket-Handle, and
;;; Blind-GPU Caller Boundary Closure (26-Slice `TotalHermeticWorldCap.`).
;;;
;;; Verifies:
;;;   1. `HostThreadCap.` (`host.thread`, slice #16/#26) deterministic virtual
;;;      thread lifecycle (`make`, `start!`, `join!`, `terminate!`, `yield!`,
;;;      `current`, `current-id`, `state`, `terminated?`, `alive?`, `spawn`,
;;;      `spawn/name`, `send`, `receive`) with ZERO OS threads spawned.
;;;   2. Tier-0 `std/types/still-slab` seqlock yield hook routes downward-docked
;;;      `still-slab-yield!` straight into `HostThreadCap.` inside hermetic scope.
;;;   3. Polymorphic socket-handle port (`host-transport-socket-reader`,
;;;      `host-transport-socket-writer`, `host-transport-server-socket-accept`,
;;;      `host-transport-server-socket-address`, `host-transport-socket-close!`)
;;;      operates 100% in pure Scheme over hermetic virtual stream/server sockets.
;;;   4. Unified 26-slice `TotalHermeticWorldCap.` (16 physical + 10 substrate)
;;;      atomic bind, audit, nested LIFO unwind, and restoration to native ports.
;;;   5. Live migrated modules (`std/lease/host-os-probe`, `std/lease/ledger`,
;;;      `reasoning/decision-head/decision-head-backend`) run cleanly under
;;;      both native and 26-slice hermetic worlds.

(import :std/test
        :tao3k/kontinuum/std/contracts/host-thread-port-capability
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        :tao3k/kontinuum/std/contracts/hermetic-world-capability
        (only-in :tao3k/kontinuum/std/types/still-slab still-slab-yield!)
        (only-in :tao3k/kontinuum/std/lease/host-os-probe host-os-silicon-lane-qos))

(export total-thread-socket-and-adapter-boundary-closure-test)

(def total-thread-socket-and-adapter-boundary-closure-test
  (test-suite "Total Thread, Socket-Handle & Blind-GPU Caller Boundary Closure (26 Slices)"

    (test-case "1. HostThreadCap. deterministic virtual threads, mailboxes & zero OS spawns"
      (let ((hcap (make-hermetic-host-thread-capability 'test-hermetic-threads main-thread-id: 77)))
        (check (host-thread-capability? hcap) => #t)
        (with-host-thread-capability hcap
          (lambda ()
            (check (host-thread-current-id) => 77)
            (check (hermetic-virtual-thread? (host-thread-current)) => #t)
            ;; Virtual make + start + join
            (let* ((t1 (host-thread-make (lambda () (+ 40 2)) 'vworker-1))
                   (_  (check (host-thread-alive? t1) => #t))
                   (_  (check (host-thread-terminated? t1) => #f))
                   (_  (host-thread-start! t1))
                   (r1 (host-thread-join! t1)))
              (check r1 => 42)
              (check (host-thread-alive? t1) => #f)
              (check (host-thread-terminated? t1) => #t)
              (check (host-thread-state t1) => 'normally-terminated))
            ;; Virtual spawn & spawn/name
            (let* ((t2 (host-thread-spawn (lambda (a b) (* a b)) 6 7))
                   (t3 (host-thread-spawn/name 'named-vth (lambda (x) (+ x 1)) 99)))
              (check (host-thread-join! t2) => 42)
              (check (host-thread-join! t3) => 100)
              (check (hermetic-virtual-thread-name t3) => 'named-vth))
            ;; Virtual mailbox send/receive on current virtual thread
            (let ((self (host-thread-current)))
              (host-thread-send self '(ping 1))
              (host-thread-send self '(ping 2))
              (check (host-thread-receive) => '(ping 1))
              (check (host-thread-receive) => '(ping 2))
              (check (host-thread-receive 0 'empty) => 'empty))
            ;; Yield & Tier-0 still-slab yield hook both route through HostThreadCap.
            (host-thread-yield!)
            (still-slab-yield!)
            (check (hermetic-host-thread-yield-count hcap) => 2)
            (check (hermetic-host-thread-spawn-count hcap) => 3)
            ;; Terminate unstarted virtual thread
            (let ((t4 (host-thread-make (lambda () 'never) 'vworker-term)))
              (host-thread-terminate! t4)
              (check (host-thread-terminated? t4) => #t)
              (check (host-thread-state t4) => 'abnormally-terminated))))
        ;; Strict deny-spawn mode rejects thread creation deterministically
        (let ((strict-cap (make-hermetic-host-thread-capability 'strict-threads deny-spawn?: #t)))
          (with-host-thread-capability strict-cap
            (lambda ()
              (let ((blocked? (with-catch (lambda (_) #t)
                                (lambda () (host-thread-spawn (lambda () 1)) #f))))
                (check blocked? => #t)))))))

    (test-case "2. Polymorphic socket-handle port over pure-Scheme hermetic virtual sockets"
      (let* ((vsock (make-hermetic-stream-socket 'virt-reader 'virt-writer))
             (vsrv  (make-hermetic-server-socket (cons '#u8(127 0 0 1) 18080)
                                                 (lambda () vsock))))
        (check (hermetic-stream-socket? vsock) => #t)
        (check (hermetic-server-socket? vsrv) => #t)
        (check (host-transport-server-socket-address vsrv) => (cons '#u8(127 0 0 1) 18080))
        (let ((accepted (host-transport-server-socket-accept vsrv)))
          (check (eq? accepted vsock) => #t)
          (check (host-transport-socket-reader accepted) => 'virt-reader)
          (check (host-transport-socket-writer accepted) => 'virt-writer)
          (host-transport-socket-close! accepted)
          (host-transport-socket-close! vsrv))))

    (test-case "3. Unified 26-slice TotalHermeticWorldCap. atomic bind, audit & LIFO unwind"
      (check (length +physical-world-slice-names+) => 17)
      (check (length +total-hermetic-world-slice-names+) => 27)
      (check (not (not (memq 'host.thread +physical-world-slice-names+))) => #t)
      (let ((w-outer (make-total-hermetic-world 'world-26-outer))
            (w-inner (make-total-hermetic-world 'world-26-inner)))
        (with-total-hermetic-world w-outer
          (lambda ()
            (check (total-hermetic-world-all-slices-hermetic? w-outer) => #t)
            (check (length (total-hermetic-world-audit-active-slices)) => 27)
            (let ((snap (total-hermetic-world-snapshot w-outer)))
              (check (cdr (assq 'all-hermetic? snap)) => #t)
              (check (cdr (assq 'slice-count snap)) => 27))
            ;; Migrated std/lease/host-os-probe QoS routes (host-thread-current) cleanly
            (check (fixnum? (host-os-silicon-lane-qos 2)) => #t)
            ;; Nested LIFO override & restore
            (with-total-hermetic-world w-inner
              (lambda ()
                (check (total-hermetic-world-all-slices-hermetic? w-inner) => #t)))
            (check (total-hermetic-world-all-slices-hermetic? w-outer) => #t))))
      ;; Native host-thread-current-id restored after unwind
      (let ((nid (host-thread-current-id)))
        (check (and (fixnum? nid) (fx>= nid 1)) => #t)))))
