;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/model_profile_derivation_and_plan_safety_spec.qnt`
;;; to REAL `models/profile/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/profiles/inference/weight-binding-core
        :tao3k/kontinuum/models/profile/objects)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((dec (eq? (jref st "decoupledSsm") #t))
                   (ssb (itf-int (jref st "ssmSlotBytes")))
                   (kvb (itf-int (jref st "kvBlockBytes")))
                   (nl  (itf-int (jref st "nLayers")))
                   (gen (itf-int (jref st "generation")))
                   (unsafe? (eq? (jref st "unsafeLower") #t))
                   (cfg (derive-model-profile ModelProfile.
                          `((decoupled-ssm? . ,dec)
                            (ssm-slot-bytes . ,ssb)
                            (kv-block-bytes . ,kvb)
                            (attention-kind . ,(if dec 'hybrid-deltanet 'gqa))
                            (state-kind . ,(if dec 'ssm-snapshot 'paged-kv)))))
                   (wbt (lower-model-profile cfg gen))
                   (pln (lower-model-plan cfg nl 'apple-metal #t 'decode gen)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-eq! 'itf-wbt-valid (validate-compiled-weight-binding-table wbt) '())
              (assert-eq! 'itf-plan-gen (compiled-plan-generation pln) gen)))
          states)))))

(def (run-boundary-probes!)
  ;; 1. Base ModelProfile. lowering & meta-flags parity
  (let* ((wbt0 (lower-model-profile ModelProfile. 0))
         (cfg-flags (derive-model-profile ModelProfile.
                      '((profile-id . flagged-model)
                        (default-rope-neox? . #t)
                        (ssm-q-scale-inv-sqrt? . #t)
                        (force-q-gate? . #t)
                        (explicit-rope-policy? . #t)
                        (explicit-ssm-q-scale? . #t))))
         (wbt-f (lower-model-profile cfg-flags 5)))
    (assert-eq! 'wbt0-valid (validate-compiled-weight-binding-table wbt0) '())
    (assert-eq! 'wbtf-valid (validate-compiled-weight-binding-table wbt-f) '())
    (assert-true! 'wbtf-flags-nonzero (fx> (compiled-weight-binding-table-meta-flags wbt-f) 0)))

  ;; 2. All attention schedules in lower-model-plan (gqa, hybrid-deltanet, mla, sparse-mla)
  (let* ((p-gqa (lower-model-plan ModelProfile. 4 'cpu-portable #f 'prefill 1))
         (cfg-hyb (derive-model-profile ModelProfile.
                    '((attention-kind . hybrid-deltanet)
                      (state-kind . ssm-snapshot)
                      (decoupled-ssm? . #t)
                      (ssm-slot-bytes . 65536))))
         (p-hyb (lower-model-plan cfg-hyb 8 'apple-metal #t 'decode 2))
         (cfg-mla (derive-model-profile ModelProfile.
                    '((attention-kind . mla)
                      (state-kind . mla-latent))))
         (p-mla (lower-model-plan cfg-mla 4 'cuda-sm90 #t 'mixed 3))
         (cfg-smla (derive-model-profile ModelProfile.
                     '((attention-kind . sparse-mla)
                       (state-kind . mla-latent))))
         (p-smla (lower-model-plan cfg-smla 4 'cuda-sm90 #f 'decode 4)))
    (assert-true! 'plan-gqa (compiled-plan? p-gqa))
    (assert-eq!   'plan-gqa-rolled (compiled-plan-unrolled? p-gqa) #f)
    (assert-true! 'plan-hyb (compiled-plan? p-hyb))
    (assert-eq!   'plan-hyb-unrolled (compiled-plan-unrolled? p-hyb) #t)
    (assert-true! 'plan-mla (compiled-plan? p-mla))
    (assert-true! 'plan-smla (compiled-plan? p-smla)))

  ;; 3. Fail-closed rejections in derive-model-profile
  (assert-true! 'bad-base-rejects (raises? (lambda () (derive-model-profile 'not-an-obj '()))))
  (assert-true! 'malformed-patch-rejects (raises? (lambda () (derive-model-profile ModelProfile. '(bad-entry)))))
  (assert-true! 'non-sym-key-rejects (raises? (lambda () (derive-model-profile ModelProfile. '(("profile-id" . foo))))))
  (assert-true! 'dup-key-rejects
                (raises? (lambda () (derive-model-profile ModelProfile. '((profile-id . a) (profile-id . b))))))
  (assert-true! 'zero-kv-bytes-rejects
                (raises? (lambda () (derive-model-profile ModelProfile. '((kv-block-bytes . 0))))))
  (assert-true! 'neg-ssm-bytes-rejects
                (raises? (lambda () (derive-model-profile ModelProfile. '((ssm-slot-bytes . -1))))))
  (assert-true! 'decoupled-zero-ssm-rejects
                (raises? (lambda () (derive-model-profile ModelProfile. '((decoupled-ssm? . #t) (ssm-slot-bytes . 0))))))
  (assert-true! 'zero-spec-window-rejects
                (raises? (lambda () (derive-model-profile ModelProfile. '((default-spec-window . 0))))))
  (assert-true! 'zero-prefill-chunk-rejects
                (raises? (lambda () (derive-model-profile ModelProfile. '((default-prefill-chunk . 0))))))
  (assert-true! 'indiv-gqa-heads-rejects
                (raises? (lambda () (derive-model-profile ModelProfile. '((n-heads . 24) (n-kv-heads . 5))))))

  ;; 4. Fail-closed rejections in lower-model-profile & lower-model-plan
  (assert-true! 'lower-prof-neg-gen-rejects (raises? (lambda () (lower-model-profile ModelProfile. -1))))
  (assert-true! 'lower-plan-zero-layers-rejects (raises? (lambda () (lower-model-plan ModelProfile. 0 'apple-metal #t 'decode 1))))
  (assert-true! 'lower-plan-neg-layers-rejects (raises? (lambda () (lower-model-plan ModelProfile. -4 'apple-metal #t 'decode 1))))
  (assert-true! 'lower-plan-gt256-layers-rejects (raises? (lambda () (lower-model-plan ModelProfile. 257 'apple-metal #t 'decode 1))))
  (assert-true! 'lower-plan-neg-gen-rejects (raises? (lambda () (lower-model-plan ModelProfile. 4 'apple-metal #t 'decode -1))))
  (assert-true! 'lower-plan-bad-backend-rejects (raises? (lambda () (lower-model-plan ModelProfile. 4 'bogus-gpu #t 'decode 1))))
  (assert-true! 'lower-plan-bad-regime-rejects (raises? (lambda () (lower-model-plan ModelProfile. 4 'apple-metal #t 'bogus-regime 1))))
  (emit-refute-probe! "boundary" "model-profile-derivation-and-plan-safety:geometry-patch-uniqueness-and-plan-bounds"))

(def (run-concurrency-probes!)
  (let ((threads
         (let lp ((i 0) (acc '()))
           (if (fx>= i 8)
             acc
             (lp (fx+ i 1)
                 (cons
                   (spawn
                     (lambda ()
                       (let jlp ((j 0))
                         (when (fx< j 25)
                           (let* ((dec? (fx= (fxand j 1) 0))
                                  (cfg (derive-model-profile ModelProfile.
                                         `((decoupled-ssm? . ,dec?)
                                           (ssm-slot-bytes . ,(if dec? 65536 0))
                                           (attention-kind . ,(if dec? 'hybrid-deltanet 'gqa))
                                           (state-kind . ,(if dec? 'ssm-snapshot 'paged-kv)))))
                                  (wbt (lower-model-profile cfg j))
                                  (pln (lower-model-plan cfg 4 'apple-metal #t 'decode j)))
                             (assert-eq! 'conc-wbt (validate-compiled-weight-binding-table wbt) '())
                             (assert-eq! 'conc-gen (compiled-plan-generation pln) j)
                             (assert-true! 'conc-zero-l (raises? (lambda () (lower-model-plan cfg 0 'apple-metal #t 'decode j)))))
                           (jlp (fx+ j 1))))))
                   acc))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency" "model-profile-derivation-and-plan-safety:concurrent-8thread-profile-and-plan-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (unsafe? (eq? (jref st "unsafeLower") #t))
               (nl (itf-int (jref st "nLayers")))
               (gen (itf-int (jref st "generation"))))
          (when (or unsafe? (fx<= nl 0) (fx< gen 0))
            (let ((zero-l-rej (raises? (lambda () (lower-model-plan ModelProfile. nl 'apple-metal #t 'decode 1))))
                  (neg-g-rej  (raises? (lambda () (lower-model-profile ModelProfile. gen))))
                  (ssm-rej    (raises? (lambda () (derive-model-profile ModelProfile. '((decoupled-ssm? . #t) (ssm-slot-bytes . 0)))))))
              (when (and zero-l-rej neg-g-rej ssm-rej)
                (emit-refute-probe! "backward-refute" "model-profile-derivation-and-plan-safety:attack:zero-layer-coercion-or-zero-ssm-slot-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED nl=" nl " gen=" gen)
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
    (displayln "Usage: gxi model-profile-derivation-and-plan-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
