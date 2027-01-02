;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/clos_contract_protocol_and_bundle_safety_spec.qnt`
;;; to REAL `std/contracts/protocols.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defgeneric .defmethod .defmethod-bundle prototype)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/protocols)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))
(def (itf-not-unsafe v msg) (when (eq? v #t) (error msg)))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

;; Dedicated test generic, bundle, and guarded engine prototype
(.defgeneric %cpb-test-tags (engine)
  (protocol +std-contract-protocol+)
  (method-combination policy-append))

(.defmethod-bundle %cpb-sample-bundle +std-contract-protocol+
  (.defmethod (%cpb-test-tags (e (prototype ContractProtocolMixin.)))
    (qualifier policy-append)
    '(cpb-bundle-ok)))

(.def (GuardedTestEngine. self [ContractProtocolMixin.])
  feature-name: 'guarded-test-engine
  implementation-name: 'guarded-test-impl
  zero-ulp-exact?: #t
  allow-run?: #t)

(define-yuanxu-feature-spec cpb-demo
  (scope-id: 'cpb-demo-scope)
  (slot-name: 'cpb-demo-slot)
  (feature: 'guarded-test-engine)
  (implementation: 'guarded-test-impl)
  (engine-slot: engine)
  (engine: GuardedTestEngine.))

(.defmethod (engine-contract-admissible? (e (prototype GuardedTestEngine.)) ctx)
  (qualifier (contract-and))
  (and (.@ e allow-run?) (not (eq? ctx 'deny))))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (when (or (not (list? states)) (null? states))
          (error "ITF trace missing states" path))
        (for-each
          (lambda (st)
            (let ((ec (itf-int (jref st "executedCount")))
                  (rj (itf-int (jref st "rejectedCount")))
                  (ab (itf-int (jref st "activatedBundles")))
                  (da (itf-int (jref st "duplicateActivations")))
                  (un (jref st "unsafeDispatch")))
              (itf-not-unsafe un "clos-contract-protocol unsafeDispatch")
              (unless (and (fx>= ec 0) (fx>= rj 0)
                           (fx>= ab 0) (fx<= ab 8)
                           (fx= da 0))
                (error "ITF state violates clos-contract-protocol invariants" st))))
          states)))))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (act (jstr step "action"))
               (un (jref st "unsafeDispatch")))
          (when (or (eq? un #t)
                    (equal? act "buggy_admit_empty_symbol_malformed_lens_or_duplicate_bundle"))
            (unless (raises? (lambda ()
                               (activate-contract-bundle-once!
                                 (string->symbol "") %cpb-test-tags$clos-generic %cpb-sample-bundle)))
              (error "attack succeeded: empty bundle-id admitted"))
            (unless (raises? (lambda () (derive-prototype-with-slots GuardedTestEngine. '(bad-entry))))
              (error "attack succeeded: malformed slot alist admitted"))
            (let ((rej (engine-execute GuardedTestEngine. 'deny)))
              (unless (and (lifecycle-result? rej)
                           (not (lifecycle-result-admitted? rej))
                           (eq? (lifecycle-result-reason rej) 'guard-rejected))
                (error "attack succeeded: guard-rejected execution bypassed")))
            (emit-refute-probe! "backward-refute" "clos-contract-protocol-and-bundle-safety:attack:empty-bundle-id-guard-bypass-or-duplicate-activation")
            (displayln "CONFORMANCE-ATTACK-REJECTED empty-bundle-id-guard-bypass-or-duplicate-activation")
            (exit 1))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (check-boundary-probes!)
  ;; 1. Fail-closed contract-and, policy-append, epistemic-lifecycle, and 2-arg engine-specialize
  (let* ((ok-res (engine-execute GuardedTestEngine. 'ok-payload))
         (deny-res (engine-execute GuardedTestEngine. 'deny))
         (disabled (.o (:: self [GuardedTestEngine.]) allow-run?: #f))
         (dis-res (engine-execute disabled 'ok-payload))
         (sp-base (engine-specialize GuardedTestEngine. ServingRegimeBase.))
         (sp-epi  (engine-specialize GuardedTestEngine. EpistemicServingRegime.))
         (sp-cold (engine-specialize GuardedTestEngine. ColdNoveltyServingRegime.))
         (sp-rec  (engine-specialize GuardedTestEngine. RecurrentBarrierServingRegime.))
         (caps    (engine-capabilities GuardedTestEngine.))
         (tags    (engine-extension-tags GuardedTestEngine.)))
    (unless (and (lifecycle-result-admitted? ok-res)
                 (eq? (lifecycle-result-reason ok-res) 'identity)
                 (not (lifecycle-result-admitted? deny-res))
                 (eq? (lifecycle-result-reason deny-res) 'guard-rejected)
                 (not (engine-contract-admissible? disabled 'ok-payload))
                 (not (lifecycle-result-admitted? dis-res))
                 (eq? (cdr (assq 'strategy sp-base)) 'standard-exact)
                 (eq? (cdr (assq 'strategy sp-epi)) 'forced-first-epistemic-bypass)
                 (eq? (cdr (assq 'strategy sp-cold)) 'direct-fast-bypass-zero-probe-tax)
                 (eq? (cdr (assq 'strategy sp-rec)) 'fail-closed-recurrent-sync-barrier)
                 (equal? caps '(guarded-test-engine))
                 (equal? tags '(contract-protocol-verified))
                 (eq? (.@ CpbDemoFeature. feature) 'guarded-test-engine)
                 (eq? (.@ CpbDemoFeature. engine) GuardedTestEngine.)
                 CpbDemoScopeType)
      (error "CLOS-MOP method combination or specialization mismatch")))

  ;; 2. Reactive slot-read observer, functional slot-lens derivation, and causal cone
  (let-values (((val deps) (trace-slot-dependencies
                             (lambda () (list (.@ GuardedTestEngine. feature-name)
                                              (.@ GuardedTestEngine. zero-ulp-exact?))))))
    (let* ((derived (derive-prototype-with-slots
                      GuardedTestEngine.
                      '((feature-name . derived-engine) (allow-run? . #f)))))
      (unless (and (equal? val '(guarded-test-engine #t))
                   (memq 'feature-name deps)
                   (memq 'zero-ulp-exact? deps)
                   (causal-cone-affected? deps '(other feature-name))
                   (not (causal-cone-affected? deps '(unrelated-a unrelated-b)))
                   (eq? (.@ derived feature-name) 'derived-engine)
                   (eq? (.@ GuardedTestEngine. feature-name) 'guarded-test-engine)
                   (not (.@ derived allow-run?))
                   (.@ GuardedTestEngine. allow-run?))
        (error "reactive lens or causal-cone mismatch"))))

  ;; 3. Idempotent once-only bundle activation
  (let ((bid 'cpb-boundary-once-bundle))
    (unless (and (not (contract-bundle-activated? bid))
                 (eq? (activate-contract-bundle-once! bid %cpb-test-tags$clos-generic %cpb-sample-bundle) #t)
                 (contract-bundle-activated? bid)
                 (eq? (activate-contract-bundle-once! bid %cpb-test-tags$clos-generic %cpb-sample-bundle) #f)
                 (equal? (%cpb-test-tags GuardedTestEngine.) '(cpb-bundle-ok)))
      (error "idempotent bundle activation mismatch")))

  ;; 4. All negative fail-closed boundaries
  (for-each
    (lambda (fn)
      (unless (raises? fn)
        (error "invalid std/contracts/protocols call wrongly accepted")))
    (list
      (lambda () (trace-slot-dependencies "not-a-proc"))
      (lambda () (derive-prototype-with-lens "not-obj" 'a 1))
      (lambda () (derive-prototype-with-lens GuardedTestEngine. (string->symbol "") 1))
      (lambda () (derive-prototype-with-slots "not-obj" '((a . 1))))
      (lambda () (derive-prototype-with-slots GuardedTestEngine. (cons '(a . 1) 'improper)))
      (lambda () (derive-prototype-with-slots GuardedTestEngine. '(not-a-pair)))
      (lambda () (derive-prototype-with-slots GuardedTestEngine. (list (cons (string->symbol "") 1))))
      (lambda () (causal-cone-affected? '(a) (cons 'b 'improper)))
      (lambda () (activate-contract-bundle-once! (string->symbol "") %cpb-test-tags$clos-generic %cpb-sample-bundle))
      (lambda () (activate-contract-bundle-once! 'cpb-bad-1 #f %cpb-sample-bundle))
      (lambda () (activate-contract-bundle-once! 'cpb-bad-2 %cpb-test-tags$clos-generic #f))))

  (emit-refute-probe! "boundary" "clos-contract-protocol-and-bundle-safety:method-combinations-lenses-causal-cone-and-bundles"))

(def (check-concurrency-probe!)
  ;; 8-thread race on the SAME bundle-id must yield EXACTLY 1 winner (#t) and 7 losers (#f)!
  (let* ((race-id 'cpb-8thread-race-bundle)
         (winners (make-atomic-box 0))
         (errors (make-vector 8 #f))
         (threads
           (let lp ((tid 0) (acc '()))
             (if (fx>= tid 8)
               (reverse acc)
               (let ((my-id tid))
                 (lp (fx+ tid 1)
                     (cons
                       (spawn
                         (lambda ()
                           (with-catch
                             (lambda (e) (vector-set! errors my-id e))
                             (lambda ()
                               (when (activate-contract-bundle-once!
                                       race-id %cpb-test-tags$clos-generic %cpb-sample-bundle)
                                 (let lp-inc ()
                                   (let ((cur (atomic-box-ref winners (memory-order acquire))))
                                     (unless (eq? (atomic-box-compare-and-swap!
                                                    winners cur (fx+ cur 1) (memory-order acquire-release))
                                                  cur)
                                       (lp-inc)))))
                               (let loop ((k 0))
                                 (when (fx< k 20)
                                   (let* ((d (.o (:: self [GuardedTestEngine.])
                                               allow-run?: (fx= (fxmodulo k 2) 0)))
                                          (r (engine-execute d 'ok))
                                          (l (derive-prototype-with-lens
                                               GuardedTestEngine. 'allow-run? (fx= (fxmodulo k 2) 0))))
                                     (unless (and (eq? (lifecycle-result-admitted? r) (fx= (fxmodulo k 2) 0))
                                                  (eq? (.@ l allow-run?) (fx= (fxmodulo k 2) 0))
                                                  (.@ GuardedTestEngine. allow-run?))
                                       (error "concurrent lifecycle dispatch mismatch"))
                                     (unless (contract-bundle-activated? race-id)
                                       (error "concurrent bundle activation lost")))
                                   (loop (fx+ k 1))))))))
                       acc)))))))
    (for-each thread-join! threads)
    (let lp ((i 0))
      (when (fx< i 8)
        (let ((e (vector-ref errors i)))
          (when e (raise e)))
        (lp (fx+ i 1))))
    (unless (fx= (atomic-box-ref winners (memory-order acquire)) 1)
      (error "expected exactly 1 winner across 8-thread bundle race"
             (atomic-box-ref winners (memory-order acquire)))))
  (emit-refute-probe! "concurrency" "clos-contract-protocol-and-bundle-safety:concurrent-8thread-dispatch-lens-and-bundle-race-storm"))

(def (main . args)
  (cond
    ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
     (run-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
    ((and (pair? args) (equal? (car args) "--batch-traces"))
     (for-each replay-one-itf-trace! (cdr args))
     (check-boundary-probes!)
     (check-concurrency-probe!)
     (displayln "CONFORMANCE-OK clos-contract-protocol-and-bundle-safety"))
    ((pair? args)
     (replay-one-itf-trace! (car args))
     (check-boundary-probes!)
     (check-concurrency-probe!)
     (displayln "CONFORMANCE-OK clos-contract-protocol-and-bundle-safety"))
    (else
     (check-boundary-probes!)
     (check-concurrency-probe!)
     (displayln "CONFORMANCE-OK clos-contract-protocol-and-bundle-safety"))))
