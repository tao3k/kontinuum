;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/hermetic-world-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/hermetic-world-capability)

(include "conformance-funflow-runner.ss")

(.def (StdContractsHermeticWorldCapSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-contracts-hermetic-world-cap-safety"
  source-path:          "std/contracts/hermetic-world-capability.ss"
  boundary-probe-id:    "std-contracts-hermetic-world-cap-safety:bounds"
  concurrency-probe-id: "std-contracts-hermetic-world-cap-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed counts & O(1) slice-membership LUTs
    (cf-assert-true!  "world-sealed" (hermetic-world-capabilities-sealed?))
    (cf-assert-eq!    "phys-count"   +physical-world-slice-count+ 17)
    (cf-assert-eq!    "total-count"  +total-hermetic-world-slice-count+ 27)
    (cf-assert-true!  "phys-known-1" (physical-world-slice-known? 'device.blind-gpu))
    (cf-assert-true!  "phys-known-2" (physical-world-slice-known? 'host.endpoints-paths))
    (cf-assert-false! "phys-unk"     (physical-world-slice-known? 'substrate.isa-caps-port))
    (cf-assert-false! "phys-notsym"  (physical-world-slice-known? "host.clock"))
    (cf-assert-true!  "tot-known-1"  (total-hermetic-world-slice-known? 'substrate.isa-caps-port))
    (cf-assert-true!  "tot-known-2"  (total-hermetic-world-slice-known? 'substrate.host-os-probe-port))
    (cf-assert-false! "tot-unk"      (total-hermetic-world-slice-known? 'bogus.slice))

    ;; 2. Fail-closed constructor parameter validation
    (cf-assert-true! "rej-empty-id"
      (cf-rejects-error? (lambda () (make-hermetic-world (string->symbol "")))))
    (cf-assert-true! "rej-nan-clk"
      (cf-rejects-error? (lambda () (make-hermetic-world 'w1 start-clock-s: +nan.0))))
    (cf-assert-true! "rej-neg-clk"
      (cf-rejects-error? (lambda () (make-hermetic-world 'w1 start-clock-s: -1.0))))
    (cf-assert-true! "rej-zero-pid"
      (cf-rejects-error? (lambda () (make-hermetic-world 'w1 pid: 0))))
    (cf-assert-true! "rej-empty-cwd"
      (cf-rejects-error? (lambda () (make-hermetic-world 'w1 cwd: ""))))
    (cf-assert-true! "rej-zero-cpus"
      (cf-rejects-error? (lambda () (make-hermetic-world 'w1 cpus: 0))))
    (cf-assert-true! "rej-zero-tot"
      (cf-rejects-error? (lambda () (make-hermetic-world 'w1 total-mb: 0))))
    (cf-assert-true! "rej-avail-gt-tot"
      (cf-rejects-error? (lambda () (make-total-hermetic-world 'tw1 total-mb: 1024 avail-mb: 2048))))

    ;; 3. Fail-closed binding & snapshot type guards
    (cf-assert-false! "all-phys-nonworld" (hermetic-world-all-slices-hermetic? 'not-a-world))
    (cf-assert-false! "all-tot-nonworld"  (total-hermetic-world-all-slices-hermetic? 'not-a-world))
    (cf-assert-true!  "with-phys-bad-w"   (cf-rejects-error? (lambda () (with-hermetic-world 'bad (lambda () 1)))))
    (cf-assert-true!  "with-phys-bad-fn"  (cf-rejects-error? (lambda () (with-hermetic-world (make-hermetic-world 'w-ok) 'not-fn))))
    (cf-assert-true!  "with-tot-bad-w"    (cf-rejects-error? (lambda () (with-total-hermetic-world 'bad (lambda () 1)))))
    (cf-assert-true!  "with-tot-bad-fn"   (cf-rejects-error? (lambda () (with-total-hermetic-world (make-total-hermetic-world 'tw-ok) 'not-fn))))
    (cf-assert-true!  "snap-phys-bad"     (cf-rejects-error? (lambda () (hermetic-world-snapshot 'bad))))
    (cf-assert-true!  "snap-tot-bad"      (cf-rejects-error? (lambda () (total-hermetic-world-snapshot 'bad))))

    ;; 4. Live 27-slice atomic binding, snapshot, and exact LIFO unwind
    (let ((tw (make-total-hermetic-world 'tw-live cpus: 4 total-mb: 16384 avail-mb: 8192)))
      (cf-assert-true!  "tw-pred"     (total-hermetic-world? tw))
      (cf-assert-false! "tw-before"   (total-hermetic-world-all-slices-hermetic? tw))
      (let ((snap (with-total-hermetic-world tw
                    (lambda ()
                      (cf-assert-true! "tw-inside" (total-hermetic-world-all-slices-hermetic? tw))
                      (total-hermetic-world-snapshot tw)))))
        (cf-assert-eq!    "snap-id"     (cdr (assoc 'world-id snap)) 'tw-live)
        (cf-assert-true!  "snap-herm"   (cdr (assoc 'all-hermetic? snap)))
        (cf-assert-eq!    "snap-count"  (cdr (assoc 'slice-count snap)) 27)
        (cf-assert-eq!    "snap-active" (length (cdr (assoc 'active-slices snap))) 27))
      (cf-assert-false! "tw-unwound"  (total-hermetic-world-all-slices-hermetic? tw))))

  state-check!:
  (lambda (st _idx)
    (let* ((ps  (cf-jint  (cf-jref st "physSlices")))
           (ts  (cf-jint  (cf-jref st "totalSlices")))
           (c   (cf-jint  (cf-jref st "cpus")))
           (av  (cf-jint  (cf-jref st "availMb")))
           (tot (cf-jint  (cf-jref st "totalMb")))
           (ah  (cf-jbool (cf-jref st "allHermetic")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (hermetic-world-capabilities-sealed?))
      (cf-assert-eq!    "st-ps"        ps +physical-world-slice-count+)
      (cf-assert-eq!    "st-ts"        ts +total-hermetic-world-slice-count+)
      (cf-assert-true!  "st-bounds"    (and ah (fx>= c 1) (fx>= av 0) (fx<= av tot)))))

  concurrency-step!:
  (lambda (wid it)
    (cf-assert-true! "w-sealed" (hermetic-world-capabilities-sealed?))
    (cf-assert-true! "w-phys"   (physical-world-slice-known? 'host.clock))
    (cf-assert-true! "w-tot"    (total-hermetic-world-slice-known? 'substrate.isa-caps-port))
    (when (fx= (fxmodulo (fx+ wid it) 4) 0)
      (let ((w (make-hermetic-world 'w-p8 cpus: (fx+ 1 (fxmodulo wid 8)) total-mb: 8192 avail-mb: 4096)))
        (cf-assert-true! "w-bind"
          (with-hermetic-world w (lambda () (hermetic-world-all-slices-hermetic? w)))))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((c   (cf-jint (cf-jref final-st "cpus")))
           (av  (cf-jint (cf-jref final-st "availMb")))
           (tot (cf-jint (cf-jref final-st "totalMb"))))
      (cf-assert-true! "atk-bad-cpus"
        (cf-rejects-error? (lambda () (make-hermetic-world 'atk cpus: c))))
      (cf-assert-true! "atk-bad-mem"
        (cf-rejects-error? (lambda () (make-total-hermetic-world 'atk total-mb: tot avail-mb: av))))
      (cf-assert-true! "atk-bad-world"
        (cf-rejects-error? (lambda () (with-hermetic-world 'not-a-world (lambda () #t))))))))

(def (main . args)
  (conformance-funflow-main! StdContractsHermeticWorldCapSafetySpec. args))
