;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Tests.Server.SessionTimelineSyncSealPbt
;;; Feature:   Declarative `Std.Testing` verification spec (PBT + O(1)
;;;            complexity + hot-path benchmark + tracked CLOS-MOP & pipeline
;;;            audit) for the modular Session Timeline DAG store
;;;            (`session-timeline-dag.ss`, `session-timeline-persistence.ss`,
;;;            `session-timeline-store.ss`, `session-timeline.ss`): field-bound
;;;            cut seal tamper defense, contiguous turn & unique-branch DAG
;;;            integrity, optimistic head-signature CAS TOCTOU rejection,
;;;            non-clobbering branch creation, exact-once atomic close fence,
;;;            and wait-free atomic persistence nonce sequencing.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline)

(export session-timeline-sync-seal-spec-test
        session-timeline-sync-seal-pbt-test)

(def (%mutate-alist-key alist key new-val)
  (map (lambda (kv)
         (if (eq? (car kv) key)
           (cons key new-val)
           kv))
       alist))

(def (%make-valid-chain n)
  (let lp ((k 1) (acc '()))
    (if (> k n)
      acc
      (let ((e (timeline-make-cut-entry
                 k 0 "gemma-test" (+ 1000 (* k 7)) 6 2 (+ 900 k) "cert-ok")))
        (lp (+ k 1) (cons e acc))))))

(define-algorithm-spec SessionTimelineSyncSealSpec. [AlgorithmVerificationSpec.]
  (engine: SessionTimelineEngine.)
  (feature: 'session-timeline-dag-store)

  (properties
    (property "field-bound-cut-seal-rejects-any-alist-tamper" (spec)
      (trials: 80)
      (seed: 801)
      ((turn-idx (gen-fixnum-range 1 32))
       (slot     (gen-fixnum-range 0 7))
       (cursor   (gen-fixnum-range 1 50000))
       (toks     (gen-fixnum-range 1 128))
       (ple      (gen-fixnum-range 0 64))
       (seed     (gen-fixnum-range 1 65535)))
      (let* ((entry         (timeline-make-cut-entry turn-idx slot "qwen-test" cursor toks ple seed "proof-cert-a"))
             (tampered-cur  (%mutate-alist-key entry 'cursor-tok (+ cursor 1)))
             (tampered-turn (%mutate-alist-key entry 'turn-idx (+ turn-idx 1)))
             (tampered-slot (%mutate-alist-key entry 'slot (+ slot 1)))
             (tampered-toks (%mutate-alist-key entry 'tokens (+ toks 1)))
             (tampered-cert (%mutate-alist-key entry 'proof-cert "proof-cert-tampered")))
        (and (timeline-verify-cut-seal entry)
             (timeline-entry-seal-valid? entry)
             (not (timeline-verify-cut-seal tampered-cur))
             (not (timeline-verify-cut-seal tampered-turn))
             (not (timeline-verify-cut-seal tampered-slot))
             (not (timeline-verify-cut-seal tampered-toks))
             (not (timeline-verify-cut-seal tampered-cert)))))

    (property "contiguous-turn-and-unique-branch-integrity" (spec)
      (trials: 60)
      (seed: 802)
      ((n (gen-fixnum-range 2 10)))
      (let* ((chain    (%make-valid-chain n))
             (dup-head (cons (car chain) chain))
             (prefix   (cdr chain))
             (ok-dag   `((active-branch . "main")
                         (branches . (("main" . ,(timeline-make-branch-rec "" 0 chain))
                                      ("alt"  . ,(timeline-make-branch-rec "main" 1 chain))))))
             (dup-dag  `((active-branch . "main")
                         (branches . (("main" . ,(timeline-make-branch-rec "" 0 chain))
                                      ("main" . ,(timeline-make-branch-rec "" 0 chain))))))
             (bad-act  `((active-branch . "missing")
                         (branches . (("main" . ,(timeline-make-branch-rec "" 0 chain)))))))
        (and (timeline-entries-contiguous? chain)
             (timeline-entries-contiguous? prefix)
             (not (timeline-entries-contiguous? dup-head))
             (not (timeline-entries-contiguous? (reverse chain)))
             (timeline-dag-valid? ok-dag)
             (not (timeline-dag-valid? dup-dag))
             (not (timeline-dag-valid? bad-act)))))

    (property "optimistic-head-cas-prevents-duplicate-turns-and-branch-clobber" (spec)
      (trials: 60)
      (seed: 803)
      ((c1 (gen-fixnum-range 10 9999))
       (c2 (gen-fixnum-range 10 9999)))
      (let* ((store (make-session-timeline-store))
             (sid   "sess-cas")
             (e1a   (timeline-make-cut-entry 1 0 "m-a" c1 4 1 11))
             (e1b   (timeline-make-cut-entry 1 0 "m-b" c2 4 1 12))
             (sig0  (cons 0 0))
             (ok1   (timeline-store-commit-step-entry! store sid "main" sig0 e1a))
             (rej1  (timeline-store-commit-step-entry! store sid "main" sig0 e1b))
             (brec1 (timeline-make-branch-rec "main" 1 (list e1a)))
             (bc1   (timeline-store-commit-branch-rec! store sid "exp" brec1 #f))
             (bc2   (timeline-store-commit-branch-rec! store sid "exp" brec1 #f))
             (snap  (timeline-dag-snapshot store sid))
             (tel   (timeline-store-telemetry-alist store)))
        (and ok1
             (not rej1)
             (equal? bc1 2)
             (not bc2)
             (timeline-dag-valid? snap)
             (= (length (cdr (assq 'entries (timeline-dag-get-branch snap "main")))) 1)
             (= (cdr (assq 'toctou-conflicts tel)) 2)
             (= (cdr (assq 'commits tel)) 2))))

    (property "atomic-tmp-nonce-is-strictly-monotonic" (spec)
      (trials: 60)
      (seed: 804)
      ((k (gen-fixnum-range 1 8)))
      (let ((start (timeline-atomic-tmp-nonce)))
        (let lp ((i 0) (prev start))
          (if (fx>= i k)
            (fx= prev (fx+ start k))
            (let ((nxt (timeline-next-atomic-tmp-nonce!)))
              (and (fx> nxt prev) (lp (fx+ i 1) nxt))))))))

  (complexity
    (law "cut-seal-verify-is-O1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (timeline-make-cut-entry (+ 1 n) 0 "bench-model" (+ 100 n) 8 2 (+ 17 n) "cert-bench"))
      (op: (entry _sz)
        (let lp ((i 0) (acc 0))
          (if (fx>= i 128)
            acc
            (lp (fx+ i 1) (fx+ acc (if (timeline-verify-cut-seal entry) 1 0))))))))

  (benchmarks
    (benchmark "field-bound-cut-seal-hot-path" (spec)
      (iters: 3000)
      (warmup: 200)
      (samples: 3)
      (setup: ()
        (timeline-make-cut-entry 7 0 "bench-model" 12345 12 3 99 "cert-hot"))
      (op: (entry)
        (timeline-verify-cut-seal entry)))))

(define-algorithm-test-suite session-timeline-sync-seal-spec-test
  "SessionTimelineSyncSealSpec"
  SessionTimelineSyncSealSpec.)

(def session-timeline-sync-seal-pbt-test
  (test-suite "SessionTimelineSyncSealLifecycle"
    (test-case "disk-save-and-load-rejects-alist-tamper-and-bumps-atomic-nonce"
      (let* ((store-a (make-session-timeline-store))
             (store-b (make-session-timeline-store))
             (sid     "sess-disk")
             (chain   (%make-valid-chain 3))
             (e1      (list-ref chain 2))
             (e2      (list-ref chain 1))
             (e3      (list-ref chain 0))
             (n0      (timeline-atomic-tmp-nonce))
             (path    (string-append "/tmp/kont_stsl_pbt_"
                                     (number->string (##os-getpid)) ".tl"))
             (badp    (string-append path ".bad"))
             (v1p     (string-append path ".v1")))
        (try
          (check (timeline-store-commit-step-entry! store-a sid "main" (cons 0 0) e1) => #t)
          (check (timeline-store-commit-step-entry! store-a sid "main" (cons 1 (cdr (assq 'seal e1))) e2) => #t)
          (check (timeline-store-commit-step-entry! store-a sid "main" (cons 2 (cdr (assq 'seal e2))) e3) => #t)
          (let* ((saved   (timeline-save-disk! store-a sid path))
                 (n1      (timeline-atomic-tmp-nonce))
                 (tamp-e3 (%mutate-alist-key e3 'cursor-tok 999999))
                 (tamp-bs `(("main" . ,(timeline-make-branch-rec "" 0 (list tamp-e3 e2 e1)))))
                 (tamp-pl (list 'kont-idwr-session-dag-v2 sid "main" tamp-bs))
                 (tamp-rc (list tamp-pl (timeline-envelope-seal tamp-pl)))
                 (v1-pl   (list 'kont-idwr-session-timeline-v1 sid (list e3 e2 e1)))
                 (v1-rc   (list v1-pl (timeline-envelope-seal v1-pl))))
            (timeline-write-atomic-record! badp tamp-rc)
            (timeline-write-atomic-record! v1p v1-rc)
            (check (pair? saved) => #t)
            (check (> n1 n0) => #t)
            ;; Even with a valid envelope seal, alist-field tamper MUST fail closed
            (check (timeline-load-disk! store-b badp) => #f)
            ;; Even with a valid envelope seal, excised v1 single-branch format MUST fail closed
            (check (timeline-load-disk! store-b v1p) => #f)
            (let ((ok-load (timeline-load-disk! store-b path)))
              (check (pair? ok-load) => #t)
              (check (cdr (assq 'seal-verified ok-load)) => #t)
              (check (cdr (assq 'turns-loaded ok-load)) => 3)))
          (finally
            (with-catch (lambda (_e) #f) (lambda () (when (file-exists? path) (delete-file path))))
            (with-catch (lambda (_e) #f) (lambda () (when (file-exists? badp) (delete-file badp))))
            (with-catch (lambda (_e) #f) (lambda () (when (file-exists? v1p) (delete-file v1p))))))))

    (test-case "exact-once-close-and-tracked-clos-mop-pipeline"
      (let* ((store   (make-session-timeline-store))
             (e1      (timeline-make-cut-entry 1 0 "m-c" 42 5 1 7))
             (bad-e1  (%mutate-alist-key e1 'cursor-tok 999))
             (dag     `((active-branch . "main")
                        (branches . (("main" . ,(timeline-make-branch-rec "" 0 (list e1)))))))
             (caps    (engine-capabilities SessionTimelineEngine.))
             (sp-pb   (engine-specialize SessionTimelineEngine. EpistemicServingRegime.))
             (sp-cn   (engine-specialize SessionTimelineEngine. ColdNoveltyServingRegime.))
             (out-ok  (.call SessionTimelinePipeline. run `((cut-entry . ,e1) (dag . ,dag))))
             (out-bad (.call SessionTimelinePipeline. run `((cut-entry . ,bad-e1) (dag . ,dag)))))
        (check (timeline-store-close! store) => #t)
        (check (timeline-store-close! store) => #f)
        (check (timeline-store-closed? store) => #t)
        (check (timeline-store-commit-step-entry! store "s-closed" "main" (cons 0 0) e1) => #f)
        (check (timeline-set-branch-entries! store "s-closed" "main" (list e1)) => #f)
        (check (engine-contract-admissible? SessionTimelineEngine.
                                            `((cut-entry . ,e1) (dag . ,dag))) => #t)
        (check (engine-contract-admissible? SessionTimelineEngine.
                                            `((cut-entry . ,bad-e1))) => #f)
        (check (and (memq 'optimistic-head-signature-cas-toctou-firewall caps) #t) => #t)
        (check (and (memq 'field-bound-continuation-cut-seals caps) #t) => #t)
        (check (cdr (assq 'native-sync-convergence? sp-pb)) => #t)
        (check (cdr (assq 'native-sync-convergence? sp-cn)) => #t)
        (check (pipeline-outcome-status out-ok) => 'completed)
        (check (cdr (assq 'cut-seal-verified (pipeline-outcome-value out-ok))) => #t)
        (check (cdr (assq 'dag-integrity-verified (pipeline-outcome-value out-ok))) => #t)
        (check (pipeline-outcome-status out-bad) => 'rejected)
        (let ((tel ((.@ SessionTimelineTelemetryCollector. collect) store)))
          (check (cdr (assq 'closed tel)) => #t))))))
