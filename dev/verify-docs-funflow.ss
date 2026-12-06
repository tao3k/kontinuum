#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative True-SMP Org-SDD & Org-Contract Verification Driver powered by
;;; `tao3k/agentic-ai-lab/modules/funflow/durable-dag`:
;;;   - Decomposes Org-SDD verification into atomic `FunflowNode.` (`PureCAS.`)
;;;     leaves:
;;;       1. `docs/graph-sysml-links` (SDD DAG + SysML v2 traceability + active anchors)
;;;       2. `docs/contracts/<dir>`   (per-directory `org-directory-validate`)
;;;       3. `docs/adversarial/<shard>` (5 parallel shards covering all 2 synthetic
;;;          positive specs + 13 hostile negative mutants)
;;;   - Schedules ready leaves across True-SMP Gambit worker threads (`-:pN`) via
;;;     `ParallelFrontierStrategy.` + `funflow-resume-plan` + `strategy-admit-frontier`.
;;;   - Caches passing receipts in crash-atomic SHA-256 CAS (`.cache/docs-cas/`)
;;;     so unchanged contract dirs & adversarial shards hit in 0 ms!

(import (only-in :clan/poo/object .o .ref)
        (only-in :std/crypto/digest sha256)
        (only-in :std/encoding/hex hex-encode)
        (only-in :std/list/list filter)
        (only-in :std/misc/ports read-file-string read-file-u8vector)
        (only-in :std/os/signal kill SIGKILL)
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

(def (collect-files root exts)
  (if (not (file-exists? root))
    '()
    (let walk ((p root))
      (case (file-info-type (file-info p #f))
        ((directory)
         (apply append
           (map (lambda (n) (walk (path-expand n p)))
                (list-sort string<? (directory-files p)))))
        ((regular)
         (if (or (null? exts) (let lp ((es exts))
                                (and (pair? es) (or (str-suffix? (car es) p) (lp (cdr es))))))
           (list p)
           '()))
        (else '())))))

(def (extract-linked-targets design-dir)
  (let ((seen (make-hash-table)) (out '()))
    (for-each
      (lambda (p)
        (let ((base (path-directory p))
              (txt  (read-file-string p)))
          (let lp ((pos 0))
            (let ((i (str-contains txt "[[file:" pos)))
              (when i
                (let ((j (str-contains txt "]" (+ i 7))))
                  (when j
                    (let* ((raw (substring txt (+ i 7) j))
                           (sep (str-contains raw "::"))
                           (rel (if sep (substring raw 0 sep) raw)))
                      (unless (and (> (string-length rel) 0) (char=? (string-ref rel 0) #\/))
                        (let ((tgt (path-normalize (path-expand rel base))))
                          (when (and (file-exists? tgt)
                                     (eq? (file-info-type (file-info tgt #f)) 'regular)
                                     (not (hash-get seen tgt)))
                            (hash-put! seen tgt #t)
                            (set! out (cons tgt out))))))
                    (lp (+ j 1)))))))))
      (collect-files design-dir '(".org")))
    (list-sort string<? out)))

(def (file-sha256-cached path cache mu)
  (let ((norm (path-normalize path)))
    (mutex-lock! mu)
    (let ((hit (hash-get cache norm)))
      (mutex-unlock! mu)
      (or hit
          (let ((h (if (file-exists? norm)
                     (hex-encode (sha256 (read-file-u8vector norm)))
                     "MISSING")))
            (mutex-lock! mu)
            (hash-put! cache norm h)
            (mutex-unlock! mu)
            h)))))

(def (hash-file-set files cache mu)
  (map (lambda (f) (list f (file-sha256-cached f cache mu)))
       (list-sort string<? files)))

(def (ensure-dir! p) (unless (file-exists? p) (create-directory* p)))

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

(def (atomic-write-sexp! path obj nonce)
  (let ((tmp (string-append path ".tmp." (number->string nonce))))
    (call-with-output-file tmp
      (lambda (port) (write obj port) (newline port) (force-output port)))
    (rename-file tmp path)))

(def (build-worker-env gpath gloadpath)
  (let* ((drop '("SDKROOT" "DEVELOPER_DIR" "GERBIL_PATH" "GERBIL_LOADPATH"
                 "GERBIL_HOME" "GERBIL_GSC" "DYLD_FALLBACK_LIBRARY_PATH"))
         (base (map (lambda (kv) (string-append (car kv) "=" (cdr kv)))
                    (filter (lambda (kv) (not (member (car kv) drop)))
                            (get-environment-variables)))))
    (append base
            (list (string-append "GERBIL_PATH=" gpath)
                  (string-append "GERBIL_LOADPATH=" gloadpath)
                  "COMPILER_PATH=/usr/bin"))))

(def (run-proc-with-watchdog! exe args env-list timeout-s)
  (let* ((t0 (now-ms))
         (p  (open-process (list path: exe
                                 arguments: args
                                 environment: env-list
                                 stdin-redirection: #f
                                 stdout-redirection: #t
                                 stderr-redirection: #t)))
         (lines '())
         (reader (thread-start!
                  (make-thread
                   (lambda ()
                     (with-catch void
                       (lambda ()
                         (let lp ((ln (read-line p)))
                           (unless (eof-object? ln)
                             (set! lines (cons ln lines))
                             (lp (read-line p))))))))))
         (deadline (+ t0 (* timeout-s 1000)))
         (status-raw
          (let wait ()
            (let ((st (process-status p 0.05 'timeout)))
              (cond
               ((not (eq? st 'timeout)) st)
               ((>= (now-ms) deadline)
                (with-catch void (lambda () (kill (process-pid p) SIGKILL)))
                'timeout)
               (else (wait)))))))
    (with-catch void (lambda () (thread-join! reader 1.0 'ok)))
    (with-catch void (lambda () (close-port p)))
    (let* ((ms (- (now-ms) t0))
           (tail (reverse lines)))
      (if (eq? status-raw 'timeout)
        (list 'timeout -1 ms tail)
        (let ((rc (if (fixnum? status-raw)
                    (if (= (bitwise-and status-raw #x7f) 0)
                      (arithmetic-shift status-raw -8)
                      (+ 128 (bitwise-and status-raw #x7f)))
                    1)))
          (list (if (= rc 0) 'ok 'fail) rc ms tail))))))

(def (make-docs-task id exe args inputs timeout-s)
  (let* ((code-dig (funflow-canonical-sha256 (list id exe args)))
         (in-dig   (funflow-canonical-sha256 inputs))
         (env-dig  (funflow-canonical-sha256 (list 'kontinuum-docs-v1 exe)))
         (node (funflow-dag-node id
                                 needs: '()
                                 source-cut: "kontinuum-docs.v1"
                                 step-code-digest: code-dig
                                 env-digest: env-dig
                                 input-digest: in-dig
                                 effect-class: PureCAS.)))
    (.o bind-these: #f id: id node: node exe: exe args: args timeout-s: timeout-s)))

(def (execute-frontier-smp! ready-ids task-map fp-table strategy cas-dir workers env-list)
  (let* ((mu (make-mutex 'docs-frontier))
         (cv (make-condition-variable 'docs-frontier-cv))
         (pending (map (lambda (id) (.ref (hash-ref task-map id) 'node)) ready-ids))
         (active 0) (nonce 0) (done 0)
         (total (length ready-ids))
         (results (make-hash-table-eq)))
    (def (launch! node)
      (let* ((id (.ref node 'id))
             (t  (hash-ref task-map id))
             (fp (hash-ref fp-table id)))
        (thread-start!
         (make-thread
          (lambda ()
            (let* ((res (run-proc-with-watchdog! (.ref t 'exe) (.ref t 'args) env-list (.ref t 'timeout-s)))
                   (st (car res)) (rc (cadr res)) (ms (caddr res)) (tail (cadddr res))
                   (rec `((id . ,id) (status . ,st) (rc . ,rc) (elapsed-ms . ,ms)
                          (cas-hit . #f) (fingerprint . ,fp))))
              (mutex-lock! mu)
              (set! nonce (+ nonce 1))
              (let ((n nonce))
                (mutex-unlock! mu)
                (when (eq? st 'ok)
                  (atomic-write-sexp! (cas-node-path cas-dir fp) rec n)))
              (mutex-lock! mu)
              (hash-put! results id (cons rec tail))
              (set! active (- active 1))
              (set! done (+ done 1))
              (displayln (if (eq? st 'ok) "[OK   " "[FAIL ") (fmt-sec ms) "s] " id)
              (when (or (not (eq? st 'ok)) (pair? tail))
                (for-each (lambda (ln) (displayln "    | " ln))
                          (if (eq? st 'ok)
                            (filter (lambda (l) (or (str-contains l "_OK") (str-contains l "CONTRACT_FAIL"))) tail)
                            tail)))
              (force-output)
              (condition-variable-broadcast! cv)
              (mutex-unlock! mu)))))))
    (mutex-lock! mu)
    (let loop ()
      (when (and (pair? pending) (< active workers))
        (let* ((adm (strategy-admit-frontier (.o (:: @ strategy) max-concurrency: (- workers active))
                                             pending (.o)))
               (sel (.ref adm 'selected)))
          (set! pending (.ref adm 'deferred))
          (set! active (+ active (length sel)))
          (for-each launch! sel)))
      (when (< done total)
        (mutex-unlock! mu cv)
        (mutex-lock! mu)
        (loop)))
    (mutex-unlock! mu)
    results))

(def (main . args)
  (let* ((t0 (now-ms))
         (workers (vm-procs)) (timeout-s 240) (no-cache? #f) (no-adv? #f) (list-only? #f)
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
           ((string=? a "--list") (set! list-only? #t) (lp (cdr xs)))
           (else (set! dirs (cons a dirs)) (lp (cdr xs)))))))
    (set! dirs (if (null? dirs) '("docs/templates" "docs/rfcs" "docs/designs") (reverse dirs)))
    (let* ((env-list (build-worker-env gpath gload))
           (sha-cache (make-hash-table))
           (sha-mu (make-mutex 'docs-sha))
           (contract-files (collect-files "docs/contracts" '(".org" ".json")))
           (verifier-files (list "dev/verify-docs-contracts.ss"))
           (adv-files (append verifier-files contract-files (list "t/yanxu/Docs/org-contract-adversarial-test.ss")))
           (graph-files (append verifier-files
                                (list "project.sysml")
                                (collect-files "dev/sysml" '(".sysml"))
                                (collect-files "docs" '(".org"))
                                (extract-linked-targets "docs/designs")))
           (tasks
            (append
              (list (make-docs-task 'docs/graph-sysml-links gxi-exe
                                    '("dev/verify-docs-contracts.ss" "--graph-only")
                                    (hash-file-set graph-files sha-cache sha-mu) timeout-s))
              (apply append
                (map (lambda (d)
                       (let ((org-fs (collect-files d '(".org"))))
                         (map (lambda (f)
                                (let ((tid (string->symbol (string-append "docs/contract/" f)))
                                      (fs  (append verifier-files contract-files (list f))))
                                  (make-docs-task tid gxi-exe
                                                  (list "dev/verify-docs-contracts.ss" "--contract-file" f)
                                                  (hash-file-set fs sha-cache sha-mu) timeout-s)))
                              org-fs)))
                     dirs))
              (if no-adv?
                '()
                (let ((adv-hashes (hash-file-set adv-files sha-cache sha-mu)))
                  (map (lambda (sh)
                         (let ((tid (string->symbol (string-append "docs/adversarial/" (symbol->string sh))))
                               (expr (string-append
                                      "(import :tao3k/kontinuum/t/yanxu/Docs/org-contract-adversarial-test) "
                                      "(run-org-adversarial-shard! (quote " (symbol->string sh) "))")))
                           (make-docs-task tid gxi-exe (list "-e" expr) adv-hashes timeout-s)))
                       '(synth m1-3 m4-6 m7-9 m10-13)))))))
      (ensure-dir! (string-append cas-dir "/nodes"))
      (let* ((strategy (.o (:: @ ParallelFrontierStrategy.)
                           name: 'kontinuum-docs-smp-frontier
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
                          (execute-frontier-smp! ready task-map fp-table strategy cas-dir workers env-list)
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
