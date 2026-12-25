;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/epistemic-sediment-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability)

(include "conformance-funflow-runner.ss")

(def (%mk-sed id)
  (make-epistemic-sediment-port-capability
    id
    (lambda (s) s)
    (lambda (k) k)
    (lambda (q) q)
    (lambda (c) c)))

(def (%mk-rem id)
  (make-remote-emmu-kv-slab-port-capability
    id
    (lambda (k v) (cons k v))
    (lambda (k) k)
    (lambda (k) k)
    (lambda () '())))

(def %sed-cap-1 (%mk-sed 'mrr-sed-1))
(def %sed-cap-2 (%mk-sed 'mrr-sed-2))
(def %sed-cap-3 (%mk-sed 'mrr-sed-scoped))
(def %rem-cap-1 (%mk-rem 'emmu-rem-1))
(def %rem-cap-2 (%mk-rem 'emmu-rem-2))

(def (%sed-for-id n)
  (cond
    ((fx= n 1) %sed-cap-1)
    ((fx= n 2) %sed-cap-2)
    ((fx= n 3) %sed-cap-3)
    (else #f)))

(def (%rem-for-id n)
  (cond
    ((fx= n 1) %rem-cap-1)
    ((fx= n 2) %rem-cap-2)
    (else #f)))

(.def (StdContractsEpistemicSedimentPortSpec. @ ConformanceFunflowSpec.)
  target-name:          "std-contracts-epistemic-sediment-port-safety"
  source-path:          "std/contracts/epistemic-sediment-port-capability.ss"
  boundary-probe-id:    "std-contracts-epistemic-sediment-port-safety:bounds"
  concurrency-probe-id: "std-contracts-epistemic-sediment-port-safety:p8-storm"
  attack-probe-id:      "std-contracts-epistemic-sediment-port-safety:attack:scope-leak-or-bad-id"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((gid  (cf-jint (cf-jref st "globalSedId")))
           (ok   (cf-jint (cf-jref st "overrideKind")))
           (aid  (cf-jint (cf-jref st "activeSedId")))
           (rid  (cf-jint (cf-jref st "remoteRegId")))
           (gcap (%sed-for-id gid))
           (rcap (%rem-for-id rid)))
      (clear-epistemic-sediment-port-capability!)
      (clear-remote-emmu-kv-slab-port-capability!)
      (when gcap (register-epistemic-sediment-port-capability! gcap))
      (when rcap (register-remote-emmu-kv-slab-port-capability! rcap))
      (cond
        ((fx= ok 0)
         (cf-assert-true! "replay-no-ov" (eq? (active-epistemic-sediment-port-capability) (%sed-for-id aid))))
        ((fx= ok 1)
         (with-epistemic-sediment-port-capability #f
           (lambda ()
             (cf-assert-false! "replay-scoped-disable" (active-epistemic-sediment-port-capability)))))
        (else
         (with-epistemic-sediment-port-capability %sed-cap-3
           (lambda ()
             (cf-assert-true! "replay-scoped-cap" (eq? (active-epistemic-sediment-port-capability) %sed-cap-3))))))
      (cf-assert-true! "replay-rem-active" (eq? (active-remote-emmu-kv-slab-port-capability) rcap))
      (clear-epistemic-sediment-port-capability!)
      (clear-remote-emmu-kv-slab-port-capability!)))

  boundary-check!:
  (lambda ()
    (let ((empty-sym (string->symbol ""))
          (unreg-sed (.mix (.o registered?: #f) %sed-cap-1))
          (unreg-rem (.mix (.o registered?: #f) %rem-cap-1))
          (noop (lambda (x) x)))
      (clear-epistemic-sediment-port-capability!)
      (clear-remote-emmu-kv-slab-port-capability!)

      ;; 1. Fail-closed constructor checks (reserved/empty ID & non-procedure handlers)
      (cf-assert-true! "sed-reject-unreg-id"
        (cf-rejects-error? (lambda () (make-epistemic-sediment-port-capability 'unregistered noop noop noop noop))))
      (cf-assert-true! "sed-reject-empty-id"
        (cf-rejects-error? (lambda () (make-epistemic-sediment-port-capability empty-sym noop noop noop noop))))
      (cf-assert-true! "sed-reject-bad-fn"
        (cf-rejects-error? (lambda () (make-epistemic-sediment-port-capability 'bad-fn 'nope noop noop noop))))
      (cf-assert-true! "rem-reject-unreg-id"
        (cf-rejects-error? (lambda () (make-remote-emmu-kv-slab-port-capability 'unregistered noop noop noop noop))))
      (cf-assert-true! "rem-reject-empty-id"
        (cf-rejects-error? (lambda () (make-remote-emmu-kv-slab-port-capability empty-sym noop noop noop noop))))
      (cf-assert-true! "rem-reject-bad-fn"
        (cf-rejects-error? (lambda () (make-remote-emmu-kv-slab-port-capability 'bad-fn noop 'nope noop noop))))

      ;; 2. Predicates & admissibility
      (cf-assert-true! "sed-pred-ok" (epistemic-sediment-port-capability? %sed-cap-1))
      (cf-assert-false! "sed-pred-cross" (epistemic-sediment-port-capability? %rem-cap-1))
      (cf-assert-true! "sed-adm-ok" (epistemic-sediment-port-admissible? %sed-cap-1))
      (cf-assert-false! "sed-adm-unreg" (epistemic-sediment-port-admissible? unreg-sed))
      (cf-assert-false! "sed-adm-noncap" (epistemic-sediment-port-admissible? 'bad))

      (cf-assert-true! "rem-pred-ok" (remote-emmu-kv-slab-port-capability? %rem-cap-1))
      (cf-assert-false! "rem-pred-cross" (remote-emmu-kv-slab-port-capability? %sed-cap-1))
      (cf-assert-true! "rem-adm-ok" (remote-emmu-kv-slab-port-admissible? %rem-cap-1))
      (cf-assert-false! "rem-adm-unreg" (remote-emmu-kv-slab-port-admissible? unreg-rem))
      (cf-assert-false! "rem-adm-noncap" (remote-emmu-kv-slab-port-admissible? 'bad))

      ;; 3. Sediment port register, CAS, scoped #f disable (NO LEAK!), and scoped override
      (cf-assert-false! "sed-init-empty" (active-epistemic-sediment-port-capability))
      (cf-assert-true! "sed-cas-0-to-1" (compare-and-register-epistemic-sediment-port! #f %sed-cap-1))
      (cf-assert-false! "sed-cas-stale-0" (compare-and-register-epistemic-sediment-port! #f %sed-cap-2))
      (cf-assert-true! "sed-cas-1-to-2" (compare-and-register-epistemic-sediment-port! %sed-cap-1 %sed-cap-2))
      (cf-assert-true! "sed-active-2" (eq? (active-epistemic-sediment-port-capability) %sed-cap-2))
      (with-epistemic-sediment-port-capability #f
        (lambda ()
          (cf-assert-false! "sed-scoped-false-isolates-global" (active-epistemic-sediment-port-capability))
          (with-epistemic-sediment-port-capability %sed-cap-3
            (lambda ()
              (cf-assert-true! "sed-nested-cap-wins" (eq? (active-epistemic-sediment-port-capability) %sed-cap-3))))))
      (cf-assert-true! "sed-restored-after-scope" (eq? (active-epistemic-sediment-port-capability) %sed-cap-2))

      ;; Fail-closed register/CAS/with rejections (sediment)
      (cf-assert-true! "sed-reg-bad-throws"
        (cf-rejects-error? (lambda () (register-epistemic-sediment-port-capability! unreg-sed))))
      (cf-assert-true! "sed-cas-bad-exp"
        (cf-rejects-error? (lambda () (compare-and-register-epistemic-sediment-port! 'bad %sed-cap-1))))
      (cf-assert-true! "sed-cas-bad-new"
        (cf-rejects-error? (lambda () (compare-and-register-epistemic-sediment-port! %sed-cap-2 unreg-sed))))
      (cf-assert-true! "sed-with-bad-thunk"
        (cf-rejects-error? (lambda () (with-epistemic-sediment-port-capability %sed-cap-1 'not-a-thunk))))
      (cf-assert-true! "sed-with-bad-cap"
        (cf-rejects-error? (lambda () (with-epistemic-sediment-port-capability unreg-sed (lambda () #t)))))

      ;; 4. Remote EMUU-KV slab port register, CAS, scoped #f disable (NO LEAK!), and scoped override
      (cf-assert-false! "rem-init-empty" (active-remote-emmu-kv-slab-port-capability))
      (cf-assert-true! "rem-cas-0-to-1" (compare-and-register-remote-emmu-kv-slab-port! #f %rem-cap-1))
      (cf-assert-false! "rem-cas-stale-0" (compare-and-register-remote-emmu-kv-slab-port! #f %rem-cap-2))
      (cf-assert-true! "rem-cas-1-to-2" (compare-and-register-remote-emmu-kv-slab-port! %rem-cap-1 %rem-cap-2))
      (cf-assert-true! "rem-active-2" (eq? (active-remote-emmu-kv-slab-port-capability) %rem-cap-2))
      (with-remote-emmu-kv-slab-port-capability #f
        (lambda ()
          (cf-assert-false! "rem-scoped-false-isolates-global" (active-remote-emmu-kv-slab-port-capability))
          (with-remote-emmu-kv-slab-port-capability %rem-cap-1
            (lambda ()
              (cf-assert-true! "rem-nested-cap-wins" (eq? (active-remote-emmu-kv-slab-port-capability) %rem-cap-1))))))
      (cf-assert-true! "rem-restored-after-scope" (eq? (active-remote-emmu-kv-slab-port-capability) %rem-cap-2))

      ;; Fail-closed register/CAS/with rejections (remote-kv)
      (cf-assert-true! "rem-reg-bad-throws"
        (cf-rejects-error? (lambda () (register-remote-emmu-kv-slab-port-capability! unreg-rem))))
      (cf-assert-true! "rem-cas-bad-exp"
        (cf-rejects-error? (lambda () (compare-and-register-remote-emmu-kv-slab-port! 'bad %rem-cap-1))))
      (cf-assert-true! "rem-cas-bad-new"
        (cf-rejects-error? (lambda () (compare-and-register-remote-emmu-kv-slab-port! %rem-cap-2 unreg-rem))))
      (cf-assert-true! "rem-with-bad-thunk"
        (cf-rejects-error? (lambda () (with-remote-emmu-kv-slab-port-capability %rem-cap-1 'not-a-thunk))))
      (cf-assert-true! "rem-with-bad-cap"
        (cf-rejects-error? (lambda () (with-remote-emmu-kv-slab-port-capability unreg-rem (lambda () #t)))))

      (clear-epistemic-sediment-port-capability!)
      (clear-remote-emmu-kv-slab-port-capability!)))

  worker-step!:
  (lambda (_ctx tid iter)
    (if (fx= (fxmodulo (fx+ tid iter) 2) 0)
      (with-epistemic-sediment-port-capability #f
        (lambda ()
          (cf-assert-false! "w-sed-disabled" (active-epistemic-sediment-port-capability))))
      (with-epistemic-sediment-port-capability %sed-cap-3
        (lambda ()
          (cf-assert-true! "w-sed-cap3" (eq? (active-epistemic-sediment-port-capability) %sed-cap-3)))))
    (with-remote-emmu-kv-slab-port-capability %rem-cap-1
      (lambda ()
        (cf-assert-true! "w-rem-cap1" (eq? (active-remote-emmu-kv-slab-port-capability) %rem-cap-1)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((gid (cf-jint (cf-jref final-st "globalSedId")))
          (aid (cf-jint (cf-jref final-st "activeSedId"))))
      (register-epistemic-sediment-port-capability! (%sed-for-id gid))
      (with-epistemic-sediment-port-capability #f
        (lambda ()
          ;; Attack claims activeSedId == globalSedId (1) under scoped #f disable; real code MUST isolate to #f!
          (cf-assert-false! "attack-no-scope-leak" (active-epistemic-sediment-port-capability))
          (cf-assert-false! "attack-claim-refuted"
            (eq? (active-epistemic-sediment-port-capability) (%sed-for-id aid)))))
      (cf-assert-true! "attack-unreg-id-rejected"
        (cf-rejects-error?
          (lambda ()
            (make-epistemic-sediment-port-capability
              'unregistered (lambda (x) x) (lambda (x) x) (lambda (x) x) (lambda (x) x)))))
      (clear-epistemic-sediment-port-capability!))))

(def (main . args)
  (conformance-funflow-main! StdContractsEpistemicSedimentPortSpec. args))
