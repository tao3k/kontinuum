;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/spec_policy_profile_and_ring_safety_spec.qnt` to
;;; REAL `profiles/inference/spec-profile.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/profiles/inference/spec-profile)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (ov pol id . kws)
  (apply overlay-spec-policy pol id kws))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((w   (itf-int (jref st "maxW")))
                   (slo (itf-int (jref st "strideLow")))
                   (shi (itf-int (jref st "strideHigh")))
                   (rmb (itf-int (jref st "ringMaxMib")))
                   (ck  (itf-int (jref st "ckpts")))
                   (unsafe? (eq? (jref st "unsafeAdmit") #t))
                   (pol (ov +spec-policy-hybrid-ssm-27b+ 'itf-pol
                            max-w: w
                            ssm-stride-low: slo
                            ssm-stride-high: shi
                            ssm-stride-thresh: 1
                            ssm-ring-max-mib: rmb)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-eq! 'itf-ckpts (spec-policy-ckpts-for-w pol w) ck)
              (assert-eq! 'itf-validate (validate-spec-policy! pol 44826624) #t)
              (assert-true! 'itf-digest-nonzero (> (spec-policy-digest-fnv64 pol 64 1) 0))))
          states)))))

(def (run-boundary-probes!)
  ;; 1. Canonical 4 profiles validate cleanly and pass Lean Thm 9 ring checks
  (assert-eq! 'gqa-valid (validate-spec-policy! +spec-policy-gqa-code-edit+) #t)
  (assert-eq! 'ssm-valid (validate-spec-policy! +spec-policy-hybrid-ssm-27b+ 44826624) #t)
  (assert-eq! 'moe-valid (validate-spec-policy! +spec-policy-hybrid-ssm-moe+ 44826624) #t)
  (assert-eq! 't4g-valid (validate-spec-policy! +spec-policy-tight-4gb+ 44826624) #t)
  ;; GQA has stride=1, w=63 => 63 * 44MB > 512MB -> must reject!
  (assert-true! 'gqa-ssm-overbudget-rejects
                (raises? (lambda () (validate-spec-policy! +spec-policy-gqa-code-edit+ 44826624))))

  ;; 2. Hardened zero-ring-budget fail-closed when ssm-slot-bytes > 0!
  (let ((zero-ring (ov +spec-policy-hybrid-ssm-27b+ 'zero-ring ssm-ring-max-mib: 0)))
    (assert-eq! 'zero-ring-no-ssm-ok (validate-spec-policy! zero-ring 0) #t)
    (assert-true! 'zero-ring-active-ssm-rejects
                  (raises? (lambda () (validate-spec-policy! zero-ring 44826624)))))

  ;; 3. Hardened overlay & validator rejections (ABI bounds, strides, cohort, priors, tables, latencies, bool tags)
  (assert-true! 'bad-hh-tag-rejects
                (raises? (lambda () (ov +spec-policy-gqa-code-edit+ 'bad allow-hetero-hijack?: 'yes))))
  (assert-true! 'bad-fsc-tag-rejects
                (raises? (lambda () (ov +spec-policy-gqa-code-edit+ 'bad fair-share-concurrent?: 'maybe))))
  (let ((ov-false (ov +spec-policy-gqa-code-edit+ 'ov-f
                      allow-hetero-hijack?: 'false
                      fair-share-concurrent?: 'false)))
    (assert-eq! 'ov-hh-false (spec-policy-desc-allow-hetero-hijack? ov-false) #f)
    (assert-eq! 'ov-fsc-false (spec-policy-desc-fair-share-concurrent? ov-false) #f))
  (assert-true! 'bad-max-w-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bw max-w: 0)))))
  (assert-true! 'bad-ngram-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bn min-ngram: 1)))))
  (assert-true! 'bad-probes-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bp hash-probes: 0)))))
  (assert-true! 'bad-scans-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bs own-scans: 0)))))
  (assert-true! 'bad-stride-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bst ssm-stride-low: 4 ssm-stride-high: 2)))))
  (assert-true! 'bad-cohort-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bc cohort-gate-pct: 101)))))
  (assert-true! 'bad-mvr-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bm max-verify-rows: 8)))))
  (assert-true! 'bad-deep-prior-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bd deep-prior-weight: 1.5)))))
  (assert-true! 'bad-normal-prior-gt1-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bn1 normal-prior-weight: 1.2)))))
  (assert-true! 'bad-normal-prior-nan-rejects
                (raises? (lambda () (ov +spec-policy-gqa-code-edit+ 'bn2 normal-prior-weight: +nan.0))))
  (assert-true! 'bad-dmt-zero-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bdt deep-mlen-thresh: 0)))))
  (assert-true! 'bad-sync-inf-rejects
                (raises? (lambda () (ov +spec-policy-gqa-code-edit+ 'bsi ssm-sync-ms: +inf.0))))
  (assert-true! 'bad-conf-caps-len-rejects
                (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bcc conf-caps: (vector 1 2))))))
  (assert-true! 'bad-self-priors-nan-rejects
                (let ((fv (make-f64vector 13 0.5)))
                  (f64vector-set! fv 3 +nan.0)
                  (raises? (lambda () (validate-spec-policy! (ov +spec-policy-gqa-code-edit+ 'bsp self-priors: fv))))))
  (assert-true! 'neg-slot-bytes-rejects
                (raises? (lambda () (validate-spec-policy! +spec-policy-hybrid-ssm-27b+ -1))))

  ;; 4. Hot-path lookup helpers, FNV-64 digest, u32vector serializer, and geometry derivation
  (assert-eq! 'ckpts-zero (spec-policy-ckpts-for-w +spec-policy-hybrid-ssm-27b+ 0) 0)
  (assert-eq! 'ckpts-63   (spec-policy-ckpts-for-w +spec-policy-hybrid-ssm-27b+ 63) 8)
  (assert-eq! 'conf-cap-zero (spec-policy-conf-cap +spec-policy-gqa-code-edit+ 0) 0)
  (assert-true! 'conf-cap-pos (fx> (spec-policy-conf-cap +spec-policy-gqa-code-edit+ 4) 0))
  (assert-eq! 'prior-zero (spec-policy-prior +spec-policy-gqa-code-edit+ 0 0) 0.0)
  (assert-true! 'prior-self-pos (> (spec-policy-prior +spec-policy-gqa-code-edit+ 4 0) 0.0))
  (assert-true! 'prior-pool-pos (> (spec-policy-prior +spec-policy-gqa-code-edit+ 4 1) 0.0))
  (let ((d1 (spec-policy-digest-fnv64 +spec-policy-hybrid-ssm-27b+ 64 1))
        (d2 (spec-policy-digest-fnv64 +spec-policy-hybrid-ssm-27b+ 64 2))
        (uv (spec-policy->u32vector +spec-policy-hybrid-ssm-27b+ 64 7)))
    (assert-true! 'digest-nonzero (and (> d1 0) (> d2 0) (not (= d1 d2))))
    (assert-eq! 'u32v-len (u32vector-length uv) 10)
    (assert-eq! 'u32v-w   (u32vector-ref uv 0) (spec-policy-desc-max-w +spec-policy-hybrid-ssm-27b+))
    (assert-eq! 'u32v-gen (u32vector-ref uv 9) 7))
  (assert-eq! 'derive-gqa (spec-policy-desc-id (derive-spec-policy-from-geometry #f 0 512)) 'spec-gqa-code-edit)
  (assert-eq! 'derive-ssm (spec-policy-desc-id (derive-spec-policy-from-geometry #t 44826624 512 32768 0)) 'spec-hybrid-ssm-27b)
  (assert-eq! 'derive-t4g (spec-policy-desc-id (derive-spec-policy-from-geometry #t 44826624 256 4096 0)) 'spec-tight-4gb)
  (assert-eq! 'derive-moe (spec-policy-desc-id (derive-spec-policy-from-geometry #t 44826624 256 32768 64)) 'spec-hybrid-ssm-moe)
  (assert-true! 'derive-neg-rejects
                (raises? (lambda () (derive-spec-policy-from-geometry #t -10 256))))
  (emit-refute-probe! "boundary" "spec-policy-profile-and-ring-safety:zero-ring-budget-priors-overlay-and-digest"))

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
                         (when (fx< j 30)
                           (let* ((pol (derive-spec-policy-from-geometry #t 44826624 512 32768 (if (fx= (fxand j 1) 0) 0 64)))
                                  (d   (spec-policy-digest-fnv64 pol 64 (fx+ j 1)))
                                  (uv  (spec-policy->u32vector pol 64 (fx+ j 1))))
                             (assert-eq! 'conc-val (validate-spec-policy! pol 44826624) #t)
                             (assert-true! 'conc-dig (> d 0))
                             (assert-eq! 'conc-uv (u32vector-ref uv 9) (fx+ j 1)))
                           (jlp (fx+ j 1))))))
                   acc))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency" "spec-policy-profile-and-ring-safety:concurrent-8thread-validate-overlay-and-digest-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (rmb (itf-int (jref st "ringMaxMib")))
               (unsafe? (eq? (jref st "unsafeAdmit") #t)))
          (when (or unsafe? (fx<= rmb 0))
            (let* ((zpol (ov +spec-policy-hybrid-ssm-27b+ 'atk-zero ssm-ring-max-mib: 0))
                   (z-rej? (raises? (lambda () (validate-spec-policy! zpol 44826624))))
                   (p-rej? (raises? (lambda () (ov +spec-policy-gqa-code-edit+ 'atk-p deep-prior-weight: +nan.0)))))
              (when (and z-rej? p-rej?)
                (emit-refute-probe! "backward-refute" "spec-policy-profile-and-ring-safety:attack:zero-ring-budget-or-invalid-prior-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED rmb=" rmb)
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
    (displayln "Usage: gxi spec-policy-profile-and-ring-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
