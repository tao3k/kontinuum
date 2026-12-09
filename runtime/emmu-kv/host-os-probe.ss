;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme Cached OS Telemetry, RSS Watchdog & Gambit-SMP Thread QoS
;;; (`runtime/emmu-kv/host-os-probe.ss`, ADR-0207).
;;;
;;; Completely replaces `c-kont-host-telemetry-u64`, `c-kont-silicon-lane-qos`,
;;; and `c-kont-substrate-process-rss-bytes` from deleted `csrc/ffi-shm.ss` with
;;; ZERO C FFI bindings:
;;;   - Static CPU/RAM/L1/L2/page topology probed ONCE per process and cached.
;;;   - Dynamic VM pressure / available RAM / process RSS / major page faults
;;;     read from `/proc` on Linux (0 forks) or cached 200ms via macOS `vm_stat`
;;;     + `sysctl` + `ps`.
;;;   - Thread lane QoS (`hot-p-core` / `all-async` / `bg-e-core`) backed by
;;;     native Gambit-SMP `thread-base-priority-set!` + thread-local QoS class.

(import :std/sync/atomic
        :std/sync/mutex-guard
        (only-in :std/misc/process run-process)
        (only-in :std/os/pid getpid)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim str-find-sub str-prefix?))

(export host-os-telemetry-u64!
        host-os-process-rss-bytes
        host-os-silicon-lane-qos
        host-os-set-memory-probe-override!
        host-os-memory-headroom-snapshot)

(def +macos?+ (file-exists? "/System/Library/Frameworks/Metal.framework"))
(def +linux?+ (and (not +macos?+) (file-exists? "/proc/meminfo")))

(def (%run-cmd-str cmd)
  (with-catch
    (lambda (_) "")
    (lambda ()
      (let ((out (run-process cmd coprocess: (lambda (p) (read-line p #f)))))
        (if (string? out) out "")))))

(def (%read-file-str path)
  (with-catch
    (lambda (_) "")
    (lambda ()
      (call-with-input-file path
        (lambda (p)
          (let ((s (read-line p #f)))
            (if (string? s) s "")))))))

(def (%parse-int-or s default)
  (let* ((t (str-trim s))
         (v (and (fx> (string-length t) 0) (string->number t))))
    (if (and (integer? v) (exact? v) (>= v 0)) v default)))

(def (%parse-first-int s default)
  (let* ((n (string-length s)))
    (let find-start ((i 0))
      (cond
        ((fx>= i n) default)
        ((char-numeric? (string-ref s i))
         (let find-end ((j (fx+ i 1)))
           (if (and (fx< j n) (char-numeric? (string-ref s j)))
             (find-end (fx+ j 1))
             (%parse-int-or (substring s i j) default))))
        (else (find-start (fx+ i 1)))))))

(def (%split-lines s)
  (let ((n (string-length s)))
    (let lp ((i 0) (st 0) (acc '()))
      (cond
        ((fx>= i n) (reverse (cons (substring s st n) acc)))
        ((char=? (string-ref s i) #\newline)
         (lp (fx+ i 1) (fx+ i 1) (cons (substring s st i) acc)))
        (else (lp (fx+ i 1) st acc))))))

(def (%split-ws s)
  (let ((n (string-length s)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n)
        (reverse acc)
        (if (char-whitespace? (string-ref s i))
          (lp (fx+ i 1) acc)
          (let end ((j (fx+ i 1)))
            (if (and (fx< j n) (not (char-whitespace? (string-ref s j))))
              (end (fx+ j 1))
              (lp j (cons (substring s i j) acc)))))))))

;; Static host topology vector (14 slots):
;;   #(backend-kind tot-c phys-c pcore ecore p-per-l2 e-per-l2 mem-b cl-b page-b p-l2-b e-l2-b p-l1d-b e-l1d-b)
(def %static-mu   (make-mutex 'host-os-static))
(def %static-topo #f)

(def (%probe-static-macos)
  (let* ((txt (%run-cmd-str
                '("/bin/sh" "-c"
                  "for k in hw.logicalcpu hw.physicalcpu hw.perflevel0.physicalcpu hw.perflevel1.physicalcpu hw.perflevel0.cpusperl2 hw.perflevel1.cpusperl2 hw.memsize hw.cachelinesize hw.pagesize hw.perflevel0.l2cachesize hw.perflevel1.l2cachesize hw.perflevel0.l1dcachesize hw.perflevel1.l1dcachesize hw.l2cachesize; do sysctl -n \"$k\" 2>/dev/null || echo 0; done")))
         (ls  (list->vector (%split-lines txt)))
         (get (lambda (i def)
                (if (fx< i (vector-length ls))
                  (let ((v (%parse-int-or (vector-ref ls i) 0)))
                    (if (> v 0) v def))
                  def)))
         (get0 (lambda (i)
                 (if (fx< i (vector-length ls)) (%parse-int-or (vector-ref ls i) 0) 0)))
         (tot-c   (get 0 8))
         (phys-c  (get 1 tot-c))
         (pcore   (get 2 phys-c))
         (ecore   (get0 3))
         (p-l2c   (get 4 (min 4 pcore)))
         (e-l2c   (get0 5))
         (mem-b   (get 6 (* 8192 1048576)))
         (cl-b    (let ((c (get 7 128))) (if (and (>= c 32) (<= c 512)) c 128)))
         (page-b  (get 8 16384))
         (p-l2-b  (get 9 (get 13 (* 16 1048576))))
         (e-l2-b  (get0 10))
         (p-l1d-b (get 11 131072))
         (e-l1d-b (get0 12)))
    (vector 1 tot-c phys-c pcore ecore p-l2c e-l2c mem-b cl-b page-b p-l2-b e-l2-b p-l1d-b e-l1d-b)))

(def (%probe-static-linux)
  (let* ((cpu-txt (%read-file-str "/proc/cpuinfo"))
         (ncpu    (max 1 (let lp ((ls (%split-lines cpu-txt)) (c 0))
                           (if (null? ls) c
                             (lp (cdr ls) (if (str-prefix? "processor" (car ls)) (fx+ c 1) c))))))
         (mem-txt (%read-file-str "/proc/meminfo"))
         (mem-kb  (let lp ((ls (%split-lines mem-txt)))
                    (cond
                      ((null? ls) (* 8192 1024))
                      ((str-prefix? "MemTotal:" (car ls)) (%parse-first-int (car ls) (* 8192 1024)))
                      (else (lp (cdr ls))))))
         (mem-b   (* mem-kb 1024)))
    (vector 0 ncpu ncpu ncpu 0 (min 4 ncpu) 0 mem-b 64 4096 (* 1024 1024) 0 32768 0)))

(def (%get-static-topo)
  (or %static-topo
      (with-owned-mutex-wait %static-mu
        (unless %static-topo
          (set! %static-topo
                (cond (+macos?+ (%probe-static-macos))
                      (+linux?+ (%probe-static-linux))
                      (else (vector 0 4 4 4 0 4 0 (* 4096 1048576) 64 4096 (* 1024 1024) 0 32768 0)))))
        %static-topo)))

;; Dynamic telemetry cache (200ms TTL): `#(avail-b pres rss-kb peak-kb majflt)`
(def %dyn-mu      (make-mutex 'host-os-dyn))
(def %dyn-ts      0.0)
(def %dyn-cache   #f)
(def %dyn-peak-kb 0)

(def (%probe-dyn-macos page-b mem-b)
  (let* ((pid (getpid))
         (cmd (list "/bin/sh" "-c"
                    (string-append
                      "vm_stat 2>/dev/null; echo ---PRES---; "
                      "sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || echo 0; "
                      "echo ---PS---; ps -o rss= -p " (number->string pid) " 2>/dev/null || echo 0")))
         (txt (%run-cmd-str cmd))
         (ls  (%split-lines txt))
         (free-p 0) (inact-p 0) (spec-p 0) (purg-p 0) (majflt 0)
         (pres-raw 0) (rss-kb 0) (sec 'vm))
    (for-each
      (lambda (ln)
        (cond
          ((string=? ln "---PRES---") (set! sec 'pres))
          ((string=? ln "---PS---")   (set! sec 'ps))
          ((eq? sec 'vm)
           (cond
             ((str-prefix? "Pages free:" ln)        (set! free-p  (%parse-first-int ln 0)))
             ((str-prefix? "Pages inactive:" ln)    (set! inact-p (%parse-first-int ln 0)))
             ((str-prefix? "Pages speculative:" ln) (set! spec-p  (%parse-first-int ln 0)))
             ((str-prefix? "Pages purgeable:" ln)   (set! purg-p  (%parse-first-int ln 0)))
             ((str-prefix? "Pageins:" ln)           (set! majflt  (%parse-first-int ln 0)))))
          ((eq? sec 'pres)
           (let ((v (%parse-int-or ln -1))) (when (>= v 0) (set! pres-raw v))))
          ((eq? sec 'ps)
           (let ((v (%parse-int-or ln 0))) (when (> v 0) (set! rss-kb v))))))
      ls)
    ;; RT-66b: Fail closed on vm_stat probe failure (0 avail, critical=2) rather than
    ;; hallucinating 50% available RAM as nominal.
    (let* ((avail-raw (* (+ free-p inact-p spec-p purg-p) page-b))
           (probe-ok? (> avail-raw 0))
           (avail-b   (if probe-ok? avail-raw 0))
           (pres      (cond ((not probe-ok?) 2)
                            ((>= pres-raw 4) 2)
                            ((>= pres-raw 2) 1)
                            (else 0))))
      (when (> rss-kb %dyn-peak-kb) (set! %dyn-peak-kb rss-kb))
      (vector avail-b pres rss-kb (max rss-kb %dyn-peak-kb) majflt))))

(def (%probe-dyn-linux page-b mem-b)
  (let* ((mem-txt (%read-file-str "/proc/meminfo"))
         (avail-kb (let lp ((ls (%split-lines mem-txt)))
                     (cond
                       ((null? ls) 0)
                       ((str-prefix? "MemAvailable:" (car ls)) (%parse-first-int (car ls) 0))
                       (else (lp (cdr ls))))))
         (statm   (%split-ws (%read-file-str "/proc/self/statm")))
         (rss-pg  (if (and (pair? statm) (pair? (cdr statm))) (%parse-int-or (cadr statm) 0) 0))
         (rss-kb  (quotient (* rss-pg page-b) 1024))
         (probe-ok? (> avail-kb 0))
         (avail-b (if probe-ok? (* avail-kb 1024) 0))
         (pres    (if probe-ok? 0 2)))
    (when (> rss-kb %dyn-peak-kb) (set! %dyn-peak-kb rss-kb))
    (vector avail-b pres rss-kb (max rss-kb %dyn-peak-kb) 0)))

(def (%get-dyn-telemetry page-b mem-b)
  (let ((now (time->seconds (current-time))))
    (with-owned-mutex-wait %dyn-mu
      (when (or (not %dyn-cache) (> (- now %dyn-ts) 0.2))
        (set! %dyn-cache
              (cond (+macos?+ (%probe-dyn-macos page-b mem-b))
                    (+linux?+ (%probe-dyn-linux page-b mem-b))
                    ;; Fail-closed unknown-OS fallback: 0 avail, critical=2.
                    (else (vector 0 2 32768 32768 0))))
        (set! %dyn-ts now))
      %dyn-cache)))

;; Optional deterministic probe override for single-machine headroom tests:
;; `(fn)` returns `(values total-ram-mib avail-ram-mib pressure-sym)` or `#f`.
(def %mem-probe-override-box (make-atomic-box #f))

(def (host-os-set-memory-probe-override! fn) => :void
  (atomic-box-set! %mem-probe-override-box (and (procedure? fn) fn) 'release)
  (void))

;; Real cross-platform host memory headroom snapshot returning
;; `(values total-ram-mib live-avail-mib pressure-sym)` (`'nominal | 'warn | 'critical`).
(def (host-os-memory-headroom-snapshot)
  (let ((ov (atomic-box-ref %mem-probe-override-box 'acquire)))
    (if (procedure? ov)
      (ov)
      (let* ((buf (make-u64vector 12 0))
             (ok  (host-os-telemetry-u64! buf)))
        (if (not (fx= ok 1))
          (values 0 0 'critical)
          (let* ((tot-mb   (u64vector-ref buf 4))
                 (avail-mb (quotient (u64vector-ref buf 5) 1048576))
                 (os-lvl   (u64vector-ref buf 6))
                 (pct      (if (> tot-mb 0) (quotient (* avail-mb 100) tot-mb) 0))
                 (p-sym    (cond
                             ((or (<= tot-mb 0) (>= os-lvl 2) (< pct 15)) 'critical)
                             ((or (= os-lvl 1) (< pct 25))                'warn)
                             (else                                        'nominal))))
            (values tot-mb avail-mb p-sym)))))))

;; Populates 12..19 slots matching the canonical telemetry ABI layout. Returns `1 | 0`.
(def (host-os-telemetry-u64! (outv : :u64vector))
  (let ((n (u64vector-length outv)))
    (if (fx< n 12)
      0
      (let* ((st     (%get-static-topo))
             (mem-b  (vector-ref st 7))
             (page-b (vector-ref st 9))
             (ram-mb (quotient mem-b 1048576))
             (dyn    (%get-dyn-telemetry page-b mem-b)))
        (u64vector-set! outv 0  (vector-ref st 0))                    ;; backend-kind
        (u64vector-set! outv 1  (vector-ref st 3))                    ;; pcore
        (u64vector-set! outv 2  (vector-ref st 4))                    ;; ecore
        (u64vector-set! outv 3  (vector-ref st 1))                    ;; total-cores
        (u64vector-set! outv 4  ram-mb)                               ;; ram-mb
        (u64vector-set! outv 5  (vector-ref dyn 0))                   ;; avail-ram-bytes
        (u64vector-set! outv 6  (vector-ref dyn 1))                   ;; vm-pressure
        (u64vector-set! outv 7  (vector-ref st 8))                    ;; cacheline-bytes
        (u64vector-set! outv 8  (quotient (vector-ref st 10) 1024))   ;; p-l2-kb
        (u64vector-set! outv 9  (vector-ref dyn 2))                   ;; rss-kb
        (u64vector-set! outv 10 (vector-ref dyn 3))                   ;; peak-rss-kb
        (u64vector-set! outv 11 (vector-ref dyn 4))                   ;; majflt
        (when (fx>= n 19)
          (u64vector-set! outv 12 (vector-ref st 2))                  ;; phys-cpus
          (u64vector-set! outv 13 (vector-ref st 5))                  ;; p-cpus-per-l2
          (u64vector-set! outv 14 (vector-ref st 6))                  ;; e-cpus-per-l2
          (u64vector-set! outv 15 page-b)                             ;; page-bytes
          (u64vector-set! outv 16 (vector-ref st 11))                 ;; e-l2-bytes
          (u64vector-set! outv 17 (vector-ref st 12))                 ;; p-l1d-bytes
          (u64vector-set! outv 18 (vector-ref st 13)))                ;; e-l1d-bytes
        1))))

(def (host-os-process-rss-bytes (pid : :fixnum))
  (if (fx<= pid 0)
    0
    (cond
      (+linux?+
       (let* ((st (%get-static-topo))
              (pg (vector-ref st 9))
              (ws (%split-ws (%read-file-str (string-append "/proc/" (number->string pid) "/statm")))))
         (if (and (pair? ws) (pair? (cdr ws)))
           (* (%parse-int-or (cadr ws) 0) pg)
           0)))
      (+macos?+
       (* (%parse-int-or (%run-cmd-str (list "/bin/ps" "-o" "rss=" "-p" (number->string pid))) 0) 1024))
      (else 0))))

;; Pure Gambit-SMP thread lane QoS (`op < 0` query; `0=hot-p-core, 1=bg-e-core, 2=all-async`).
(def %qos-mu  (make-mutex 'host-os-qos))
(def %qos-tbl (make-hash-table-eq weak-keys: #t))

(def (host-os-silicon-lane-qos (op : :fixnum)) => :fixnum
  (let ((th (current-thread)))
    (if (fx< op 0)
      (:- (with-owned-mutex-wait %qos-mu
            (let ((v (hash-get %qos-tbl th)))
              (if (fixnum? v) v #x19)))
          :fixnum)
      (let* ((qc   (cond ((fx= op 0) #x21) ((fx= op 1) #x09) (else #x19)))
             (prio (cond ((fx= op 0) 10)   ((fx= op 1) 1)    (else 5))))
        (with-catch (lambda (_) (void))
                    (lambda () (thread-base-priority-set! th prio)))
        (with-owned-mutex-wait %qos-mu
          (hash-put! %qos-tbl th qc))
        1))))
