;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF conformance, attack-replay, boundary, and 8-thread SMP
;;; concurrency oracle for `profiles/inference/model-graph-families.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .mix .o .@)
        :tao3k/kontinuum/profiles/inference/model-graph-contract
        :tao3k/kontinuum/profiles/inference/model-graph-families)

(include "itf-harness.ss")

(def (itf-not-unsafe st)
  (let ((u (jref st "unsafeObserved")))
    (when (eq? u #t)
      (error "ITF unsafeObserved=true"))))

(def (itf-assert-true label v)
  (unless v (error (string-append "assertion failed: " label))))

(def (itf-assert-false label v)
  (when v (error (string-append "assertion failed (expected #f): " label))))

(def (itf-assert-eq label a b)
  (unless (equal? a b)
    (error (string-append "assertion failed: " label) a b)))

(def (itf-rejects-error? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (check-boundary-guards!)
  ;; 1. Built-in declarative family prototypes are all admissible
  (for-each
    (lambda (p)
      (itf-assert-true "builtin-proto-admissible" (model-graph-contract-admissible? p)))
    (list QwenBase. Qwen2Profile. Qwen3Profile. Qwen35Profile. Qwen4Profile. GemmaBase. Gemma4Profile.))

  ;; 2. Register, resolve, list, scoped override, unwind, unregister lifecycle
  (let ((arch 'itf-test-family-v1))
    (unregister-model-graph-family! arch)
    (itf-assert-false "unreg-resolve" (resolve-model-graph-family arch))
    (itf-assert-false "unreg-override" (resolve-model-graph-family-override arch))
    (let ((reg (register-model-graph-family! "itf-test-family-v1" Qwen3Profile. 'itf-prov)))
      (itf-assert-eq "reg-returns-proto" (.@ reg arch) (.@ Qwen3Profile. arch))
      (let ((got (resolve-model-graph-family arch)))
        (itf-assert-true "reg-resolved" (not (not got)))
        (itf-assert-eq "reg-resolved-arch" (.@ got arch) (.@ Qwen3Profile. arch)))
      (itf-assert-true "listed-in-snapshot"
        (not (not (assq arch (registered-model-graph-families)))))
      ;; Scoped override shadows atomic registry, unwinds cleanly on normal exit & exception
      (let ((ov-val
             (with-model-graph-family arch Gemma4Profile.
               (lambda ()
                 (let ((ov (resolve-model-graph-family-override arch))
                       (res (resolve-model-graph-family arch)))
                   (itf-assert-true "ov-bound" (not (not ov)))
                   (itf-assert-eq "ov-is-gemma4" (.@ ov arch) (.@ Gemma4Profile. arch))
                   (itf-assert-eq "res-is-gemma4" (.@ res arch) (.@ Gemma4Profile. arch))
                   'scoped-ok)))))
        (itf-assert-eq "ov-result" ov-val 'scoped-ok))
      (itf-assert-false "ov-unwound" (resolve-model-graph-family-override arch))
      (itf-assert-eq "post-ov-back-to-qwen3" (.@ (resolve-model-graph-family arch) arch) (.@ Qwen3Profile. arch))
      ;; Exception inside scoped override still unwinds
      (itf-assert-true "ov-exn-caught"
        (itf-rejects-error?
          (lambda ()
            (with-model-graph-family arch Qwen4Profile.
              (lambda () (error "boom-scoped"))))))
      (itf-assert-false "ov-exn-unwound" (resolve-model-graph-family-override arch))
      (unregister-model-graph-family! arch)
      (itf-assert-false "post-unreg-gone" (resolve-model-graph-family arch))))

  ;; 2b. Uppercase ASCII arch identifier acceptance (covers #\A..#\Z range)
  (let ((upper-arch 'Qwen3-Custom_V1))
    (unregister-model-graph-family! upper-arch)
    (let ((reg (register-model-graph-family! "Qwen3-Custom_V1" Qwen3Profile. 'itf-prov-upper)))
      (itf-assert-eq "upper-reg-arch" (.@ reg arch) (.@ Qwen3Profile. arch))
      (itf-assert-true "upper-resolved" (not (not (resolve-model-graph-family upper-arch))))
      (unregister-model-graph-family! upper-arch)))

  ;; 3. Fail-closed arch identifier guards (no ghost empty/traversal/control registrations)
  (for-each
    (lambda (bad-arch)
      (itf-assert-true "bad-arch-rejected"
        (itf-rejects-error? (lambda () (make-model-graph-family-capability bad-arch Qwen3Profile.)))))
    (list "" (string->symbol "") 'unspecified "unspecified" ".leadingdot"
          "a..b" "a/b" "a b" (make-string 129 #\a) 12345))

  ;; 4. Fail-closed inadmissible ModelGraphContract prototype & invalid provider-id / thunk
  (let ((bad-mode (.mix (.o residual-mode: "bogus-mode") Qwen3Profile.))
        (bad-gdn  (.mix (.o gdn-nk: 4 gdn-nv: 5) Qwen35Profile.))
        (bad-soft (.mix (.o default-softcap: -1.0) Gemma4Profile.)))
    (itf-assert-true "inadmissible-mode-rejected"
      (itf-rejects-error? (lambda () (register-model-graph-family! 'bad-mode-fam bad-mode))))
    (itf-assert-true "inadmissible-gdn-rejected"
      (itf-rejects-error? (lambda () (register-model-graph-family! 'bad-gdn-fam bad-gdn))))
    (itf-assert-true "inadmissible-softcap-rejected"
      (itf-rejects-error? (lambda () (make-model-graph-family-capability 'bad-soft-fam bad-soft))))
    (itf-assert-true "non-object-proto-rejected"
      (itf-rejects-error? (lambda () (make-model-graph-family-capability 'non-obj-fam 'not-a-proto))))
    (itf-assert-true "empty-provider-rejected"
      (itf-rejects-error? (lambda () (make-model-graph-family-capability 'ok-fam Qwen3Profile. (string->symbol "")))))
    (itf-assert-true "non-proc-thunk-rejected"
      (itf-rejects-error? (lambda () (with-model-graph-family 'ok-fam Qwen3Profile. 'not-a-proc)))))

  (emit-refute-probe! "boundary"
    "model-graph-family-catalog-and-admissibility-safety:arch-id-admissibility-scoped-override-and-registry"))

(def (check-concurrency-storm!)
  (let ((threads
         (let lp ((tid 0) (acc '()))
           (if (fx>= tid 8)
             acc
             (let ((t (spawn
                        (lambda ()
                          (let ((arch (string->symbol (string-append "mt-fam-" (number->string tid)))))
                            (let iter ((k 0))
                              (when (fx< k 10)
                                (let ((proto (if (fx= (fxand k 1) 0) Qwen3Profile. Gemma4Profile.)))
                                  (register-model-graph-family! arch proto 'mt-prov)
                                  (let ((got (resolve-model-graph-family arch)))
                                    (unless (and got (model-graph-contract-admissible? got))
                                      (error "concurrent resolve failed" tid k)))
                                  (with-model-graph-family arch Qwen4Profile.
                                    (lambda ()
                                      (let ((ov (resolve-model-graph-family-override arch)))
                                        (unless (and ov (equal? (.@ ov arch) (.@ Qwen4Profile. arch)))
                                          (error "concurrent scoped override failed" tid k)))))
                                  (unregister-model-graph-family! arch))
                                (iter (fx+ k 1)))))))))
               (lp (fx+ tid 1) (cons t acc)))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency"
    "model-graph-family-catalog-and-admissibility-safety:concurrent-8thread-family-register-resolve-storm"))

(def (replay-trace! path)
  (let ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jref doc "schema") "leanpoo.attack-trace.v1")
      (verify-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (itf-assert-true "trace-nonempty" (pair? states))
        (for-each
          (lambda (st)
            (itf-not-unsafe st)
            (let* ((id-len (jint (jref st "archIdLen")))
                   (admis (eq? (jref st "protoAdmissible") #t))
                   (arch (make-string (fxmax 0 id-len) #\a))
                   (proto (if admis Qwen3Profile. (.mix (.o residual-mode: "bogus") Qwen3Profile.))))
              (make-model-graph-family-capability arch proto 'trace-prov)))
          states)))))

(def (verify-attack-doc! doc)
  (let* ((steps (jlist (jref doc "steps")))
         (final-st (jref (car (reverse steps)) "state")))
    (itf-assert-true "attack-final-unsafe" (eq? (jref final-st "unsafeObserved") #t))
    (itf-assert-true "attack-empty-arch-blocked"
      (itf-rejects-error? (lambda () (register-model-graph-family! "" Qwen3Profile.))))
    (itf-assert-true "attack-inadmissible-proto-blocked"
      (itf-rejects-error?
        (lambda () (register-model-graph-family! 'bad-fam (.mix (.o residual-mode: "bogus") Qwen3Profile.)))))
    (emit-refute-probe! "backward-refute"
      "model-graph-family-catalog-and-admissibility-safety:attack:empty-arch-ghost-reg-or-inadmissible-proto-bypass")
    (displayln "[ATTACK-REJECTED] model-graph-family-catalog-and-admissibility-safety")
    (exit 1)))

(def (main . args)
  (cond
    ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
     (verify-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
    ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
     (for-each replay-trace! (cdr args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK model-graph-family-catalog-and-admissibility-safety"))
    ((pair? args)
     (replay-trace! (car args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK model-graph-family-catalog-and-admissibility-safety"))
    (else
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK model-graph-family-catalog-and-admissibility-safety"))))
