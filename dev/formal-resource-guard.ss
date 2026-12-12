;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Gerbil-Scheme + C11 Kernel Syscall Memory-Bounded FunFlow Executor
;;; (`dev/formal-resource-guard.ss`):
;;;   - Zero shell scripts, zero `ps` subprocess forks, zero `/tmp` lockfiles!
;;;   - Uses C11 `proc_pidinfo(PROC_PIDTASKINFO)` / `/proc/<pid>/statm` via
;;;     `c-kont-substrate-process-rss-bytes` to poll exact child RSS every 100ms
;;;     and immediately SIGKILL runaway CBMC/Lean/Quint SAT solvers exceeding
;;;     `max-rss-mb` (default 1536 MiB).
;;;   - Enforces FunFlow frontier memory-budget admission (`<= 25%` of host RAM)
;;;     and per-family CBMC concurrency cap (`<= 2` concurrent SAT solvers).

(import (only-in :clan/poo/object .o .ref)
        (only-in :std/os/signal kill SIGKILL)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag
                 strategy-admit-frontier)
        (rename-in (only-in :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
                            host-hw-ram-mb)
                   (host-hw-ram-mb c-kont-hw-ram-mb))
        (rename-in (only-in :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
                            host-os-process-rss-bytes)
                   (host-os-process-rss-bytes c-kont-substrate-process-rss-bytes)))

(export now-ms
        fmt-1dp
        fmt-sec
        default-host-formal-ram-budget-mb
        formal-family-weight-mb
        run-process-guarded
        run-cmd-sequence-guarded
        execute-frontier-guarded-fanout!)

(def (now-ms) (inexact->exact (round (* (##current-time-point) 1000.0))))

(def (fmt-1dp x)
  (let* ((tenths (inexact->exact (round (* x 10.0))))
         (whole  (quotient tenths 10))
         (frac   (abs (remainder tenths 10))))
    (string-append (number->string whole) "." (number->string frac))))

(def (fmt-sec ms) (fmt-1dp (/ ms 1000.0)))

(def (append-tail! tail-box line max-lines)
  (let ((cur (cons line (unbox tail-box))))
    (set-box! tail-box (if (> (length cur) (* max-lines 2))
                         (let take ((k max-lines) (xs cur) (acc '()))
                           (if (or (= k 0) (null? xs)) (reverse acc)
                               (take (- k 1) (cdr xs) (cons (car xs) acc))))
                         cur))))

(def (take-last-lines rev-lines n)
  (let lp ((k n) (xs rev-lines) (acc '()))
    (if (or (= k 0) (null? xs)) acc (lp (- k 1) (cdr xs) (cons (car xs) acc)))))

;; Auto-derive safe host RAM budget from C11 kernel `hw.memsize`: 25% of RAM, clamped [2048, 8192] MiB.
(def (default-host-formal-ram-budget-mb)
  (let* ((mb (with-catch (lambda (_) 0) (lambda () (c-kont-hw-ram-mb))))
         (total-mb (if (> mb 0) mb 16384))
         (quarter  (quotient total-mb 4)))
    (min 8192 (max 2048 quarter))))

;; Declared per-node memory reservation weight (MiB) by formal tool family.
(def (formal-family-weight-mb fam)
  (case fam
    ((cbmc)  1536)
    ((quint)  512)
    ((lean)   512)
    (else     512)))

(def (query-pid-rss-bytes pid)
  (with-catch (lambda (_) 0)
              (lambda () (c-kont-substrate-process-rss-bytes pid))))

;; Executes a direct child process with BOTH wall-clock timeout AND 100ms kernel RSS watchdog.
;; Returns: `(list status rc elapsed-ms tail peak-rss-mb)`
;; where `status` is `'exited`, `'timeout`, or `'oom-killed`.
(def (run-process-guarded exe args timeout-s (max-rss-mb 1536))
  (let* ((t0 (now-ms))
         (deadline (+ t0 (inexact->exact (round (* (max 0.05 timeout-s) 1000.0)))))
         (max-rss-bytes (if (and max-rss-mb (> max-rss-mb 0))
                          (* max-rss-mb 1024 1024)
                          0))
         (p (open-process (list path: exe
                                arguments: args
                                stdin-redirection: #f
                                stdout-redirection: #t
                                stderr-redirection: #t)))
         (pid (process-pid p))
         (tail-box (box '()))
         (reader (thread-start!
                  (make-thread
                   (lambda ()
                     (with-catch void
                       (lambda ()
                         (let lp ()
                           (let ((ln (read-line p)))
                             (unless (eof-object? ln)
                               (append-tail! tail-box ln 30)
                               (lp)))))))))))
    (let ((kill-and-reap!
           (lambda ()
             (with-catch void (lambda () (kill pid SIGKILL)))
             (with-catch void (lambda () (process-status p 2.0 #f)))
             (with-catch void (lambda () (close-port p)))
             (with-catch void (lambda () (thread-join! reader 1.0))))))
      (with-catch
       (lambda (exn) (kill-and-reap!) (raise exn))
       (lambda ()
         (let lp ((peak-bytes 0))
           (let* ((rss (query-pid-rss-bytes pid))
                  (pk  (if (> rss peak-bytes) rss peak-bytes)))
             (cond
              ((and (> max-rss-bytes 0) (> rss max-rss-bytes))
               (kill-and-reap!)
               (let ((pk-mb (quotient pk (* 1024 1024))))
                 (append-tail! tail-box
                   (string-append "FUNFLOW_OOM_GUARD_KILLED (pid=" (number->string pid)
                                  " rss_mb=" (number->string pk-mb)
                                  " > limit_mb=" (number->string max-rss-mb) ")")
                   30)
                 (list 'oom-killed -9 (- (now-ms) t0)
                       (take-last-lines (unbox tail-box) 25) pk-mb)))
              ((>= (now-ms) deadline)
               (kill-and-reap!)
               (list 'timeout -9 (- (now-ms) t0)
                     (take-last-lines (unbox tail-box) 25)
                     (quotient pk (* 1024 1024))))
              (else
               (let* ((rem-s (/ (max 10 (- deadline (now-ms))) 1000.0))
                      (step  (min 0.10 rem-s))
                      (raw   (process-status p step 'running)))
                 (if (eq? raw 'running)
                   (lp pk)
                   (begin
                     (with-catch void (lambda () (thread-join! reader 2.0)))
                     (with-catch void (lambda () (close-port p)))
                     (let* ((sig  (bitwise-and raw 127))
                            (code (if (= sig 0) (arithmetic-shift raw -8) (- sig))))
                       (list 'exited code (- (now-ms) t0)
                             (take-last-lines (unbox tail-box) 25)
                             (quotient pk (* 1024 1024))))))))))))))))

(def (run-cmd-sequence-guarded cmds timeout-s (max-rss-mb 1536))
  (let ((deadline (+ (now-ms) (inexact->exact (round (* timeout-s 1000.0)))))
        (t0 (now-ms)))
    (let lp ((rest cmds) (last-tail '()) (last-rc 0) (peak-mb 0))
      (if (null? rest)
        (list 'ok last-rc (- (now-ms) t0) last-tail peak-mb)
        (let* ((rem-s  (/ (max 10 (- deadline (now-ms))) 1000.0))
               (spec   (car rest))
               (exe    (car spec))
               (args   (cadr spec))
               (exp-rc (caddr spec))
               (res    (run-process-guarded exe args rem-s max-rss-mb))
               (kind   (car res))
               (rc     (cadr res))
               (tail   (cadddr res))
               (pk     (max peak-mb (list-ref res 4))))
          (cond
           ((eq? kind 'oom-killed) (list 'oom-killed rc (- (now-ms) t0) tail pk))
           ((eq? kind 'timeout)    (list 'timeout    rc (- (now-ms) t0) tail pk))
           ((not (= rc exp-rc))    (list 'failed     rc (- (now-ms) t0) tail pk))
           (else (lp (cdr rest) tail rc pk))))))))

;; FunFlow Memory-Budgeted & Family-Capped fan-out Frontier Executor:
;;   Enforces BOTH `active-mem-mb <= host-budget-mb` AND `active-cbmc <= cbmc-max-workers`
;;   in addition to `strategy-admit-frontier` + per-process kernel RSS watchdog!
(def (execute-frontier-guarded-fanout! ready-ids task-map fp-table strategy cas-dir
                                    workers max-rss-mb cbmc-max-workers
                                    host-budget-mb cas-node-path-fn atomic-write-fn)
  (let* ((mu (make-mutex 'formal-frontier))
         (cv (make-condition-variable 'formal-frontier-cv))
         (pending (map (lambda (id) (.ref (hash-ref task-map id) 'node)) ready-ids))
         (active 0)
         (active-cbmc 0)
         (active-mem-mb 0)
         (nonce 0)
         (results (make-hash-table-eq))
         (done-count 0)
         (total (length ready-ids)))
    (def (launch-node! node fam weight-mb)
      (let* ((id (.ref node 'id))
             (task (hash-ref task-map id))
             (fp (hash-ref fp-table id))
             (t-out (.ref task 'timeout-s))
             (cmds (.ref task 'cmds))
             (exp-rc (.ref task 'expected-rc)))
        (thread-start!
         (make-thread
          (lambda ()
            (let* ((res     (run-cmd-sequence-guarded cmds t-out max-rss-mb))
                   (status  (car res))
                   (rc      (cadr res))
                   (ms      (caddr res))
                   (tail    (cadddr res))
                   (peak-mb (list-ref res 4))
                   (rec `((id . ,id)
                          (family . ,fam)
                          (role . ,(.ref task 'role))
                          (status . ,status)
                          (cas-hit . #f)
                          (rc . ,rc)
                          (expected-rc . ,exp-rc)
                          (elapsed-ms . ,ms)
                          (peak-rss-mb . ,peak-mb)
                          (timeout-s . ,t-out)
                          (fingerprint . ,fp))))
              (mutex-lock! mu)
              (set! nonce (+ nonce 1))
              (let ((my-nonce nonce))
                (mutex-unlock! mu)
                (when (eq? status 'ok)
                  (atomic-write-fn (cas-node-path-fn cas-dir fp) rec my-nonce)))
              (mutex-lock! mu)
              (hash-put! results id (cons rec tail))
              (set! active (- active 1))
              (set! active-mem-mb (- active-mem-mb weight-mb))
              (when (eq? fam 'cbmc) (set! active-cbmc (- active-cbmc 1)))
              (set! done-count (+ done-count 1))
              (cond
               ((eq? status 'oom-killed)
                (displayln "[OOM-KILL rss=" peak-mb "MB > " max-rss-mb "MB] " id " (" (fmt-sec ms) "s)")
                (for-each (lambda (ln) (displayln "    | " ln)) tail)
                (force-output))
               ((eq? status 'timeout)
                (displayln "[TIMEOUT " (fmt-1dp t-out) "s] " id " (" (fmt-sec ms) "s)")
                (for-each (lambda (ln) (displayln "    | " ln)) tail)
                (force-output))
               ((not (eq? status 'ok))
                (displayln "[FAIL rc=" rc " exp=" exp-rc "] " id " (" (fmt-sec ms) "s)")
                (for-each (lambda (ln) (displayln "    | " ln)) tail)
                (force-output)))
              (condition-variable-broadcast! cv)
              (mutex-unlock! mu)))))))
    ;; Partition pending nodes respecting FunFlow workers, RAM budget, and CBMC slot cap!
    (mutex-lock! mu)
    (let loop ()
      (when (and (pair? pending) (< active workers))
        (let* ((slots (- workers active))
               (slot-strat (.o (:: @ strategy) max-concurrency: slots))
               (adm (strategy-admit-frontier slot-strat pending (.o)))
               (cands (.ref adm 'selected))
               (rest-defd (.ref adm 'deferred))
               (admitted '())
               (requeued '()))
          (for-each
           (lambda (nd)
             (let* ((task (hash-ref task-map (.ref nd 'id)))
                    (fam  (.ref task 'family))
                    (w-mb (formal-family-weight-mb fam))
                    (cbmc-ok? (or (not (eq? fam 'cbmc)) (< active-cbmc cbmc-max-workers)))
                    (mem-ok?  (or (= active 0) (<= (+ active-mem-mb w-mb) host-budget-mb))))
               (if (and cbmc-ok? mem-ok?)
                 (begin
                   (set! active (+ active 1))
                   (set! active-mem-mb (+ active-mem-mb w-mb))
                   (when (eq? fam 'cbmc) (set! active-cbmc (+ active-cbmc 1)))
                   (set! admitted (cons (list nd fam w-mb) admitted)))
                 (set! requeued (cons nd requeued)))))
           cands)
          (set! pending (append (reverse requeued) rest-defd))
          (for-each (lambda (x) (launch-node! (car x) (cadr x) (caddr x)))
                    (reverse admitted))))
      (when (< done-count total)
        (mutex-unlock! mu cv)
        (mutex-lock! mu)
        (loop)))
    (mutex-unlock! mu)
    results))
