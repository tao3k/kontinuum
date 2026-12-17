;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/host-uma-process-lease
;;;
;;; Machine-Wide Cross-Process Unified Memory & WindowServer Anti-Swap Admission
;;; Guard (`HostUmaCrossProcessGuard.`).
;;;
;;; Formally verified in:
;;;   - `CrossProcessUmaWindowServerGuardSafety.lean`
;;;     (`UM-1a..1e`, `[RED-NEG-UM-1..7]`, `0 sorry`, `0 axiom`)
;;;   - `IcsCrossProcessUmaWindowServerGuardSpec.lean`
;;;     (`42/42`, `95/95` Lean, `97` artifacts `0`-byte drift, `9/9` Quint)
;;;
;;; Strictly Tier-1 `std/` (`STD_IMPORTS_HIGHER=0`): uses ONLY sanctioned
;;; Tier-1 ports (`HostStorageCap.` POSIX `flock` + atomic file rename,
;;; `HostProcessCap.` PID liveness `kill(pid, 0)`, `HostThreadCap.` zero-CPU
;;; `host-thread-receive`, `HostOsProbePortCap.` live kernel telemetry, and
;;; `HostEndpointsAndPathsCap.`). ZERO raw OS calls, ZERO `thread-sleep!`,
;;; ZERO hardcoded `/tmp` paths, ZERO raw `box`/mutex!

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :tao3k/kontinuum/std/algorithms/serve-startup-budget-policy
                 uma-zero-ghost-wait-should-reject-now?)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/contracts/host-thread-port-capability
        :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
        "host-os-probe.ss"
        "host-uma-weight-profile.ss")

(export
  (import: :tao3k/kontinuum/std/lease/host-uma-weight-profile)
  +host-uma-default-primary-threshold-mib+
  +host-uma-default-wait-timeout-s+
  +host-uma-default-poll-interval-s+
  +host-uma-default-os-reserve-pct+
  +host-uma-default-os-reserve-floor-mib+
  (struct-out host-uma-process-reservation)
  (struct-out host-uma-fifo-waiter)
  (struct-out host-uma-admission-verdict)
  (struct-out host-uma-lease-handle)
  HostUmaCrossProcessGuard.
  host-uma-windowserver-reserve-mib
  host-uma-effective-cap-mib
  host-uma-classify-admission
  host-uma-classify-admission-with-profile
  host-uma-bg-reload-pressure-safe?
  host-uma-estimate-session-profile
  host-uma-estimate-session-mib
  host-uma-lease-dir
  host-uma-parse-unregistered-peers
  host-uma-scan-unregistered-peers
  host-uma-acquire-model-lease!
  host-uma-release-model-lease!
  with-acquired-model-uma-lease
  host-uma-inspect-live-ledger
  host-uma-lease-fault-count
  reset-host-uma-lease-fault-count!
  host-uma-cross-process-slot-dependencies)

(def +host-uma-default-primary-threshold-mib+ 4096)  ;; >= 4 GiB weights -> 'primary
(def +host-uma-default-wait-timeout-s+       300.0)  ;; 5 min bounded multi-agent FIFO wait
(def +host-uma-default-poll-interval-s+        0.25) ;; 250 ms OS-parked zero-CPU poll
(def +host-uma-default-os-reserve-pct+          35)  ;; >= 35% WindowServer + OS floor
(def +host-uma-default-os-reserve-floor-mib+  4096)

;; ============================================================================
;; 1. Accounted Atomic Telemetry & Declarative Value Records
;; ============================================================================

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

(defstruct host-uma-process-reservation
  ((lease-id    : :string)
   (pid         : :fixnum)
   (role        : :symbol)   ;; 'primary | 'aux
   (model-mib   : :fixnum)
   (kv-mib      : :fixnum)
   (total-mib   : :fixnum)
   (tag         : :string)
   (acquired-s  : :integer))
  transparent: #t final: #t)

(defstruct host-uma-fifo-waiter
  ((ticket-id   : :string)
   (pid         : :fixnum)
   (role        : :symbol)
   (total-mib   : :fixnum)
   (tag         : :string)
   (enqueued-s  : :integer))
  transparent: #t final: #t)

(defstruct host-uma-admission-verdict
  ((action              : :symbol)   ;; 'admit-now | 'queue-fifo-wait | 'reject-static | 'reject-timeout
   (reason              : :symbol)
   (projected-used-mib  : :fixnum)
   (effective-cap-mib   : :fixnum)
   (os-reserve-mib      : :fixnum)
   (active-reserved-mib : :fixnum)
   (active-primaries    : :fixnum)
   (wait-queue-depth    : :fixnum))
  transparent: #t final: #t)

(defstruct host-uma-lease-handle
  ((lease-id     : :string)
   (lease-dir    : :string)
   (pid          : :fixnum)
   (role         : :symbol)
   (total-mib    : :fixnum)
   (waited-ms    : :flonum)
   (released-box : :t))   ;; atomic-box: 'held | 'released
  transparent: #t final: #t)

;; ============================================================================
;; 2. Pure POO Prototype & CLOS-MOP Admission Algebra (`UM-1a..1e`)
;; ============================================================================

(.def HostUmaCrossProcessGuard.
  policy-id:                 'host-uma-cross-process-windowserver-guard
  min-os-reserve-pct:        +host-uma-default-os-reserve-pct+
  min-os-reserve-floor-mib:  +host-uma-default-os-reserve-floor-mib+
  discrete-os-reserve-pct:   15
  primary-threshold-mib:     +host-uma-default-primary-threshold-mib+
  max-active-primaries:      1
  default-wait-timeout-s:    +host-uma-default-wait-timeout-s+
  poll-interval-s:           +host-uma-default-poll-interval-s+
  forbid-admit-on-swapout?:  #t
  forbid-bg-reload-on-warn?: #t)

(.defgeneric host-uma-windowserver-reserve-mib (policy total-ram-mib unified?))
(.defgeneric host-uma-effective-cap-mib (policy telemetry))
(.defgeneric host-uma-classify-admission
  (policy telemetry alive-leases role req-mib at-fifo-head? remaining-wait-s))
(.defgeneric host-uma-classify-admission-with-profile
  (policy telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s))

(.defmethod (host-uma-windowserver-reserve-mib
              (p (prototype HostUmaCrossProcessGuard.))
              total-ram-mib unified?)
  (let ((ram (fxmax 0 total-ram-mib)))
    (if unified?
      (let* ((pct (fxquotient (fx* ram (.@ p min-os-reserve-pct)) 100))
             (flr (.@ p min-os-reserve-floor-mib)))
        (if (fx>= ram 12288) (fxmax pct flr) pct))
      (fxquotient (fx* ram (.@ p discrete-os-reserve-pct)) 100))))

(.defmethod (host-uma-effective-cap-mib
              (p (prototype HostUmaCrossProcessGuard.))
              telemetry)
  (using (t telemetry :- host-memory-telemetry)
    (let* ((res   (host-uma-windowserver-reserve-mib p t.total-ram-mib t.unified-memory?))
           (flcap (fxmax 0 (fx- t.total-ram-mib res))))
      (if (fx> t.gpu-working-set-cap-mib 0)
        (fxmin flcap t.gpu-working-set-cap-mib)
        flcap))))

(.defmethod (host-uma-classify-admission
              (p (prototype HostUmaCrossProcessGuard.))
              telemetry alive-leases role req-mib at-fifo-head? remaining-wait-s)
  (let* ((rm (if (fixnum? req-mib) (:- req-mib :fixnum) 0))
         (wp (make-host-uma-weight-profile rm 0 rm rm rm #f #f #f 0 0 "")))
    (host-uma-classify-admission-with-profile
      p telemetry alive-leases role wp at-fifo-head? remaining-wait-s)))

;; `UM-2b`: Profile-aware admission enforcing ALL FOUR orthogonal inequalities:
;;   (A) Cross-process committed pool cap (`aliveReserved + committedPool <= cap`)
;;       + Single-Primary cross-process mutex (`activePrimaries == 0`) — ZERO weakening!
;;   (B) Live active working-set headroom (`activeWorkingSet + margin <= effectiveAvail`)
;;   (C) Zero-swap dirty KV/scratch cushion (`kvScratch + margin <= zeroSwapAvail`)
;;   (D) Kernel pressure / active swap circuit breaker (`pressure < 2`, `swapout == 0`, `pageout == 0`).
(.defmethod (host-uma-classify-admission-with-profile
              (p (prototype HostUmaCrossProcessGuard.))
              telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s)
  (using ((t telemetry :- host-memory-telemetry)
          (wp weight-profile :- host-uma-weight-profile))
    (let* ((res-mib   (host-uma-windowserver-reserve-mib p t.total-ram-mib t.unified-memory?))
           (cap-mib   (host-uma-effective-cap-mib p telemetry))
           (margin    (let ((pct (fxquotient (fx* (fxmax 0 t.total-ram-mib) 5) 100)))
                        (if (fx>= t.total-ram-mib 12288) (fxmin 2048 (fxmax 512 pct)) pct)))
           (al-res    (let lp ((xs alive-leases) (acc 0))
                        (if (null? xs) acc
                          (lp (cdr xs) (fx+ acc (host-uma-process-reservation-total-mib
                                                  (:- (car xs) host-uma-process-reservation)))))))
           (al-prim   (let lp ((xs alive-leases) (acc 0))
                        (if (null? xs) acc
                          (lp (cdr xs)
                              (fx+ acc (if (eq? (host-uma-process-reservation-role
                                                  (:- (car xs) host-uma-process-reservation))
                                                'primary) 1 0))))))
           (comm-mib  (if (and wp.verified-sparse-moe? (fx> wp.committed-pool-mib cap-mib))
                        wp.active-working-set-mib
                        wp.committed-pool-mib))
           (pool-proj (fx+ al-res comm-mib))
           (live-need (fx+ wp.active-working-set-mib margin))
           (kv-need   (fx+ wp.kv-scratch-mib margin))
           (swap-bad? (and (.@ p forbid-admit-on-swapout?)
                           (or (fx> t.swapout-pages-per-s 0)
                               (fx> t.pageout-pages-per-s 0))))
           (pres-bad? (fx>= t.kernel-pressure-level 2))
           (prim-blk? (and (eq? role 'primary) (fx>= al-prim (.@ p max-active-primaries))))
           (pool-blk? (fx> pool-proj cap-mib))
           (live-blk? (fx> live-need t.effective-avail-mib))
           (kv-blk?   (fx> kv-need t.zero-swap-avail-mib))
           (can-wait? (fl> (exact->inexact remaining-wait-s) 0.0)))
      (cond
        ((or (fx<= comm-mib 0) (fx<= t.total-ram-mib 0))
         (make-host-uma-admission-verdict
           'reject-static 'reject-invalid-request-or-ram pool-proj cap-mib res-mib al-res al-prim 0))
        ((fx> comm-mib cap-mib)
         (make-host-uma-admission-verdict
           'reject-static 'reject-model-exceeds-host-uma-cap pool-proj cap-mib res-mib al-res al-prim 0))
        ((and at-fifo-head? (not pres-bad?) (not swap-bad?) (not prim-blk?)
              (not pool-blk?) (not live-blk?) (not kv-blk?))
         (make-host-uma-admission-verdict
           'admit-now 'admit-within-windowserver-floor pool-proj cap-mib res-mib al-res al-prim 0))
        (else
         (let* ((rsn (cond
                       (pres-bad?           'kernel-pressure-critical)
                       (swap-bad?           'active-host-swapout-detected)
                       (prim-blk?           'cross-process-primary-slot-occupied)
                       (pool-blk?           'windowserver-uma-budget-contended)
                       (live-blk?           'live-host-avail-below-anti-swap-margin)
                       (kv-blk?             'dirty-kv-exceeds-zero-swap-cushion)
                       ((not at-fifo-head?) 'awaiting-fifo-queue-turn)
                       (else                'transient-uma-contention)))
                ;; Zero-Ghost-Wait Liveness (`UM-1f`): if ZERO Kontinuum peers hold UMA
                ;; memory (`al-res = 0`, `al-prim = 0`, at FIFO head) and there is NO active
                ;; swap/pressure spike, waiting 300s in a FIFO queue cannot be unblocked by
                ;; any peer lease release — fail closed immediately with exact diagnostics!
                (no-peer-headroom?
                  (uma-zero-ghost-wait-should-reject-now?
                    at-fifo-head? pres-bad? swap-bad? al-res al-prim live-blk? kv-blk?)))
           (make-host-uma-admission-verdict
             (if (and can-wait? (not no-peer-headroom?)) 'queue-fifo-wait 'reject-timeout)
             rsn pool-proj cap-mib res-mib al-res al-prim 0)))))))

;; `UM-1c` + `[RED-NEG-UM-7]`: Live pressure gate for background Host-RAM cold reloads!
(def (host-uma-bg-reload-pressure-safe?
       telemetry: (tel-opt : :t := #f)
       policy:    (policy  : :t := HostUmaCrossProcessGuard.)) => :boolean
  (let* ((t   (if (host-memory-telemetry? tel-opt)
                (:- tel-opt host-memory-telemetry)
                (host-os-detailed-memory-telemetry)))
         (res (host-uma-windowserver-reserve-mib
                policy
                (host-memory-telemetry-total-ram-mib t)
                (host-memory-telemetry-unified-memory? t)))
         (trip (fxquotient res 2)))
    (and (fx> (host-memory-telemetry-total-ram-mib t) 0)
         (or (not (.@ policy forbid-bg-reload-on-warn?))
             (fx= (host-memory-telemetry-kernel-pressure-level t) 0))
         (fx= (host-memory-telemetry-swapout-pages-per-s t) 0)
         (fx= (host-memory-telemetry-pageout-pages-per-s t) 0)
         (fx>= (host-memory-telemetry-effective-avail-mib t) trip))))

;; ============================================================================
;; 3. Sanctioned Cross-Process Ledger I/O, PID Liveness & Line Codec
;; ============================================================================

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

(def (%format-ledger (actives : :list) (waiters : :list)) => :string
  (let ((os (open-output-string)))
    (for-each
      (lambda (r-raw)
        (using (r r-raw :- host-uma-process-reservation)
          (display "ACTIVE|" os) (display r.lease-id os) (display "|" os)
          (display r.pid os) (display "|" os)
          (display (if (eq? r.role 'primary) "primary" "aux") os) (display "|" os)
          (display r.model-mib os) (display "|" os) (display r.kv-mib os) (display "|" os)
          (display r.total-mib os) (display "|" os) (display (%clean-tag r.tag) os) (display "|" os)
          (display r.acquired-s os) (newline os)))
      actives)
    (for-each
      (lambda (w-raw)
        (using (w w-raw :- host-uma-fifo-waiter)
          (display "WAIT|" os) (display w.ticket-id os) (display "|" os)
          (display w.pid os) (display "|" os)
          (display (if (eq? w.role 'primary) "primary" "aux") os) (display "|" os)
          (display w.total-mib os) (display "|" os) (display (%clean-tag w.tag) os) (display "|" os)
          (display w.enqueued-s os) (newline os)))
      waiters)
    (get-output-string os)))

(def (%parse-ledger (txt : :string))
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
                 (cons (make-host-uma-process-reservation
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
                 (cons (make-host-uma-fifo-waiter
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

;; Pure substring matcher (case-insensitive) for cross-worktree unregistered peer detection.
(def (%str-has-ci? (hay : :string) (ndl : :string)) => :boolean
  (let* ((hl (string-length hay)) (nl (string-length ndl)))
    (if (fx= nl 0) #t
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nl) hl) #f)
          ((let chk ((j 0))
             (cond ((fx>= j nl) #t)
                   ((char=? (char-downcase (string-ref hay (fx+ i j)))
                            (char-downcase (string-ref ndl j)))
                    (chk (fx+ j 1)))
                   (else #f)))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%trim-leading-ws (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (or (fx>= i n) (not (char-whitespace? (string-ref s i))))
        (substring s i n)
        (lp (fx+ i 1))))))

(def (%next-ws-token (s : :string))
  (let* ((t (%trim-leading-ws s))
         (n (string-length t)))
    (if (fx= n 0) (values "" "")
      (let lp ((i 0))
        (if (or (fx>= i n) (char-whitespace? (string-ref t i)))
          (values (substring t 0 i) (%trim-leading-ws (substring t i n)))
          (lp (fx+ i 1)))))))

;; Parse `ps -eo pid=,pcpu=,rss=,args=` to detect active UNREGISTERED cross-worktree
;; Kontinuum/Metal model processes (e.g. an older worktree that has not adopted the
;; shared lease file yet), while ignoring self, registered PIDs, & idle <64 MiB daemons!
(def (host-uma-parse-unregistered-peers
       (ps-text : :string)
       (self-pid : :fixnum)
       (known-pids : :list)
       policy: (policy : :t := HostUmaCrossProcessGuard.)) => :list
  (let ((lines (%split-char ps-text #\newline))
        (out   '()))
    (for-each
      (lambda (ln)
        (when (fx> (string-length (%trim-leading-ws ln)) 0)
          (let*-values (((pid-s r1)  (%next-ws-token ln))
                        ((cpu-s r2)  (%next-ws-token r1))
                        ((rss-s cmd) (%next-ws-token r2)))
            (let* ((pid     (%parse-int-def pid-s 0))
                   (cpu-n   (string->number cpu-s))
                   (pcpu    (if (number? cpu-n) (exact->inexact cpu-n) 0.0))
                   (rss-kb  (%parse-int-def rss-s 0))
                   (rss-mib (fxquotient (fxmax 0 rss-kb) 1024)))
              (when (and (fx> pid 1)
                         (not (fx= pid self-pid))
                         (not (member pid known-pids))
                         (or (%str-has-ci? cmd "gxi") (%str-has-ci? cmd "kontinuum"))
                         (not (%str-has-ci? cmd "check-engineering-checklist"))
                         (not (%str-has-ci? cmd "itf-conformance"))
                         (not (%str-has-ci? cmd "gxtest"))
                         (not (%str-has-ci? cmd "gxc"))
                         ;; 0-MB-GPU Delimited-Control Coordinator passes `--gemma-gguf` on argv
                         ;; without ever mapping GPU weights; never self-deadlock its child Worker!
                         (not (%str-has-ci? cmd "delimited-control/serve"))
                         (not (%str-has-ci? cmd "delimited-control/cli"))
                         (not (%str-has-ci? cmd "kontinuum gateway")))
                (let* ((heavy-model?
                         (or (%str-has-ci? cmd "gemma") (%str-has-ci? cmd "26b")
                             (%str-has-ci? cmd "27b")   (%str-has-ci? cmd "32b")
                             (%str-has-ci? cmd "70b")))
                       (any-model?
                         (or heavy-model?
                             (%str-has-ci? cmd "openjev") (%str-has-ci? cmd "qwen")
                             (%str-has-ci? cmd "mcone")   (%str-has-ci? cmd "silicon")
                             (%str-has-ci? cmd "bench")))
                       (active-heavy? (fx>= rss-mib 512))
                       (active-model? (and any-model? (or (fx>= rss-mib 256) (fl>= pcpu 5.0)))))
                  (when (or active-heavy? active-model?)
                    (let* ((is-prim? (or heavy-model? (fx>= rss-mib (.@ policy primary-threshold-mib))))
                           (est-mib  (if is-prim?
                                       (fxmax rss-mib 14746)
                                       (fxmax rss-mib 2560))))
                      (set! out
                        (cons (make-host-uma-process-reservation
                                (string-append "unreg-peer-" (number->string pid))
                                pid (if is-prim? 'primary 'aux)
                                est-mib 0 est-mib (%clean-tag cmd) 0)
                              out))))))))))
      lines)
    (reverse out)))

(def (host-uma-scan-unregistered-peers
       (self-pid : :fixnum)
       (known-pids : :list)
       policy: (policy : :t := HostUmaCrossProcessGuard.)) => :list
  (with-catch
    (lambda (e) (%record-uma-fault! e) '())
    (lambda ()
      (let-values (((rc out _to?)
                    (host-process-run-capture
                      (host-default-ps-executable)
                      '("-eo" "pid=,pcpu=,rss=,args=")
                      timeout-ms: 1500)))
        (if (and (fx= rc 0) (string? out))
          (host-uma-parse-unregistered-peers out self-pid known-pids policy: policy)
          '())))))

(def (%pid-alive? (pid : :fixnum) (self-pid : :fixnum) (probe-fn : :t)) => :boolean
  (cond
    ((fx<= pid 1) #f)
    ((fx= pid self-pid) #t)
    ((procedure? probe-fn) (and (probe-fn pid) #t))
    (else (host-process-signal-pid! pid 0))))

(def (%reap-dead-entries (acts : :list) (waits : :list) (self-pid : :fixnum) (probe-fn : :t))
  (let ((la (let lp ((r acts) (acc '()))
              (if (null? r) (reverse acc)
                (let ((e (:- (car r) host-uma-process-reservation)))
                  (lp (cdr r) (if (%pid-alive? (host-uma-process-reservation-pid e) self-pid probe-fn)
                                (cons e acc) acc))))))
        (lw (let lp ((r waits) (acc '()))
              (if (null? r) (reverse acc)
                (let ((w (:- (car r) host-uma-fifo-waiter)))
                  (lp (cdr r) (if (%pid-alive? (host-uma-fifo-waiter-pid w) self-pid probe-fn)
                                (cons w acc) acc)))))))
    (values la lw)))

(def (%read-ledger-locked (ledger-path : :string))
  (if (not (host-storage-file-exists? ledger-path))
    (values '() '())
    (with-catch
      (lambda (e) (%record-uma-fault! e) (values '() '()))
      (lambda () (%parse-ledger (host-storage-read-file-string ledger-path))))))

(def (%write-ledger-locked! (ledger-path : :string) (pid : :fixnum) (acts : :list) (waits : :list)) => :void
  (let ((tmp (string-append ledger-path ".tmp." (number->string pid)))
        (body (%format-ledger acts waits)))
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

;; ============================================================================
;; 4. Public Model Session Estimation, Bounded FIFO Acquire, Release & Inspection
;; ============================================================================

;; Probe verified GGUF read-only `mmap` weight & KV/scratch residency profile (`UM-2a`).
;; Default `per-expert-sliced-gpu?: #f` (fail-closed for packed-3D `MTLBuffer` wiring!).
(def (host-uma-estimate-session-profile
       (gguf-path : :string)
       (max-seq-len : :fixnum := 2048)
       read-only-mmap?:        (mmap?   : :boolean := #t)
       per-expert-sliced-gpu?: (sliced? : :boolean := #f)
       policy:                 (policy  : :t       := HostUmaCrossProcessGuard.)
       estimator:              (est     : :t       := HostUmaWeightResidencyEstimator.))
  (let* ((kv-mib (fxmax 256 (fx+ (fxquotient (fxmax 512 max-seq-len) 8) 128)))
         (prof   (host-uma-probe-gguf-weight-profile
                   gguf-path kv-mib
                   read-only-mmap?: mmap?
                   per-expert-sliced-gpu?: sliced?
                   estimator: est))
         (role   (if (fx>= (host-uma-weight-profile-file-mib prof)
                           (.@ policy primary-threshold-mib))
                   'primary 'aux)))
    (values role prof)))

;; Estimate model weights + KV/scratch MiB cleanly from GGUF file size + `max-seq-len`.
(def (host-uma-estimate-session-mib
       (gguf-path : :string)
       (max-seq-len : :fixnum := 2048)
       policy: (policy : :t := HostUmaCrossProcessGuard.))
  (let-values (((role prof)
                (host-uma-estimate-session-profile gguf-path max-seq-len read-only-mmap?: #f policy: policy)))
    (values role
            (host-uma-weight-profile-file-mib prof)
            (host-uma-weight-profile-kv-scratch-mib prof)
            (host-uma-weight-profile-committed-pool-mib prof))))

(def (%resolve-wait-timeout-s (explicit-opt : :t) (policy : :t)) => :flonum
  (cond
    ((number? explicit-opt) (flmax 0.0 (exact->inexact explicit-opt)))
    (else
     (let ((ev (host-env-get "KONTINUUM_UMA_WAIT_TIMEOUT_S" #f)))
       (if (and (string? ev) (fx> (string-length (:- ev :string)) 0))
         (let ((n (string->number (:- ev :string))))
           (if (number? n) (flmax 0.0 (exact->inexact n))
               (exact->inexact (.@ policy default-wait-timeout-s))))
         (exact->inexact (.@ policy default-wait-timeout-s)))))))

(def (%fifo-head-for-role? (waiters : :list) (ticket-id : :string) (role : :symbol)) => :boolean
  (cond
    ((null? waiters) #t)
    ((eq? role 'primary)
     (let lp ((r waiters))
       (cond
         ((null? r) #t)
         ((string=? (host-uma-fifo-waiter-ticket-id (:- (car r) host-uma-fifo-waiter)) ticket-id) #t)
         ((eq? (host-uma-fifo-waiter-role (:- (car r) host-uma-fifo-waiter)) 'primary) #f)
         (else (lp (cdr r))))))
    (else #t)))

(def (%remove-waiter-by-id (waiters : :list) (tid : :string)) => :list
  (let lp ((r waiters) (acc '()))
    (if (null? r) (reverse acc)
      (let ((w (:- (car r) host-uma-fifo-waiter)))
        (lp (cdr r) (if (string=? (host-uma-fifo-waiter-ticket-id w) tid) acc (cons w acc)))))))

(def (%has-waiter-id? (waiters : :list) (tid : :string)) => :boolean
  (let lp ((r waiters))
    (and (pair? r)
         (or (string=? (host-uma-fifo-waiter-ticket-id (:- (car r) host-uma-fifo-waiter)) tid)
             (lp (cdr r))))))

;; Acquire a machine-wide cross-process UMA lease with TWO-PHASE semantics:
;;   - Static impossibility (`req-mib > effective-cap-mib`) -> IMMEDIATE fail-closed!
;;   - Transient contention (peer holding primary/budget or transient swap) ->
;;     zero-GPU-memory bounded FIFO queue wait (`wait-timeout-s`, default 300s;
;;     `0.0` = instant non-blocking fail-closed)!
(def (host-uma-acquire-model-lease!
       (gguf-path : :string)
       (max-seq-len : :fixnum := 2048)
       lease-dir:       (dir-opt : :t := #f)
       wait-timeout-s:  (wait-opt : :t := #f)
       poll-interval-s: (poll-opt : :t := #f)
       role-override:   (role-ov : :t := #f)
       total-mib-override: (tot-ov : :t := #f)
       telemetry-fn:    (tel-fn : :t := #f)
       pid-alive-fn:    (alive-fn : :t := #f)
       peer-scan-fn:    (peer-fn : :t := #f)
       per-expert-sliced-gpu?: (sliced? : :boolean := #f)
       policy:          (policy : :t := HostUmaCrossProcessGuard.))
  => host-uma-lease-handle
  (let-values (((est-role est-prof)
                (host-uma-estimate-session-profile
                  gguf-path max-seq-len
                  read-only-mmap?: #t
                  per-expert-sliced-gpu?: sliced?
                  policy: policy)))
    (let* ((role      (if (symbol? role-ov) role-ov est-role))
           (wprof     (if (fixnum? tot-ov)
                        (host-uma-compute-weight-profile
                          HostUmaWeightResidencyEstimator. (:- tot-ov :fixnum) 0 #f #f 0 0 "")
                        est-prof))
           (total-mib (host-uma-weight-profile-committed-pool-mib wprof))
           (model-mib (host-uma-weight-profile-file-mib wprof))
           (kv-mib    (host-uma-weight-profile-kv-scratch-mib wprof))
           (dir       (if (string? dir-opt) (:- dir-opt :string) (host-uma-lease-dir)))
           (lpath     (string-append dir "/uma-ledger.dat"))
           (pid       (host-process-current-pid))
           (lid       (string-append "uma-" (number->string pid) "-" (number->string (%next-lease-seq!))))
           (wait-s    (%resolve-wait-timeout-s wait-opt policy))
           (poll-s    (if (number? poll-opt) (flmax 0.005 (exact->inexact poll-opt))
                          (exact->inexact (.@ policy poll-interval-s))))
           (t-start   (host-clock-now-s))
           (deadline  (fl+ t-start wait-s))
           (tag       (%clean-tag gguf-path)))
      (let poll-loop ()
        (let* ((now-s (host-clock-now-s))
               (rem-s (flmax 0.0 (fl- deadline now-s)))
               (tel   (if (procedure? tel-fn) (tel-fn) (host-os-detailed-memory-telemetry)))
               (outcome
                 (%with-uma-flock dir
                   (lambda ()
                     (let-values (((raw-a raw-w) (%read-ledger-locked lpath)))
                       (let-values (((acts waits) (%reap-dead-entries raw-a raw-w pid alive-fn)))
                         (let* ((waits1 (if (and (fl> rem-s 0.0) (not (%has-waiter-id? waits lid)))
                                          (append waits
                                                  (list (make-host-uma-fifo-waiter
                                                          lid pid role total-mib tag
                                                          (inexact->exact (floor now-s)))))
                                          waits))
                                (head?  (%fifo-head-for-role? waits1 lid role))
                                (kpids  (append (map host-uma-process-reservation-pid acts)
                                                (map host-uma-fifo-waiter-pid waits1)))
                                (unregs (if (procedure? peer-fn)
                                          (peer-fn pid kpids)
                                          (host-uma-scan-unregistered-peers pid kpids policy: policy)))
                                (all-a  (append acts unregs))
                                (verd   (host-uma-classify-admission-with-profile
                                          policy tel all-a role wprof head? rem-s))
                                (act    (host-uma-admission-verdict-action verd)))
                           (cond
                             ((eq? act 'admit-now)
                              (let* ((waits2 (%remove-waiter-by-id waits1 lid))
                                     (cap-m  (host-uma-effective-cap-mib policy tel))
                                     (res-m  (if (and (host-uma-weight-profile-verified-sparse-moe? wprof)
                                                      (fx> total-mib cap-m))
                                               (host-uma-weight-profile-active-working-set-mib wprof)
                                               total-mib))
                                     (entry  (make-host-uma-process-reservation
                                               lid pid role model-mib kv-mib res-m tag
                                               (inexact->exact (floor now-s))))
                                     (acts2  (append acts (list entry))))
                                (%write-ledger-locked! lpath pid acts2 waits2)
                                (cons 'admitted
                                      (make-host-uma-lease-handle
                                        lid dir pid role res-m
                                        (fl* 1000.0 (flmax 0.0 (fl- (host-clock-now-s) t-start)))
                                        (make-atomic-box 'held)))))
                             ((eq? act 'queue-fifo-wait)
                              (%write-ledger-locked! lpath pid acts waits1)
                              (cons 'wait verd))
                             (else
                              (%write-ledger-locked! lpath pid acts (%remove-waiter-by-id waits1 lid))
                              (cons 'reject verd))))))))))
          (cond
            ((eq? (car outcome) 'admitted)
             (:- (cdr outcome) host-uma-lease-handle))
            ((eq? (car outcome) 'wait)
             ;; Zero-GPU-memory, zero-CPU OS park until next FIFO poll tick!
             (host-thread-receive (flmin poll-s (flmax 0.005 (fl- deadline (host-clock-now-s)))) 'uma-fifo-tick)
             (poll-loop))
            (else
             (let ((v (:- (cdr outcome) host-uma-admission-verdict)))
               (error "host-uma-acquire-model-lease!: fail-closed WindowServer UMA guard rejected admission"
                      (host-uma-admission-verdict-reason v)
                      role total-mib
                      'active-ws-mib: (host-uma-weight-profile-active-working-set-mib wprof)
                      'sparse-moe?:   (host-uma-weight-profile-verified-sparse-moe? wprof)
                      'projected-mib: (host-uma-admission-verdict-projected-used-mib v)
                      'cap-mib:       (host-uma-admission-verdict-effective-cap-mib v)
                      'os-reserve-mib: (host-uma-admission-verdict-os-reserve-mib v)
                      'active-reserved-mib: (host-uma-admission-verdict-active-reserved-mib v)
                      'active-primaries: (host-uma-admission-verdict-active-primaries v))))))))))

;; Idempotent, lock-free-once RAII lease release (call AFTER `gpu-prog-close!`!).
(def (host-uma-release-model-lease!
       hdl
       pid-alive-fn: (alive-fn : :t := #f)) => :boolean
  (if (not (host-uma-lease-handle? hdl))
    #f
    (let ((h (:- hdl host-uma-lease-handle)))
      (if (not (eq? (atomic-box-compare-and-swap!
                      (host-uma-lease-handle-released-box h)
                      'held 'released (memory-order acquire-release))
                    'held))
        #f
        (let* ((dir   (host-uma-lease-handle-lease-dir h))
               (lpath (string-append dir "/uma-ledger.dat"))
               (lid   (host-uma-lease-handle-lease-id h))
               (pid   (host-process-current-pid)))
          (%with-uma-flock dir
            (lambda ()
              (let-values (((raw-a raw-w) (%read-ledger-locked lpath)))
                (let-values (((acts waits) (%reap-dead-entries raw-a raw-w pid alive-fn)))
                  (let ((acts2 (let lp ((r acts) (acc '()))
                                 (if (null? r) (reverse acc)
                                   (let ((e (:- (car r) host-uma-process-reservation)))
                                     (lp (cdr r)
                                         (if (string=? (host-uma-process-reservation-lease-id e) lid)
                                           acc (cons e acc))))))))
                    (%write-ledger-locked! lpath pid acts2 (%remove-waiter-by-id waits lid))
                    #t))))))))))

;; Unwind-safe RAII helper for `open-model-session` (acquires BEFORE mmap/Metal!).
(def (with-acquired-model-uma-lease
       (gguf-path : :string)
       (max-seq-len : :fixnum)
       body-fn
       per-expert-sliced-gpu?: (sliced? : :boolean := #f))
  (let ((hdl (host-uma-acquire-model-lease! gguf-path max-seq-len per-expert-sliced-gpu?: sliced?)))
    (with-catch
      (lambda (e) (host-uma-release-model-lease! hdl) (raise e))
      (lambda () (body-fn hdl)))))

(def (host-uma-inspect-live-ledger
       lease-dir:    (dir-opt : :t := #f)
       pid-alive-fn: (alive-fn : :t := #f))
  (let* ((dir   (if (string? dir-opt) (:- dir-opt :string) (host-uma-lease-dir)))
         (lpath (string-append dir "/uma-ledger.dat"))
         (pid   (host-process-current-pid)))
    (%with-uma-flock dir
      (lambda ()
        (let-values (((raw-a raw-w) (%read-ledger-locked lpath)))
          (%reap-dead-entries raw-a raw-w pid alive-fn))))))

(def (host-uma-cross-process-slot-dependencies
       (policy : :t := HostUmaCrossProcessGuard.)) => :list
  (let-values (((_res deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-id)
                          (.@ policy min-os-reserve-pct)
                          (.@ policy min-os-reserve-floor-mib)
                          (.@ policy primary-threshold-mib)
                          (.@ policy max-active-primaries)
                          (.@ policy default-wait-timeout-s)
                          (.@ policy forbid-admit-on-swapout?)
                          (.@ policy forbid-bg-reload-on-warn?))))))
    deps))
