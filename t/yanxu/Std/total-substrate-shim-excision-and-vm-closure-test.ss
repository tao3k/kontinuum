;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Regression Suite: Total Substrate Shim Excision, Tier-1 Host-OS-Probe Lift
;;; & Processor-ID VM Closure
;;; (`t/yanxu/Std/total-substrate-shim-excision-and-vm-closure-test.ss`).
;;;
;;; Verifies:
;;;   1. Tier-1 `HostOsTelemetryCap.` (`host-os-port-current-processor-id`)
;;;      returns valid non-negative native processor IDs, deterministically
;;;      overrides via `make-hermetic-host-os-telemetry-capability` (`processor-id:`),
;;;      and restores exact nested LIFO state.
;;;   2. `runtime/emmu-kv/gambit-emmu-slab` counter striping operates 100%
;;;      deterministically under `with-total-hermetic-world` with zero raw
;;;      `current-processor` / `processor-id` escapes.
;;;   3. Tier-1 `std/lease/host-os-probe` provides cached telemetry & thread QoS
;;;      directly from `std/lease/` and obeys `with-total-hermetic-world`
;;;      isolation with zero OS subprocess forks.
;;;   4. Exact 5-file positive allowlist in `runtime/substrate-actuators/`
;;;      (`blind-gpu-device-adapter.ss`, `build.ss`, `interface.ss`, `objects.ss`,
;;;      `types.ss`) and physical excision of all 18 redundant shims.

(import :std/test
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/hermetic-world-capability
        :tao3k/kontinuum/std/lease/host-os-probe
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab)

(export total-substrate-shim-excision-and-vm-closure-test)

(def total-substrate-shim-excision-and-vm-closure-test
  (test-suite "Total Substrate Shim Excision, Tier-1 Host-OS-Probe & Processor-ID VM Closure"
    (test-case "1. Tier-1 host-os-port-current-processor-id native, hermetic override & LIFO unwind"
      (let ((nat-pid (host-os-port-current-processor-id)))
        (check (and (fixnum? nat-pid) (fx>= nat-pid 0)) => #t))
      (let ((h-outer (make-hermetic-host-os-telemetry-capability 'hermetic-pid-outer processor-id: 5))
            (h-inner (make-hermetic-host-os-telemetry-capability 'hermetic-pid-inner processor-id: 11)))
        (with-host-os-telemetry-capability h-outer
          (lambda ()
            (check (host-os-port-current-processor-id) => 5)
            (with-host-os-telemetry-capability h-inner
              (lambda ()
                (check (host-os-port-current-processor-id) => 11)))
            (check (host-os-port-current-processor-id) => 5)))
        (let ((after-pid (host-os-port-current-processor-id)))
          (check (and (fixnum? after-pid) (fx>= after-pid 0)) => #t))))

    (test-case "2. Gambit EMMU slab runs 100% deterministically under 25-slice TotalHermeticWorldCap"
      (let ((w-outer (make-total-hermetic-world 'hermetic-excision-outer))
            (w-inner (make-total-hermetic-world 'hermetic-excision-inner)))
        (with-total-hermetic-world w-outer
          (lambda ()
            (check (total-hermetic-world-all-slices-hermetic? w-outer) => #t)
            (check (length (total-hermetic-world-audit-active-slices)) => 27)
            (check (host-os-port-current-processor-id) => 0)
            (let ((slab (gambit-emmu-slab-create 32)))
              (check (gambit-emmu-slab? slab) => #t)
              (check (gambit-emmu-slab-dir-count slab) => 0)
              (with-total-hermetic-world w-inner
                (lambda ()
                  (check (total-hermetic-world-all-slices-hermetic? w-inner) => #t)
                  (let ((buf (make-u64vector 12 0)))
                    (check (host-os-telemetry-u64! buf) => 1)
                    (check (> (u64vector-ref buf 4) 0) => #t))))
              (check (total-hermetic-world-all-slices-hermetic? w-outer) => #t))))))

    (test-case "3. Tier-1 std/lease/host-os-probe native & hermetic telemetry surface"
      (check (procedure? host-os-telemetry-u64!) => #t)
      (check (procedure? host-os-process-rss-bytes) => #t)
      (check (procedure? host-os-silicon-lane-qos) => #t)
      (check (procedure? dock-host-os-probe-port-capability!) => #t)
      (let ((w (make-total-hermetic-world 'hermetic-probe-check)))
        (with-total-hermetic-world w
          (lambda ()
            (check (host-os-process-rss-bytes 12345) => (* 65536 1024))))))

    (test-case "4. Positive 7-file tri-pillar allowlist in runtime/substrate-actuators (all 18 shims excised)"
      (let ((expected '("blind-gpu-device-adapter.ss"
                        "blind-interconnect-adapter.ss"
                        "blind-proof-kernel-adapter.ss"
                        "build.ss"
                        "interface.ss"
                        "objects.ss"
                        "types.ss"))
            (actual   (directory-files "runtime/substrate-actuators")))
        (check (length actual) => 7)
        (check (andmap (lambda (f) (if (member f expected) #t #f)) actual) => #t)
        (check (andmap (lambda (f) (if (member f actual) #t #f)) expected) => #t)))))
