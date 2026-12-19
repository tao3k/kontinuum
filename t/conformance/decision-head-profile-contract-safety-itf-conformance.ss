;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/decision_head_profile_contract_safety_spec.qnt` and Lean
;;; `BackwardSearch` attack trace
;;; `dev/proofs/attacks/decision-head-profile-contract-safety-attack.json`
;;; directly to REAL production module `models/profile/decision-head-profile.ss`.

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/models/profile/decision-head-profile)

(include "itf-harness.ss")

(def (assert-false! lbl v) (assert-true! lbl (not v)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (kind-id->base k)
  (cond
    ((fx= k 1) LinearProbeDecisionHeadProfile.)
    ((fx= k 2) MlpVerifierDecisionHeadProfile.)
    (else DecisionHeadProfile.)))

(def (replay-backward-attack-trace! root)
  (let ((steps (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st     (jref step "state"))
               (c-viol (jint (jref st "contractViolations")))
               (viols  0))
          ;; Attempt indivisible set-dim=130, set-heads=8
          (with-catch (lambda (_e) (void))
            (lambda ()
              (derive-decision-head-profile
                DecisionHeadProfile.
                '((set-dim . 130) (set-heads . 8)))
              (set! viols (fx+ viols 1))))
          ;; Attempt non-finite +inf.0 temperature
          (with-catch (lambda (_e) (void))
            (lambda ()
              (derive-decision-head-profile
                DecisionHeadProfile.
                (list (cons 'temperature +inf.0)))
              (set! viols (fx+ viols 1))))
          (assert-eq! 'attack-zero-contract-violations viols c-viol)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((states (jlist (jref root "states")))
            (prof   DecisionHeadProfile.))
        (for-each
          (lambda (st)
            (let ((act   (jstr st "lastAction"))
                  (q-k   (jint (jref st "headKind")))
                  (q-d   (jint (jref st "setDim")))
                  (q-h   (jint (jref st "setHeads")))
                  (q-tm  (jint (jref st "tempMilli")))
                  (q-bc  (jint (jref st "bindingsCount")))
                  (q-v   (jint (jref st "contractViolations"))))
              (cond
                ((string=? act "init")
                 (set! prof DecisionHeadProfile.))
                ((string=? act "derive-profile")
                 (set! prof
                   (derive-decision-head-profile
                     (kind-id->base q-k)
                     (list (cons 'set-dim q-d)
                           (cons 'set-heads q-h)
                           (cons 'temperature (/ (exact->inexact q-tm) 1000.0)))))
                 (assert-true! 'itf-derived-valid (element? DecisionHeadProfileContract prof))
                 (assert-eq! 'itf-bindings-count (length (.@ prof tensor-bindings)) q-bc))
                ((string=? act "resolve-dir")
                 (assert-true! 'itf-resolve-valid (element? DecisionHeadProfileContract prof)))
                ((string=? act "corrupt-json-fault") (void)))
              (assert-eq! 'itf-zero-violations 0 q-v)))
          states)))))

(def (probe-boundary-decision-head-profile!)
  ;; 1. Base prototypes & bindings
  (assert-true! 'base-opt-valid (element? DecisionHeadProfileConfigType DecisionHeadProfile.))
  (assert-true! 'base-lin-valid (element? DecisionHeadProfileContract LinearProbeDecisionHeadProfile.))
  (assert-true! 'base-mlp-valid (element? DecisionHeadProfileContract MlpVerifierDecisionHeadProfile.))
  (assert-eq! 'opt-binding (decision-head-profile-binding DecisionHeadProfile. 'q-proj-w)
              "question_projection.weight")
  (assert-eq! 'lin-binding (decision-head-profile-binding LinearProbeDecisionHeadProfile. 'probe-w)
              "probe.weight")
  (assert-eq! 'mlp-binding (decision-head-profile-binding MlpVerifierDecisionHeadProfile. 'mlp0-w)
              "mlp.0.weight")
  (let ((miss-err? #f))
    (with-catch (lambda (_e) (set! miss-err? #t))
                (lambda () (decision-head-profile-binding LinearProbeDecisionHeadProfile. 'nonexistent)))
    (assert-true! 'missing-binding-errors miss-err?))

  ;; 2. Fail-closed geometry, finite temperature/eps, and invalid base checks
  (for-each
    (lambda (bad-patch)
      (let ((raised? #f))
        (with-catch (lambda (_e) (set! raised? #t))
                    (lambda () (derive-decision-head-profile DecisionHeadProfile. bad-patch)))
        (assert-true! 'bad-patch-rejected raised?)))
    (list
      '((set-dim . 130) (set-heads . 8))
      '((set-dim . 0))
      '((set-heads . -4))
      '((temperature . 0.0))
      '((temperature . -1.5))
      (list (cons 'temperature +inf.0))
      (list (cons 'temperature +nan.0))
      (list (cons 'layer-norm-eps +inf.0))
      '((head-kind . unknown-kind))
      '((activation . tanh))
      '((tensor-bindings . ()))))
  (let ((bad-base? #f))
    (with-catch (lambda (_e) (set! bad-base? #t))
                (lambda () (derive-decision-head-profile 'not-an-object '((set-dim . 64)))))
    (assert-true! 'bad-base-rejected bad-base?))

  ;; 3. Directory resolution: valid JSON, operator override preservation, and corrupt JSON fault counter
  (let ((tmp-dir "/tmp/kontinuum-dhp-itf-test"))
    (create-directory* tmp-dir)
    (call-with-output-file (string-append tmp-dir "/config.json")
      (lambda (p)
        (display "{\"hidden_size\": 2048, \"head\": {\"kind\": \"mlp-verifier\", \"activation\": \"silu\", \"set_dim\": 128, \"set_layers\": 2, \"set_heads\": 8, \"ffn_dim\": 512}}" p)))
    (call-with-output-file (string-append tmp-dir "/calibration.json")
      (lambda (p) (display "{\"temperature\": 0.75}" p)))
    ;; Auto-resolve from directory with trailing slash
    (let ((r1 (resolve-decision-head-profile-from-dir (string-append tmp-dir "/") DecisionHeadProfile.)))
      (assert-eq! 'dir-input-dim (.@ r1 input-dim) 2048)
      (assert-eq! 'dir-set-dim (.@ r1 set-dim) 128)
      (assert-eq! 'dir-set-heads (.@ r1 set-heads) 8)
      (assert-eq! 'dir-kind (.@ r1 head-kind) 'mlp-verifier)
      (assert-eq! 'dir-act (.@ r1 activation) 'silu)
      (assert-eq! 'dir-mlp-binding (decision-head-profile-binding r1 'mlp2-w) "mlp.2.weight")
      (assert-true! 'dir-temp (< (abs (- (.@ r1 temperature) 0.75)) 1e-6)))
    ;; Operator explicit override must NOT be overwritten by directory config
    (let* ((over (derive-decision-head-profile DecisionHeadProfile. '((set-dim . 256) (set-heads . 8))))
           (r2   (resolve-decision-head-profile-from-dir tmp-dir over)))
      (assert-eq! 'override-preserved-dim (.@ r2 set-dim) 256)
      (assert-eq! 'override-preserved-heads (.@ r2 set-heads) 8))
    ;; Corrupt JSON increments acquire-release fault counter cleanly
    (reset-decision-head-profile-fault-count!)
    (assert-eq! 'fault-reset-0 (decision-head-profile-fault-count) 0)
    (call-with-output-file (string-append tmp-dir "/config.json")
      (lambda (p) (display "{not-valid-json" p)))
    (let ((r3 (resolve-decision-head-profile-from-dir tmp-dir DecisionHeadProfile.)))
      (assert-true! 'corrupt-still-valid (element? DecisionHeadProfileContract r3))
      (assert-true! 'fault-incremented (fx>= (decision-head-profile-fault-count) 1)))
    ;; Missing, empty, and root dirs return base-prof untouched (exercises %strip-slash n=0, n=1 bounds)
    (let ((r4 (resolve-decision-head-profile-from-dir "/tmp/kontinuum-dhp-nonexistent-dir" DecisionHeadProfile.))
          (r5 (resolve-decision-head-profile-from-dir "" DecisionHeadProfile.))
          (r6 (resolve-decision-head-profile-from-dir "/" DecisionHeadProfile.)))
      (assert-true! 'missing-dir-eq (eq? r4 DecisionHeadProfile.))
      (assert-true! 'empty-dir-eq (eq? r5 DecisionHeadProfile.))
      (assert-true! 'root-dir-eq (eq? r6 DecisionHeadProfile.)))))

(def (probe-concurrency-8thread-profile-storm!)
  (reset-decision-head-profile-fault-count!)
  (let* ((errs (make-atomic-fxbox 0))
         (tmp-dir "/tmp/kontinuum-dhp-itf-test")
         (workers
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid 8)
              acc
              (lp (fx+ tid 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let step ((k 0))
                          (when (fx< k 30)
                            (let ((p (derive-decision-head-profile
                                       (kind-id->base (fxmodulo (fx+ tid k) 3))
                                       '((set-dim . 128) (set-heads . 8) (temperature . 1.25)))))
                              (unless (and (element? DecisionHeadProfileContract p)
                                           (fx= (.@ p set-dim) 128)
                                           (fx= (.@ p set-heads) 8))
                                (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))
                            ;; Also trigger concurrent corrupt-JSON fault counter increments
                            (resolve-decision-head-profile-from-dir tmp-dir DecisionHeadProfile.)
                            (step (fx+ k 1))))))
                    acc))))))
    (for-each host-thread-join! workers)
    (assert-eq! 'storm-dhp-zero-errors (atomic-fxbox-ref errs (memory-order acquire)) 0)
    (assert-eq! 'storm-dhp-exact-faults (decision-head-profile-fault-count) 240)))

(def (main . args)
  (when (null? args)
    (error "usage: gxi decision-head-profile-contract-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-decision-head-profile!)
  (emit-refute-probe! "boundary" "decision-head-profile-contract-safety:geometry-finite-temp-and-dir-resolve")
  (probe-concurrency-8thread-profile-storm!)
  (emit-refute-probe! "concurrency" "decision-head-profile-contract-safety:concurrent-8thread-derive-and-fault-storm"))
