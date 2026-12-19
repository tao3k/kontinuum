;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/quiescent-catalog-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o force-object)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/quiescent-catalog-capability)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%code->outcome c)
  (list-ref +quiescent-swap-outcomes+ (fx- c 1)))

(def (%mk-receipt adm? out route)
  (.o admitted?: adm?
      outcome: out
      selected-route: route
      epoch-id: 1
      fence-gen: 1
      evo-epoch: 1
      kv-reusable?: #t
      weight-reloads: 0
      torn-reads: 0
      pending?: #f
      snapshot: (.o gen: 1)))

(def (%mk-mock-cap id)
  (make-quiescent-catalog-capability
    id
    (lambda (x) (eq? x 'mock-coord))
    (lambda (init-mach pub?) (list 'coord init-mach pub?))
    (lambda (coord) (list 'snap coord))
    (lambda (coord) (list 'mach coord))
    (lambda (coord) (list 'open coord))
    (lambda (coord tb) (fx>= tb 0))
    (lambda (coord) #t)
    (lambda (coord) (list 'close coord))
    (lambda (coord mach dig pn ver? gain? jp exp-g wid kvt)
      (list 'commit dig pn ver? gain? jp exp-g wid kvt))
    (lambda (coord) (list 'tel coord))))

(def %shared-mock-cap (%mk-mock-cap 'test-quiescent-provider))

(.def (QuiescentCatalogCapSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "quiescent-catalog-capability-contract-and-dispatch-safety"
  source-path:          "std/contracts/quiescent-catalog-capability.ss"
  boundary-probe-id:    "quiescent-catalog-capability-contract-and-dispatch-safety:outcome-receipt-ctor-scope-and-commit-domain-bounds"
  concurrency-probe-id: "quiescent-catalog-capability-contract-and-dispatch-safety:concurrent-8thread-quiescent-cap-scoped-dispatch-storm"
  attack-probe-id:      "quiescent-catalog-capability-contract-and-dispatch-safety:attack:unregistered-id-neg-tool-bit-or-jitter-overflow-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((oc  (cf-jint (cf-jref st "outcomeCode")))
           (adm (cf-jbool (cf-jref st "admitted")))
           (tb  (cf-jint (cf-jref st "toolBit")))
           (jp  (cf-jint (cf-jref st "jitterPct")))
           (wid (cf-jint (cf-jref st "weightsId")))
           (kvt (cf-jint (cf-jref st "kvTokens")))
           (out (%code->outcome oc))
           (rec (%mk-receipt adm out 'route-a)))
      (cf-assert-true! "replay-out-sym" (and (quiescent-swap-outcome-symbol? out) (element? QuiescentSwapOutcomeSymbol out)))
      (cf-assert-true! "replay-rec-valid" (quiescent-swap-receipt-valid? rec))
      (with-quiescent-catalog-capability %shared-mock-cap
        (lambda ()
          (cf-assert-true! "replay-coord-ok" (and (quiescent-cap-coordinator? 'mock-coord)
                                                  (element? QuiescentCatalogCoordinatorHandleType 'mock-coord)))
          (cf-assert-true! "replay-tool-ok" (quiescent-cap-stage-tool! 'mock-coord tb))
          (let ((res (quiescent-cap-stage-or-commit! 'mock-coord 'm1
                       artifact-digest: "sha256:ok" promoted-op-count: 2 verified?: #t pareto-gain?: #t
                       host-jitter-pct: jp expected-base-gen: 1 producer-weights-id: wid kv-token-count: kvt)))
            (cf-assert-eq! "replay-commit-tag" (car res) 'commit))))))

  boundary-check!:
  (lambda ()
    ;; 1. Closed outcome symbols & receipt polarity consistency
    (for-each (lambda (o) (cf-assert-true! "out-ok" (and (quiescent-swap-outcome-symbol? o) (element? QuiescentSwapOutcomeSymbol o))))
              +quiescent-swap-outcomes+)
    (cf-assert-false! "out-bad" (or (quiescent-swap-outcome-symbol? 'bogus-outcome) (element? QuiescentSwapOutcomeSymbol 'bogus-outcome)))
    (cf-assert-true! "rec-admitted-ok" (quiescent-swap-receipt-valid? (%mk-receipt #t 'committed-quiescent 'r1)))
    (cf-assert-true! "rec-rejected-ok" (quiescent-swap-receipt-valid? (%mk-receipt #f 'rejected-unsafe 'r1)))
    (cf-assert-false! "rec-polarity-mismatch-1" (quiescent-swap-receipt-valid? (%mk-receipt #t 'rejected-unsafe 'r1)))
    (cf-assert-false! "rec-polarity-mismatch-2" (quiescent-swap-receipt-valid? (%mk-receipt #f 'committed-quiescent 'r1)))
    (cf-assert-false! "rec-empty-route" (quiescent-swap-receipt-valid? (%mk-receipt #t 'committed-quiescent '||)))
    (cf-assert-false! "rec-non-obj" (quiescent-swap-receipt-valid? 'not-a-receipt))

    ;; 2. Constructor & registration fail-closed guards
    (cf-assert-true! "cap-inst" (quiescent-catalog-capability? %shared-mock-cap))
    (cf-assert-false! "cap-non-inst" (quiescent-catalog-capability? (.o slice-name: 'quiescent.catalog)))
    (cf-assert-rejects! "ctor-empty-id"
      (lambda () (%mk-mock-cap '||)))
    (cf-assert-rejects! "ctor-unreg-id"
      (lambda () (%mk-mock-cap 'unregistered)))
    (cf-assert-rejects! "ctor-nonproc"
      (lambda ()
        (make-quiescent-catalog-capability
          'bad-p 'not-a-proc values values values values values values values values values)))
    (cf-assert-rejects! "reg-non-cap" (lambda () (register-quiescent-catalog-capability! (.o slice-name: 'quiescent.catalog))))
    (cf-assert-rejects! "with-non-cap" (lambda () (with-quiescent-catalog-capability 'bogus (lambda () 1))))
    (cf-assert-rejects! "with-non-thunk" (lambda () (with-quiescent-catalog-capability %shared-mock-cap 'not-a-thunk)))

    ;; 3. Scoped override dispatch & fail-closed domain guards
    (with-quiescent-catalog-capability %shared-mock-cap
      (lambda ()
        (cf-assert-true! "coord-pred-t" (quiescent-cap-coordinator? 'mock-coord))
        (cf-assert-false! "coord-pred-f" (quiescent-cap-coordinator? 'other))
        (cf-assert-eq! "mk-coord" (car (quiescent-cap-make-coordinator initial-machine: 'm0 publish-process-wide?: #t)) 'coord)
        (cf-assert-eq! "snap" (car (quiescent-cap-active-snapshot 'mock-coord)) 'snap)
        (cf-assert-eq! "mach" (car (quiescent-cap-active-machine 'mock-coord)) 'mach)
        (cf-assert-eq! "open" (car (quiescent-cap-open-turn! 'mock-coord)) 'open)
        (cf-assert-true! "stage-tool-0" (quiescent-cap-stage-tool! 'mock-coord 0))
        (cf-assert-true! "close-think" (quiescent-cap-close-think! 'mock-coord))
        (cf-assert-eq! "close-turn" (car (quiescent-cap-close-turn! 'mock-coord)) 'close)
        (cf-assert-eq! "tel" (car (quiescent-cap-telemetry 'mock-coord)) 'tel)
        (cf-assert-rejects! "mk-coord-bad-pub" (lambda () (quiescent-cap-make-coordinator publish-process-wide?: 'yes)))
        (cf-assert-rejects! "stage-tool-neg" (lambda () (quiescent-cap-stage-tool! 'mock-coord -1)))
        (cf-assert-rejects! "commit-bad-dig" (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 artifact-digest: 123)))
        (cf-assert-rejects! "commit-neg-prom" (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 promoted-op-count: -1)))
        (cf-assert-rejects! "commit-bad-ver" (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 verified?: 'yes)))
        (cf-assert-rejects! "commit-jitter-oob" (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 host-jitter-pct: 101)))
        (cf-assert-rejects! "commit-jitter-neg" (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 host-jitter-pct: -1)))
        (cf-assert-rejects! "commit-expgen-0" (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 expected-base-gen: 0)))
        (cf-assert-rejects! "commit-wid-0" (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 producer-weights-id: 0)))
        (cf-assert-rejects! "commit-kv-neg" (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 kv-token-count: -1))))))

  worker-setup:
  (lambda ()
    (force-object %shared-mock-cap)
    #t)

  worker-step!:
  (lambda (_ctx _w i)
    (with-quiescent-catalog-capability %shared-mock-cap
      (lambda ()
        (cf-assert-true! "conc-coord" (quiescent-cap-coordinator? 'mock-coord))
        (cf-assert-true! "conc-tool" (quiescent-cap-stage-tool! 'mock-coord i))
        (cf-assert-true! "conc-rec-ok" (quiescent-swap-receipt-valid? (%mk-receipt #t 'committed-quiescent 'conc-r)))
        (cf-assert-true! "conc-jitter-rej"
          (cf-rejects-error? (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 host-jitter-pct: 105)))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((oc  (cf-jint (cf-jref final-st "outcomeCode")))
          (adm (cf-jbool (cf-jref final-st "admitted")))
          (tb  (cf-jint (cf-jref final-st "toolBit")))
          (jp  (cf-jint (cf-jref final-st "jitterPct")))
          (wid (cf-jint (cf-jref final-st "weightsId")))
          (kvt (cf-jint (cf-jref final-st "kvTokens")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< tb 0) (fx< jp 0) (fx> jp 100) (fx<= wid 0) (fx< kvt 0) (and adm (fx>= oc 5)))
        (with-quiescent-catalog-capability %shared-mock-cap
          (lambda ()
            (cf-assert-false! "attack-receipt-polarity"
              (quiescent-swap-receipt-valid? (%mk-receipt #t (%code->outcome oc) 'atk-r)))
            (cf-assert-rejects! "attack-neg-tool-bit"
              (lambda () (quiescent-cap-stage-tool! 'mock-coord tb)))
            (cf-assert-rejects! "attack-jitter-oob"
              (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 host-jitter-pct: jp)))
            (cf-assert-rejects! "attack-wid-0"
              (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 producer-weights-id: wid)))
            (cf-assert-rejects! "attack-kv-neg"
              (lambda () (quiescent-cap-stage-or-commit! 'mock-coord 'm1 kv-token-count: kvt)))))))))

(def (main . args)
  (conformance-funflow-main! QuiescentCatalogCapSafetySpec. args))
