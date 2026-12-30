;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme Cached OS Telemetry, RSS Watchdog & Gambit-Multicore Thread QoS
;;; (`std/lease/host-os-probe.ss`, ADR-0207).
;;;
;;; Completely replaces `c-kont-host-telemetry-u64`, `c-kont-silicon-lane-qos`,
;;; and `c-kont-substrate-process-rss-bytes` from deleted `csrc/ffi-shm.ss` with
;;; ZERO C FFI bindings:
;;;   - Static CPU/RAM/L1/L2/page topology probed ONCE per process and cached.
;;;   - Dynamic VM pressure / available RAM / process RSS / major page faults
;;;     read from `/proc` on Linux (0 forks) or cached 200ms via macOS `vm_stat`
;;;     + `sysctl` + `ps`.
;;;   - Thread lane QoS (`hot-p-core` / `all-async` / `bg-e-core`) backed by
;;;     native Gambit-Multicore `thread-base-priority-set!` + thread-local QoS class.

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 PortableDefaultHostOsTelemetryCap.
                 host-os-port-kind
                 host-os-port-page-size
                 host-os-port-footprint-kb
                 host-os-port-processor-count
                 host-os-port-system-os-tag
                 host-os-port-memory-headroom-mb
                 host-os-port-set-thread-priority!
                 host-os-port-procfs-root
                 host-process-current-pid
                 host-process-resolve-executable
                 host-process-run-capture
                 make-host-os-telemetry-capability
                 register-host-os-telemetry-capability!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim str-find-sub str-prefix?)
        (only-in :tao3k/kontinuum/std/contracts/substrate-capability
                 make-substrate-host-capability
                 register-substrate-host-capability!)
        (only-in :tao3k/kontinuum/std/contracts/capability-mop
                 active-capability-slice)
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-call-with-input-file host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-current host-thread-spawn)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-ps-executable host-default-shell-executable))

(export (import: :tao3k/kontinuum/std/contracts/host-os-probe-port-capability)
        DefaultHostOsProbePortCap.
        host-os-probe-cache-action
        dock-host-os-probe-port-capability! host-os-probe-fault-count reset-host-os-probe-fault-count!)
(def *host-os-probe-fault-count* (make-atomic-fxbox 0)) (def (host-os-probe-fault-count) => :fixnum (atomic-fxbox-ref *host-os-probe-fault-count* (memory-order acquire))) (def (reset-host-os-probe-fault-count!) => :void (atomic-fxbox-set! *host-os-probe-fault-count* 0 (memory-order release)) (void)) (def (%host-os-probe-record-fault-empty-str! _e) => :string (atomic-fxbox-fetch-add! *host-os-probe-fault-count* 1 (memory-order relaxed)) "")

;; Dynamically derive host platform from Tier-1 `HostOsTelemetryCap.` (`PortableDefaultHostOsTelemetryCap.`
;; for native hardware probes) — ZERO hardcoded `/System/Library/` or `/proc/` paths!
(def (%host-os-kind) => :symbol
  (let ((k ((.@ PortableDefaultHostOsTelemetryCap. os-kind))))
    (if (symbol? k) (:- k :symbol) 'portable)))

(def (%macos-host?) => :boolean (eq? (%host-os-kind) 'macos))
(def (%linux-host?) => :boolean (eq? (%host-os-kind) 'linux))

(def (%hermetic-telemetry-active?) => :boolean
  (eq? (host-os-port-system-os-tag) 'hermetic))

(def (%sh-bin) => :string
  (host-default-shell-executable))

(def (%ps-bin) => :string
  (host-default-ps-executable))

(def (%procfs-path (rel : :string)) => :string
  (string-append (host-os-port-procfs-root) "/" rel))

(def (%run-cmd-str cmd)
  (with-catch
    %host-os-probe-record-fault-empty-str!
    (lambda ()
      (if (pair? cmd)
        (let-values (((_rc out _to?)
                      (host-process-run-capture (car cmd) (cdr cmd) stderr-to-stdout?: #f)))
          (if (string? out) out ""))
        ""))))

(def (%read-file-str path)
  (with-catch
    %host-os-probe-record-fault-empty-str!
    (lambda ()
      (host-storage-call-with-input-file path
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
(def %static-topo-box (make-atomic-box #f))

(def (%probe-static-macos)
  (let* ((txt (%run-cmd-str
                (list (%sh-bin) "-c"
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
  (let* ((cpu-txt (%read-file-str (%procfs-path "cpuinfo")))
         (ncpu    (max 1 (let lp ((ls (%split-lines cpu-txt)) (c 0))
                           (if (null? ls) c
                             (lp (cdr ls) (if (str-prefix? "processor" (car ls)) (fx+ c 1) c))))))
         (mem-txt (%read-file-str (%procfs-path "meminfo")))
         (mem-kb  (let lp ((ls (%split-lines mem-txt)))
                    (cond
                      ((null? ls) (* 8192 1024))
                      ((str-prefix? "MemTotal:" (car ls)) (%parse-first-int (car ls) (* 8192 1024)))
                      (else (lp (cdr ls))))))
         (mem-b   (* mem-kb 1024)))
    (vector 0 ncpu ncpu ncpu 0 (min 4 ncpu) 0 mem-b 64 4096 (* 1024 1024) 0 32768 0)))

(def (%get-static-topo)
  (or (atomic-box-ref %static-topo-box (memory-order acquire))
      (let ((fresh (cond ((%macos-host?) (%probe-static-macos))
                         ((%linux-host?) (%probe-static-linux))
                         (else (vector 0 4 4 4 0 4 0 (* 4096 1048576) 64 4096 (* 1024 1024) 0 32768 0)))))
        (atomic-box-compare-and-swap! %static-topo-box #f fresh (memory-order acquire-release))
        (atomic-box-ref %static-topo-box (memory-order acquire)))))

;; Dynamic telemetry cache (200ms TTL) consolidated into one immutable snapshot:
;;   `dyn-cache`: `#(avail-b pres rss-kb peak-kb majflt)`
;;   `det-cache`: `host-memory-telemetry`
(defstruct %host-os-dyn-state
  (ts dyn-cache det-cache peak-kb
   prev-sample-ts prev-swapouts prev-pageouts prev-decomp prev-avail-mib)
  final: #t)

(def %dyn-mu          (make-completion-fifo-gate 'host-os-dyn))
(def %dyn-state-box   (make-atomic-box (make-%host-os-dyn-state 0.0 #f #f 0 0.0 -1 -1 -1 -1)))
(def %dyn-inflight-af (make-atomic-fxbox 0))

;; Pure Lean-bound single-flight non-blocking cache action (`LBR-4` in
;; `LumiBoundedRssAndNocacheSlabLaw.lean`):
;;   0 = return fresh cached snapshot (`age-ms <= ttl-ms`)
;;   1 = return cached snapshot immediately + spawn single-flight bg refresh
;;   2 = return cached snapshot immediately (bg refresh already in flight)
;;   3 = fail-closed synchronous refresh (`!has-snapshot?` or `age-ms > stale-hard-ms`).
(def (host-os-probe-cache-action
       (has-snapshot? : :boolean)
       (refresh-inflight? : :boolean)
       (age-ms : :fixnum)
       (ttl-ms : :fixnum)
       (stale-hard-ms : :fixnum)) => :fixnum
  (cond
    ((not has-snapshot?) 3)
    ((fx< stale-hard-ms age-ms) 3)
    ((fx<= age-ms ttl-ms) 0)
    (refresh-inflight? 2)
    (else 1)))

(def (%parse-swap-field-mib s key)
  (let ((idx (str-find-sub s key)))
    (if (not idx)
      0
      (let* ((sub (substring s (fx+ idx (string-length key)) (string-length s)))
             (n   (%parse-first-int sub 0)))
        n))))

(def (%compute-rate cur prev dt)
  (if (or (< prev 0) (<= dt 0.01) (<= cur prev))
    0
    (inexact->exact (floor (/ (exact->inexact (- cur prev)) dt)))))

(def (%xnu-gpu-cap-mib ram-mb iogpu-limit)
  (cond
    ((> iogpu-limit 0) (min ram-mb iogpu-limit))
    ((<= ram-mb 36864) (quotient (* ram-mb 2) 3))
    (else              (quotient (* ram-mb 3) 4))))

(def (%probe-dyn-macos st page-b mem-b now-ts (prev : %host-os-dyn-state)) => %host-os-dyn-state
  (let* ((pid (host-process-current-pid))
         (ram-mb (quotient mem-b 1048576))
         (cmd (list (%sh-bin) "-c"
                    (string-append
                      "vm_stat 2>/dev/null; echo ---PRES---; "
                      "sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || echo 0; "
                      "echo ---SWAP---; sysctl -n vm.swapusage 2>/dev/null || echo ''; "
                      "echo ---IOGPU---; sysctl -n iogpu.wired_limit_mb 2>/dev/null || echo 0; "
                      "echo ---MPRES---; memory_pressure -Q 2>/dev/null || echo ''; "
                      "echo ---PS---; ps -o rss= -p " (number->string pid) " 2>/dev/null || echo 0")))
         (txt (%run-cmd-str cmd))
         (ls  (%split-lines txt))
         (free-p 0) (act-p 0) (inact-p 0) (spec-p 0) (wired-p 0) (purg-p 0)
         (file-p 0) (anon-p 0) (comp-occ-p 0)
         (majflt 0) (pageouts 0) (swapouts 0) (decomp 0)
         (pres-raw 0) (swap-tot 0) (swap-used 0) (iogpu-mb 0) (kfree-pct -1)
         (rss-kb 0) (sec 'vm))
    (for-each
      (lambda (ln)
        (cond
          ((string=? ln "---PRES---")  (set! sec 'pres))
          ((string=? ln "---SWAP---")  (set! sec 'swap))
          ((string=? ln "---IOGPU---") (set! sec 'iogpu))
          ((string=? ln "---MPRES---") (set! sec 'mpres))
          ((string=? ln "---PS---")    (set! sec 'ps))
          ((eq? sec 'vm)
           (cond
             ((str-prefix? "Pages free:" ln)                   (set! free-p     (%parse-first-int ln 0)))
             ((str-prefix? "Pages active:" ln)                 (set! act-p      (%parse-first-int ln 0)))
             ((str-prefix? "Pages inactive:" ln)               (set! inact-p    (%parse-first-int ln 0)))
             ((str-prefix? "Pages speculative:" ln)            (set! spec-p     (%parse-first-int ln 0)))
             ((str-prefix? "Pages wired down:" ln)             (set! wired-p    (%parse-first-int ln 0)))
             ((str-prefix? "Pages purgeable:" ln)              (set! purg-p     (%parse-first-int ln 0)))
             ((str-prefix? "File-backed pages:" ln)            (set! file-p     (%parse-first-int ln 0)))
             ((str-prefix? "Anonymous pages:" ln)              (set! anon-p     (%parse-first-int ln 0)))
             ((str-prefix? "Pages occupied by compressor:" ln) (set! comp-occ-p (%parse-first-int ln 0)))
             ((str-prefix? "Decompressions:" ln)               (set! decomp     (%parse-first-int ln 0)))
             ((str-prefix? "Pageins:" ln)                      (set! majflt     (%parse-first-int ln 0)))
             ((str-prefix? "Pageouts:" ln)                     (set! pageouts   (%parse-first-int ln 0)))
             ((str-prefix? "Swapouts:" ln)                     (set! swapouts   (%parse-first-int ln 0)))))
          ((eq? sec 'pres)
           (let ((v (%parse-int-or ln -1))) (when (>= v 0) (set! pres-raw v))))
          ((eq? sec 'swap)
           (when (str-find-sub ln "total")
             (set! swap-tot  (%parse-swap-field-mib ln "total"))
             (set! swap-used (%parse-swap-field-mib ln "used"))))
          ((eq? sec 'iogpu)
           (let ((v (%parse-int-or ln 0))) (when (> v 0) (set! iogpu-mb v))))
          ((eq? sec 'mpres)
           (when (str-find-sub ln "free percentage:")
             (set! kfree-pct (min 100 (max 0 (%parse-first-int ln -1))))))
          ((eq? sec 'ps)
           (let ((v (%parse-int-or ln 0))) (when (> v 0) (set! rss-kb v))))))
      ls)
    ;; Exact Mach VM physics (fixes phantom-free overcount of dirty anonymous inactive pages!):
    ;;   zero-swap instant headroom = (free + speculative + purgeable + file-backed) * page_b
    ;;   When swapout/pageout rate == 0 and compressor has headroom, kernel compressor cushion
    ;;   is bounded by min(kernel_free_pct * H / 100, zero_swap + safe_compressible_cushion).
    (let* ((probe-ok?   (> (+ free-p act-p inact-p file-p wired-p) 0))
           (pg->mib     (lambda (pg) (quotient (* pg page-b) 1048576)))
           (zero-sw-mib (if probe-ok? (min ram-mb (pg->mib (+ free-p spec-p purg-p file-p))) 0))
           (wired-mib   (pg->mib wired-p))
           (comp-mib    (pg->mib comp-occ-p))
           (file-mib    (pg->mib file-p))
           (anon-mib    (pg->mib anon-p))
           (inact-mib   (pg->mib inact-p))
           (prev-ts     (%host-os-dyn-state-prev-sample-ts prev))
           (prev-sw     (%host-os-dyn-state-prev-swapouts prev))
           (prev-po     (%host-os-dyn-state-prev-pageouts prev))
           (prev-dc     (%host-os-dyn-state-prev-decomp prev))
           (prev-av     (%host-os-dyn-state-prev-avail-mib prev))
           (prev-pk     (%host-os-dyn-state-peak-kb prev))
           (dt          (if (> prev-ts 0.0) (- now-ts prev-ts) 0.0))
           (sw-rate     (%compute-rate swapouts prev-sw dt))
           (po-rate     (%compute-rate pageouts prev-po dt))
           (dc-rate     (%compute-rate decomp   prev-dc dt))
           (inact-anon  (max 0 (- inact-mib file-mib)))
           (comp-room   (max 0 (- (quotient ram-mb 4) comp-mib)))
           (comp-cush   (if (or (> sw-rate 0) (> po-rate 0) (>= pres-raw 2))
                          0
                          (min (quotient inact-anon 4) comp-room)))
           (k-avail-mib (if (>= kfree-pct 0)
                          (quotient (* ram-mb kfree-pct) 100)
                          (+ zero-sw-mib comp-cush)))
           (eff-mib     (if (not probe-ok?)
                          0
                          (min ram-mb (min k-avail-mib (+ zero-sw-mib comp-cush)))))
           (burn-rate   (if (and (>= prev-av 0) (> dt 0.01) (< eff-mib prev-av))
                          (inexact->exact (floor (/ (exact->inexact (- prev-av eff-mib)) dt)))
                          0))
           (eff-kfree   (if (>= kfree-pct 0)
                          kfree-pct
                          (if (> ram-mb 0) (quotient (* eff-mib 100) ram-mb) 0)))
           (pres        (cond ((not probe-ok?) 2)
                              ((>= pres-raw 4) 2)
                              ((>= pres-raw 2) 1)
                              (else 0)))
           (gpu-cap     (%xnu-gpu-cap-mib ram-mb iogpu-mb))
           (avail-b     (* eff-mib 1048576))
           (next-peak   (max rss-kb prev-pk))
           (dyn-vec     (vector avail-b pres rss-kb next-peak majflt))
           (det-rec     (make-host-memory-telemetry
                          ram-mb zero-sw-mib eff-mib wired-mib comp-mib file-mib anon-mib
                          swap-tot swap-used pres eff-kfree gpu-cap
                          sw-rate po-rate dc-rate burn-rate
                          (vector-ref st 1) (vector-ref st 3) (vector-ref st 4) #t)))
      (make-%host-os-dyn-state
        now-ts dyn-vec det-rec next-peak
        now-ts swapouts pageouts decomp eff-mib))))

(def (%probe-dyn-linux st page-b mem-b now-ts (prev : %host-os-dyn-state)) => %host-os-dyn-state
  (let* ((ram-mb  (quotient mem-b 1048576))
         (mem-txt (%read-file-str (%procfs-path "meminfo")))
         (avail-kb 0) (buf-kb 0) (cache-kb 0) (sw-tot-kb 0) (sw-free-kb 0) (anon-kb 0)
         (_ (for-each
              (lambda (ln)
                (cond
                  ((str-prefix? "MemAvailable:" ln) (set! avail-kb   (%parse-first-int ln 0)))
                  ((str-prefix? "Buffers:" ln)      (set! buf-kb     (%parse-first-int ln 0)))
                  ((str-prefix? "Cached:" ln)       (set! cache-kb   (%parse-first-int ln 0)))
                  ((str-prefix? "SwapTotal:" ln)    (set! sw-tot-kb  (%parse-first-int ln 0)))
                  ((str-prefix? "SwapFree:" ln)     (set! sw-free-kb (%parse-first-int ln 0)))
                  ((str-prefix? "AnonPages:" ln)    (set! anon-kb    (%parse-first-int ln 0)))))
              (%split-lines mem-txt)))
         (vm-txt (%read-file-str (%procfs-path "vmstat")))
         (pswpout 0) (pgmaj 0)
         (_2 (for-each
               (lambda (ln)
                 (cond
                   ((str-prefix? "pswpout " ln)    (set! pswpout (%parse-first-int ln 0)))
                   ((str-prefix? "pgmajfault " ln) (set! pgmaj   (%parse-first-int ln 0)))))
               (%split-lines vm-txt)))
         (statm     (%split-ws (%read-file-str (%procfs-path "self/statm"))))
         (rss-pg    (if (and (pair? statm) (pair? (cdr statm))) (%parse-int-or (cadr statm) 0) 0))
         (rss-kb    (quotient (* rss-pg page-b) 1024))
         (probe-ok? (> avail-kb 0))
         (eff-mib   (if probe-ok? (min ram-mb (quotient avail-kb 1024)) 0))
         (avail-b   (if probe-ok? (* avail-kb 1024) 0))
         (prev-ts   (%host-os-dyn-state-prev-sample-ts prev))
         (prev-sw   (%host-os-dyn-state-prev-swapouts prev))
         (prev-po   (%host-os-dyn-state-prev-pageouts prev))
         (prev-av   (%host-os-dyn-state-prev-avail-mib prev))
         (prev-pk   (%host-os-dyn-state-peak-kb prev))
         (dt        (if (> prev-ts 0.0) (- now-ts prev-ts) 0.0))
         (sw-rate   (%compute-rate pswpout prev-sw dt))
         (po-rate   (%compute-rate pgmaj   prev-po dt))
         (burn-rate (if (and (>= prev-av 0) (> dt 0.01) (< eff-mib prev-av))
                      (inexact->exact (floor (/ (exact->inexact (- prev-av eff-mib)) dt)))
                      0))
         (kfree-pct (if (> ram-mb 0) (quotient (* eff-mib 100) ram-mb) 0))
         (pres      (if probe-ok? 0 2))
         (next-peak (max rss-kb prev-pk))
         (dyn-vec   (vector avail-b pres rss-kb next-peak pgmaj))
         (det-rec   (make-host-memory-telemetry
                      ram-mb eff-mib eff-mib 0 0 (quotient (+ buf-kb cache-kb) 1024) (quotient anon-kb 1024)
                      (quotient sw-tot-kb 1024) (quotient (max 0 (- sw-tot-kb sw-free-kb)) 1024)
                      pres kfree-pct (quotient (* ram-mb 85) 100)
                      sw-rate po-rate 0 burn-rate
                      (vector-ref st 1) (vector-ref st 3) (vector-ref st 4) #f)))
    (make-%host-os-dyn-state
      now-ts dyn-vec det-rec next-peak
      now-ts pswpout pgmaj (%host-os-dyn-state-prev-decomp prev) eff-mib)))

(def (%refresh-dyn-telemetry-sync! st page-b mem-b)
  (with-completion-fifo-gate %dyn-mu
    (let* ((now    (host-clock-now-s))
           (latest (:- (atomic-box-ref %dyn-state-box (memory-order acquire)) %host-os-dyn-state)))
      (if (and (%host-os-dyn-state-dyn-cache latest)
               (%host-os-dyn-state-det-cache latest)
               (<= (- now (%host-os-dyn-state-ts latest)) 0.2))
        (values (%host-os-dyn-state-dyn-cache latest) (%host-os-dyn-state-det-cache latest))
        (let ((nxt
               (cond ((%macos-host?) (%probe-dyn-macos st page-b mem-b now latest))
                     ((%linux-host?) (%probe-dyn-linux st page-b mem-b now latest))
                     ;; Fail-closed unknown-OS fallback: 0 avail, critical=2.
                     (else
                      (let ((pk (max 32768 (%host-os-dyn-state-peak-kb latest))))
                        (make-%host-os-dyn-state
                          now
                          (vector 0 2 32768 pk 0)
                          (make-host-memory-telemetry
                            0 0 0 0 0 0 0 0 0 2 0 0 0 0 0 0
                            (vector-ref st 1) (vector-ref st 3) (vector-ref st 4) #f)
                          pk
                          now
                          (%host-os-dyn-state-prev-swapouts latest)
                          (%host-os-dyn-state-prev-pageouts latest)
                          (%host-os-dyn-state-prev-decomp latest)
                          (%host-os-dyn-state-prev-avail-mib latest)))))))
          (atomic-box-set! %dyn-state-box nxt (memory-order release))
          (values (%host-os-dyn-state-dyn-cache nxt) (%host-os-dyn-state-det-cache nxt)))))))

(def (%get-dyn-telemetry-pair st page-b mem-b)
  (let* ((now       (host-clock-now-s))
         (cur       (:- (atomic-box-ref %dyn-state-box (memory-order acquire)) %host-os-dyn-state))
         (has-snap? (and (%host-os-dyn-state-dyn-cache cur)
                         (%host-os-dyn-state-det-cache cur) #t))
         (age-ms    (if has-snap?
                      (inexact->exact (floor (* (max 0.0 (- now (%host-os-dyn-state-ts cur))) 1000.0)))
                      0))
         (inflight? (not (fx= (atomic-fxbox-ref %dyn-inflight-af (memory-order acquire)) 0)))
         (act       (host-os-probe-cache-action has-snap? inflight? age-ms 200 2000)))
    (cond
      ((or (fx= act 0) (fx= act 2))
       (values (%host-os-dyn-state-dyn-cache cur) (%host-os-dyn-state-det-cache cur)))
      ((fx= act 1)
       (when (fx= (atomic-fxbox-compare-and-swap! %dyn-inflight-af 0 1 (memory-order acquire-release)) 0)
         (with-catch
           (lambda (e)
             (atomic-fxbox-set! %dyn-inflight-af 0 (memory-order release))
             (%host-os-probe-record-fault-empty-str! e)
             (void))
           (lambda ()
             (host-thread-spawn
               (lambda ()
                 (unwind-protect
                   (with-catch %host-os-probe-record-fault-empty-str!
                     (lambda () (%refresh-dyn-telemetry-sync! st page-b mem-b)))
                   (atomic-fxbox-set! %dyn-inflight-af 0 (memory-order release))))))))
       (values (%host-os-dyn-state-dyn-cache cur) (%host-os-dyn-state-det-cache cur)))
      (else
       (%refresh-dyn-telemetry-sync! st page-b mem-b)))))

;; Optional deterministic probe overrides for multi-machine & swap-cliff tests:
;;   - `%mem-probe-override-box`: `(fn) -> (values total-ram-mib avail-ram-mib pressure-sym)`
;;   - `%det-probe-override-box`: `(fn) -> host-memory-telemetry`
(def %mem-probe-override-box (make-atomic-box #f))
(def %det-probe-override-box (make-atomic-box #f))

(def (%host-os-set-memory-probe-override! fn) => :void
  (atomic-box-set! %mem-probe-override-box (and (procedure? fn) fn) 'release)
  (void))

(def (%host-os-set-detailed-probe-override! fn) => :void
  (atomic-box-set! %det-probe-override-box (and (procedure? fn) fn) 'release)
  (void))

;; Full physical memory, compressor, swap-velocity, GPU cap & CPU topology telemetry.
(def (%host-os-detailed-memory-telemetry) => host-memory-telemetry
  (let ((dov (atomic-box-ref %det-probe-override-box 'acquire)))
    (if (procedure? dov)
      (:- (dov) host-memory-telemetry)
      (let ((mov (atomic-box-ref %mem-probe-override-box 'acquire)))
        (if (procedure? mov)
          (let-values (((tot avail p-sym) (mov)))
            (let* ((st    (%get-static-topo))
                   (lvl   (cond ((eq? p-sym 'critical) 2) ((eq? p-sym 'warn) 1) (else 0)))
                   (pct   (if (> tot 0) (quotient (* avail 100) tot) 0))
                   (gcap  (%xnu-gpu-cap-mib tot 0)))
              (make-host-memory-telemetry
                tot avail avail 0 0 0 0 0 0 lvl pct gcap 0 0 0 0
                (vector-ref st 1) (vector-ref st 3) (vector-ref st 4) (%macos-host?))))
          (if (%hermetic-telemetry-active?)
            (let-values (((tot avail) (host-os-port-memory-headroom-mb)))
              (let* ((ncpu  (host-os-port-processor-count))
                     (pct   (if (> tot 0) (quotient (* avail 100) tot) 0))
                     (lvl   (cond ((or (<= tot 0) (< pct 15)) 2) ((< pct 25) 1) (else 0)))
                     (gcap  (%xnu-gpu-cap-mib tot 0)))
                (make-host-memory-telemetry
                  tot avail avail 0 0 0 0 0 0 lvl pct gcap 0 0 0 0
                  ncpu ncpu 0 (eq? (host-os-port-kind) 'macos))))
            (let* ((st     (%get-static-topo))
                   (mem-b  (vector-ref st 7))
                   (page-b (vector-ref st 9)))
              (let-values (((_dyn det) (%get-dyn-telemetry-pair st page-b mem-b)))
                (:- det host-memory-telemetry)))))))))

;; Real cross-platform host memory headroom snapshot returning
;; `(values total-ram-mib live-avail-mib pressure-sym)` (`'nominal | 'warn | 'critical`).
(def (%host-os-memory-headroom-snapshot)
  (let ((ov (atomic-box-ref %mem-probe-override-box 'acquire)))
    (if (procedure? ov)
      (ov)
      (let* ((buf (make-u64vector 12 0))
             (ok  (%host-os-telemetry-u64! buf)))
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
(def (%host-os-telemetry-u64! (outv : :u64vector))
  (let ((n (u64vector-length outv)))
    (if (fx< n 12)
      0
      (if (%hermetic-telemetry-active?)
        (let-values (((tot-mb avail-mb) (host-os-port-memory-headroom-mb)))
          (let* ((ncpu   (host-os-port-processor-count))
                 (page-b (host-os-port-page-size))
                 (rss-kb (host-os-port-footprint-kb))
                 (bk     (if (eq? (host-os-port-kind) 'macos) 1 0))
                 (pct    (if (> tot-mb 0) (quotient (* avail-mb 100) tot-mb) 0))
                 (pres   (cond ((or (<= tot-mb 0) (< pct 15)) 2) ((< pct 25) 1) (else 0))))
            (u64vector-set! outv 0  bk)
            (u64vector-set! outv 1  ncpu)
            (u64vector-set! outv 2  0)
            (u64vector-set! outv 3  ncpu)
            (u64vector-set! outv 4  tot-mb)
            (u64vector-set! outv 5  (* avail-mb 1048576))
            (u64vector-set! outv 6  pres)
            (u64vector-set! outv 7  128)
            (u64vector-set! outv 8  4096)
            (u64vector-set! outv 9  rss-kb)
            (u64vector-set! outv 10 rss-kb)
            (u64vector-set! outv 11 0)
            (when (fx>= n 19)
              (u64vector-set! outv 12 ncpu)
              (u64vector-set! outv 13 (fxmin 4 ncpu))
              (u64vector-set! outv 14 0)
              (u64vector-set! outv 15 page-b)
              (u64vector-set! outv 16 0)
              (u64vector-set! outv 17 131072)
              (u64vector-set! outv 18 0))
            1))
        (let* ((st     (%get-static-topo))
               (mem-b  (vector-ref st 7))
               (page-b (vector-ref st 9))
               (ram-mb (quotient mem-b 1048576)))
          (let-values (((dyn _det) (%get-dyn-telemetry-pair st page-b mem-b)))
            (u64vector-set! outv 0  (vector-ref st 0))
            (u64vector-set! outv 1  (vector-ref st 3))
            (u64vector-set! outv 2  (vector-ref st 4))
            (u64vector-set! outv 3  (vector-ref st 1))
            (u64vector-set! outv 4  ram-mb)
            (u64vector-set! outv 5  (vector-ref dyn 0))
            (u64vector-set! outv 6  (vector-ref dyn 1))
            (u64vector-set! outv 7  (vector-ref st 8))
            (u64vector-set! outv 8  (quotient (vector-ref st 10) 1024))
            (u64vector-set! outv 9  (vector-ref dyn 2))
            (u64vector-set! outv 10 (vector-ref dyn 3))
            (u64vector-set! outv 11 (vector-ref dyn 4))
            (when (fx>= n 19)
              (u64vector-set! outv 12 (vector-ref st 2))
              (u64vector-set! outv 13 (vector-ref st 5))
              (u64vector-set! outv 14 (vector-ref st 6))
              (u64vector-set! outv 15 page-b)
              (u64vector-set! outv 16 (vector-ref st 11))
              (u64vector-set! outv 17 (vector-ref st 12))
              (u64vector-set! outv 18 (vector-ref st 13)))
            1))))))

(def (%host-os-process-rss-bytes (pid : :fixnum))
  (cond
    ((fx<= pid 0) 0)
    ((%hermetic-telemetry-active?) (* (host-os-port-footprint-kb) 1024))
    ((%linux-host?)
     (let* ((st (%get-static-topo))
            (pg (vector-ref st 9))
            (ws (%split-ws (%read-file-str (%procfs-path (string-append (number->string pid) "/statm"))))))
       (if (and (pair? ws) (pair? (cdr ws)))
         (* (%parse-int-or (cadr ws) 0) pg)
         0)))
    ((%macos-host?)
     (* (%parse-int-or (%run-cmd-str (list (%ps-bin) "-o" "rss=" "-p" (number->string pid))) 0) 1024))
    (else 0)))

;; Pure Gambit-Multicore thread lane QoS (`op < 0` query; `0=hot-p-core, 1=bg-e-core, 2=all-async`).
(def %qos-mu  (make-completion-fifo-gate 'host-os-qos))
(def %qos-tbl (make-hash-table-eq weak-keys: #t))

(def (%host-os-silicon-lane-qos (op : :fixnum)) => :fixnum
  (let ((th (host-thread-current)))
    (if (fx< op 0)
      (:- (with-completion-fifo-gate %qos-mu
            (let ((v (hash-get %qos-tbl th)))
              (if (fixnum? v) v #x19)))
          :fixnum)
      (let* ((qc   (cond ((fx= op 0) #x21) ((fx= op 1) #x09) (else #x19)))
             (prio (cond ((fx= op 0) 10)   ((fx= op 1) 1)    (else 5))))
        (host-os-port-set-thread-priority! th prio)
        (with-completion-fifo-gate %qos-mu
          (hash-put! %qos-tbl th qc))
        1))))

(def (%host-os-tel idx)
  (let ((buf (make-u64vector 12 0)))
    (%host-os-telemetry-u64! buf)
    (u64vector-ref buf idx)))

(def DefaultHostOsProbePortCap.
  (make-host-os-probe-port-capability
    'std-lease-host-os-probe
    %host-os-telemetry-u64!
    %host-os-process-rss-bytes
    %host-os-silicon-lane-qos
    %host-os-detailed-memory-telemetry
    %host-os-memory-headroom-snapshot
    %host-os-set-memory-probe-override!
    %host-os-set-detailed-probe-override!
    host-os-port-kind))

(def (dock-host-os-probe-port-capability! (force? : :boolean := #f)) => :void
  (when (or force? (not (active-capability-slice 'substrate.host-os-probe-port)))
    (register-host-os-probe-port-capability! DefaultHostOsProbePortCap.))
  (void))

;; Auto-dock native probe provider onto Tier-1 `HostOsProbePortCap.` (zero OS
;; forks at module load; overridden hermetically by `with-host-os-probe-port-capability`).
(dock-host-os-probe-port-capability!)

;; Register host telemetry slices into Tier-1 blind capability registries using
;; `%native-*` directly (guaranteed zero mutual recursion with `HostOsProbePortCap.`).
(register-host-os-telemetry-capability!
  (make-host-os-telemetry-capability
    'std-lease-host-os-probe
    %host-os-kind
    (lambda () (vector-ref (%get-static-topo) 9))
    (lambda () (%host-os-tel 9))
    (lambda () (%host-os-tel 3))
    #f
    #f
    (lambda ()
      (let ((buf (make-u64vector 12 0)))
        (%host-os-telemetry-u64! buf)
        (let* ((total-mb (fxmax 1 (:- (u64vector-ref buf 4) :fixnum)))
               (avail-mb (fxmin total-mb (fxmax 0 (:- (quotient (u64vector-ref buf 5) 1048576) :fixnum)))))
          (values total-mb avail-mb))))))

(register-substrate-host-capability!
  (make-substrate-host-capability
    'std-lease-host-os-probe
    (lambda () (%host-os-tel 0))
    (lambda () (%host-os-tel 1))
    (lambda () (%host-os-tel 2))
    (lambda () (%host-os-tel 3))
    (lambda () (%host-os-tel 4))
    (lambda () (%host-os-tel 7))
    (lambda () (%host-os-tel 8))
    (lambda () (%host-os-tel 9))))
