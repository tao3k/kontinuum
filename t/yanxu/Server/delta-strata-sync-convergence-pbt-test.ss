;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/http-plane/features/microkernel-gateway
;;; Feature:   delta-strata-sync-convergence
;;;
;;; Fast zero-GPU Std.Testing property, O-const complexity, microbenchmark,
;;; and adversarial unit verification for `Server.delta-strata` plane-wide
;;; native `:std/sync/{atomic,mutex-guard}` convergence (`REQ-DSSC-1..6`).

(export DeltaStrataSyncSpec.
        delta-strata-sync-convergence-pbt-test
        delta-strata-sync-convergence-unit-test)

(import :std/test
        :std/sync/atomic
        :std/sync/mutex-guard
        :std/sync/nursery
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/objects
        :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/cone
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/bank
        :tao3k/kontinuum/runtime/residency/features/incremental-witness/witness
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/wire/http-framing)

(def (%make-mock-head-bank (max-slots : :fixnum))
  (let ((next-h (make-atomic-fxbox 100))
        (closed-cnt (make-atomic-fxbox 0)))
    (values
      (new-i8mm-head-bank
        max-slots: max-slots
        idle-ttl-ms: 60000
        open-fn: (lambda (_v _h _mr _mc)
                   (fx+ 1 (atomic-fxbox-fetch-add! next-h 1 (memory-order acquire-release))))
        close-fn: (lambda (_handle)
                    (atomic-fxbox-fetch-add! closed-cnt 1 (memory-order relaxed))
                    (void))
        clock-fn: (lambda () 1000))
      closed-cnt)))

(def (%http-loopback-get (port : :fixnum) (path : :string))
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (unwind-protect
      (begin
        (display (string-append "GET " path " HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n") p)
        (force-output p)
        (read-line p))
      (with-catch void (lambda () (close-port p))))))

(def %bench-head-bank
  (let-values (((bk _closed) (%make-mock-head-bank 4)))
    (let-values (((_ok _c l0) (i8mm-head-bank-acquire! bk 77 1024 256 1 8)))
      (i8mm-head-bank-release! bk l0))
    bk))

(.def (DeltaStrataSyncEngine. @ [AlgorithmEngineBase.])
  feature-name: 'delta-strata-sync-convergence
  execute: (lambda (_input)
             (hash-table? (i8mm-head-bank-telemetry %bench-head-bank))))

(define-algorithm-spec DeltaStrataSyncSpec. [AlgorithmVerificationSpec.]
  (engine: DeltaStrataSyncEngine.)
  (feature: 'delta-strata-sync-convergence)

  (properties
    (property "head-bank-slot-conservation-and-idempotent-release"
      (spec)
      (trials: 24)
      (seed: 691)
      ((cap (gen-fixnum-range 1 6))
       (rounds (gen-fixnum-range 1 8)))
      (let-values (((bk closed-cnt) (%make-mock-head-bank cap)))
        (let ((step-ok?
               (let lp ((i 0) (acc #t))
                 (if (fx>= i rounds)
                   acc
                   (let-values (((ok? _code lease)
                                 (i8mm-head-bank-acquire! bk (fx+ 10 (fxmodulo i cap)) 1024 256 1 8)))
                     (let* ((r1 (and ok? (i8mm-head-bank-release! bk lease)))
                            (r2 (and ok? (not (i8mm-head-bank-release! bk lease)))))
                       (lp (fx+ i 1) (and acc ok? r1 r2))))))))
          (let* ((tel-pre (i8mm-head-bank-telemetry bk))
                 (pre-ok? (fx= (hash-get tel-pre "opened")
                               (fx+ (hash-get tel-pre "active_slots")
                                    (fx+ (hash-get tel-pre "idle_slots")
                                         (hash-get tel-pre "closed"))))))
            (i8mm-head-bank-drain! bk)
            (let ((tel-post (i8mm-head-bank-telemetry bk)))
              (and step-ok?
                   pre-ok?
                   (fx= (hash-get tel-post "active_slots") 0)
                   (fx= (hash-get tel-post "idle_slots") 0)
                   (fx= (hash-get tel-post "opened") (hash-get tel-post "closed"))
                   (fx= (atomic-fxbox-ref closed-cnt (memory-order acquire))
                        (hash-get tel-post "closed"))))))))

    (property "ascent-policy-cone-atomic-dcl-dirty-closure"
      (spec)
      (trials: 16)
      (seed: 692)
      ((tenant (gen-fixnum-range 1 500)))
      (let-values (((ok? code rep)
                    (ascent-compute-policy-dirty-cone
                      '("n0" "n1" "n2" "n3")
                      '(("n0" . "n1") ("n1" . "n2"))
                      '("n0")
                      (list (cons "n0" tenant)
                            (cons "n1" tenant)
                            (cons "n2" tenant)
                            (cons "n3" tenant))
                      domain-tag: tenant)))
        (and ok?
             (fx= code 200)
             (fx= (length (hash-get rep "dirty_cone_nodes")) 3)
             (fx= (length (hash-get rep "clean_nodes")) 1)))))

  (complexity
    (law "head-bank-warm-acquire-release-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) %bench-head-bank)
      (op: (bk _sz)
        (let-values (((_ok _c l) (i8mm-head-bank-acquire! bk 77 1024 256 1 8)))
          (i8mm-head-bank-release! bk l)))))

  (benchmarks
    (benchmark "head-bank-warm-acquire-release-throughput"
      (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 3)
      (setup: () %bench-head-bank)
      (op: (bk)
        (let-values (((_ok _c l) (i8mm-head-bank-acquire! bk 77 1024 256 1 8)))
          (i8mm-head-bank-release! bk l))))))

(define-algorithm-test-suite delta-strata-sync-convergence-pbt-test
  "Server.delta-strata plane-wide zero-raw-mutex native-sync convergence"
  DeltaStrataSyncSpec.)

(def delta-strata-sync-convergence-unit-test
  (test-suite "Server.delta-strata Sync Convergence (Adversarial Unit)"
    (test-case "formal-requirements-registered-on-delta-strata-objects"
      (check (and (member "REQ-DSSC-1" formal-requirements)
                  (member "REQ-DSSC-2" formal-requirements)
                  (member "REQ-DSSC-3" formal-requirements)
                  (member "REQ-DSSC-4" formal-requirements)
                  (member "REQ-DSSC-5" formal-requirements)
                  (member "REQ-DSSC-6" formal-requirements)
                  #t)
             => #t))

    (test-case "owned-mutex-guard-releases-on-callcc-escape-and-exception"
      (let ((mu (make-mutex 'dssc-escape-test)))
        (let ((escaped (call/cc
                         (lambda (k)
                           (with-owned-mutex-wait mu
                             (k 'escaped-cleanly))))))
          (check escaped => 'escaped-cleanly))
        (check (with-owned-mutex-wait mu 'reacquired-after-escape)
               => 'reacquired-after-escape)
        (check (with-catch (lambda (_) 'caught)
                 (lambda ()
                   (with-owned-mutex-wait mu (error "boom"))))
               => 'caught)
        (check (with-owned-mutex-wait mu 'reacquired-after-error)
               => 'reacquired-after-error)))

    (test-case "head-bank-open-fn-exception-unwinds-slot-without-deadlock"
      (let* ((should-fail? (box #t))
             (bk (new-i8mm-head-bank
                   max-slots: 2
                   idle-ttl-ms: 60000
                   open-fn: (lambda (_v _h _mr _mc)
                              (if (unbox should-fail?)
                                (error "simulated-open-fault")
                                42))
                   close-fn: (lambda (_h) (void))
                   clock-fn: (lambda () 1000))))
        (let-values (((ok1 _c1 _r1)
                      (with-catch
                        (lambda (_) (values #f 500 "fault"))
                        (lambda () (i8mm-head-bank-acquire! bk 99 1024 256 1 8)))))
          (check ok1 => #f))
        (set-box! should-fail? #f)
        (let-values (((ok2 code2 lease2) (i8mm-head-bank-acquire! bk 99 1024 256 1 8)))
          (check ok2 => #t)
          (check code2 => 200)
          (check (i8mm-head-bank-release! bk lease2) => #t)
          (i8mm-head-bank-drain! bk))))

    (test-case "http-framing-loopback-atomic-latch-and-exact-stats"
      (let* ((h (start-byte-framed-loopback-server!
                  (lambda (_m _t _b) (values 200 "text/plain" "pong"))
                  0
                  max-conns: 4
                  read-timeout-sec: 2))
             (port (vector-ref h 1)))
        (unwind-protect
          (let ((status-line (%http-loopback-get port "/ping")))
            (check (and (string? status-line)
                        (>= (string-length status-line) 12)
                        (equal? (substring status-line 9 12) "200"))
                   => #t)
            (thread-sleep! 0.02)
            (let ((st (loopback-server-stats h)))
              (check (hash-get st "active_conns") => 0)
              (check (>= (hash-get st "peak_conns") 1) => #t)
              (check (hash-get st "rejected_503_total") => 0)))
          (stop-byte-framed-loopback-server! h))))

    (test-case "witness-cache-trap-table-cartridge-bank-owned-guards"
      (let ((wc (make-snapshot-audit-cache max-entries: 8))
            (tt (make-empty-trap-syscall-table initial-tick: 1))
            (cb (make-gdn-cartridge-bank max-composed: 8)))
        (check (hash-get (snapshot-audit-cache-stats wc) "entries") => 0)
        (trap-advance-tick! tt 5)
        (check (hash-get (trap-table-telemetry tt) "now_tick") => 6)
        (check (hash-get (bank-telemetry-snapshot cb) "atomic_count") => 0)))))
