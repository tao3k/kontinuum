#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Actor-Fanout Org-SDD, Johnny.Decimal & Org-Contract Verification Driver
;;; powered by `tao3k/agentic-ai-lab/modules/funflow/durable-dag`:
;;;   - Decomposes Org-SDD, Johnny.Decimal & Multi-Relational Settlement verification
;;;     into atomic `PureCAS.` leaves:
;;;       1. `docs/graph-sysml-links` (SysML v2 traceability + active `::#custom-id` / `::Symbol` anti-drift)
;;;       2. `docs/contract/<file>`   (per-file S-expression contract + Johnny.Decimal + `:RELATIONS:` + schema)
;;;       3. `docs/adversarial/<shard>` (7 parallel shards covering all synthetic settled
;;;          archetypes + 30 hostile negative mutants + conservation checks)
;;;   - Schedules ready leaves across warm Gambit worker processes via
;;;     `ParallelFrontierStrategy.` + `funflow-resume-plan` + `strategy-admit-frontier`.
;;;   - Caches passing receipts in crash-atomic SHA-256 CAS (`.cache/docs-cas/`).

(import (only-in :clan/poo/object .o .ref)
        (only-in :std/crypto/digest sha256)
        (only-in :std/encoding/hex hex-encode)
        (only-in :std/list/list filter)
        (only-in :std/misc/ports read-file-u8vector)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag
                 PureCAS.
                 ParallelFrontierStrategy.
                 funflow-dag-node
                 funflow-dag-build
                 funflow-resume-plan
                 strategy-admit-frontier
                 funflow-canonical-sha256))

(export main)

(def (now-ms) (inexact->exact (round (* 1000.0 (time->seconds (current-time))))))
(def (vm-procs) (max 1 (##current-vm-processor-count)))
(def (fmt-sec ms)
  (let* ((t (inexact->exact (round (/ ms 100.0))))
         (w (quotient t 10)) (f (remainder t 10)))
    (string-append (number->string w) "." (number->string f))))

(def (str-contains s sub (start 0))
  (let ((n (string-length s)) (m (string-length sub)))
    (let lp ((i start))
      (cond ((> (+ i m) n) #f)
            ((string=? (substring s i (+ i m)) sub) i)
            (else (lp (+ i 1)))))))

(def (str-suffix? suf s)
  (let ((fl (string-length suf)) (sl (string-length s)))
    (and (<= fl sl) (string=? (substring s (- sl fl) sl) suf))))

(def (collect-files root exts (skip-contracts? #f))
  (if (not (file-exists? root))
    '()
    (let walk ((p root))
      (case (file-info-type (file-info p #f))
        ((directory)
         (if (and skip-contracts? (string=? (path-strip-directory p) "contracts"))
           '()
           (apply append
             (map (lambda (n) (walk (path-expand n p)))
                  (list-sort string<? (directory-files p))))))
        ((regular)
         (if (or (null? exts) (let lp ((es exts))
                                (and (pair? es) (or (str-suffix? (car es) p) (lp (cdr es))))))
           (list p)
           '()))
        (else '())))))

(def (file-sha256-cached path cache)
  (let ((norm (path-normalize path)))
    (or (hash-get cache norm)
        (let ((h (if (file-exists? norm)
                   (hex-encode (sha256 (read-file-u8vector norm)))
                   "MISSING")))
          (hash-put! cache norm h)
          h))))

(def (hash-file-set files cache)
  (map (lambda (f) (list f (file-sha256-cached f cache)))
       (list-sort string<? files)))

(def (ensure-cas-dir! cas-dir)
  (with-catch
    (lambda (_)
      (let ((fb (path-expand "kontinuum-docs-cas" (or (getenv "TMPDIR" #f) "/tmp"))))
        (unless (file-exists? (string-append fb "/nodes"))
          (create-directory* (string-append fb "/nodes")))
        fb))
    (lambda ()
      (unless (file-exists? (string-append cas-dir "/nodes"))
        (create-directory* (string-append cas-dir "/nodes")))
      cas-dir)))

(def (cas-node-path cas-dir fp)
  (let ((s (if (u8vector? fp) (hex-encode fp) (object->string fp))))
    (string-append cas-dir "/nodes/" s ".ss")))

(def (cas-disk-hit? cas-dir id fp)
  (let ((p (cas-node-path cas-dir fp)))
    (and (file-exists? p)
         (let ((rec (call-with-input-file p read)))
           (and (list? rec)
                (equal? (assq 'id rec) (cons 'id id))
                (equal? (assq 'fingerprint rec) (cons 'fingerprint fp))
                (equal? (assq 'status rec) '(status . ok)))))))

(def (atomic-write-sexp! path obj tag)
  (let ((tmp (string-append path ".tmp." tag)))
    (call-with-output-file tmp
      (lambda (port) (write obj port) (newline port) (force-output port)))
    (rename-file tmp path)))

(def (build-worker-env gpath gloadpath)
  (let* ((eff-load (if (or (not gloadpath) (string=? gloadpath ""))
                     (string-append gpath "/smp-lib:" gpath "/smp-home/lib:" gpath "/lib")
                     gloadpath))
         (cur-path (or (getenv "PATH" #f) "/usr/bin:/bin"))
         (eff-path (string-append "/usr/bin:/bin:" cur-path))
         (mac-tgt  (getenv "MACOSX_DEPLOYMENT_TARGET" #f))
         (drop '("SDKROOT" "DEVELOPER_DIR" "GERBIL_PATH" "GERBIL_LOADPATH"
                 "GERBIL_HOME" "GERBIL_GSC" "DYLD_FALLBACK_LIBRARY_PATH"
                 "PATH" "MACOSX_DEPLOYMENT_TARGET_arm64_apple_darwin"))
         (base (map (lambda (kv) (string-append (car kv) "=" (cdr kv)))
                    (filter (lambda (kv) (not (member (car kv) drop)))
                            (get-environment-variables)))))
    (append base
            (list (string-append "PATH=" eff-path)
                  (string-append "GERBIL_PATH=" gpath)
                  (string-append "GERBIL_LOADPATH=" eff-load)
                  "COMPILER_PATH=/usr/bin")
            (if (and (string? mac-tgt) (not (string=? mac-tgt "")))
              (list (string-append "MACOSX_DEPLOYMENT_TARGET_arm64_apple_darwin=" mac-tgt))
              '()))))

(def (make-docs-task id req inputs timeout-s)
  (let* ((code-dig (funflow-canonical-sha256 (list id req)))
         (in-dig   (funflow-canonical-sha256 inputs))
         (env-dig  (funflow-canonical-sha256 '(kontinuum-docs-warm-jd-v1)))
         (node (funflow-dag-node id
                                 needs: '()
                                 source-cut: "kontinuum-docs.jd.v1"
                                 step-code-digest: code-dig
                                 env-digest: env-dig
                                 input-digest: in-dig
                                 effect-class: PureCAS.)))
    (.o bind-these: #f id: id node: node req: req timeout-s: timeout-s)))

(def (split-lines s)
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((>= i n) (reverse (if (> n start) (cons (substring s start n) acc) acc)))
       ((char=? (string-ref s i) #\newline)
        (lp (+ i 1) (+ i 1) (cons (substring s start i) acc)))
       (else (lp (+ i 1) start acc))))))

(def (partition-round-robin xs k)
  (let ((buckets (make-vector k '())))
    (let lp ((rest xs) (idx 0))
      (unless (null? rest)
        (let ((b (modulo idx k)))
          (vector-set! buckets b (cons (car rest) (vector-ref buckets b)))
          (lp (cdr rest) (+ idx 1)))))
    (let mk ((i (- k 1)) (acc '()))
      (if (< i 0) acc (mk (- i 1) (cons (reverse (vector-ref buckets i)) acc))))))

(def (execute-frontier-fanout! ready-ids task-map fp-table strategy cas-dir workers gxi-exe env-list)
  (let* ((nodes (map (lambda (id) (.ref (hash-ref task-map id) 'node)) ready-ids))
         (adm (strategy-admit-frontier (.o (:: @ strategy) max-concurrency: (max 1 (length nodes)))
                                       nodes (.o)))
         (ordered (append (.ref adm 'selected) (.ref adm 'deferred)))
         (pool-size (max 1 (min workers (length ordered))))
         (shards (partition-round-robin ordered pool-size))
         (results (make-hash-table-eq)))
    (def (run-worker-shard! wid shard-nodes)
      (if (null? shard-nodes)
        '()
        (let ((p (open-process (list path: gxi-exe
                                     arguments: '("dev/docs-contract-worker.ss")
                                     environment: env-list
                                     stdin-redirection: #t
                                     stdout-redirection: #t
                                     stderr-redirection: #t)))
              (out-list '())
              (seq 0))
          (try
            (let ((banner (read p)))
              (unless (equal? banner '(worker-ready))
                (error "Warm docs worker failed startup" banner)))
            (for-each
              (lambda (node)
                (set! seq (+ seq 1))
                (let* ((id (.ref node 'id))
                       (t  (hash-ref task-map id))
                       (fp (hash-ref fp-table id))
                       (t0 (now-ms)))
                  (write (.ref t 'req) p)
                  (newline p)
                  (force-output p)
                  (let* ((reply (read p))
                         (ms (- (now-ms) t0))
                         (ok? (and (pair? reply) (eq? (car reply) 'ok)))
                         (st  (if ok? 'ok 'fail))
                         (txt (if (and (pair? reply) (pair? (cdr reply)) (string? (cadr reply)))
                                (cadr reply)
                                (object->string reply)))
                         (tail (split-lines txt))
                         (rec `((id . ,id) (status . ,st) (rc . ,(if ok? 0 1)) (elapsed-ms . ,ms)
                                (cas-hit . #f) (fingerprint . ,fp))))
                    (when ok?
                      (atomic-write-sexp! (cas-node-path cas-dir fp) rec
                                          (string-append (number->string wid) "-" (number->string seq))))
                    (set! out-list (cons (list id rec tail ok? ms) out-list)))))
              shard-nodes)
            (reverse out-list)
            (finally
              (close-port p)
              (process-status p))))))
    (let* ((threads
            (let lp ((shs shards) (wid 0) (acc '()))
              (if (null? shs)
                (reverse acc)
                (let ((sh (car shs)) (w wid))
                  (lp (cdr shs) (+ wid 1)
                      (cons (thread-start! (make-thread (lambda () (run-worker-shard! w sh))))
                            acc))))))
           (all-items (apply append (map thread-join! threads))))
      (for-each
        (lambda (item)
          (let ((id (list-ref item 0))
                (rec (list-ref item 1))
                (tail (list-ref item 2))
                (ok? (list-ref item 3))
                (ms (list-ref item 4)))
            (hash-put! results id (cons rec tail))
            (displayln (if ok? "[OK   " "[FAIL ") (fmt-sec ms) "s] " id)
            (for-each (lambda (ln) (displayln "    | " ln))
                      (if ok?
                        (filter (lambda (l) (or (str-contains l "_OK") (str-contains l "CONTRACT_FAIL"))) tail)
                        tail))))
        all-items)
      (force-output)
      results)))

(def (main . args)
  (let* ((t0 (now-ms))
         (workers (vm-procs)) (timeout-s 240) (no-cache? #f) (no-adv? #f) (with-adv? #f) (list-only? #f)
         (cas-dir ".cache/docs-cas")
         (gxi-exe "/opt/homebrew/bin/gxi")
         (gpath   (path-expand ".gerbil" (current-directory)))
         (gload   "")
         (dirs '()))
    (let lp ((xs args))
      (unless (null? xs)
        (let ((a (car xs)))
          (cond
           ((string=? a "--workers") (set! workers (max 1 (string->number (cadr xs)))) (lp (cddr xs)))
           ((string=? a "--timeout") (set! timeout-s (max 10 (string->number (cadr xs)))) (lp (cddr xs)))
           ((string=? a "--cas-dir") (set! cas-dir (cadr xs)) (lp (cddr xs)))
           ((string=? a "--gxi") (set! gxi-exe (cadr xs)) (lp (cddr xs)))
           ((string=? a "--gerbil-path") (set! gpath (cadr xs)) (lp (cddr xs)))
           ((string=? a "--gerbil-loadpath") (set! gload (cadr xs)) (lp (cddr xs)))
           ((string=? a "--no-cache") (set! no-cache? #t) (lp (cdr xs)))
           ((string=? a "--no-adversarial") (set! no-adv? #t) (lp (cdr xs)))
           ((string=? a "--with-adversarial") (set! with-adv? #t) (lp (cdr xs)))
           ((string=? a "--list") (set! list-only? #t) (lp (cdr xs)))
           (else (set! dirs (cons a dirs)) (lp (cdr xs)))))))
    (let ((explicit-subscope? (and (pair? dirs) (not (equal? dirs '("docs"))))))
      (when (and explicit-subscope? (not with-adv?))
        (set! no-adv? #t)))
    (set! dirs (if (null? dirs) '("docs") (reverse dirs)))
    (let* ((env-list (build-worker-env gpath gload))
           (sha-cache (make-hash-table))
           (contract-files (collect-files "docs/contracts" '(".org" ".json")))
           (verifier-files (list "dev/docs-contract-helpers.ss"
                                 "dev/verify-docs-contracts.ss"
                                 "dev/docs-settlement-plan.ss"
                                 "dev/docs-contract-worker.ss"))
           (adv-files (append verifier-files contract-files
                              (list "t/yanxu/Docs/org-contract-adversarial-test.ss")))
           (graph-files (append verifier-files
                                (list "project.sysml")
                                (collect-files "dev/sysml" '(".sysml"))
                                (apply append (map (lambda (d) (collect-files d '(".org") #t)) dirs))))
           (tasks
            (append
              (list (make-docs-task 'docs/graph-sysml-links (list 'graph-only dirs)
                                    (hash-file-set graph-files sha-cache) timeout-s))
              (apply append
                (map (lambda (d)
                       (let ((org-fs (collect-files d '(".org") #t)))
                         (map (lambda (f)
                                (let ((tid (string->symbol (string-append "docs/contract/" f)))
                                      (fs  (append verifier-files contract-files (list f))))
                                  (make-docs-task tid (list 'contract-file f)
                                                  (hash-file-set fs sha-cache) timeout-s)))
                              org-fs)))
                     dirs))
              (if no-adv?
                '()
                (let ((adv-hashes (hash-file-set adv-files sha-cache)))
                  (map (lambda (sh)
                         (let ((tid (string->symbol (string-append "docs/adversarial/" (symbol->string sh)))))
                           (make-docs-task tid (list 'adversarial-shard sh) adv-hashes timeout-s)))
                       '(synth m1-4 m5-8 m9-13 m14-18 m19-24 m25-30 m31-34)))))))
      (set! cas-dir (ensure-cas-dir! cas-dir))
      (let* ((strategy (.o (:: @ ParallelFrontierStrategy.)
                           name: 'kontinuum-docs-fanout-frontier
                           max-concurrency: workers))
             (dag (funflow-dag-build (map (lambda (t) (.ref t 'node)) tasks) strategy: strategy)))
        (unless (.ref dag 'valid?) (error "FunFlow docs DAG invalid"))
        (let* ((task-map (make-hash-table-eq))
               (fp-table (.ref dag 'fingerprint-table))
               (completed-cas (make-hash-table-eq)))
          (for-each (lambda (t)
                      (let* ((id (.ref t 'id)) (fp (hash-ref fp-table id)))
                        (hash-put! task-map id t)
                        (when (and (not no-cache?) (cas-disk-hit? cas-dir id fp))
                          (hash-put! completed-cas id fp))))
                    tasks)
          (let* ((resume (funflow-resume-plan dag completed-cas-table: completed-cas strategy: strategy))
                 (skipped (.ref resume 'skipped-nodes))
                 (ready   (append (.ref resume 'ready-frontier) (.ref resume 'deferred-frontier))))
            (displayln "[funflow-docs] nodes=" (length tasks)
                       " cas_hits=" (length skipped)
                       " to_run=" (length ready)
                       " workers=" workers
                       " vm_procs=" (vm-procs)
                       (if no-cache? " mode=cold" " mode=cas"))
            (when list-only?
              (for-each (lambda (id)
                          (displayln "  " (if (memq id skipped) "[CAS] " "[RUN] ") id))
                        (.ref dag 'topological-order))
              (exit 0))
            (let* ((res (if (pair? ready)
                          (execute-frontier-fanout! ready task-map fp-table strategy cas-dir workers gxi-exe env-list)
                          (make-hash-table-eq)))
                   (failed (filter (lambda (id) (not (eq? (cdr (assq 'status (car (hash-ref res id)))) 'ok))) ready))
                   (wall-ms (- (now-ms) t0)))
              (when (pair? failed)
                (displayln "DOCS_FUNFLOW_VERIFY_FAILED (failed=" (length failed) " wall_s=" (fmt-sec wall-ms) ")")
                (exit 1))
              (displayln "DOCS_FUNFLOW_VERIFY_OK (nodes=" (length tasks)
                         " cas_hits=" (length skipped)
                         " ran=" (length ready)
                         " workers=" workers
                         " vm_procs=" (vm-procs)
                         " wall_s=" (fmt-sec wall-ms)
                         " dag_digest=" (.ref dag 'dag-digest) ")"))))))))
