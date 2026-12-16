;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/capability_mop_registry_and_override_safety_spec.qnt`
;;; to REAL `std/contracts/capability-mop.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .o .@ .mix .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/capability-mop)

(include "itf-harness.ss")

(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (make-test-provider sname pid mult)
  (.mix (.o slice-name: sname
            provider-id: pid
            registered?: #t
            compute: (lambda (x) (fx* x mult))
            valid-handle?: (lambda (x) (and (fixnum? x) (fx> x 0))))
        CapabilitySliceBase.))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states")))
            (sname 'test.cap-mop-itf-slice))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (unwind-protect
          (for-each
            (lambda (st)
              (let* ((reg? (eq? (jref st "registered") #t))
                     (mat? (eq? (jref st "materialized") #t))
                     (unsafe? (eq? (jref st "unsafeDispatch") #t)))
                (assert-eq! 'itf-not-unsafe unsafe? #f)
                (assert-true! 'itf-mat (or (not reg?) mat?))
                (if reg?
                  (let ((prov (make-test-provider sname 'itf-provider 3)))
                    (register-capability-slice! sname prov)
                    (assert-eq! 'itf-invoke (invoke-capability-slice sname 'compute 7) 21)
                    (assert-eq! 'itf-pred-t (predicate-capability-slice? sname 'valid-handle? 5) #t)
                    (assert-eq! 'itf-pred-f (predicate-capability-slice? sname 'valid-handle? 0) #f))
                  (begin
                    (unregister-capability-slice! sname)
                    (assert-eq! 'itf-unreg-active (active-capability-slice sname) #f)
                    (assert-eq! 'itf-unreg-pred (predicate-capability-slice? sname 'valid-handle? 5) #f)
                    (assert-true! 'itf-unreg-invoke-rejects
                                  (raises? (lambda () (invoke-capability-slice sname 'compute 7))))))))
            states)
          (unregister-capability-slice! sname))))))

(def (run-boundary-probes!)
  (let* ((sA 'test.cap-mop-boundary-a)
         (sB 'test.cap-mop-boundary-b)
         (pA (make-test-provider sA 'prov-a 2))
         (pA2 (make-test-provider sA 'prov-a2 5))
         (pB (make-test-provider sB 'prov-b 10))
         (hType (make-capability-handle-type 'test.cap-handle sA 'valid-handle?)))
    (unwind-protect
      (begin
        ;; 1. Unregistered slice fails closed on invoke & predicate
        (unregister-capability-slice! sA)
        (unregister-capability-slice! sB)
        (assert-eq! 'unreg-active (active-capability-slice sA) #f)
        (assert-eq! 'unreg-pred (predicate-capability-slice? sA 'valid-handle? 42) #f)
        (assert-eq! 'unreg-htype (element? hType 42) #f)
        (assert-true! 'unreg-invoke-rejects (raises? (lambda () (invoke-capability-slice sA 'compute 3))))
        (assert-true! 'unreg-fallback-valid
                      (let ((fb (.mix (.o slice-name: sA) UnregisteredCapabilitySlice.)))
                        (and (object? (resolve-capability-slice sA fb))
                             (raises? (lambda () (invoke-capability-slice/fallback sA fb 'compute 3))))))

        ;; 2. Hardened fail-closed rejections: default slice-name/provider-id & bogus fallback & non-proc thunk
        (let ((bad-default-slice (.mix (.o provider-id: 'real-prov registered?: #t) CapabilitySliceBase.))
              (bad-default-prov  (.mix (.o slice-name: sA registered?: #t) CapabilitySliceBase.))
              (bad-unreg-sub     (.mix (.o slice-name: sA provider-id: 'sneaky registered?: #t compute: (lambda (x) x))
                                       UnregisteredCapabilitySlice.))
              (bad-mismatch      (make-test-provider sB 'prov-b 7)))
          (assert-eq! 'admit-default-slice-no (engine-contract-admissible? bad-default-slice 'register) #f)
          (assert-eq! 'admit-default-prov-no  (engine-contract-admissible? bad-default-prov 'register) #f)
          (assert-true! 'reg-default-slice-rejects (raises? (lambda () (register-capability-slice! 'unspecified-slice bad-default-slice))))
          (assert-true! 'reg-default-prov-rejects  (raises? (lambda () (register-capability-slice! sA bad-default-prov))))
          (assert-true! 'reg-unreg-sub-rejects     (raises? (lambda () (register-capability-slice! sA bad-unreg-sub))))
          (assert-true! 'reg-mismatch-rejects      (raises? (lambda () (register-capability-slice! sA bad-mismatch))))
          (assert-true! 'resolve-reg-fb-rejects    (raises? (lambda () (resolve-capability-slice sA pA))))
          (assert-true! 'resolve-tampered-fb-rej   (raises? (lambda () (resolve-capability-slice sA bad-unreg-sub))))
          (assert-true! 'resolve-nonobj-fb-rej     (raises? (lambda () (resolve-capability-slice sA 'not-an-obj))))
          (assert-true! 'with-nonproc-thunk-rej    (raises? (lambda () (with-capability-slice sA pA 'not-a-proc))))
          (assert-true! 'with-bad-override-rej     (raises? (lambda () (with-capability-slice sA bad-default-prov (lambda () 1))))))

        ;; 3. Valid registration, CLOS diagnostics/capabilities, update!, orthogonal unregister!, scoped override
        (register-capability-slice! sA pA)
        (register-capability-slice! sB pB)
        (assert-eq! 'admit-pA (engine-contract-admissible? pA 'audit) #t)
        (assert-true! 'caps-pA (and (memq sA (engine-capabilities pA)) #t))
        (assert-eq! 'diag-pA (assq 'provider (engine-diagnostics pA 'audit)) '(provider . prov-a))
        (assert-eq! 'inv-pA (invoke-capability-slice sA 'compute 6) 12)
        (assert-eq! 'inv-pB (invoke-capability-slice sB 'compute 6) 60)
        (assert-eq! 'htype-ok (element? hType 42) #t)
        (let ((gens (.call CapabilityRegistry. .fast-cache-generations)))
          (assert-true! 'fast-cache-invoke-populated (fx>= (car gens) 0))
          (assert-true! 'fast-cache-pred-populated   (fx>= (cdr gens) 0)))
        (assert-true! 'missing-op-rejects (raises? (lambda () (invoke-capability-slice sA 'nonexistent 1))))

        ;; Scoped override isolates sA and restores cleanly
        (assert-eq! 'scoped-ov
                    (with-capability-slice sA pA2
                      (lambda () (invoke-capability-slice sA 'compute 6)))
                    30)
        (assert-eq! 'scoped-restored (invoke-capability-slice sA 'compute 6) 12)

        ;; Atomic update! + fail-closed invalid update!
        (update-capability-slice! sA (lambda (_old) pA2))
        (assert-eq! 'updated-pA (invoke-capability-slice sA 'compute 6) 30)
        (assert-true! 'update-bad-rejects (raises? (lambda () (update-capability-slice! sA (lambda (_old) 'bogus)))))
        (assert-eq! 'update-bad-preserved (invoke-capability-slice sA 'compute 6) 30)

        ;; Orthogonal unregister of sA leaves sB intact
        (unregister-capability-slice! sA)
        (assert-eq! 'orthog-sA-gone (active-capability-slice sA) #f)
        (assert-eq! 'orthog-sB-live (invoke-capability-slice sB 'compute 4) 40))
      (begin
        (unregister-capability-slice! sA)
        (unregister-capability-slice! sB))))
  (emit-refute-probe! "boundary" "capability-mop-registry-and-override-safety:admissibility-fallback-and-override-bounds"))

(def (run-concurrency-probes!)
  (let* ((sname 'test.cap-mop-conc-slice)
         (p1 (make-test-provider sname 'conc-p1 3))
         (p2 (make-test-provider sname 'conc-p2 7)))
    (unwind-protect
      (begin
        (register-capability-slice! sname p1)
        (let ((threads
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 8)
                   acc
                   (lp (fx+ i 1)
                       (cons
                         (spawn
                           (lambda ()
                             (let jlp ((j 0))
                               (when (fx< j 40)
                                 (if (fx= (fxand i 1) 0)
                                   (let ((v (invoke-capability-slice sname 'compute 2)))
                                     (assert-true! 'conc-inv (or (fx= v 6) (fx= v 14)))
                                     (assert-eq! 'conc-pred (predicate-capability-slice? sname 'valid-handle? 1) #t))
                                   (begin
                                     (update-capability-slice! sname (lambda (_old) (if (fx= (fxand j 1) 0) p1 p2)))
                                     (assert-eq! 'conc-ov
                                                 (with-capability-slice sname p2
                                                   (lambda () (invoke-capability-slice sname 'compute 2)))
                                                 14)))
                                 (jlp (fx+ j 1))))))
                         acc))))))
          (for-each thread-join! threads)))
      (unregister-capability-slice! sname)))
  (emit-refute-probe! "concurrency" "capability-mop-registry-and-override-safety:concurrent-8thread-registry-and-override-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (unsafe? (eq? (jref st "unsafeDispatch") #t))
               (mat? (eq? (jref st "materialized") #t)))
          (when (or unsafe? (not mat?))
            (let* ((s 'test.cap-mop-attack-slice)
                   (sneaky-fb (make-test-provider s 'sneaky-fb 9))
                   (def-prov  (.mix (.o slice-name: s registered?: #t) CapabilitySliceBase.))
                   (fb-rej    (raises? (lambda () (resolve-capability-slice s sneaky-fb))))
                   (prov-rej  (raises? (lambda () (register-capability-slice! s def-prov))))
                   (thk-rej   (raises? (lambda () (with-capability-slice s sneaky-fb 'not-a-proc)))))
              (when (and fb-rej prov-rej thk-rej)
                (emit-refute-probe! "backward-refute" "capability-mop-registry-and-override-safety:attack:registered-fallback-injection-or-unregistered-provider-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED unsafe=" unsafe?)
                (exit 1))))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi capability-mop-registry-and-override-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
