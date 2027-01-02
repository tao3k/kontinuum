;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/concurrency_profile_and_memory_envelope_safety_spec.qnt`
;;; to REAL `profiles/inference/concurrency-core.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/profiles/inference/concurrency-core)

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
            (let* ((pw   (itf-int (jref st "poolWorkers")))
                   (mb   (itf-int (jref st "maxUnifiedMb")))
                   (sp   (itf-int (jref st "softPct")))
                   (hp   (itf-int (jref st "hardPct")))
                   (cp   (itf-int (jref st "critPct")))
                   (unsafe? (eq? (jref st "unsafeDispatch") #t))
                   (cc   (apply-concurrency-patch-alist +ref-concurrency-default+
                           `((pool-workers . ,pw))))
                   (me   (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+
                           `((max-unified-mb . ,mb) (soft-pct . ,sp) (hard-pct . ,hp) (crit-pct . ,cp)))))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-eq! 'itf-cc-ok (validate-concurrency-profile-desc cc) 'ok)
              (assert-eq! 'itf-me-ok (validate-memory-envelope-desc me) 'ok)
              (assert-eq! 'itf-par-gate (concurrency-policy-should-parallelize? cc 'sample 10) (fx> pw 1))))
          states)))))

(def (run-boundary-probes!)
  ;; 1. Reference presets valid + sexpr + deterministic FNV-64 digest mixing
  (assert-eq! 'ref-cc-ok (validate-concurrency-profile-desc +ref-concurrency-default+) 'ok)
  (assert-eq! 'ref-me-u-ok (validate-memory-envelope-desc +ref-mem-envelope-unbounded+) 'ok)
  (assert-eq! 'ref-me-4g-ok (validate-memory-envelope-desc +ref-mem-envelope-27b-4g+) 'ok)
  (assert-eq! 'ref-me-5g-ok (validate-memory-envelope-desc +ref-mem-envelope-27b-5g+) 'ok)
  (assert-eq! 'cc-sexpr-tag (car (concurrency-profile-desc->sexpr +ref-concurrency-default+)) 'concurrency-profile)
  (assert-eq! 'me-sexpr-tag (car (memory-envelope-desc->sexpr +ref-mem-envelope-27b-4g+)) 'memory-envelope)
  (let ((h1 (mix-concurrency-profile-fnv64 14695981039346656037 +ref-concurrency-default+))
        (h2 (mix-concurrency-profile-fnv64 14695981039346656037
              (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-workers . 8)))))
        (m1 (mix-memory-envelope-fnv64 14695981039346656037 +ref-mem-envelope-27b-4g+))
        (m2 (mix-memory-envelope-fnv64 14695981039346656037 +ref-mem-envelope-27b-5g+)))
    (assert-true! 'fnv-cc-sensitive (not (= h1 h2)))
    (assert-true! 'fnv-me-sensitive (not (= m1 m2))))

  ;; 2. Concurrency validation boundaries
  (assert-eq! 'cc-pw-0   (cadr (validate-concurrency-profile-desc (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-workers . 0))))) 'invalid-pool-workers)
  (assert-eq! 'cc-pw-33  (cadr (validate-concurrency-profile-desc (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-workers . 33))))) 'invalid-pool-workers)
  (assert-eq! 'cc-sc-15  (cadr (validate-concurrency-profile-desc (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-scratch-cap . 15))))) 'invalid-pool-scratch-cap)
  (assert-eq! 'cc-bt-0   (cadr (validate-concurrency-profile-desc (apply-concurrency-patch-alist +ref-concurrency-default+ '((min-batch-tokenize . 0))))) 'invalid-batch-cutoff)
  (assert-eq! 'cc-wd-513 (cadr (validate-concurrency-profile-desc (apply-concurrency-patch-alist +ref-concurrency-default+ '((min-batch-warm-dfa . 513))))) 'invalid-batch-cutoff)
  (assert-eq! 'cc-kv-neg (cadr (validate-concurrency-profile-desc (apply-concurrency-patch-alist +ref-concurrency-default+ '((kv-slice-slabs . -1))))) 'invalid-kv-slice-slabs)
  (assert-eq! 'cc-io-5   (cadr (validate-concurrency-profile-desc (apply-concurrency-patch-alist +ref-concurrency-default+ '((io-prefetch-lanes . 5))))) 'invalid-io-prefetch-lanes)
  (assert-eq! 'cc-qt-17  (cadr (validate-concurrency-profile-desc (apply-concurrency-patch-alist +ref-concurrency-default+ '((cont-vm-quanta-per-tick . 17))))) 'invalid-cont-vm-quanta)

  ;; 3. Memory envelope validation boundaries (including >= 64 MiB bounded floor!)
  (assert-eq! 'me-mb-neg (cadr (validate-memory-envelope-desc (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((max-unified-mb . -1))))) 'invalid-max-unified-mb)
  (assert-eq! 'me-mb-63  (cadr (validate-memory-envelope-desc (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((max-unified-mb . 63))))) 'invalid-max-unified-mb)
  (assert-eq! 'me-mb-64  (validate-memory-envelope-desc (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((max-unified-mb . 64)))) 'ok)
  (assert-eq! 'me-wm-rng (cadr (validate-memory-envelope-desc (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((soft-pct . 49))))) 'invalid-watermark-range)
  (assert-eq! 'me-wm-eq  (cadr (validate-memory-envelope-desc (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((soft-pct . 92) (hard-pct . 92))))) 'non-monotonic-watermarks)
  (assert-eq! 'me-wm-inv (cadr (validate-memory-envelope-desc (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((hard-pct . 98) (crit-pct . 98))))) 'non-monotonic-watermarks)
  (assert-eq! 'me-pr-9   (cadr (validate-memory-envelope-desc (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((probe-interval-ms . 9))))) 'invalid-probe-interval)
  (assert-eq! 'me-rc-129 (cadr (validate-memory-envelope-desc (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((rolling-cold-layers . 129))))) 'invalid-rolling-cold-layers)

  ;; 4. Schema-checked patch alist rejections (malformed, unknown, duplicate, wrong type)
  (assert-true! 'cc-patch-malformed (raises? (lambda () (apply-concurrency-patch-alist +ref-concurrency-default+ '(bad)))))
  (assert-true! 'cc-patch-unknown   (raises? (lambda () (apply-concurrency-patch-alist +ref-concurrency-default+ '((bogus-slot . 1))))))
  (assert-true! 'cc-patch-dup       (raises? (lambda () (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-workers . 4) (pool-workers . 8))))))
  (assert-true! 'cc-patch-badtype   (raises? (lambda () (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-workers . "four"))))))
  (assert-true! 'me-patch-unknown   (raises? (lambda () (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((bogus-slot . 1))))))
  (assert-true! 'me-patch-dup       (raises? (lambda () (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((soft-pct . 75) (soft-pct . 80))))))
  (assert-true! 'me-patch-badbool   (raises? (lambda () (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((preempt-on-hard? . 1))))))
  (assert-true! 'me-patch-badfixnum (raises? (lambda () (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ '((max-unified-mb . #t))))))

  ;; 5. Cutoff lookup & parallelization gate fail-closed on invalid descriptors / non-positive counts
  (assert-eq! 'cut-tok  (concurrency-policy-cutoff +ref-concurrency-default+ 'tokenize) 4)
  (assert-eq! 'cut-c4   (concurrency-policy-cutoff +ref-concurrency-default+ 'c4-compile) 4)
  (assert-eq! 'cut-cold (concurrency-policy-cutoff +ref-concurrency-default+ 'cold-dfa) 4)
  (assert-eq! 'cut-warm (concurrency-policy-cutoff +ref-concurrency-default+ 'warm-dfa) 64)
  (assert-eq! 'cut-samp (concurrency-policy-cutoff +ref-concurrency-default+ 'sample) 2)
  (assert-eq! 'cut-spec (concurrency-policy-cutoff +ref-concurrency-default+ 'spec-verify) 2)
  (assert-eq! 'cut-disk (concurrency-policy-cutoff +ref-concurrency-default+ 'disk-io) 2)
  (assert-eq! 'par-valid-yes (concurrency-policy-should-parallelize? +ref-concurrency-default+ 'tokenize 4) #t)
  (assert-eq! 'par-valid-no  (concurrency-policy-should-parallelize? +ref-concurrency-default+ 'tokenize 3) #f)
  (assert-eq! 'par-zero-cnt  (concurrency-policy-should-parallelize? +ref-concurrency-default+ 'sample 0) #f)
  (assert-eq! 'par-neg-cnt   (concurrency-policy-should-parallelize? +ref-concurrency-default+ 'sample -5) #f)
  (let ((bad-zero-cut (apply-concurrency-patch-alist +ref-concurrency-default+ '((min-batch-sample . 0))))
        (bad-hi-w     (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-workers . 64)))))
    (assert-eq! 'par-invalid-cut-no (concurrency-policy-should-parallelize? bad-zero-cut 'sample 10) #f)
    (assert-eq! 'par-invalid-w-no   (concurrency-policy-should-parallelize? bad-hi-w 'sample 10) #f))
  (emit-refute-probe! "boundary" "concurrency-profile-and-memory-envelope-safety:schema-patch-watermarks-floor-and-parallel-gate"))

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
                         (when (fx< j 50)
                           (let* ((w  (fx+ 1 (fxmodulo (fx+ i j) 8)))
                                  (cc (apply-concurrency-patch-alist +ref-concurrency-default+ `((pool-workers . ,w))))
                                  (me (apply-memory-envelope-patch-alist +ref-mem-envelope-27b-4g+ `((max-unified-mb . ,(fx+ 64 (fx* j 16)))))))
                             (assert-eq! 'conc-cc-ok (validate-concurrency-profile-desc cc) 'ok)
                             (assert-eq! 'conc-me-ok (validate-memory-envelope-desc me) 'ok)
                             (assert-eq! 'conc-par (concurrency-policy-should-parallelize? cc 'sample 4) (fx> w 1))
                             (assert-true! 'conc-unk-rej (raises? (lambda () (apply-concurrency-patch-alist cc '((unknown-key . 1))))))
                             (assert-eq! 'conc-sub64 (cadr (validate-memory-envelope-desc (apply-memory-envelope-patch-alist me '((max-unified-mb . 32))))) 'invalid-max-unified-mb))
                           (jlp (fx+ j 1))))))
                   acc))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency" "concurrency-profile-and-memory-envelope-safety:concurrent-8thread-patch-and-envelope-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (unsafe? (eq? (jref st "unsafeDispatch") #t))
               (mb (itf-int (jref st "maxUnifiedMb"))))
          (when (or unsafe? (and (fx> mb 0) (fx< mb 64)))
            (let ((unk-rej  (raises? (lambda () (apply-concurrency-patch-alist +ref-concurrency-default+ '((evil-slot . 1))))))
                  (sub64    (cadr (validate-memory-envelope-desc (apply-memory-envelope-patch-alist +ref-mem-envelope-unbounded+ `((max-unified-mb . ,mb))))))
                  (inv-par  (not (concurrency-policy-should-parallelize?
                                   (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-workers . 64)))
                                   'sample 10))))
              (when (and unk-rej (eq? sub64 'invalid-max-unified-mb) inv-par)
                (emit-refute-probe! "backward-refute" "concurrency-profile-and-memory-envelope-safety:attack:unknown-patch-slot-or-sub-64mb-envelope-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED mb=" mb)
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
    (displayln "Usage: gxi concurrency-profile-and-memory-envelope-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
