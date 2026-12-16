;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/host-console-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/host-console-port-capability)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (HostConsolePortHermeticCasSpec. @ ConformanceFunflowSpec.)
  target-name:          "host-console-port-hermetic-cas-and-capability-safety"
  source-path:          "std/contracts/host-console-port-capability.ss"
  boundary-probe-id:    "host-console-port-hermetic-cas-and-capability-safety:ctor-hermetic-cas-stdin-nesting-and-scope-bounds"
  concurrency-probe-id: "host-console-port-hermetic-cas-and-capability-safety:concurrent-8thread-hermetic-cas-emit-and-stdin-storm"
  attack-probe-id:      "host-console-port-hermetic-cas-and-capability-safety:attack:unregistered-console-id-nonproc-handler-or-bad-stdin-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((hm? (cf-jbool (cf-jref st "hermeticActive")))
           (so  (cf-jint (cf-jref st "stdoutWrites")))
           (se  (cf-jint (cf-jref st "stderrWrites")))
           (sr  (cf-jint (cf-jref st "stdinRemaining")))
           (nd  (cf-jint (cf-jref st "nestedDepth"))))
      (cf-assert-true! "replay-counts-nonneg" (and (fx>= so 0) (fx>= se 0) (fx>= sr 0)))
      (cf-assert-true! "replay-depth-bounded" (and (fx>= nd 0) (fx<= nd 2)))
      (when hm?
        (let ((lines (let lp ((i 0) (acc '()))
                       (if (fx>= i sr) acc (lp (fx+ i 1) (cons "line" acc)))))
              (cap   (make-hermetic-host-console-capability 'replay-hermetic
                       stdin-lines: (let lp ((i 0) (acc '()))
                                      (if (fx>= i sr) acc (lp (fx+ i 1) (cons "line" acc)))))))
          (cf-assert-true! "replay-cap-hermetic" (hermetic-host-console-capability? cap))
          (with-host-console-capability cap
            (lambda ()
              (do ((i 0 (fx+ i 1))) ((fx>= i so)) (host-console-emit-stdout! "o"))
              (do ((i 0 (fx+ i 1))) ((fx>= i se)) (host-console-emit-stderr! "e"))
              (cf-assert-eq! "replay-stdout-len" (string-length (hermetic-host-console-stdout-text cap)) so)
              (cf-assert-eq! "replay-stderr-len" (string-length (hermetic-host-console-stderr-text cap)) se)
              (for-each (lambda (_l) (cf-assert-true! "replay-stdin-str" (string? (host-console-read-line)))) lines)
              (cf-assert-true! "replay-stdin-eof" (eof-object? (host-console-read-line)))))))))

  boundary-check!:
  (lambda ()
    ;; 1. Type & capability predicates
    (cf-assert-true! "posix-is-cap" (host-console-capability? PosixHostConsoleCap.))
    (cf-assert-false! "posix-not-hermetic" (hermetic-host-console-capability? PosixHostConsoleCap.))
    (cf-assert-false! "false-not-cap" (host-console-capability? #f))
    (cf-assert-false! "false-not-hermetic" (hermetic-host-console-capability? #f))

    ;; 2. Fail-closed constructor validation
    (cf-assert-rejects! "ctor-unregistered-rej"
      (lambda () (make-host-console-capability 'unregistered)))
    (cf-assert-rejects! "ctor-empty-sym-rej"
      (lambda () (make-host-console-capability (string->symbol ""))))
    (cf-assert-rejects! "ctor-nonproc-errport-rej"
      (lambda () (make-host-console-capability 'bad-ep 42)))
    (cf-assert-rejects! "ctor-nonproc-emit-rej"
      (lambda () (make-host-console-capability 'bad-em #f #f 'not-proc)))
    (cf-assert-rejects! "ctor-nonproc-read-rej"
      (lambda () (make-host-console-capability 'bad-rd #f #f #f #f #f #f #f "nope")))
    (cf-assert-rejects! "hermetic-unregistered-rej"
      (lambda () (make-hermetic-host-console-capability 'unregistered)))
    (cf-assert-rejects! "hermetic-non-str-stdin-rej"
      (lambda () (make-hermetic-host-console-capability 'bad-stdin stdin-lines: '("ok" 123))))

    ;; 3. Hermetic accessor rejections on POSIX / non-objects
    (cf-assert-rejects! "stderr-text-posix-rej"
      (lambda () (hermetic-host-console-stderr-text PosixHostConsoleCap.)))
    (cf-assert-rejects! "stdout-text-posix-rej"
      (lambda () (hermetic-host-console-stdout-text PosixHostConsoleCap.)))
    (cf-assert-rejects! "reset-posix-rej"
      (lambda () (hermetic-host-console-reset! PosixHostConsoleCap.)))
    (cf-assert-rejects! "register-bad-cap-rej"
      (lambda () (register-host-console-capability! 'not-a-cap)))
    (cf-assert-rejects! "with-bad-cap-rej"
      (lambda () (with-host-console-capability 'not-a-cap (lambda () #t))))
    (cf-assert-rejects! "with-bad-thunk-rej"
      (lambda ()
        (with-host-console-capability (make-hermetic-host-console-capability 'ok-cap) 'not-proc)))

    ;; 4. Nested hermetic isolation, chronological ordering, stdin FIFO + EOF, reset
    (let ((outer (make-hermetic-host-console-capability 'outer-con stdin-lines: '("L1" "L2")))
          (inner (make-hermetic-host-console-capability 'inner-con stdin-lines: '("IN"))))
      (cf-assert-true! "outer-hermetic" (hermetic-host-console-capability? outer))
      (with-host-console-capability outer
        (lambda ()
          (host-console-display "A")
          (host-console-emit-stdout! "-B-")
          (host-console-displayln "C" 1)
          (host-console-emit-stderr! "E1;")
          (host-console-flush-stdout!)
          (host-console-flush-stderr!)
          (cf-assert-true! "outer-order-exact"
            (string=? (hermetic-host-console-stdout-text outer) "A-B-C1\n"))
          (cf-assert-true! "outer-stdin-1" (string=? (host-console-read-line) "L1"))
          (with-host-console-capability inner
            (lambda ()
              (host-console-emit-stdout! "INNER")
              (host-console-emit-stderr! "IERR")
              (cf-assert-true! "inner-stdin-1" (string=? (host-console-read-line) "IN"))
              (cf-assert-true! "inner-stdin-eof" (eof-object? (host-console-read-line)))
              (cf-assert-true! "inner-out-exact"
                (string=? (hermetic-host-console-stdout-text inner) "INNER"))))
          (cf-assert-true! "outer-unpolluted"
            (string=? (hermetic-host-console-stdout-text outer) "A-B-C1\n"))
          (cf-assert-true! "outer-stdin-2" (string=? (host-console-read-line) "L2"))
          (cf-assert-true! "outer-stdin-eof" (eof-object? (host-console-read-line)))
          (hermetic-host-console-reset! outer)
          (cf-assert-true! "outer-reset-out" (string=? (hermetic-host-console-stdout-text outer) ""))
          (cf-assert-true! "outer-reset-err" (string=? (hermetic-host-console-stderr-text outer) ""))
          ;; Direct writes to hermetic output-port/error-port must drain via %drain-string-port-into!
          (display "DIRECT-PORT-OUT" (host-console-output-port))
          (display "DIRECT-PORT-ERR" (host-console-error-port))
          (cf-assert-true! "direct-port-out-drained"
            (string=? (hermetic-host-console-stdout-text outer) "DIRECT-PORT-OUT"))
          (cf-assert-true! "direct-port-err-drained"
            (string=? (hermetic-host-console-stderr-text outer) "DIRECT-PORT-ERR"))
          (cf-assert-true! "direct-port-idempotent-snapshot"
            (string=? (hermetic-host-console-stdout-text outer) "DIRECT-PORT-OUT"))))))

  worker-setup:
  (lambda ()
    (make-hermetic-host-console-capability 'shared-conc-console))

  worker-step!:
  (lambda (shared-cap _w _i)
    ;; Lock-free CAS-COW concurrent emission onto ONE shared hermetic console!
    (with-host-console-capability shared-cap
      (lambda ()
        (host-console-emit-stdout! "x")
        (host-console-emit-stderr! "y")
        (cf-assert-true! "conc-out-nonempty"
          (fx> (string-length (hermetic-host-console-stdout-text shared-cap)) 0))
        (cf-assert-true! "conc-err-nonempty"
          (fx> (string-length (hermetic-host-console-stderr-text shared-cap)) 0)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((so (cf-jint (cf-jref final-st "stdoutWrites")))
          (se (cf-jint (cf-jref final-st "stderrWrites")))
          (sr (cf-jint (cf-jref final-st "stdinRemaining")))
          (nd (cf-jint (cf-jref final-st "nestedDepth")))
          (us (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< so 0) (fx< se 0) (fx< sr 0) (fx< nd 0) (fx> nd 2))
        (cf-assert-rejects! "attack-unregistered-id"
          (lambda () (make-host-console-capability 'unregistered)))
        (cf-assert-rejects! "attack-nonproc-handler"
          (lambda () (make-host-console-capability 'atk 999)))
        (cf-assert-rejects! "attack-bad-stdin"
          (lambda () (make-hermetic-host-console-capability 'atk stdin-lines: '(1 2))))
        (cf-assert-rejects! "attack-posix-hermetic-text"
          (lambda () (hermetic-host-console-stdout-text PosixHostConsoleCap.)))))))

(def (main . args)
  (conformance-funflow-main! HostConsolePortHermeticCasSpec. args))
