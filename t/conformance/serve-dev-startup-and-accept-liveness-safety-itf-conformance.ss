;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/algorithms/serve-startup-budget-policy.ss` (`SD-1..8`, `UM-1f`).

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/algorithms/serve-startup-budget-policy)

(include "conformance-funflow-runner.ss")

(def (%role-code->sym rc)
  (cond
    ((fx= rc 0) 'coordinator-serve)
    ((fx= rc 1) 'worker-main)
    ((fx= rc 2) 'route-dispatch)
    ((fx= rc 3) 'coordinator-cli)
    ((fx= rc 4) 'worker-full-rt)
    (else       'unknown-role)))

(def (%uma-code->sym ac)
  (cond
    ((fx= ac 0) 'admit-now)
    ((fx= ac 1) 'queue-fifo-wait)
    ((fx= ac 2) 'reject-timeout)
    (else       'reject-static)))

(def (%verdict->code v)
  (cond
    ((eq? v +sd-verdict-admit+)              0)
    ((eq? v +sd-verdict-reject-o1-budget+)   1)
    ((eq? v +sd-verdict-reject-silent-hang+) 2)
    ((eq? v +sd-verdict-reject-catalog-id+)  3)
    (else                                    4)))

(.def (ServeDevStartupAndAcceptLivenessConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "serve-dev-startup-and-accept-liveness-safety"
  source-path:          "std/algorithms/serve-startup-budget-policy.ss"
  boundary-probe-id:    "serve-dev-startup-and-accept-liveness-safety:o1-fanout-accept-loop-catalog-and-um1f-bounds"
  concurrency-probe-id: "serve-dev-startup-and-accept-liveness-safety:concurrent-8thread-startup-contract-storm"
  attack-probe-id:      "serve-dev-startup-and-accept-liveness-safety:attack:admit-dead-accept-loop-and-ghost-wait-silent-hang"
  worker-threads:       8
  worker-iters:         15

  replay-state!:
  (lambda (st)
    (let* ((rc   (cf-jint (cf-jref st "roleCode")))
           (o1   (cf-jint (cf-jref st "o1Count")))
           (asc  (cf-jint (cf-jref st "ascCount")))
           (prs  (cf-jint (cf-jref st "prsCount")))
           (ms   (cf-jint (cf-jref st "bootMs")))
           (open (cf-jbool (cf-jref st "listenOpen")))
           (focc (cf-jbool (cf-jref st "faultOccurred")))
           (fcat (cf-jbool (cf-jref st "faultCaught")))
           (erep (cf-jbool (cf-jref st "errorReplied")))
           (aliv (cf-jbool (cf-jref st "loopAlive")))
           (csym (cf-jbool (cf-jref st "catalogIsSym")))
           (prsN (cf-jint (cf-jref st "activePeers")))
           (hblk (cf-jbool (cf-jref st "headroomBlocked")))
           (uact (cf-jint (cf-jref st "umaActionCode")))
           (vc   (cf-jint (cf-jref st "verdictCode")))
           (un?  (cf-jbool (cf-jref st "unsafeObserved")))
           (o1?  (serve-startup-o1-budget-admissible? (%role-code->sym rc) o1 0 prs 0 asc ms))
           (ac?  (serve-accept-loop-fault-contained? open focc fcat erep aliv))
           (cat? (machine-catalog-id-valid? (if csym 'macos-apple-pro:0 '(macos-apple-pro 0))))
           (um?  (uma-zero-ghost-wait-admissible? #t #f #f (fx* prsN 14411) prsN hblk #f (%uma-code->sym uact))))
      (cf-assert-false! "trace-not-unsafe" un?)
      (cf-assert-eq! "trace-verdict-parity"
        vc (%verdict->code (serve-startup-contract-verdict o1? ac? cat? um?)))))

  boundary-check!:
  (lambda ()
    ;; Law S-1: Exact `.o1` fan-out & forbidden-import boundary edges
    (cf-assert-true!  "coord-serve-at-cap"
      (serve-startup-o1-budget-admissible? 'coordinator-serve +sd-o1-cap-coord-serve+ 0 0 0 0 2500))
    (cf-assert-false! "coord-serve-over-cap"
      (serve-startup-o1-budget-admissible? 'coordinator-serve (fx+ +sd-o1-cap-coord-serve+ 1) 0 0 0 0 900))
    (cf-assert-false! "coord-serve-over-boot-ms"
      (serve-startup-o1-budget-admissible? 'coordinator-serve 400 0 0 0 0 2501))
    (cf-assert-false! "coord-serve-forbids-mtl"
      (serve-startup-o1-budget-admissible? 'coordinator-serve 400 1 0 0 0 900))
    (cf-assert-false! "coord-serve-forbids-prs"
      (serve-startup-o1-budget-admissible? 'coordinator-serve 400 0 1 0 0 900))
    (cf-assert-false! "coord-serve-forbids-tp"
      (serve-startup-o1-budget-admissible? 'coordinator-serve 400 0 0 1 0 900))
    (cf-assert-false! "coord-serve-forbids-asc"
      (serve-startup-o1-budget-admissible? 'coordinator-serve 400 0 0 0 1 900))
    (cf-assert-true!  "worker-main-at-cap"
      (serve-startup-o1-budget-admissible? 'worker-main +sd-o1-cap-worker-main+ 0 0 0 0 2500))
    (cf-assert-false! "worker-main-over-cap"
      (serve-startup-o1-budget-admissible? 'worker-main (fx+ +sd-o1-cap-worker-main+ 1) 0 0 0 0 300))
    (cf-assert-true!  "route-dispatch-at-cap"
      (serve-startup-o1-budget-admissible? 'route-dispatch +sd-o1-cap-route-dispatch+ 0 0 0 0 4000))
    (cf-assert-false! "route-dispatch-forbids-asc"
      (serve-startup-o1-budget-admissible? 'route-dispatch 500 0 0 0 1 1000))
    (cf-assert-true!  "coord-cli-at-cap"
      (serve-startup-o1-budget-admissible? 'coordinator-cli +sd-o1-cap-coord-cli+ 0 0 0 0 15000))
    (cf-assert-false! "coord-cli-over-cap"
      (serve-startup-o1-budget-admissible? 'coordinator-cli (fx+ +sd-o1-cap-coord-cli+ 1) 0 0 0 0 5000))
    (cf-assert-true!  "worker-full-rt-at-cap"
      (serve-startup-o1-budget-admissible? 'worker-full-rt +sd-o1-cap-worker-full-rt+ 12 0 4 0 15000))
    (cf-assert-false! "worker-full-rt-1786-refuted"
      (serve-startup-o1-budget-admissible? 'worker-full-rt 1786 12 0 4 148 15460))
    (cf-assert-false! "unknown-role-rejected"
      (serve-startup-o1-budget-admissible? 'bogus-role 10 0 0 0 0 10))
    (cf-assert-false! "negative-o1-rejected"
      (serve-startup-o1-budget-admissible? 'coordinator-serve -1 0 0 0 0 10))

    ;; Law S-2: Accept-loop fault containment & zero-silent-hang
    (cf-assert-true!  "accept-healthy-no-fault"
      (serve-accept-loop-fault-contained? #t #f #t #t #t))
    (cf-assert-true!  "accept-fault-caught-and-replied"
      (serve-accept-loop-fault-contained? #t #t #t #t #t))
    (cf-assert-false! "accept-dead-loop-open-socket-refuted"
      (serve-accept-loop-fault-contained? #t #t #f #f #f))
    (cf-assert-false! "accept-fault-without-reply-refuted"
      (serve-accept-loop-fault-contained? #t #t #t #f #t))
    (cf-assert-false! "accept-fault-uncaught-refuted"
      (serve-accept-loop-fault-contained? #t #t #f #t #t))
    (cf-assert-true!  "accept-closed-listener-ok"
      (serve-accept-loop-fault-contained? #f #f #f #f #f))

    ;; Law S-3: Machine catalog-ID non-empty symbol
    (let ((cid (machine-catalog-id-canonical-symbol 'macos-apple-pro 0)))
      (cf-assert-true!  "canonical-cat-id-valid" (machine-catalog-id-valid? cid))
      (cf-assert-eq!    "canonical-cat-id-exact" cid 'macos-apple-pro:0))
    (cf-assert-eq! "canonical-cat-id-fallback"
      (machine-catalog-id-canonical-symbol #f -3) 'machine:0)
    (cf-assert-false! "pair-cat-id-refuted"
      (machine-catalog-id-valid? '(macos-apple-pro 0)))
    (cf-assert-false! "empty-sym-cat-id-refuted"
      (machine-catalog-id-valid? (string->symbol "")))

    ;; Law S-4: `UM-1f` Zero-Ghost-Wait Liveness
    (cf-assert-true!  "um1f-zero-peers-headroom-must-reject"
      (uma-zero-ghost-wait-should-reject-now? #t #f #f 0 0 #t #f))
    (cf-assert-true!  "um1f-zero-peers-kv-must-reject"
      (uma-zero-ghost-wait-should-reject-now? #t #f #f 0 0 #f #t))
    (cf-assert-false! "um1f-zero-peers-queue-wait-refuted"
      (uma-zero-ghost-wait-admissible? #t #f #f 0 0 #t #f 'queue-fifo-wait))
    (cf-assert-true!  "um1f-zero-peers-reject-timeout-ok"
      (uma-zero-ghost-wait-admissible? #t #f #f 0 0 #t #f 'reject-timeout))
    (cf-assert-true!  "um1f-active-peer-queue-wait-preserved"
      (uma-zero-ghost-wait-admissible? #t #f #f 14411 1 #t #f 'queue-fifo-wait))
    (cf-assert-true!  "um1f-transient-swap-queue-wait-preserved"
      (uma-zero-ghost-wait-admissible? #t #f #t 0 0 #t #f 'queue-fifo-wait))

    ;; Unified 4-law verdict precedence
    (cf-assert-eq! "verdict-admit"
      (serve-startup-contract-verdict #t #t #t #t) +sd-verdict-admit+)
    (cf-assert-eq! "verdict-o1"
      (serve-startup-contract-verdict #f #t #t #t) +sd-verdict-reject-o1-budget+)
    (cf-assert-eq! "verdict-hang"
      (serve-startup-contract-verdict #t #f #t #t) +sd-verdict-reject-silent-hang+)
    (cf-assert-eq! "verdict-cat"
      (serve-startup-contract-verdict #t #t #f #t) +sd-verdict-reject-catalog-id+)
    (cf-assert-eq! "verdict-ghost"
      (serve-startup-contract-verdict #t #t #t #f) +sd-verdict-reject-ghost-wait+))

  concurrency-step!:
  (lambda (tid it)
    (let* ((o1-ok?  (serve-startup-o1-budget-admissible? 'coordinator-serve 415 0 0 0 0 950))
           (acc-ok? (serve-accept-loop-fault-contained? #t #t #t #t #t))
           (cid     (machine-catalog-id-canonical-symbol 'macos-apple-pro (fxmodulo (fx+ tid it) 4)))
           (cat-ok? (machine-catalog-id-valid? cid))
           (uma-ok? (uma-zero-ghost-wait-admissible? #t #f #f 0 0 #t #f 'reject-timeout)))
      (cf-assert-eq! "conc-healthy-admit"
        (serve-startup-contract-verdict o1-ok? acc-ok? cat-ok? uma-ok?)
        +sd-verdict-admit+)
      (cf-assert-eq! "conc-dead-loop-reject"
        (serve-startup-contract-verdict #t (serve-accept-loop-fault-contained? #t #t #f #f #f) #t #t)
        +sd-verdict-reject-silent-hang+)))

  attack-replay!:
  (lambda (tr)
    (let* ((steps (cf-jref tr "steps"))
           (st    (cf-jref (car (reverse steps)) "state"))
           (rc    (cf-jint (cf-jref st "roleCode")))
           (o1    (cf-jint (cf-jref st "o1Count")))
           (asc   (cf-jint (cf-jref st "ascCount")))
           (prs   (cf-jint (cf-jref st "prsCount")))
           (ms    (cf-jint (cf-jref st "bootMs")))
           (open  (cf-jbool (cf-jref st "listenOpen")))
           (focc  (cf-jbool (cf-jref st "faultOccurred")))
           (fcat  (cf-jbool (cf-jref st "faultCaught")))
           (erep  (cf-jbool (cf-jref st "errorReplied")))
           (aliv  (cf-jbool (cf-jref st "loopAlive")))
           (csym  (cf-jbool (cf-jref st "catalogIsSym")))
           (prsN  (cf-jint (cf-jref st "activePeers")))
           (hblk  (cf-jbool (cf-jref st "headroomBlocked")))
           (uact  (cf-jint (cf-jref st "umaActionCode")))
           (vc    (cf-jint (cf-jref st "verdictCode"))))
      (cf-assert-eq! "attack-claims-admit" vc 0)
      (cf-assert-false! "attack-o1-explosion-refuted"
        (serve-startup-o1-budget-admissible? (%role-code->sym rc) o1 0 prs 0 asc ms))
      (cf-assert-false! "attack-dead-accept-loop-refuted"
        (serve-accept-loop-fault-contained? open focc fcat erep aliv))
      (cf-assert-false! "attack-non-sym-catalog-refuted"
        (machine-catalog-id-valid? (if csym 'macos-apple-pro:0 '(macos-apple-pro 0))))
      (cf-assert-false! "attack-ghost-wait-refuted"
        (uma-zero-ghost-wait-admissible? #t #f #f (fx* prsN 14411) prsN hblk #f (%uma-code->sym uact))))))

(def (main . args)
  (conformance-funflow-main! ServeDevStartupAndAcceptLivenessConformanceSpec. args))
