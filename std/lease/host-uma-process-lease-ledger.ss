;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/host-uma-process-lease-ledger
;;;
;;; Sanctioned Cross-Process UMA Ledger Codec, PID Liveness/Zombie Classifiers,
;;; Atomic Fault Telemetry, & Bounded POSIX `flock` Utilities.
;;;
;;; Strictly Tier-1 `std/` (`STD_IMPORTS_HIGHER=0`): zero raw OS calls, zero
;;; `thread-sleep!`, zero hardcoded `/tmp` paths, zero raw `box`/mutex.

(import :std/sync/atomic
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/contracts/host-thread-port-capability
        :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability)

(export
  host-uma-lease-fault-count
  reset-host-uma-lease-fault-count!
  %record-uma-fault!
  %next-lease-seq!
  %clean-tag
  %split-char
  %parse-int-def
  %parse-sym-role
  %format-uma-ledger
  %parse-uma-ledger
  host-uma-lease-dir
  host-uma-pid-stat-zombie?
  host-uma-procfs-stat-zombie?
  host-uma-pid-alive?
  %pid-alive?
  %reap-uma-dead-entries
  %read-uma-ledger-locked
  %write-uma-ledger-locked!
  %with-uma-flock)

(declare (block) (standard-bindings) (extended-bindings))

(def +host-uma-lease-faults+ (make-atomic-fxbox 0))
(def +host-uma-lease-seq+    (make-atomic-fxbox 0))

(def (host-uma-lease-fault-count) => :fixnum
  (atomic-fxbox-ref +host-uma-lease-faults+ (memory-order acquire)))

(def (reset-host-uma-lease-fault-count!) => :void
  (atomic-fxbox-swap! +host-uma-lease-faults+ 0 (memory-order acquire-release))
  (void))

(def (%record-uma-fault! _e) => :void
  (atomic-fxbox-fetch-add! +host-uma-lease-faults+ 1 (memory-order acquire-release))
  (void))

(def (%next-lease-seq!) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! +host-uma-lease-seq+ 1 (memory-order acquire-release)) 1))

(def (%clean-tag (s : :string)) => :string
  (let* ((n (fxmin 64 (string-length s)))
         (out (make-string n #\_)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (let ((c (string-ref s i)))
        (string-set! out i
          (if (or (char=? c #\|) (char=? c #\newline) (char=? c #\return)) #\_ c))))))

(def (%split-char (s : :string) (sep : :char)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (st 0) (acc '()))
      (cond
        ((fx>= i n) (reverse (cons (substring s st n) acc)))
        ((char=? (string-ref s i) sep) (lp (fx+ i 1) (fx+ i 1) (cons (substring s st i) acc)))
        (else (lp (fx+ i 1) st acc))))))

(def (%parse-int-def (s : :string) (d : :fixnum)) => :fixnum
  (let ((v (string->number s)))
    (if (and (integer? v) (exact? v) (fixnum? v)) (:- v :fixnum) d)))

(def (%parse-sym-role (s : :string)) => :symbol
  (if (string=? s "primary") 'primary 'aux))

(def (%format-uma-ledger (actives : :list) (waiters : :list)
                         (active->fields : :procedure)
                         (waiter->fields : :procedure)) => :string
  (let ((os (open-output-string)))
    (for-each
      (lambda (r)
        (let-values (((lid pid role model-mib kv-mib total-mib tag acq-s) (active->fields r)))
          (display "ACTIVE|" os) (display lid os) (display "|" os)
          (display pid os) (display "|" os)
          (display (if (eq? role 'primary) "primary" "aux") os) (display "|" os)
          (display model-mib os) (display "|" os) (display kv-mib os) (display "|" os)
          (display total-mib os) (display "|" os) (display (%clean-tag tag) os) (display "|" os)
          (display acq-s os) (newline os)))
      actives)
    (for-each
      (lambda (w)
        (let-values (((tid pid role total-mib tag enq-s) (waiter->fields w)))
          (display "WAIT|" os) (display tid os) (display "|" os)
          (display pid os) (display "|" os)
          (display (if (eq? role 'primary) "primary" "aux") os) (display "|" os)
          (display total-mib os) (display "|" os) (display (%clean-tag tag) os) (display "|" os)
          (display enq-s os) (newline os)))
      waiters)
    (get-output-string os)))

(def (%parse-uma-ledger (txt : :string) (make-active : :procedure) (make-waiter : :procedure))
  (let ((lines (%split-char txt #\newline))
        (acts '())
        (waits '()))
    (for-each
      (lambda (ln)
        (when (fx> (string-length ln) 0)
          (let ((fs (%split-char ln #\|)))
            (cond
              ((and (pair? fs) (string=? (car fs) "ACTIVE") (fx>= (length fs) 9))
               (set! acts
                 (cons (make-active
                         (list-ref fs 1)
                         (%parse-int-def (list-ref fs 2) 0)
                         (%parse-sym-role (list-ref fs 3))
                         (%parse-int-def (list-ref fs 4) 0)
                         (%parse-int-def (list-ref fs 5) 0)
                         (%parse-int-def (list-ref fs 6) 0)
                         (list-ref fs 7)
                         (%parse-int-def (list-ref fs 8) 0))
                       acts)))
              ((and (pair? fs) (string=? (car fs) "WAIT") (fx>= (length fs) 7))
               (set! waits
                 (cons (make-waiter
                         (list-ref fs 1)
                         (%parse-int-def (list-ref fs 2) 0)
                         (%parse-sym-role (list-ref fs 3))
                         (%parse-int-def (list-ref fs 4) 0)
                         (list-ref fs 5)
                         (%parse-int-def (list-ref fs 6) 0))
                       waits)))))))
      lines)
    (values (reverse acts) (reverse waits))))

(def (host-uma-lease-dir) => :string
  (let ((e1 (host-env-get "KONTINUUM_UMA_LEASE_DIR" #f)))
    (if (and (string? e1) (fx> (string-length (:- e1 :string)) 0))
      (:- e1 :string)
      (let ((hm (host-env-get "HOME" #f)))
        (if (and (string? hm) (fx> (string-length (:- hm :string)) 0))
          (string-append (:- hm :string) "/" (host-cache-subpath "kontinuum-uma-leases"))
          (host-cache-subpath "kontinuum-uma-leases"))))))

;; Pure zombie/dead state classifiers for BSD/macOS `ps -o stat=` and Linux `/proc/<pid>/stat`.
(def (%first-nonws-char (s : :string) (start : :fixnum := 0))
  (let lp ((i start :- :fixnum) (n (string-length s) :- :fixnum))
    (and (fx< i n)
         (let ((c (string-ref s i)))
           (if (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return))
             (lp (fx+ i 1) n) c)))))

(def (host-uma-pid-stat-zombie? (stat-str : :string)) => :boolean
  (let ((c (%first-nonws-char stat-str 0)))
    (and (char? c) (or (char=? c #\Z) (char=? c #\z) (char=? c #\X) (char=? c #\x)))))

(def (host-uma-procfs-stat-zombie? (proc-stat : :string)) => :boolean
  (let lp ((i (fx- (string-length proc-stat) 1) :- :fixnum))
    (and (fx>= i 0)
         (if (char=? (string-ref proc-stat i) #\))
           (let ((c (%first-nonws-char proc-stat (fx+ i 1))))
             (and (char? c) (or (char=? c #\Z) (char=? c #\z) (char=? c #\X) (char=? c #\x))))
           (lp (fx- i 1))))))

(def (host-uma-pid-alive? (pid : :fixnum)) => :boolean
  (cond
    ((fx<= pid 1) #f)
    ((not (host-process-signal-pid! pid 0)) #f)
    ((eq? (host-os-port-system-os-tag) 'hermetic) #t)
    ((eq? (host-os-port-kind) 'linux)
     (let ((p (string-append (host-os-port-procfs-root) "/" (number->string pid) "/stat")))
       (if (host-storage-file-exists? p)
         (with-catch (lambda (_e) #t) (lambda () (not (host-uma-procfs-stat-zombie? (host-storage-read-file-string p)))))
         #t)))
    ((eq? (host-os-port-kind) 'macos)
     (let ((ps-exe (host-process-resolve-executable "ps"))
           (rss-ok? (lambda () (let ((r (host-os-process-rss-bytes pid))) (and (integer? r) (> r 0))))))
       (if (not (string? ps-exe)) (rss-ok?)
         (with-catch (lambda (_e) (rss-ok?))
           (lambda ()
             (let-values (((rc out to?) (host-process-run-capture ps-exe (list "-o" "stat=" "-p" (number->string pid)) stderr-to-stdout?: #f timeout-ms: 500)))
               (cond (to? #t) ((not (fx= rc 0)) #f)
                     (else (and (char? (%first-nonws-char out 0)) (not (host-uma-pid-stat-zombie? out)))))))))))
    (else #t)))

(def (%pid-alive? (pid : :fixnum) (self-pid : :fixnum) (probe-fn : :t)) => :boolean
  (cond
    ((fx<= pid 1) #f)
    ((fx= pid self-pid) #t)
    ((procedure? probe-fn) (and (probe-fn pid) #t))
    (else (host-uma-pid-alive? pid))))

(def (%reap-uma-dead-entries (acts : :list) (waits : :list) (self-pid : :fixnum) (probe-fn : :t)
                             (active-pid-fn : :procedure) (waiter-pid-fn : :procedure))
  (let ((la (let lp ((r acts) (acc '()))
              (if (null? r) (reverse acc)
                (let ((e (car r)))
                  (lp (cdr r) (if (%pid-alive? (:- (active-pid-fn e) :fixnum) self-pid probe-fn)
                                (cons e acc) acc))))))
        (lw (let lp ((r waits) (acc '()))
              (if (null? r) (reverse acc)
                (let ((w (car r)))
                  (lp (cdr r) (if (%pid-alive? (:- (waiter-pid-fn w) :fixnum) self-pid probe-fn)
                                (cons w acc) acc)))))))
    (values la lw)))

(def (%read-uma-ledger-locked (ledger-path : :string) (make-active : :procedure) (make-waiter : :procedure))
  (if (not (host-storage-file-exists? ledger-path))
    (values '() '())
    (with-catch
      (lambda (e) (%record-uma-fault! e) (values '() '()))
      (lambda () (%parse-uma-ledger (host-storage-read-file-string ledger-path) make-active make-waiter)))))

(def (%write-uma-ledger-locked! (ledger-path : :string) (pid : :fixnum)
                                (acts : :list) (waits : :list)
                                (active->fields : :procedure)
                                (waiter->fields : :procedure)) => :void
  (let ((tmp (string-append ledger-path ".tmp." (number->string pid)))
        (body (%format-uma-ledger acts waits active->fields waiter->fields)))
    (with-catch
      %record-uma-fault!
      (lambda ()
        (host-storage-call-with-output-file tmp (lambda (p) (display body p)))
        (host-storage-rename-file tmp ledger-path)
        (void)))))

;; Bounded zero-CPU POSIX `flock` wrapper (uses `host-thread-receive` for micro-backoff!).
(def (%with-uma-flock (dir : :string) thunk)
  (with-catch %record-uma-fault! (lambda () (host-storage-create-directory* dir)))
  (let ((lpath (string-append dir "/uma-ledger.lock")))
    (let lp ((tries 0))
      (let-values (((st hdl) (host-storage-try-acquire-lock! lpath)))
        (cond
          ((eq? st 'ok)
           (with-catch
             (lambda (e) (host-storage-release-lock! hdl) (raise e))
             (lambda ()
               (let ((res (thunk)))
                 (host-storage-release-lock! hdl)
                 res))))
          ((and (eq? st 'contended) (fx< tries 200))
           (host-thread-receive 0.02 'uma-lock-retry)
           (lp (fx+ tries 1)))
          (else
           (error "host-uma-process-lease: failed to acquire cross-process UMA flock" lpath st)))))))
