;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/host-os-port-capability.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/host-os-port-capability)

(include "conformance-funflow-runner.ss")

;; Hoisted materialized hermetic capabilities for true p8 multicore stress.
(def %p8-hermetic-env
  (make-hermetic-host-env-capability 'p8-env '(("KONT_KEY" . "v0") ("PATH" . "/hbin"))))
(def %p8-hermetic-proc
  (make-hermetic-host-process-capability 'p8-proc pid: 7777 cwd: "/hermetic/p8"))
(def %p8-hermetic-tel
  (make-hermetic-host-os-telemetry-capability
    'p8-tel os-kind: 'portable page-size: 16384 footprint-kb: 65536
    processor-count: 8 processor-id: 2 total-mb: 32768 avail-mb: 16384))
(def %p8-hermetic-sig
  (make-hermetic-host-signal-capability 'p8-sig))

(.def (StdHostOsPortCapabilitySafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-host-os-port-capability-safety"
  source-path:          "std/contracts/host-os-port-capability.ss"
  boundary-probe-id:    "std-host-os-port-capability-safety:bounds"
  concurrency-probe-id: "std-host-os-port-capability-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state, signal symbol validator & telemetry bounds validator
    (cf-assert-true!  "sealed"   (host-os-port-capability-sealed?))
    (cf-assert-true!  "sig-hup"  (host-signal-symbol-valid? 'sighup))
    (cf-assert-true!  "sig-term" (host-signal-symbol-valid? 'sigterm))
    (cf-assert-true!  "sig-int"  (host-signal-symbol-valid? 'sigint))
    (cf-assert-false! "sig-kill" (host-signal-symbol-valid? 'sigkill))
    (cf-assert-false! "sig-str"  (host-signal-symbol-valid? "sighup"))
    (cf-assert-true!  "tb-ok"    (host-os-telemetry-bounds-valid? 4096 0 1 0 1024 1024))
    (cf-assert-false! "tb-pg0"   (host-os-telemetry-bounds-valid? 0 0 1 0 1024 512))
    (cf-assert-false! "tb-fpneg" (host-os-telemetry-bounds-valid? 4096 -1 1 0 1024 512))
    (cf-assert-false! "tb-pc0"   (host-os-telemetry-bounds-valid? 4096 0 0 0 1024 512))
    (cf-assert-false! "tb-pidng" (host-os-telemetry-bounds-valid? 4096 0 1 -1 1024 512))
    (cf-assert-false! "tb-tm0"   (host-os-telemetry-bounds-valid? 4096 0 1 0 0 0))
    (cf-assert-false! "tb-amng"  (host-os-telemetry-bounds-valid? 4096 0 1 0 1024 -1))
    (cf-assert-false! "tb-amhi"  (host-os-telemetry-bounds-valid? 4096 0 1 0 1024 1025))

    ;; 2. Hermetic Env capability (set, overwrite, unset existing & missing)
    (let ((env (make-hermetic-host-env-capability 'test-env '(("A" . "1") ("B" . "2")))))
      (cf-assert-true! "env-cap" (host-env-capability? env))
      (with-host-env-capability env
        (lambda ()
          (cf-assert-true! "env-a"   (equal? (host-env-get "A" #f) "1"))
          (host-env-set! "A" "11")
          (cf-assert-true! "env-a2"  (equal? (host-env-get "A" #f) "11"))
          (host-env-set! "C" "3")
          (cf-assert-true! "env-c"   (equal? (host-env-get "C" #f) "3"))
          (host-env-unset! "B")
          (cf-assert-eq!   "env-b0"  (host-env-get "B" 'miss) 'miss)
          (host-env-unset! "MISSING")
          (cf-assert-true! "env-c2"  (equal? (host-env-get "C" #f) "3")))))

    ;; 3. Hermetic Process capability (fail-closed pid <= 0, spawn, exit, resolve empty)
    (cf-assert-true! "proc-pid0"
      (cf-rejects-error? (lambda () (make-hermetic-host-process-capability 'bad pid: 0))))
    (let ((proc (make-hermetic-host-process-capability 'test-proc pid: 4321 cwd: "/sandbox")))
      (cf-assert-true! "proc-cap" (host-process-capability? proc))
      (with-host-process-capability proc
        (lambda ()
          (cf-assert-eq!    "proc-pid" (host-process-current-pid) 4321)
          (cf-assert-true!  "proc-cwd" (equal? (host-process-current-directory) "/sandbox"))
          (cf-assert-true!  "proc-cl"  (pair? (host-process-command-line)))
          (let ((h (host-process-spawn "/bin/true" '())))
            (cf-assert-true! "proc-hpid" (fx> (host-process-handle-pid h) 4321))
            (cf-assert-eq!   "proc-hst"  (host-process-handle-status h) 0))
          (cf-assert-true!  "proc-sig" (host-process-signal-pid! 4322 9))
          (cf-assert-false! "proc-emp" (host-process-resolve-executable ""))
          ;; Exercise colon-delimited PATH resolution under hermetic env + telemetry (kills %split-colon fx>= -> fx<)
          (let ((tmp-exe "/tmp/kont_w64_path_probe_bin"))
            (unwind-protect
              (begin
                (call-with-output-file (list path: tmp-exe) (lambda (op) (display "ok" op)))
                (let ((p-env (make-hermetic-host-env-capability 'path-env '(("PATH" . "/nonexistent_w64:/tmp"))))
                      (p-tel (make-hermetic-host-os-telemetry-capability 'path-tel system-os-tag: 'hermetic)))
                  (with-host-env-capability p-env
                    (lambda ()
                      (with-host-os-telemetry-capability p-tel
                        (lambda ()
                          (cf-assert-true! "proc-path"
                            (equal? (host-process-resolve-executable "kont_w64_path_probe_bin") tmp-exe))))))))
              (when (file-exists? tmp-exe)
                (delete-file tmp-exe))))
          (let-values (((rc out to?) (host-process-run-capture "noop" '())))
            (cf-assert-eq!    "proc-rc" rc 0)
            (cf-assert-false! "proc-to" to?))
          (let ((caught #f))
            (with-catch
              (lambda (e) (when (hermetic-process-exit? e) (set! caught (hermetic-process-exit-code e))))
              (lambda () (host-process-exit! 7)))
            (cf-assert-eq! "proc-ex" caught 7)))))

    ;; 4. Hermetic Telemetry capability (fail-closed bounds + gc/prio/headroom/vm-stats)
    (cf-assert-true! "tel-bad-pg"
      (cf-rejects-error? (lambda () (make-hermetic-host-os-telemetry-capability 'bad page-size: 0))))
    (cf-assert-true! "tel-bad-av"
      (cf-rejects-error? (lambda () (make-hermetic-host-os-telemetry-capability 'bad total-mb: 100 avail-mb: 200))))
    (let ((tel (make-hermetic-host-os-telemetry-capability
                 'test-tel os-kind: 'linux page-size: 4096 footprint-kb: 1024
                 processor-count: 4 processor-id: 1 arch-name: 'arm64
                 total-mb: 8192 avail-mb: 4096 virtual-heap-bytes: 1234.0)))
      (cf-assert-true! "tel-cap" (host-os-telemetry-capability? tel))
      (with-host-os-telemetry-capability tel
        (lambda ()
          (cf-assert-eq!   "tel-kind" (host-os-port-kind) 'linux)
          (cf-assert-eq!   "tel-pg"   (host-os-port-page-size) 4096)
          (cf-assert-eq!   "tel-fp"   (host-os-port-footprint-kb) 1024)
          (cf-assert-eq!   "tel-pc"   (host-os-port-processor-count) 4)
          (cf-assert-eq!   "tel-pid"  (host-os-port-current-processor-id) 1)
          (cf-assert-eq!   "tel-arch" (host-os-port-arch-name) 'arm64)
          (cf-assert-eq!   "tel-tag"  (host-os-port-system-os-tag) 'hermetic)
          (let-values (((tot av) (host-os-port-memory-headroom-mb)))
            (cf-assert-eq! "tel-tot" tot 8192)
            (cf-assert-eq! "tel-av"  av 4096))
          (host-os-port-gc-collect!)
          (cf-assert-eq!   "tel-gc"  (hermetic-host-os-telemetry-gc-count tel) 1)
          (host-os-port-set-thread-priority! (current-thread) 9)
          (cf-assert-eq!   "tel-pr"  (hermetic-host-os-telemetry-thread-priority tel) 9)
          (cf-assert-true! "tel-vm"  (f64vector? (host-os-port-vm-statistics)))
          (cf-assert-true! "tel-pf"  (equal? (host-os-port-procfs-root) "/hermetic/proc")))))

    ;; 5. Hermetic Signal capability (install, raise, overwrite, remove, unsupported signal trap)
    (let ((sig (make-hermetic-host-signal-capability 'test-sig))
          (hits (make-atomic-fxbox 0)))
      (cf-assert-true! "sig-cap" (host-signal-capability? sig))
      (with-host-signal-capability sig
        (lambda ()
          (cf-assert-true! "sig-bad-i" (cf-rejects-error? (lambda () (host-signal-install-handler! 'sigkill void))))
          (cf-assert-true! "sig-bad-f" (cf-rejects-error? (lambda () (host-signal-install-handler! 'sighup 42))))
          (cf-assert-true! "sig-bad-r" (cf-rejects-error? (lambda () (host-signal-remove-handler! 'sigkill))))
          (cf-assert-true! "sig-bad-x" (cf-rejects-error? (lambda () (host-signal-raise-self! 'sigkill))))
          (cf-assert-true! "sig-ins"   (host-signal-install-handler! 'sighup
                                         (lambda () (atomic-fxbox-fetch-add! hits 1 (memory-order relaxed)))))
          (cf-assert-true! "sig-rs1"   (host-signal-raise-self! 'sighup))
          (cf-assert-eq!   "sig-h1"    (atomic-fxbox-ref hits (memory-order acquire)) 1)
          (cf-assert-true! "sig-rm"    (host-signal-remove-handler! 'sighup))
          (cf-assert-true! "sig-rs2"   (host-signal-raise-self! 'sighup))
          (cf-assert-eq!   "sig-h1b"   (atomic-fxbox-ref hits (memory-order acquire)) 1))))

    ;; 6. POSIX cached telemetry & fault counter reset
    (cf-assert-true! "px-pg"  (fx> (host-os-port-page-size) 0))
    (cf-assert-true! "px-pc"  (fx>= (host-os-port-processor-count) 1))
    (reset-host-os-port-fault-count!)
    (cf-assert-eq!   "fc-0"   (host-os-port-fault-count) 0))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (host-os-port-capability-sealed?))
    (with-host-env-capability %p8-hermetic-env
      (lambda ()
        (when (fx= (fxmodulo iter 3) 0)
          (host-env-set! "KONT_KEY" "v1"))
        (cf-assert-true! "p8-env" (string? (host-env-get "KONT_KEY" "")))))
    (with-host-os-telemetry-capability %p8-hermetic-tel
      (lambda ()
        (cf-assert-eq! "p8-pg" (host-os-port-page-size) 16384)
        (when (fx= (fxmodulo (fx+ wid iter) 4) 0)
          (host-os-port-gc-collect!))))
    (with-host-process-capability %p8-hermetic-proc
      (lambda ()
        (cf-assert-eq! "p8-pid" (host-process-current-pid) 7777)))
    (with-host-signal-capability %p8-hermetic-sig
      (lambda ()
        (cf-assert-true! "p8-sig" (host-signal-raise-self! 'sighup)))))

  check-state!:
  (lambda (st tag)
    (let ((sc    (cf-state-int  st "capabilitySliceCount"))
          (bad?  (cf-state-bool st "badBoundsOrSignalObserved"))
          (seal? (cf-state-bool st "hostOsPortSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":slices") sc 4)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (host-os-port-capability-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdHostOsPortCapabilitySafetySpec. args))
