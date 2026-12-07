;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Live Mach UMA Byte-Budget Governor, Unified EMMU Capability Matrix,
;;; and Large-Vocab ARM64 I8MM Cold-vs-Warm Amortization Profiler
;;; (`ADR-0128`, `REQ-GOV-1,3,5`).
;;;
;;; Strictly ZERO C/Metal/CUDA edits; composes over `subspace-head-bank.ss`
;;; and live `ADR-0116` `probe-live-uma-headroom` via injectable IoC callback.

(import :tao3k/kontinuum/runtime/emmu/unified-end-to-end-wave
        :tao3k/kontinuum/runtime/emmu/graded-sparse-serving
        :tao3k/kontinuum/runtime/emmu/ctx-governed-wave
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        :tao3k/kontinuum/runtime/residency/head-bank-budget-policy
        :tao3k/kontinuum/server/delta-strata/subspace-head-bank
        :tao3k/kontinuum/server/delta-strata/subspace-head-scorer)

(export (struct-out head-bank-governor)
        new-head-bank-governor
        probe-governed-emmu-cap-matrix
        head-bank-governor-effective-budget
        head-bank-governor-acquire!
        head-bank-governor-release!
        head-bank-governor-trim!
        head-bank-governor-drain!
        head-bank-governor-telemetry
        benchmark-resident-subspace-head-amortization!)

(defstruct head-bank-governor
  (mu bank static-max-bytes fallback-bytes headroom-bps min-reserve-bytes
   uma-probe-fn
   last-uma-ok? last-uma-avail-mib last-total-ram-mib last-pressure-level
   last-effective-budget peak-committed-bytes budget-shrank?
   acquire-ok acquire-reject-budget trim-calls trim-slots-closed trim-bytes-freed)
  final: #t)

(def (%with-gov-lock (gov : head-bank-governor) thunk)
  (let ((mu gov.mu))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda () (let ((r (thunk))) (mutex-unlock! mu) r)))))

(def (%alist-ref-default al key defv)
  (let ((p (and (list? al) (assq key al))))
    (if p (cdr p) defv)))

(def (%mib->bytes mib)
  (if (and (integer? mib) (exact? mib) (>= mib 0))
    (* mib 1048576)
    0))

(def (%default-uma-probe)
  (with-catch
    (lambda (_)
      (list (cons 'ok? #f) (cons 'live-avail-mib 0)
            (cons 'total-ram-mib 0) (cons 'os-pressure-level 2)))
    (lambda () (probe-live-uma-headroom))))

;; Create a byte-budgeted, live-Mach-UMA-clamped governor over `bank`.
;; If `bank` is `#f`, allocates a fresh `i8mm-head-bank` with `max-slots:`.
(def (new-head-bank-governor
       bank: (bk #f)
       max-slots: (max-slots 8)
       idle-ttl-ms: (idle-ttl-ms 60000)
       static-max-bytes: (static-max +budget-default-static-max-bytes+)
       fallback-bytes: (fallback +budget-default-fallback-bytes+)
       headroom-bps: (headroom-bps +budget-default-headroom-bps+)
       min-reserve-bytes: (min-reserve +budget-default-min-reserve-bytes+)
       uma-probe-fn: (uma-fn #f))
  (unless (and (integer? static-max) (exact? static-max) (>= static-max 0))
    (error "new-head-bank-governor: static-max-bytes must be exact >= 0" static-max))
  (unless (and (integer? fallback) (exact? fallback) (>= fallback 0))
    (error "new-head-bank-governor: fallback-bytes must be exact >= 0" fallback))
  (unless (and (integer? headroom-bps) (exact? headroom-bps)
               (>= headroom-bps 0) (<= headroom-bps +budget-max-headroom-bps+))
    (error "new-head-bank-governor: headroom-bps out of bounds [0..8000]" headroom-bps))
  (unless (and (integer? min-reserve) (exact? min-reserve) (>= min-reserve 0))
    (error "new-head-bank-governor: min-reserve-bytes must be exact >= 0" min-reserve))
  (let* ((eff-bk (or bk (new-i8mm-head-bank max-slots: max-slots idle-ttl-ms: idle-ttl-ms)))
         (pfn    (or uma-fn %default-uma-probe))
         (gov    (make-head-bank-governor
                   (make-mutex 'head-bank-governor)
                   eff-bk static-max fallback headroom-bps min-reserve pfn
                   #f 0 0 0 (min static-max fallback) 0 #f
                   0 0 0 0 0)))
    (head-bank-governor-effective-budget gov)
    gov))

;; Live fixnum capability matrix covering `ADR-0113..0116` + Mach UMA probe (`REQ-GOV-3`).
(def (probe-governed-emmu-cap-matrix uma-probe-fn: (uma-fn #f))
  (let* ((e2e-c (with-catch (lambda (_) 0) (lambda () (unified-e2e-wave-caps))))
         (gss-c (with-catch (lambda (_) 0) (lambda () (graded-sparse-serving-caps))))
         (ctx-c (with-catch (lambda (_) 0) (lambda () (ctx-governed-wave-caps))))
         (uma   ((or uma-fn %default-uma-probe)))
         (uok?  (and (%alist-ref-default uma 'ok? #f) #t))
         (umib  (%alist-ref-default uma 'live-avail-mib 0)))
    (let ((ht (summarize-emmu-cap-matrix e2e-c gss-c ctx-c uok? umib)))
      (hash-put! ht "uma_total_ram_mb" (%alist-ref-default uma 'total-ram-mib 0))
      (hash-put! ht "uma_os_pressure_level" (%alist-ref-default uma 'os-pressure-level 2))
      ht)))

;; Query the live UMA probe and recompute effective resident byte budget.
;; Returns `(values eff-budget-bytes uma-ok? uma-avail-mib)`.
(def (head-bank-governor-effective-budget (gov : head-bank-governor))
  (let* ((uma   (with-catch
                  (lambda (_) (list (cons 'ok? #f) (cons 'live-avail-mib 0)
                                    (cons 'total-ram-mib 0) (cons 'os-pressure-level 2)))
                  (lambda () ((head-bank-governor-uma-probe-fn gov)))))
         (uok?  (and (%alist-ref-default uma 'ok? #f) #t))
         (umib  (%alist-ref-default uma 'live-avail-mib 0))
         (tmib  (%alist-ref-default uma 'total-ram-mib 0))
         (plev  (%alist-ref-default uma 'os-pressure-level 2))
         (eff   (compute-effective-byte-budget
                  gov.static-max-bytes
                  (%mib->bytes umib)
                  gov.headroom-bps
                  gov.min-reserve-bytes
                  uok?
                  fallback-bytes: gov.fallback-bytes))
         (btel  (i8mm-head-bank-byte-telemetry gov.bank))
         (comm  (hash-get btel "committed_bytes")))
    (%with-gov-lock gov
      (lambda ()
        (set! gov.last-uma-ok? uok?)
        (set! gov.last-uma-avail-mib (if (and (integer? umib) (>= umib 0)) umib 0))
        (set! gov.last-total-ram-mib (if (and (integer? tmib) (>= tmib 0)) tmib 0))
        (set! gov.last-pressure-level (if (and (integer? plev) (>= plev 0)) plev 2))
        (set! gov.last-effective-budget eff)
        (when (> comm gov.peak-committed-bytes)
          (set! gov.peak-committed-bytes comm))
        (set! gov.budget-shrank? (> comm eff))))
    (values eff uok? umib)))

;; Acquire an exclusive single-owner handle lease inside the live UMA byte budget.
;; Atomically triggers multi-victim LRU eviction under `bank.mu` if idle handles must
;; be evicted together to admit a larger vocabulary head.
(def (head-bank-governor-acquire! (gov : head-bank-governor)
                                  tenant-u32
                                  vocab-size
                                  hidden-dim
                                  req-reqs
                                  req-cands
                                  alloc-max-reqs: (alloc-mr #f)
                                  alloc-max-cands: (alloc-mc #f))
  (let-values (((eff _uok _umib) (head-bank-governor-effective-budget gov)))
    (let-values (((ok? code lease-or-err)
                  (i8mm-head-bank-acquire!
                    gov.bank tenant-u32 vocab-size hidden-dim req-reqs req-cands
                    alloc-max-reqs: alloc-mr
                    alloc-max-cands: alloc-mc
                    budget-bytes: eff)))
      (let* ((btel (i8mm-head-bank-byte-telemetry gov.bank))
             (comm (hash-get btel "committed_bytes")))
        (%with-gov-lock gov
          (lambda ()
            (when (> comm gov.peak-committed-bytes)
              (set! gov.peak-committed-bytes comm))
            (set! gov.budget-shrank? (> comm eff))
            (if ok?
              (set! gov.acquire-ok (fx+ gov.acquire-ok 1))
              (when (fx= code 503)
                (set! gov.acquire-reject-budget (fx+ gov.acquire-reject-budget 1)))))))
      (values ok? code lease-or-err))))

(def (head-bank-governor-release! (gov : head-bank-governor) lease)
  (i8mm-head-bank-release! gov.bank lease))

;; Actively reclaim oldest `'idle` handles down to `target-bytes` (default: live
;; effective UMA budget). Never revokes `'active` or `'opening` handles.
;; Returns `(values closed-count freed-bytes target-budget-bytes)`.
(def (head-bank-governor-trim! (gov : head-bank-governor)
                               target-bytes: (target-override #f))
  (let-values (((eff _uok _umib) (head-bank-governor-effective-budget gov)))
    (let ((tgt (if target-override (min eff (max 0 target-override)) eff)))
      (let-values (((closed-n freed-b) (i8mm-head-bank-trim-to-bytes! gov.bank tgt)))
        (let* ((btel (i8mm-head-bank-byte-telemetry gov.bank))
               (comm (hash-get btel "committed_bytes")))
          (%with-gov-lock gov
            (lambda ()
              (set! gov.trim-calls (fx+ gov.trim-calls 1))
              (set! gov.trim-slots-closed (fx+ gov.trim-slots-closed closed-n))
              (set! gov.trim-bytes-freed (+ gov.trim-bytes-freed freed-b))
              (when (> comm gov.peak-committed-bytes)
                (set! gov.peak-committed-bytes comm))
              (set! gov.budget-shrank? (> comm gov.last-effective-budget)))))
        (values closed-n freed-b tgt)))))

(def (head-bank-governor-drain! (gov : head-bank-governor))
  (i8mm-head-bank-drain! gov.bank))

(def (head-bank-governor-telemetry (gov : head-bank-governor))
  (let-values (((eff _uok _umib) (head-bank-governor-effective-budget gov)))
    (let* ((btel  (i8mm-head-bank-byte-telemetry gov.bank))
           (stel  (i8mm-head-bank-telemetry gov.bank))
           (ab    (hash-get btel "active_bytes"))
           (ob    (hash-get btel "opening_bytes"))
           (ib    (hash-get btel "idle_bytes"))
           (comm  (hash-get btel "committed_bytes")))
      (%with-gov-lock gov
        (lambda ()
          (let* ((pk (max gov.peak-committed-bytes comm))
                 (shrank? (> comm eff))
                 (bok? (byte-budget-conservation-ok?
                         ab ob ib eff pk budget-shrank?: shrank?)))
            (set! gov.peak-committed-bytes pk)
            (set! gov.budget-shrank? shrank?)
            (hash ("static_max_bytes" gov.static-max-bytes)
                  ("fallback_bytes" gov.fallback-bytes)
                  ("headroom_bps" gov.headroom-bps)
                  ("min_reserve_bytes" gov.min-reserve-bytes)
                  ("effective_budget_bytes" eff)
                  ("uma_probe_ok" gov.last-uma-ok?)
                  ("uma_avail_mib" gov.last-uma-avail-mib)
                  ("uma_total_ram_mib" gov.last-total-ram-mib)
                  ("uma_os_pressure_level" gov.last-pressure-level)
                  ("active_bytes" ab)
                  ("opening_bytes" ob)
                  ("idle_bytes" ib)
                  ("committed_bytes" comm)
                  ("peak_committed_bytes" pk)
                  ("budget_shrank" shrank?)
                  ("byte_conservation_ok" bok?)
                  ("acquire_ok" gov.acquire-ok)
                  ("acquire_reject_budget" gov.acquire-reject-budget)
                  ("trim_calls" gov.trim-calls)
                  ("trim_slots_closed" gov.trim-slots-closed)
                  ("trim_bytes_freed" gov.trim-bytes-freed)
                  ("bank_telemetry" stel))))))))

(def (%now-ms-fl)
  (* (time->seconds (current-time)) 1000.0))

;; Isolated real-hardware C11 ADR-0113 ARM64 I8MM Q6_K cold-vs-warm amortization
;; benchmark (`REQ-GOV-5`). Opens one resident head at `(vocab-size, hidden-dim)`
;; on step 0 (cold), reuses it `warm-iters` times (warm), drains cleanly, and
;; verifies `opened == 1`, `hits == warm-iters`, `closed == 1`, `leaked == 0`,
;; and exact top-1 id agreement across all iterations.
(def (benchmark-resident-subspace-head-amortization!
       (vocab-size : :fixnum)
       (hidden-dim : :fixnum)
       n-reqs: (n-reqs 2)
       seq-len: (seq-len 4)
       cand-count: (cand-count 32)
       warm-iters: (warm-iters 5)
       tenant-u32: (tenant-u32 42))
  (let* ((bk    (new-i8mm-head-bank max-slots: 2 idle-ttl-ms: 60000))
         (total (* n-reqs seq-len hidden-dim))
         (y     (make-f32vector total 0.0))
         (doms  (make-u32vector n-reqs tenant-u32))
         (cands (make-u32vector cand-count 0))
         (hbytes (estimate-head-handle-total-bytes vocab-size hidden-dim n-reqs cand-count)))
    (let lp ((i 0))
      (when (fx< i total)
        (f32vector-set! y i (fl* 0.01 (exact->inexact (- (modulo (+ (* i 17) 3) 29) 14))))
        (lp (fx+ i 1))))
    (let lp ((c 0))
      (when (fx< c cand-count)
        (u32vector-set! cands c (modulo (+ (* c 97) 1) vocab-size))
        (lp (fx+ c 1))))
    (let* ((t0 (begin (%now-ms-fl)))
           (cold-res
             (let-values (((ok? code snap-or-err)
                           (run-resident-adr0113-sparse-q6k-cegar-step!
                             bk vocab-size hidden-dim y doms cands n-reqs seq-len tenant-u32
                             k-top: 1 margin-tau-milli: 250 softcap: 0.0 audit-exact?: #f)))
               (list ok? code snap-or-err (- (%now-ms-fl) t0)))))
      (if (not (car cold-res))
        (begin
          (i8mm-head-bank-drain! bk)
          (hash ("ok" #f) ("error" (caddr cold-res)) ("code" (cadr cold-res))))
        (let* ((cold-snap (caddr cold-res))
               (cold-ms   (cadddr cold-res))
               (extract-t1 (lambda (sn)
                             (let ((v (and (hash-table? sn) (hash-get sn "top1_ids_u32"))))
                               (and (u32vector? v) (fx> (u32vector-length v) 0)
                                    (u32vector-ref v 0)))))
               (ref-id    (extract-t1 cold-snap)))
          (let wlp ((k 0) (sum-ms 0.0) (match-all? (integer? ref-id)))
            (if (fx>= k warm-iters)
              (let-values (((_cn _rem) (i8mm-head-bank-drain! bk)))
                (let* ((tel (i8mm-head-bank-telemetry bk))
                       (warm-avg (if (fx> warm-iters 0) (/ sum-ms warm-iters) 0.0))
                       (speedup  (if (> warm-avg 0.0001) (/ cold-ms warm-avg) 0.0)))
                  (hash ("ok" (and match-all?
                                   (integer? ref-id)
                                   (= (hash-get tel "opened") 1)
                                   (= (hash-get tel "hits") warm-iters)
                                   (= (hash-get tel "closed") 1)
                                   (= (hash-get tel "leaked_handles") 0)))
                        ("vocab_size" vocab-size)
                        ("hidden_dim" hidden-dim)
                        ("handle_total_bytes" hbytes)
                        ("q6k_weight_bytes" (estimate-q6k-head-bytes vocab-size hidden-dim))
                        ("warm_iters" warm-iters)
                        ("cold_ms" cold-ms)
                        ("warm_avg_ms" warm-avg)
                        ("speedup_x" speedup)
                        ("top1_id" ref-id)
                        ("top1_deterministic" match-all?)
                        ("opened" (hash-get tel "opened"))
                        ("hits" (hash-get tel "hits"))
                        ("closed" (hash-get tel "closed"))
                        ("leaked_handles" (hash-get tel "leaked_handles")))))
              (let ((tw0 (%now-ms-fl)))
                (let-values (((wok? _wc wsnap)
                              (run-resident-adr0113-sparse-q6k-cegar-step!
                                bk vocab-size hidden-dim y doms cands n-reqs seq-len tenant-u32
                                k-top: 1 margin-tau-milli: 250 softcap: 0.0 audit-exact?: #f)))
                  (let ((dt (- (%now-ms-fl) tw0))
                        (wid (extract-t1 wsnap)))
                    (wlp (fx+ k 1)
                         (+ sum-ms dt)
                         (and match-all? wok? (integer? wid) (= wid ref-id)))))))))))))
