;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Loop 3-Tier Unified Memory Stability Governor (`server/kv-tiering-plane/memory-governor.ss`):
;;;   Keeps 27B model serving strictly inside a 4G--5G (`4096--5120 MB`) unified
;;;   memory stability envelope without sawtooth spikes or macOS Jetsam kills.
;;;
;;;   1. Budget-Aware Startup Pool Sizing (`compute-budgeted-pool-caps`):
;;;      Caps decoupled SSM pool slots and paged KV arena blocks proportionally
;;;      inside `KONTINUUM_MAX_MEM_MB` so worst-case burst commitment never starves
;;;      active weight pages.
;;;   2. Honest True Unified RAM Probe (`sample-unified-memory-mb`):
;;;      Combines `phys_footprint` (`c-kont-process-rss-kb`) with live POSIX
;;;      `mincore()` resident clean `mmap` weight pages (`c-kont-engine-mmap-resident-kb`).
;;;   3. 3-Tier Closed-Loop Reclamation & Fail-Closed Backpressure:
;;;        - normal   (< soft 80%): zero hot-path overhead (probe throttled)
;;;        - soft     (>= 80%):     sweep expired sessions + idle GPU/SSM reclaim
;;;                                 + drop redundant raw `.gguf` pages under `.q2t`
;;;                                 + offload cold cached KV to DRAM
;;;        - hard     (>= 92%):     evict all idle sessions/spines + drain & advise
;;;                                 `MADV_DONTNEED` on cold file-backed weight pages
;;;                                 + throttle non-urgent admission
;;;        - critical (>= 98%):     full hard reclaim + fail-closed HTTP 503
;;;                                 backpressure instead of OOM/Jetsam termination.
;;;
;;; Strictly ZERO `Any` / `:t` types, ZERO `(thread-sleep!`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/sync/atomic
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/layer-slice-runtime
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/kv-tiering-plane/kv-tiering)

(export reset-memory-governor!
        configure-memory-governor!
        apply-memory-envelope-policy!
        compute-budgeted-pool-caps
        compute-analytic-rolling-cold-layers
        compute-exact-rolling-cold-layers
        safe-active-weight-charge-mb
        hard-admission-settled-safe?
        critical-admission-settled-safe?
        evaluate-memory-pressure-level
        memory-governor-budget-mb
        memory-governor-hard-headroom-mb
        decoupled-ssm-admission-fits?
        memory-governor-pressure-code
        memory-governor-pressure-level
        memory-governor-preempt-on-hard?
        memory-governor-rolling-cold-layers
        memory-governor-reclaimable-cold-mb
        memory-governor-record-reclaimable-cold-bytes!
        memory-governor-set-reclaimable-cold-bytes!
        memory-governor-admit-allowed?
        memory-governor-set-test-probe!
        memory-governor-tick!
        memory-governor-record-reject!
        memory-governor-metrics)

;; Pressure level integer encoding for lock-free atomic reads from HTTP handlers:
;;   0 = normal, 1 = soft, 2 = hard, 3 = critical
(def %gov-budget-mb      (make-atomic-fxbox 0))
(def %gov-soft-pct       (make-atomic-fxbox 80))
(def %gov-hard-pct       (make-atomic-fxbox 92))
(def %gov-crit-pct       (make-atomic-fxbox 98))
(def %gov-probe-ms       (make-atomic-fxbox 250))
(def %gov-preempt-hard   (make-atomic-fxbox 1))
(def %gov-rolling-layers (make-atomic-fxbox 0))
(def %gov-analytic-floor (make-atomic-fxbox 0))
(def %gov-level          (make-atomic-fxbox 0))
(def %gov-phys-mb        (make-atomic-fxbox 0))
(def %gov-mmap-res-mb    (make-atomic-fxbox 0))
(def %gov-mmap-peak-mb   (make-atomic-fxbox 0))
(def %gov-reclaim-cold   (make-atomic-fxbox 0))
(def %gov-raw-unified-mb (make-atomic-fxbox 0))
(def %gov-unified-mb     (make-atomic-fxbox 0))
(def %gov-last-probe-ms  (box 0))
(def %gov-soft-triggers  (make-atomic-fxbox 0))
(def %gov-hard-triggers  (make-atomic-fxbox 0))
(def %gov-crit-triggers  (make-atomic-fxbox 0))
(def %gov-crit-rejects   (make-atomic-fxbox 0))
(def %gov-idle-reclaims      (make-atomic-fxbox 0))
(def %gov-probe-chunks-saved (make-atomic-fxbox 0))
(def %gov-zero-syscall-skips (make-atomic-fxbox 0))
(def %gov-advised-kb         (box 0))
(def %gov-test-probe-fn      (box #f))

(def (pressure-code->string (code : :fixnum))
  => :string
  (cond ((fx= code 1) "soft")
        ((fx= code 2) "hard")
        ((fx>= code 3) "critical")
        (else "normal")))

(def (reset-memory-governor!)
  => :void
  (atomic-fxbox-set! %gov-budget-mb 0 (memory-order release))
  (atomic-fxbox-set! %gov-soft-pct 80 (memory-order release))
  (atomic-fxbox-set! %gov-hard-pct 92 (memory-order release))
  (atomic-fxbox-set! %gov-crit-pct 98 (memory-order release))
  (atomic-fxbox-set! %gov-probe-ms 250 (memory-order release))
  (atomic-fxbox-set! %gov-preempt-hard 1 (memory-order release))
  (atomic-fxbox-set! %gov-rolling-layers 0 (memory-order release))
  (atomic-fxbox-set! %gov-analytic-floor 0 (memory-order release))
  (atomic-fxbox-set! %gov-level 0 (memory-order release))
  (atomic-fxbox-set! %gov-phys-mb 0 (memory-order release))
  (atomic-fxbox-set! %gov-mmap-res-mb 0 (memory-order release))
  (atomic-fxbox-set! %gov-mmap-peak-mb 0 (memory-order release))
  (atomic-fxbox-set! %gov-reclaim-cold 0 (memory-order release))
  (atomic-fxbox-set! %gov-raw-unified-mb 0 (memory-order release))
  (atomic-fxbox-set! %gov-unified-mb 0 (memory-order release))
  (set-box! %gov-last-probe-ms 0)
  (atomic-fxbox-set! %gov-soft-triggers 0 (memory-order release))
  (atomic-fxbox-set! %gov-hard-triggers 0 (memory-order release))
  (atomic-fxbox-set! %gov-crit-triggers 0 (memory-order release))
  (atomic-fxbox-set! %gov-crit-rejects 0 (memory-order release))
  (atomic-fxbox-set! %gov-idle-reclaims 0 (memory-order release))
  (atomic-fxbox-set! %gov-probe-chunks-saved 0 (memory-order release))
  (atomic-fxbox-set! %gov-zero-syscall-skips 0 (memory-order release))
  (set-box! %gov-advised-kb 0)
  (set-box! %gov-test-probe-fn #f)
  (void))

(def (configure-memory-governor! (budget-mb : :fixnum)
                                 (soft-pct : :fixnum := 0)
                                 (hard-pct : :fixnum := 0)
                                 (crit-pct : :fixnum := 0)
                                 (probe-ms : :fixnum := 0))
  => :void
  (let* ((eff-soft (let ((v (if (fx> soft-pct 0) soft-pct (env-int "KONTINUUM_MEM_SOFT_PCT" 80))))
                     (fxmax 50 (fxmin 95 v))))
         (eff-hard (let ((v (if (fx> hard-pct 0) hard-pct (env-int "KONTINUUM_MEM_HARD_PCT" 92))))
                     (fxmax (fx+ eff-soft 1) (fxmin 98 v))))
         (eff-crit (let ((v (if (fx> crit-pct 0) crit-pct (env-int "KONTINUUM_MEM_CRIT_PCT" 98))))
                     (fxmax (fx+ eff-hard 1) (fxmin 100 v))))
         (eff-pms  (let ((v (if (fx> probe-ms 0) probe-ms (env-int "KONTINUUM_MEM_PROBE_MS" 250))))
                     (fxmax 10 (fxmin 5000 v)))))
    (atomic-fxbox-set! %gov-budget-mb (fxmax 0 budget-mb) (memory-order release))
    (atomic-fxbox-set! %gov-soft-pct eff-soft (memory-order release))
    (atomic-fxbox-set! %gov-hard-pct eff-hard (memory-order release))
    (atomic-fxbox-set! %gov-crit-pct eff-crit (memory-order release))
    (atomic-fxbox-set! %gov-probe-ms eff-pms (memory-order release))
    (atomic-fxbox-set! %gov-level 0 (memory-order release))
    (set-box! %gov-last-probe-ms 0))
  (void))

;;; Atomically apply a POO-compiled `memory-envelope-desc` (startup or live hot-swap).
;;; RT-13a/b: Strictly clamps `50 <= soft < hard < crit <= 100` AND clears stale
;;; `reclaimable-cold-mb` whenever `rolling-cold-layers` shrinks (fail-closed!).
(def (apply-memory-envelope-policy! (env : memory-envelope-desc))
  => :void
  (using (e env :- memory-envelope-desc)
    (let* ((old-b  (atomic-fxbox-ref %gov-budget-mb (memory-order acquire)))
           (old-s  (atomic-fxbox-ref %gov-soft-pct (memory-order acquire)))
           (old-h  (atomic-fxbox-ref %gov-hard-pct (memory-order acquire)))
           (old-c  (atomic-fxbox-ref %gov-crit-pct (memory-order acquire)))
           (old-rc (atomic-fxbox-ref %gov-rolling-layers (memory-order acquire)))
           (new-b  (fxmax 0 e.max-unified-mb))
           (eff-s  (fxmax 50 (fxmin 95 e.soft-pct)))
           (eff-h  (fxmax (fx+ eff-s 1) (fxmin 98 e.hard-pct)))
           (eff-c  (fxmax (fx+ eff-h 1) (fxmin 100 e.crit-pct)))
           (eff-pm (fxmax 10 (fxmin 5000 e.probe-interval-ms))))
      (atomic-fxbox-set! %gov-budget-mb new-b (memory-order release))
      (atomic-fxbox-set! %gov-soft-pct eff-s (memory-order release))
      (atomic-fxbox-set! %gov-hard-pct eff-h (memory-order release))
      (atomic-fxbox-set! %gov-crit-pct eff-c (memory-order release))
      (atomic-fxbox-set! %gov-probe-ms eff-pm (memory-order release))
      (atomic-fxbox-set! %gov-preempt-hard (if e.preempt-on-hard? 1 0) (memory-order release))
      (when (or (fx<= e.max-unified-mb 0) (fx< e.rolling-cold-layers old-rc))
        (atomic-fxbox-set! %gov-analytic-floor (fxmax 0 e.rolling-cold-layers) (memory-order release)))
      (let* ((afloor (if (fx> e.max-unified-mb 0)
                       (atomic-fxbox-ref %gov-analytic-floor (memory-order acquire))
                       0))
             (rc     (fxmax afloor (fxmax 0 e.rolling-cold-layers))))
        (atomic-fxbox-set! %gov-rolling-layers rc (memory-order release))
        (when (or (fx<= rc 0) (fx< rc old-rc))
          (atomic-fxbox-set! %gov-reclaim-cold 0 (memory-order release)))
        (when (or (not (fx= new-b old-b))
                  (not (fx= eff-s old-s))
                  (not (fx= eff-h old-h))
                  (not (fx= eff-c old-c))
                  (not (fx= rc old-rc)))
          (set-box! %gov-last-probe-ms 0)))))
  (void))

(def (memory-governor-set-test-probe! fn)
  => :void
  (set-box! %gov-test-probe-fn fn)
  (void))

(def (memory-governor-budget-mb)
  => :fixnum
  (atomic-fxbox-ref %gov-budget-mb (memory-order acquire)))

(def (memory-governor-pressure-code)
  => :fixnum
  (atomic-fxbox-ref %gov-level (memory-order acquire)))

(def (memory-governor-pressure-level)
  => :string
  (pressure-code->string (atomic-fxbox-ref %gov-level (memory-order acquire))))

(def (memory-governor-preempt-on-hard?)
  => :boolean
  (fx> (atomic-fxbox-ref %gov-preempt-hard (memory-order acquire)) 0))

(def (memory-governor-rolling-cold-layers)
  => :fixnum
  (atomic-fxbox-ref %gov-rolling-layers (memory-order acquire)))

(def (memory-governor-reclaimable-cold-mb)
  => :fixnum
  (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)))

;;; Stage XIII-B: Record the verified `MADV_DONTNEED`-evicted cold-layer byte span
;;; from `layer-slice-continuation.ss`. On macOS XNU, clean file-backed mmap pages
;;; read by Metal remain reported in `mincore()` on unpressured hosts even after
;;; `MADV_DONTNEED`, which would otherwise trigger false HTTP 503 under 4--5 GB
;;; 27B budgets. Fail-closed: resets to 0 whenever `rolling-cold-layers <= 0`.
;; RT-13a: Non-sticky exact update for verified cold-layer eviction span.
(def (memory-governor-set-reclaimable-cold-bytes! (bytes : :fixnum))
  => :void
  (let ((rc (atomic-fxbox-ref %gov-rolling-layers (memory-order acquire))))
    (if (or (fx<= rc 0) (fx<= bytes 0))
      (atomic-fxbox-set! %gov-reclaim-cold 0 (memory-order release))
      (atomic-fxbox-set! %gov-reclaim-cold (fxquotient bytes (* 1024 1024)) (memory-order release))))
  (void))

(def (memory-governor-record-reclaimable-cold-bytes! (bytes : :fixnum))
  => :void
  (memory-governor-set-reclaimable-cold-bytes! bytes))

(def (memory-governor-admit-allowed?)
  => :boolean
  (let ((budget (atomic-fxbox-ref %gov-budget-mb (memory-order acquire)))
        (lvl    (atomic-fxbox-ref %gov-level (memory-order acquire))))
    (or (fx<= budget 0) (fx< lvl 3))))

(def (memory-governor-record-reject!)
  => :void
  (atomic-fxbox-fetch-add! %gov-crit-rejects 1 (memory-order relaxed))
  (void))

;;; Pure watermark classifier: returns 0 (normal), 1 (soft), 2 (hard), 3 (critical).
(def (evaluate-memory-pressure-level (true-unified-mb : :fixnum)
                                     (budget-mb : :fixnum)
                                     (soft-pct : :fixnum := 80)
                                     (hard-pct : :fixnum := 92)
                                     (crit-pct : :fixnum := 98))
  => :fixnum
  (if (fx<= budget-mb 0)
    0
    (let* ((pct (quotient (* true-unified-mb 100) budget-mb)))
      (cond ((>= pct crit-pct) 3)
            ((>= pct hard-pct) 2)
            ((>= pct soft-pct) 1)
            (else 0)))))

;;; Budget-aware startup auto-sizing for 27B 4G--5G deployment envelopes:
;;; returns `(values capped-arena-blocks capped-ssm-slots)`.
;;; When `max-mem-mb > 0`, reserves <= 20% of budget for dynamic KV + decoupled
;;; SSM burst state (split 50/50 when SSM is decoupled), keeping >= 80% headroom
;;; for active weight pages and scratch without violating minimum context floors.
(def (compute-budgeted-pool-caps (max-mem-mb : :fixnum)
                                 (ssm-decoupled : :fixnum)
                                 (kv-bytes : :fixnum)
                                 (ssm-slot-bytes : :fixnum)
                                 (raw-arena-blocks : :fixnum)
                                 (raw-ssm-slots : :fixnum)
                                 (min-ctx-blks : :fixnum))
  (if (fx<= max-mem-mb 0)
    (values raw-arena-blocks raw-ssm-slots)
    (let* ((dyn-budget-bytes (* (quotient (* max-mem-mb 20) 100) 1024 1024))
           (kv-budget-bytes  (if (fx= ssm-decoupled 1)
                               (quotient dyn-budget-bytes 2)
                               dyn-budget-bytes))
           (ssm-budget-bytes (if (fx= ssm-decoupled 1)
                               (quotient dyn-budget-bytes 2)
                               0))
           (kv-cap-blks      (fxmax min-ctx-blks
                                    (quotient kv-budget-bytes (fxmax 1 kv-bytes))))
           (capped-arena     (fxmin raw-arena-blocks kv-cap-blks))
           (capped-ssm       (if (and (fx= ssm-decoupled 1) (fx> ssm-slot-bytes 0))
                               (let ((ssm-cap (fxmax 2 (quotient ssm-budget-bytes ssm-slot-bytes))))
                                 (fxmin raw-ssm-slots ssm-cap))
                               raw-ssm-slots)))
      (values capped-arena capped-ssm))))

;;; Stage XV-1 Analytic Auto-Derivation of `rolling-cold-layers` (Lean 4 Theorem 9):
;;;   Given `(phys-mb, mmap-total-mb, n-layers, budget-mb, target-pct)`:
;;;   Computes the minimal cold-tail layer count `rc*` (capped at 45% of `n-layers`)
;;;   using a conservative 85% per-layer body factor (accounting for global `embed`
;;;   + `lm_head` outside layer spans) so `phys + (mmap - coldTail(rc*)) <= target`.
(def (compute-analytic-rolling-cold-layers (phys-mb : :fixnum)
                                           (mmap-total-mb : :fixnum)
                                           (n-layers : :fixnum)
                                           (budget-mb : :fixnum)
                                           (target-pct : :fixnum := 90))
  => :fixnum
  (if (or (fx<= budget-mb 0) (fx<= mmap-total-mb 0) (fx< n-layers 4))
    0
    (let* ((target-mb (quotient (* budget-mb (fxmax 50 (fxmin 98 target-pct))) 100))
           (raw-mb    (+ phys-mb mmap-total-mb)))
      (if (<= raw-mb target-mb)
        0
        (let* ((excess-mb   (- raw-mb target-mb))
               (layer-mb    (fxmax 1 (quotient (* mmap-total-mb 85) (* n-layers 100))))
               (need-layers (quotient (+ excess-mb (- layer-mb 1)) layer-mb))
               (max-rc      (fxmax 1 (quotient (* n-layers 45) 100))))
          (fxmin max-rc (fxmax 1 need-layers)))))))

;;; Stage XVI Exact Distinct-Page Tail-Depth Solver (`ActiveWeightProbe.lean::indexed_credit`
;;; + `chosen_tail_minimum`): queries the loaded mmap's exact distinct page-bucket prefix sum
;;; (`kont_model_min_cold_tail_layers`) so heterogeneous layer sizes choose the exact minimal
;;; sufficient cold tail (falling back to analytic estimator when non-mmap or capped).
(def (compute-exact-rolling-cold-layers model
                                        (phys-mb : :fixnum)
                                        (mmap-total-mb : :fixnum)
                                        (n-layers : :fixnum)
                                        (budget-mb : :fixnum)
                                        (target-pct : :fixnum := 90))
  => :fixnum
  (if (or (fx<= budget-mb 0) (fx<= mmap-total-mb 0) (fx< n-layers 4))
    0
    (let* ((target-mb (quotient (* budget-mb (fxmax 50 (fxmin 98 target-pct))) 100))
           (raw-mb    (+ phys-mb mmap-total-mb)))
      (if (<= raw-mb target-mb)
        0
        (let* ((excess-mb (- raw-mb target-mb))
               (max-rc    (fxmax 1 (quotient (* n-layers 45) 100)))
               (ce        (if (and model (fx> (c-kont-model-loop-passes model) 1))
                            (c-kont-model-loop-core-end model)
                            0))
               (eff-max   (if (and (fx> ce 0) (fx< ce n-layers))
                            (fxmin max-rc (fx- n-layers ce))
                            max-rc))
               (exact-rc  (if (and model (> (c-kont-model-mmap-bytes model) 0) (fx> eff-max 0))
                            (model-min-cold-tail-layers model (* excess-mb 1024 1024) eff-max)
                            0)))
          (if (fx> exact-rc 0)
            exact-rc
            (compute-analytic-rolling-cold-layers phys-mb mmap-total-mb n-layers budget-mb target-pct)))))))

;;; Stage XVII-2 (`ActiveWeightProbe.lean::safe_charge_iff` & `attainable`):
;;; Tight sound upper endpoint of active (non-cold) resident weight pages:
;;;   `min(R, max(0, U - C))` where `U` is the full page-rounded mapped extent
;;; (NOT a potentially smaller sampled peak `M < U`!).
(def (safe-active-weight-charge-mb (resident-mb : :fixnum)
                                   (extent-mb : :fixnum)
                                   (cold-mb : :fixnum))
  => :fixnum
  (let* ((u (fxmax 0 (fxmax extent-mb resident-mb)))
         (c (fxmax 0 (fxmin u cold-mb))))
    (fxmin (fxmax 0 resident-mb) (fxmax 0 (fx- u c)))))

;;; Exact integer MiB watermark threshold `ceil(budget * pct / 100)` matching
;;; `(quotient (* u 100) budget) >= pct`.
(def (%watermark-threshold-mb (budget-mb : :fixnum) (pct : :fixnum))
  => :fixnum
  (if (or (fx<= budget-mb 0) (fx<= pct 0))
    0
    (quotient (+ (* budget-mb pct) 99) 100)))

;;; Stage XVII-2 (`ActiveWeightProbe.lean::settled_band_iff`):
;;; Zero-syscall critical admission shortcut: returns `#t` iff even assuming ALL
;;; non-cold backing pages (`U - C`) are resident, `other + (U - C) < crit_mb`.
(def (critical-admission-settled-safe? (other-mb : :fixnum)
                                       (extent-mb : :fixnum)
                                       (cold-mb : :fixnum)
                                       (budget-mb : :fixnum)
                                       (crit-pct : :fixnum := 98))
  => :boolean
  (if (fx<= budget-mb 0)
    #t
    (let* ((u      (fxmax 0 extent-mb))
           (c      (fxmax 0 (fxmin u cold-mb)))
           (hi-mb  (+ (fxmax 0 other-mb) (fxmax 0 (fx- u c))))
           (crit-t (%watermark-threshold-mb budget-mb crit-pct)))
      (< hi-mb crit-t))))

;;; Stage XVII-3 (`ActiveWeightProbe.lean::settled_band_iff`):
;;; Zero-syscall hard-watermark shortcut: returns `#t` iff even assuming ALL
;;; non-cold backing pages (`U - C`) are resident, `other + (U - C) < hard_mb`.
(def (hard-admission-settled-safe? (other-mb : :fixnum)
                                   (extent-mb : :fixnum)
                                   (cold-mb : :fixnum)
                                   (budget-mb : :fixnum)
                                   (hard-pct : :fixnum := 92))
  => :boolean
  (critical-admission-settled-safe? other-mb extent-mb cold-mb budget-mb hard-pct))

;;; Current MiB headroom below the configured `hard` watermark (or `#f` when
;;; the memory governor is disabled with `budget <= 0`).
(def (memory-governor-hard-headroom-mb)
  (let ((budget (atomic-fxbox-ref %gov-budget-mb (memory-order acquire))))
    (if (fx<= budget 0)
      #f
      (let* ((hard-p (atomic-fxbox-ref %gov-hard-pct (memory-order acquire)))
             (hard-t (%watermark-threshold-mb budget hard-p))
             (uni    (atomic-fxbox-ref %gov-unified-mb (memory-order acquire))))
        (- hard-t uni)))))

;;; Stage XIX: Tight-budget decoupled-SSM active-concurrency admission gate
;;; (`Stage19LineageAdmissionAndColdBorrowSafety.lean` Theorems 4--5).
;;;   - Strictly deadlock-free: when `n-active <= 0`, ALWAYS returns `#t`.
;;;   - Preserves lockstep `R=2` coalescing (`16x32` CLUT AMX) while `hard-headroom-mb >= 36`.
;;;   - Defers `R >= 3` overflow (and staggered `R=2` re-admission below 36 MiB headroom) into
;;;     the pending queue (no HTTP 503 rejection, no preemption, preserves warm `%sb-cache`)
;;;     when unmaterialized + incoming private SSM slots would breach the `hard` watermark.
(def (decoupled-ssm-admission-fits? (n-active : :fixnum)
                                    (unmat-active : :fixnum)
                                    (slot-mb : :fixnum)
                                    (hard-headroom-mb : :fixnum)
                                    (sf-follower? : :boolean := #f))
  => :boolean
  (cond
   ((fx<= n-active 0) #t)
   (sf-follower? #t)
   ((fx<= slot-mb 0) #t)
   ((and (fx= n-active 1) (fx>= hard-headroom-mb 36)) #t)
   (else
    (let* ((eff-slot-mb (fxmax 1 (fxquotient (fx+ (fx* slot-mb 2) 2) 3)))
           (need-slots  (fx+ (fxmax 0 unmat-active) 1))
           (need-mb     (fx* need-slots eff-slot-mb)))
      (fx>= hard-headroom-mb need-mb)))))

(def (probe-unified-memory-mb! engine (exact? : :boolean := #f) (hard-only? : :boolean := #f))
  (let ((override (unbox %gov-test-probe-fn))
        (rc       (atomic-fxbox-ref %gov-rolling-layers (memory-order acquire)))
        (cold-raw (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)))
        (budget   (atomic-fxbox-ref %gov-budget-mb (memory-order acquire))))
    (let-values (((phys-mb mmap-mb extent-mb)
                  (if (procedure? override)
                    (let-values (((p m) (override)))
                      (values p m 0))
                    (let* ((phys-kb (host-process-rss-kb))
                           (ext-kb  (c-kont-engine-mmap-extent-kb engine))
                           (ext-mb  (quotient (+ ext-kb 1023) 1024))
                           (rec-kb  (if (and (fx> rc 0) (fx> cold-raw 0))
                                      (* cold-raw 1024)
                                      0))
                           (res-kb
                            (if (and (not exact?) (fx> budget 0) (> ext-kb 0))
                              (let* ((s-kb (if hard-only?
                                             0
                                             (* (%watermark-threshold-mb budget (atomic-fxbox-ref %gov-soft-pct (memory-order acquire))) 1024)))
                                     (h-kb (* (%watermark-threshold-mb budget (atomic-fxbox-ref %gov-hard-pct (memory-order acquire))) 1024))
                                     (c-kb (* (%watermark-threshold-mb budget (atomic-fxbox-ref %gov-crit-pct (memory-order acquire))) 1024))
                                     (rk   (c-kont-engine-mmap-resident-bounded-kb engine phys-kb rec-kb s-kb h-kb c-kb))
                                     (pr   (c-kont-mincore-last-chunks-probed))
                                     (tot  (c-kont-mincore-last-chunks-total)))
                                (when (fx> tot pr)
                                  (atomic-fxbox-fetch-add! %gov-probe-chunks-saved (fx- tot pr) (memory-order relaxed)))
                                (when (and (fx> tot 0) (fx= pr 0))
                                  (atomic-fxbox-fetch-add! %gov-zero-syscall-skips 1 (memory-order relaxed)))
                                rk)
                              (c-kont-engine-mmap-resident-kb engine))))
                      (values (quotient phys-kb 1024)
                              (quotient res-kb 1024)
                              ext-mb)))))
      (let* ((prev-peak  (atomic-fxbox-ref %gov-mmap-peak-mb (memory-order acquire)))
             (mmap-peak  (fxmax prev-peak mmap-mb))
             (mmap-u     (fxmax mmap-peak extent-mb))
             (reclaim-mb (if (fx> rc 0)
                           (fxmin mmap-u (fxmax 0 cold-raw))
                           0))
             ;; Exact sound XNU active-vs-reclaimable cap (`ActiveWeightProbe.lean::safe_charge_iff`):
             ;; `min(R, max(0, U - C))` anchored on full mapped extent `U = max(M_peak, extent)`.
             (eff-mmap   (if (fx> reclaim-mb 0)
                           (safe-active-weight-charge-mb mmap-mb mmap-u reclaim-mb)
                           mmap-mb))
             (raw-uni    (+ phys-mb mmap-mb))
             (unified-mb (+ phys-mb eff-mmap)))
        (when (fx> mmap-peak prev-peak)
          (atomic-fxbox-set! %gov-mmap-peak-mb mmap-peak (memory-order release)))
        (atomic-fxbox-set! %gov-phys-mb phys-mb (memory-order release))
        (atomic-fxbox-set! %gov-mmap-res-mb mmap-mb (memory-order release))
        (atomic-fxbox-set! %gov-raw-unified-mb raw-uni (memory-order release))
        (atomic-fxbox-set! %gov-unified-mb unified-mb (memory-order release))
        (values phys-mb mmap-mb unified-mb)))))

;;; Closed-loop scheduler tick: probes unified RAM (throttled when normal),
;;; runs progressive 3-tier reclamation when over soft/hard/critical watermarks,
;;; and returns the resulting pressure code (0..3).
;;; Evict up to `rc` cold weight layers while strictly keeping any Looped Core
;;; `[core_start .. core_end)` 100% resident:
;;;   1. Evict single-pass Coda `[max(core_end, nl - rc) .. nl)` first.
;;;   2. On Looped models (`loop_passes > 1`), if `rc > (nl - core_end)` (e.g.
;;;      concurrent 27B requests under strict 4.5 GB where `phys_footprint` grows),
;;;      evict the surplus `min(core_start, rc - (nl - core_end))` from the
;;;      single-pass Prelude `[0 .. extra)` without ever touching `[core_start..core_end)`.
(def (evict-rolling-cold-layers! engine model (rc : :fixnum))
  => :integer
  (let ((nl (c-kont-model-n-layers model)))
    (if (or (fx<= rc 0) (fx>= rc nl))
      0
      (let* ((looped?    (fx> (c-kont-model-loop-passes model) 1))
             (core-start (if looped? (c-kont-model-loop-core-start model) 0))
             (core-end   (if looped? (c-kont-model-loop-core-end model) 0))
             (ev-ls      (fxmax core-end (fx- nl rc)))
             (ev-coda    (if (fx< ev-ls nl)
                           (engine-evict-layer-range engine ev-ls nl)
                           0))
             (coda-cnt   (if (fx< ev-ls nl) (fx- nl ev-ls) 0))
             (extra      (if (and looped? (fx> rc coda-cnt) (fx> core-start 0))
                           (fxmin core-start (fx- rc coda-cnt))
                           0))
             (ev-pre     (if (fx> extra 0)
                           (engine-evict-layer-range engine 0 extra)
                           0)))
        (+ (if (and (integer? ev-coda) (> ev-coda 0)) ev-coda 0)
           (if (and (integer? ev-pre) (> ev-pre 0)) ev-pre 0))))))

(def (memory-governor-tick! (st : server-state)
                            (active : :list)
                            (now : :integer)
                            (sweep-sessions-fn : :procedure)
                            (force-probe? : :boolean := #f))
  => :fixnum
  (using (s st :- server-state)
    (let* ((budget   (atomic-fxbox-ref %gov-budget-mb (memory-order acquire)))
           (cur-lvl  (atomic-fxbox-ref %gov-level (memory-order acquire)))
           (interval (atomic-fxbox-ref %gov-probe-ms (memory-order acquire)))
           (last-ms  (unbox %gov-last-probe-ms)))
      ;; Stage XV-1: Throttle probes in BOTH `normal (0)` AND steady-state `soft (1)`!
      ;; Under 4.5--5.0 GB 27B envelopes, `soft (1)` is the normal operating regime;
      ;; skipping interval throttling at `cur-lvl == 1` previously ran two full
      ;; `5.58 GiB` `mincore()` scans + GPU drain on EVERY decoded token (~3x tax!).
      (if (and (not force-probe?)
               (fx<= cur-lvl 1)
               (> last-ms 0)
               (< (- now last-ms) interval))
        cur-lvl
        (begin
          (set-box! %gov-last-probe-ms now)
          (let* ((cold-now   (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)))
                 ;; Stage XVII-3: once rolling cold eviction is active, active waves and
                 ;; steady `soft` idle ticks only need to distinguish `{normal,soft}` vs
                 ;; `hard`/`critical`. Passing `hard-only?=#t` (`soft_kb=0`) skips the
                 ;; ~105 ms XNU `mincore()` walk entirely whenever `other + (U - C) < hard`
                 ;; (`ActiveWeightProbe.lean::safe_charge_iff` sound upper bound!).
                 (hard-only? (and (not force-probe?)
                                  (fx> cold-now 0)
                                  (or (pair? active) (fx= cur-lvl 1)))))
          (let-values (((phys-mb mmap-mb unified-mb) (probe-unified-memory-mb! s.engine #f hard-only?)))
            (let* ((soft-p (atomic-fxbox-ref %gov-soft-pct (memory-order acquire)))
                   (hard-p (atomic-fxbox-ref %gov-hard-pct (memory-order acquire)))
                   (crit-p (atomic-fxbox-ref %gov-crit-pct (memory-order acquire)))
                   (lvl    (evaluate-memory-pressure-level unified-mb budget soft-p hard-p crit-p)))
              ;; Stage XV-1 proactive cold-start analytic sizing + t=0 cold-tail eviction:
              ;; when `budget > 0` on a real mmap model whose full file exceeds the target
              ;; envelope, derive `rc*` AND evict `[nl - rc* .. nl)` while idle at `t=0`
              ;; so Request #1..N stay strictly in `soft` (never hitting transient 503 or
              ;; Tier-2 full-file advise stalls on Looped T=3 or back-to-back Base waves!).
              (let ((mmap-b0 (c-kont-model-mmap-bytes s.model)))
                (when (and (fx> budget 0) (> mmap-b0 0))
                  (let* ((nl0     (c-kont-model-n-layers s.model))
                         (rc0     (atomic-fxbox-ref %gov-rolling-layers (memory-order acquire)))
                         (tot-mb0 (fxmax mmap-mb (quotient mmap-b0 (* 1024 1024))))
                         ;; Stage XVII-3 + XVI exact-page index: On tight-budget (<= 5120 MiB)
                         ;; Hybrid-SSM Looped models, reserve proactive startup headroom for
                         ;; coalesced `spec_ssm_ring` (+240 MiB at <= 4.5 GB, +160 MiB at <= 5.0 GB)
                         ;; so Wave 1 stays strictly in `soft` with 0 hard/crit triggers.
                         (ring-rsv (if (and (fx<= budget 5120)
                                            (fx= (c-kont-model-state-kind s.model) 2)
                                            (fx> (c-kont-model-loop-passes s.model) 1))
                                     (if (fx<= budget 4700) 240 160)
                                     0))
                         (auto0   (compute-exact-rolling-cold-layers
                                    s.model (fx+ phys-mb ring-rsv) tot-mb0 nl0 budget (fxmax 70 (fx- hard-p 2))))
                         (rc-eff  (if (fx> auto0 rc0)
                                    (begin
                                      (atomic-fxbox-set! %gov-analytic-floor auto0 (memory-order release))
                                      (atomic-fxbox-set! %gov-rolling-layers auto0 (memory-order release))
                                      auto0)
                                    rc0)))
                    (when (and (null? active)
                               (fx> rc-eff 0)
                               (fx< rc-eff nl0)
                               (fx= (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)) 0))
                      (let ((ev0 (evict-rolling-cold-layers! s.engine s.model rc-eff)))
                        (when (> ev0 0)
                          (memory-governor-record-reclaimable-cold-bytes! ev0)
                          (set! unified-mb
                            (let-values (((_p0 _m0 u0) (probe-unified-memory-mb! s.engine #f #t))) u0))
                          (set! lvl (evaluate-memory-pressure-level unified-mb budget soft-p hard-p crit-p))))))))
              (cond
               ((fx= lvl 0)
                (atomic-fxbox-set! %gov-level 0 (memory-order release))
                0)
               ((fx= lvl 1)
                ;; Tier 1 (Soft >= 80%): sweep expired sessions; ONLY run GPU/mmap cold
                ;; advise, KV offload & second `mincore()` re-probe when quiescent `(null? active)`
                ;; so active 27B decoding waves suffer ZERO GPU pipeline stalls!
                (atomic-fxbox-fetch-add! %gov-soft-triggers 1 (memory-order relaxed))
                (sweep-sessions-fn s #f)
                (if (null? active)
                  (begin
                    (let ((adv-kb (c-kont-engine-advise-cold-weights s.engine 1)))
                      (when (> adv-kb 0)
                        (set-box! %gov-advised-kb (+ (unbox %gov-advised-kb) adv-kb)))
                      (atomic-fxbox-fetch-add! %gov-idle-reclaims 1 (memory-order relaxed))
                      (let ((off-n (offload-cold-kv-for-headroom! s (fxmax 8 (fxquotient s.arena-blocks 4))))
                            (fast-reprobe? (and (not force-probe?)
                                                (= adv-kb 0)
                                                (fx> (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)) 0))))
                        (let-values (((_p2 _m2 u2)
                                      (probe-unified-memory-mb! s.engine #f
                                        (and fast-reprobe? (or (not (fixnum? off-n)) (fx= off-n 0))))))
                          (let ((lvl2 (evaluate-memory-pressure-level u2 budget soft-p hard-p crit-p)))
                            (atomic-fxbox-set! %gov-level lvl2 (memory-order release))
                            lvl2)))))
                  (begin
                    (atomic-fxbox-set! %gov-level 1 (memory-order release))
                    1)))
               (else
                ;; Tier 2/3 (Hard >= 92% / Critical >= 98%): evict all idle sessions + global spines,
                ;; drain GPU & advise `MADV_DONTNEED` on cold file-backed weight pages, re-probe.
                (if (fx>= lvl 3)
                  (atomic-fxbox-fetch-add! %gov-crit-triggers 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! %gov-hard-triggers 1 (memory-order relaxed)))
                (sweep-sessions-fn s #t)
                (when (null? active)
                  (sweep-global-spines! s now #t))
                ;; Stage XIV-C / XV-1 / XVI-3 cold-layer eviction + exact page-indexed derivation:
                ;; On real mmap models, derive minimal `rc*` via distinct backing-page index
                ;; (`ActiveWeightProbe.lean::indexed_credit` + `chosen_tail_minimum`) and evict Coda
                ;; (plus Prelude spillover on Looped T=3 if needed, preserving Looped Core)
                ;; so concurrent 27B bursts NEVER deadlock in HTTP 503 (Lean 4 Theorems 8 & 9).
                (let* ((rc0    (atomic-fxbox-ref %gov-rolling-layers (memory-order acquire)))
                       (nl     (c-kont-model-n-layers s.model))
                       (mmap-b (c-kont-model-mmap-bytes s.model))
                       (rc     (if (and (fx> budget 0) (> mmap-b 0) (fx>= nl 4))
                                 (let* ((tot-mb (fxmax mmap-mb (quotient mmap-b (* 1024 1024))))
                                        (auto-rc (compute-exact-rolling-cold-layers
                                                   s.model phys-mb tot-mb nl budget (fxmax 70 (fx- hard-p 2)))))
                                   (if (fx> auto-rc rc0)
                                     (begin
                                       (atomic-fxbox-set! %gov-analytic-floor auto-rc (memory-order release))
                                       (atomic-fxbox-set! %gov-rolling-layers auto-rc (memory-order release))
                                       auto-rc)
                                     rc0))
                                 rc0)))
                  (when (and (fx> rc 0) (fx< rc nl))
                    (let ((ev-bytes (evict-rolling-cold-layers! s.engine s.model rc)))
                      (when (> ev-bytes 0)
                        (memory-governor-record-reclaimable-cold-bytes! ev-bytes)))))
                (when (null? active)
                  (when s.bctx    (c-kont-batch-advise-spec-ssm-ring-idle s.bctx    s.model 0))
                  (when s.bctx-pf (c-kont-batch-advise-spec-ssm-ring-idle s.bctx-pf s.model 0)))
                (let ((adv-kb (c-kont-engine-advise-cold-weights s.engine 2)))
                  (when (> adv-kb 0)
                    (set-box! %gov-advised-kb (+ (unbox %gov-advised-kb) adv-kb))))
                (atomic-fxbox-fetch-add! %gov-idle-reclaims 1 (memory-order relaxed))
                (let-values (((_p2 _m2 u2) (probe-unified-memory-mb! s.engine)))
                  (let ((lvl2 (evaluate-memory-pressure-level u2 budget soft-p hard-p crit-p)))
                    (atomic-fxbox-set! %gov-level lvl2 (memory-order release))
                    lvl2))))))))))))

(def (memory-governor-metrics (st : server-state))
  (using (s st :- server-state)
    (let-values (((phys-mb mmap-res-mb unified-mb) (probe-unified-memory-mb! s.engine #t)))
      (let* ((budget   (atomic-fxbox-ref %gov-budget-mb (memory-order acquire)))
             (soft-p   (atomic-fxbox-ref %gov-soft-pct (memory-order acquire)))
             (hard-p   (atomic-fxbox-ref %gov-hard-pct (memory-order acquire)))
             (crit-p   (atomic-fxbox-ref %gov-crit-pct (memory-order acquire)))
             (lvl      (evaluate-memory-pressure-level unified-mb budget soft-p hard-p crit-p))
             (zc-mb    (quotient (c-kont-engine-looped-zero-copy-bytes s.engine) (* 1024 1024))))
        (hash ("enabled" (fx> budget 0))
              ("budget_mb" budget)
              ("soft_pct" soft-p)
              ("hard_pct" hard-p)
              ("critical_pct" crit-p)
              ("phys_footprint_mb" phys-mb)
              ("mmap_resident_mb" mmap-res-mb)
              ("reclaimable_cold_mb" (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)))
              ("raw_unified_mb" (atomic-fxbox-ref %gov-raw-unified-mb (memory-order acquire)))
              ("true_unified_mb" unified-mb)
              ("looped_zero_copy_mb" zc-mb)
              ("pressure_level" (pressure-code->string lvl))
              ("preempt_on_hard" (memory-governor-preempt-on-hard?))
              ("rolling_cold_layers" (memory-governor-rolling-cold-layers))
              ("admit_allowed" (or (fx<= budget 0) (fx< lvl 3)))
              ("soft_triggers" (atomic-fxbox-ref %gov-soft-triggers (memory-order acquire)))
              ("hard_triggers" (atomic-fxbox-ref %gov-hard-triggers (memory-order acquire)))
              ("critical_triggers" (atomic-fxbox-ref %gov-crit-triggers (memory-order acquire)))
              ("critical_rejects" (atomic-fxbox-ref %gov-crit-rejects (memory-order acquire)))
              ("idle_reclaims" (atomic-fxbox-ref %gov-idle-reclaims (memory-order acquire)))
              ("probe_chunks_saved" (atomic-fxbox-ref %gov-probe-chunks-saved (memory-order acquire)))
              ("zero_syscall_skips" (atomic-fxbox-ref %gov-zero-syscall-skips (memory-order acquire)))
              ("cold_weight_advised_mb" (quotient (unbox %gov-advised-kb) 1024)))))))
