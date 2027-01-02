;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Heterogeneous CPU-NEON/AMX Compute-in-RAM vs. GPU Page-In Arbitrator
;;; & Progressive `.kbp` Bit-Plane Plane-0 -> Plane-1 Budget Ledger
;;; (`runtime/residency/hybrid-compute-offload-router.ss`, `REQ-DELC-34`).
;;;
;;; Frontier Paradigm (KTransformers x HybriMoE x PowerInfer-2 x 5D `.kbp` Bit-Planes):
;;;   1. Breaks the "every cold expert must copy to GPU & evict a warm expert" shackle:
;;;      for small decode batches on cold experts (`n_tokens <= max_cpu_batch`), computes
;;;      directly on CPU NEON/AMX from mmap'd storage (`0` anon RAM, `0` hot-pool churn)
;;;      whenever `cpu_compute_us <= amortized_pagein_us + gpu_compute_us` (or host
;;;      pressure / pinned saturation prevents hot-pool eviction), strictly guarded by
;;;      a bounded CPU compute lane cap (`0 <= cpu_inflight <= cpu_lane_cap`) so large
;;;      prefill batches NEVER starve on CPU and host schedulers NEVER oversubscribe.
;;;   2. Bridges progressive 5D `.kbp` Bit-Planes (`Plane-0` 10B/32 -> incremental
;;;      `+Plane-1` 8B/32, zero Plane-0 recompute!) directly into the memory floor ledger:
;;;      strictly charges `+p1_bytes` against `floor_budget` BEFORE admitting Plane-1,
;;;      blocks upgrades on cold/unloaded Plane-0 slots, and makes repeated Plane-1
;;;      upgrades 100% idempotent (`0` double-charge, `0` double-residual corruption).
;;;
;;; Pure Gerbil Scheme on `:clan/poo`, `:std/sync/mutex-guard`, SRFI-230 atomic;
;;; ZERO raw mutexes, ZERO new C/FFI, `RUNTIME_IMPORTS_SERVER=0`.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 make-hybrid-offload-router-port-capability
                 register-hybrid-offload-router-port-capability!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export HybridComputeOffloadRouter.
        hybrid-router-resolve-adaptive-bw-mb-s
        make-hybrid-compute-offload-router
        hybrid-router-cpu-compute-us
        hybrid-router-gpu-pagein-us
        hybrid-router-crossover-tokens
        hybrid-router-decide-expert
        hybrid-router-acquire-cpu-lane!
        hybrid-router-release-cpu-lane!
        hybrid-router-register-bitplane-p0!
        hybrid-router-upgrade-bitplane-p1!
        hybrid-router-demote-bitplane-p1!
        hybrid-router-shed-plane1-bytes!
        hybrid-router-evict-bitplane!
        hybrid-router-bitplane-state
        hybrid-router-telemetry)

;;; ── Adaptive Bandwidth Resolution & Exact Integer Microsecond Cost Model ─

;; Pure Lean-bound adaptive bandwidth resolution (`resolveAdaptiveHybridBwMbS`):
;; explicit positive override is preserved verbatim; sentinel `0` scales linearly from
;; live probed host UMA (`total-ram-mib`) — ZERO hardcoded M2 Pro `200000`/`60000`/`4000` constants!
(def (hybrid-router-resolve-adaptive-bw-mb-s (override-mb-s : :fixnum)
                                             (slope-per-gib : :fixnum)
                                             (floor-mb-s : :fixnum)
                                             (probed-ram-mib-opt #f)) => :fixnum
  (if (fx> override-mb-s 0)
    override-mb-s
    (let* ((ram (if (and (fixnum? probed-ram-mib-opt) (fx> (:- probed-ram-mib-opt :fixnum) 0))
                  (:- probed-ram-mib-opt :fixnum)
                  (fxmax 2048 (host-memory-telemetry-total-ram-mib
                                (host-os-detailed-memory-telemetry)))))
           (est (:- (quotient (* ram (fxmax 1 slope-per-gib)) 1024) :fixnum)))
      (fxmax (fxmax 1 floor-mb-s) est))))

;; Estimate CPU-NEON/AMX in-place execution latency in integer microseconds:
;;   cpu_us(n) = cpu_dispatch_us + ceil(expert_bytes / cpu_mb_s) + n * per_tok_cpu_us
;; Weight-streaming dominates small-batch decode on UMA/DDR5; per-token MAC cost
;; grows linearly with `n_tokens`, guaranteeing a unique finite crossover threshold `n*`.
(def (hybrid-router-cpu-compute-us (expert-bytes : :integer)
                                   (n-tokens : :fixnum)
                                   (cpu-mb-s : :fixnum := 0)
                                   (cpu-dispatch-us : :fixnum := 15)
                                   (per-tok-cpu-us : :fixnum := 120))
  => :integer
  (let* ((eb   (max 0 expert-bytes))
         (nt   (max 1 n-tokens))
         (bw   (hybrid-router-resolve-adaptive-bw-mb-s cpu-mb-s 1875 1000))
         (disp (max 0 cpu-dispatch-us))
         (pt   (max 1 per-tok-cpu-us))
         ;; bytes / (MB/s) == bytes / (1e6 B/s) * 1e6 us/s == bytes / mb_s (approx us)
         (read-us (quotient (+ eb bw -1) bw)))
    (+ disp read-us (* nt pt))))

;; Estimate GPU page-in + hot-pool eviction amortization + GPU compute latency (us):
;;   gpu_pagein_us(n) = ceil((io_us + evict_penalty_us) / max(1, reuse_hits))
;;                      + gpu_dispatch_us + ceil(expert_bytes / gpu_mb_s) + n * per_tok_gpu_us
(def (hybrid-router-gpu-pagein-us (expert-bytes : :integer)
                                  (n-tokens : :fixnum)
                                  (reuse-hits : :fixnum := 1)
                                  (io-mb-s : :fixnum := 0)
                                  (gpu-mb-s : :fixnum := 0)
                                  (evict-penalty-us : :fixnum := 80)
                                  (gpu-dispatch-us : :fixnum := 25)
                                  (per-tok-gpu-us : :fixnum := 8))
  => :integer
  (let* ((eb   (max 0 expert-bytes))
         (nt   (max 1 n-tokens))
         (rh   (max 1 reuse-hits))
         (iobw (hybrid-router-resolve-adaptive-bw-mb-s io-mb-s 125 500))
         (gbw  (hybrid-router-resolve-adaptive-bw-mb-s gpu-mb-s 6250 4000))
         (evp  (max 0 evict-penalty-us))
         (disp (max 0 gpu-dispatch-us))
         (pt   (max 1 per-tok-gpu-us))
         (io-us    (quotient (+ eb iobw -1) iobw))
         (amort-io (quotient (+ io-us evp rh -1) rh))
         (gread-us (quotient (+ eb gbw -1) gbw)))
    (+ amort-io disp gread-us (* nt pt))))

;; Exact maximum token batch size `n*` (capped by `max-cpu-batch`) for which
;; CPU-in-place compute strictly beats or ties amortized GPU page-in + compute.
;; Returns 0 when GPU page-in is faster even for a single token.
(def (hybrid-router-crossover-tokens (expert-bytes : :integer)
                                     (reuse-hits : :fixnum := 1)
                                     (max-cpu-batch : :fixnum := 8)
                                     (cpu-mb-s : :fixnum := 0)
                                     (io-mb-s : :fixnum := 0)
                                     (gpu-mb-s : :fixnum := 0)
                                     (evict-penalty-us : :fixnum := 80)
                                     (cpu-dispatch-us : :fixnum := 15)
                                     (gpu-dispatch-us : :fixnum := 25)
                                     (per-tok-cpu-us : :fixnum := 120)
                                     (per-tok-gpu-us : :fixnum := 8))
  => :fixnum
  (let ((cap (fxmax 0 max-cpu-batch)))
    (let lp ((n 1) (best 0))
      (if (fx> n cap)
        best
        (let ((cu (hybrid-router-cpu-compute-us
                    expert-bytes n cpu-mb-s cpu-dispatch-us per-tok-cpu-us))
              (gu (hybrid-router-gpu-pagein-us
                    expert-bytes n reuse-hits io-mb-s gpu-mb-s
                    evict-penalty-us gpu-dispatch-us per-tok-gpu-us)))
          (if (<= cu gu)
            (lp (fx+ n 1) n)
            best))))))

;;; ── `:clan/poo` Hybrid Compute Offload & Progressive Bit-Plane Router ───

(.def (HybridComputeOffloadRouter. self)
  role: 'hybrid-cpu-gpu-offload-and-progressive-bitplane-router
  n-layers: 1
  n-experts: 1
  p0-bytes: 1024
  p1-bytes: 819
  floor-budget-bytes: 65536
  cpu-lane-cap: 4
  max-cpu-batch: 8
  cpu-mb-s: 0
  io-mb-s: 0
  gpu-mb-s: 0
  evict-penalty-us: 80
  cpu-dispatch-us: 15
  gpu-dispatch-us: 25
  per-tok-cpu-us: 120
  per-tok-gpu-us: 8
  mu: #f
  bp-states: #f
  resident-bytes-box: #f
  p0-count-box: #f
  p01-count-box: #f
  cpu-inflight-box: #f
  cpu-routed-box: #f
  gpu-promoted-box: #f
  exfold-routed-box: #f
  p1-upgrades-box: #f
  p1-idempotent-hits-box: #f
  p1-budget-rejects-box: #f
  cpu-cap-rejects-box: #f
  prefill-gpu-guards-box: #f)

(def (make-hybrid-compute-offload-router (nl : :fixnum)
                                         (ne : :fixnum)
                                         (p0b : :integer)
                                         (p1b : :integer)
                                         (budget-b : :integer)
                                         cpu-lane-cap: (lane-cap 4)
                                         max-cpu-batch: (max-cb 8)
                                         cpu-mb-s: (cmbs 0)
                                         io-mb-s: (imbs 0)
                                         gpu-mb-s: (gmbs 0)
                                         evict-penalty-us: (evp 80)
                                         cpu-dispatch-us: (cdisp 15)
                                         gpu-dispatch-us: (gdisp 25)
                                         per-tok-cpu-us: (ptc 120)
                                         per-tok-gpu-us: (ptg 8))
  (let* ((v-nl   (fxmax 1 nl))
         (v-ne   (fxmax 1 ne))
         (v-p0   (max 1 p0b))
         (v-p1   (max 1 p1b))
         (v-bud  (max 0 budget-b))
         (v-lcap (fxmax 1 lane-cap))
         (v-mcb  (fxmax 1 max-cb)))
    (.o (:: @ HybridComputeOffloadRouter.)
        n-layers:               v-nl
        n-experts:              v-ne
        p0-bytes:               v-p0
        p1-bytes:               v-p1
        floor-budget-bytes:     v-bud
        cpu-lane-cap:           v-lcap
        max-cpu-batch:          v-mcb
        cpu-mb-s:               (hybrid-router-resolve-adaptive-bw-mb-s cmbs 1875 1000)
        io-mb-s:                (hybrid-router-resolve-adaptive-bw-mb-s imbs 125 500)
        gpu-mb-s:               (hybrid-router-resolve-adaptive-bw-mb-s gmbs 6250 4000)
        evict-penalty-us:       (fxmax 0 evp)
        cpu-dispatch-us:        (fxmax 0 cdisp)
        gpu-dispatch-us:        (fxmax 0 gdisp)
        per-tok-cpu-us:         (fxmax 1 ptc)
        per-tok-gpu-us:         (fxmax 1 ptg)
        mu:                     (make-completion-fifo-gate 'kont-hybrid-offload-router)
        bp-states:              (make-hash-table)
        resident-bytes-box:     (make-atomic-box 0)
        p0-count-box:           (make-atomic-fxbox 0)
        p01-count-box:          (make-atomic-fxbox 0)
        cpu-inflight-box:       (make-atomic-fxbox 0)
        cpu-routed-box:         (make-atomic-fxbox 0)
        gpu-promoted-box:       (make-atomic-fxbox 0)
        exfold-routed-box:      (make-atomic-fxbox 0)
        p1-upgrades-box:        (make-atomic-fxbox 0)
        p1-idempotent-hits-box: (make-atomic-fxbox 0)
        p1-budget-rejects-box:  (make-atomic-fxbox 0)
        cpu-cap-rejects-box:    (make-atomic-fxbox 0)
        prefill-gpu-guards-box: (make-atomic-fxbox 0))))

(def (%bp-key (layer : :fixnum) (eid : :fixnum))
  (cons layer eid))

(def (%valid-slot? router (layer : :fixnum) (eid : :fixnum)) => :boolean
  (and (fx>= layer 0) (fx< layer (.@ router n-layers))
       (fx>= eid 0)   (fx< eid (.@ router n-experts))))

;;; ── Bounded CPU-NEON/AMX Compute Lane Acquisition ─────────────

(def (hybrid-router-acquire-cpu-lane! router)
  (with-completion-fifo-gate (.@ router mu)
    (let* ((bx  (.@ router cpu-inflight-box))
           (cur (atomic-fxbox-ref bx (memory-order acquire)))
           (cap (.@ router cpu-lane-cap)))
      (if (fx< cur cap)
        (begin
          (atomic-fxbox-set! bx (fx+ cur 1) (memory-order release))
          #t)
        (begin
          (atomic-fxbox-fetch-add! (.@ router cpu-cap-rejects-box) 1 (memory-order relaxed))
          #f)))))

(def (hybrid-router-release-cpu-lane! router)
  (with-completion-fifo-gate (.@ router mu)
    (let* ((bx  (.@ router cpu-inflight-box))
           (cur (atomic-fxbox-ref bx (memory-order acquire)))
           (nxt (fxmax 0 (fx- cur 1))))
      (atomic-fxbox-set! bx nxt (memory-order release))
      nxt)))

;;; ── Progressive `.kbp` Bit-Plane Budget Ledger ────────────────

(def (hybrid-router-bitplane-state router (layer : :fixnum) (eid : :fixnum))
  (if (not (%valid-slot? router layer eid))
    'invalid
    (with-completion-fifo-gate (.@ router mu)
      (or (hash-get (.@ router bp-states) (%bp-key layer eid)) 'cold))))

;; Admit a slot at Plane-0 (`p0-bytes`, e.g. 10B/32) strictly within `floor-budget-bytes`.
;; Idempotent if already `'plane0` or `'plane0+1`.
(def (hybrid-router-register-bitplane-p0! router (layer : :fixnum) (eid : :fixnum))
  (if (not (%valid-slot? router layer eid))
    'invalid-slot
    (with-completion-fifo-gate (.@ router mu)
      (let* ((ht  (.@ router bp-states))
             (k   (%bp-key layer eid))
             (cur (or (hash-get ht k) 'cold))
             (p0b (.@ router p0-bytes))
             (bud (.@ router floor-budget-bytes))
             (rbx (.@ router resident-bytes-box))
             (res (atomic-box-ref rbx)))
        (cond
          ((or (eq? cur 'plane0) (eq? cur 'plane0+1))
           'already-resident)
          ((> (+ res p0b) bud)
           (atomic-fxbox-fetch-add! (.@ router p1-budget-rejects-box) 1 (memory-order relaxed))
           'budget-exceeded)
          (else
           (hash-put! ht k 'plane0)
           (atomic-box-set! rbx (+ res p0b))
           (atomic-fxbox-fetch-add! (.@ router p0-count-box) 1 (memory-order relaxed))
           'admitted-plane0))))))

;; Incrementally upgrade a resident Plane-0 slot to Plane-0+1 by streaming ONLY
;; `+p1-bytes` (e.g. 8B/32, ZERO Plane-0 recompute!).
;; Strictly checks `resident_bytes + p1_bytes <= floor_budget`, rejects `'cold`
;; slots fail-closed, and is 100% idempotent on already-upgraded `'plane0+1` slots.
(def (hybrid-router-upgrade-bitplane-p1! router (layer : :fixnum) (eid : :fixnum))
  (if (not (%valid-slot? router layer eid))
    'invalid-slot
    (with-completion-fifo-gate (.@ router mu)
      (let* ((ht  (.@ router bp-states))
             (k   (%bp-key layer eid))
             (cur (or (hash-get ht k) 'cold))
             (p1b (.@ router p1-bytes))
             (bud (.@ router floor-budget-bytes))
             (rbx (.@ router resident-bytes-box))
             (res (atomic-box-ref rbx)))
        (cond
          ((eq? cur 'plane0+1)
           (atomic-fxbox-fetch-add! (.@ router p1-idempotent-hits-box) 1 (memory-order relaxed))
           'already-plane0+1)
          ((not (eq? cur 'plane0))
           'plane0-not-resident)
          ((> (+ res p1b) bud)
           (atomic-fxbox-fetch-add! (.@ router p1-budget-rejects-box) 1 (memory-order relaxed))
           'budget-exceeded)
          (else
           (hash-put! ht k 'plane0+1)
           (atomic-box-set! rbx (+ res p1b))
           (atomic-fxbox-fetch-add! (.@ router p0-count-box) -1 (memory-order relaxed))
           (atomic-fxbox-fetch-add! (.@ router p01-count-box) 1 (memory-order relaxed))
           (atomic-fxbox-fetch-add! (.@ router p1-upgrades-box) 1 (memory-order relaxed))
           'upgraded-plane1))))))

;; In-place demotion: drop ONLY the `+p1-bytes` Plane-1 residual while keeping
;; Plane-0 (`10B/32`) resident for 100% hit coverage!
(def (hybrid-router-demote-bitplane-p1! router (layer : :fixnum) (eid : :fixnum))
  (if (not (%valid-slot? router layer eid))
    0
    (with-completion-fifo-gate (.@ router mu)
      (let* ((ht  (.@ router bp-states))
             (k   (%bp-key layer eid))
             (cur (or (hash-get ht k) 'cold))
             (p1b (.@ router p1-bytes))
             (rbx (.@ router resident-bytes-box)))
        (if (eq? cur 'plane0+1)
          (begin
            (hash-put! ht k 'plane0)
            (atomic-box-update! rbx (lambda (cur) (max 0 (- cur p1b))))
            (atomic-fxbox-fetch-add! (.@ router p01-count-box) -1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! (.@ router p0-count-box) 1 (memory-order relaxed))
            p1b)
          0)))))

;; Stage-A2 live pressure shedding: demotes `plane0+1` slots
;; in-place back to `plane0` (`10B/32`, keeping Plane-0 resident!) until at least
;; `target-bytes` are reclaimed. Strictly conserves `resident_bytes <= floor_budget`.
(def (hybrid-router-shed-plane1-bytes! router (target-bytes : :integer))
  (if (<= target-bytes 0)
    0
    (let ((p1b (.@ router p1-bytes)))
      (with-completion-fifo-gate (.@ router mu)
        (let ((ht  (.@ router bp-states))
              (rbx (.@ router resident-bytes-box))
              (freed 0))
          (let lp ((ks (hash-keys ht)))
            (when (and (pair? ks) (< freed target-bytes))
              (let* ((k   (car ks))
                     (cur (hash-get ht k)))
                (when (eq? cur 'plane0+1)
                  (hash-put! ht k 'plane0)
                  (atomic-box-update! rbx (lambda (cur) (max 0 (- cur p1b))))
                  (atomic-fxbox-fetch-add! (.@ router p01-count-box) -1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! (.@ router p0-count-box) 1 (memory-order relaxed))
                  (set! freed (+ freed p1b))))
              (lp (cdr ks))))
          freed)))))

(def (hybrid-router-evict-bitplane! router (layer : :fixnum) (eid : :fixnum))
  (if (not (%valid-slot? router layer eid))
    0
    (with-completion-fifo-gate (.@ router mu)
      (let* ((ht  (.@ router bp-states))
             (k   (%bp-key layer eid))
             (cur (or (hash-get ht k) 'cold))
             (p0b (.@ router p0-bytes))
             (p1b (.@ router p1-bytes))
             (rbx (.@ router resident-bytes-box)))
        (cond
          ((eq? cur 'plane0+1)
           (hash-remove! ht k)
           (let ((freed (+ p0b p1b)))
             (atomic-box-update! rbx (lambda (cur) (max 0 (- cur freed))))
             (atomic-fxbox-fetch-add! (.@ router p01-count-box) -1 (memory-order relaxed))
             freed))
          ((eq? cur 'plane0)
           (hash-remove! ht k)
           (atomic-box-update! rbx (lambda (cur) (max 0 (- cur p0b))))
           (atomic-fxbox-fetch-add! (.@ router p0-count-box) -1 (memory-order relaxed))
           p0b)
          (else 0))))))

;;; ── Unified Heterogeneous Cold-Expert Routing Decision ────────

;; Decide execution route for expert `(layer, eid)` routed `n-tokens`:
;;   - `resident-tier`: `'q4-hot | 'q2-eora | 'q2-warm | 'plane0+1 | 'plane0 | 'cold-nvme`
;;   - `exfold-donor-ready?`: `#t` if an admissible zero-I/O ExFold donor is resident
;;   - `router-weight-bps`: `[0..10000]` token routing importance (HOBBIT/Bit-Plane gate)
;;   - `reuse-hits`: predicted near-term reuse count (`>= 1`)
;;   - `pressure`: host memory pressure level (`0=normal, 1=elevated, 2=critical`)
;;   - `hot-saturated?`: `#t` if hot GPU pool is pinned/saturated (eviction causes thrash)
;; Returns a `:clan/poo` decision object with `route:`, `cpu-us:`, `gpu-pagein-us:`,
;; `crossover-n:`, and `zero-eviction?:`.
(def (hybrid-router-decide-expert router
                                  (layer : :fixnum)
                                  (eid : :fixnum)
                                  (n-tokens : :fixnum)
                                  resident-tier: (res-tier 'cold-nvme)
                                  exfold-donor-ready?: (exfold? #f)
                                  router-weight-bps: (rw-bps 5000)
                                  reuse-hits: (reuse 1)
                                  pressure: (pres 0)
                                  hot-saturated?: (hot-sat? #f))
  (let* ((nt     (fxmax 1 n-tokens))
         (p0b    (.@ router p0-bytes))
         (p1b    (.@ router p1-bytes))
         (eb     (+ p0b p1b))
         (mcb    (.@ router max-cpu-batch))
         (cmbs   (.@ router cpu-mb-s))
         (imbs   (.@ router io-mb-s))
         (gmbs   (.@ router gpu-mb-s))
         (evp    (.@ router evict-penalty-us))
         (cdisp  (.@ router cpu-dispatch-us))
         (gdisp  (.@ router gpu-dispatch-us))
         (ptc    (.@ router per-tok-cpu-us))
         (ptg    (.@ router per-tok-gpu-us))
         (cu     (hybrid-router-cpu-compute-us eb nt cmbs cdisp ptc))
         (gu     (hybrid-router-gpu-pagein-us eb nt reuse imbs gmbs evp gdisp ptg))
         (xn     (hybrid-router-crossover-tokens eb reuse mcb cmbs imbs gmbs evp cdisp gdisp ptc ptg))
         (bp-st  (hybrid-router-bitplane-state router layer eid))
         (res-b  (with-completion-fifo-gate (.@ router mu)
                   (atomic-box-ref (.@ router resident-bytes-box))))
         (bud-b  (.@ router floor-budget-bytes))
         (inf    (atomic-fxbox-ref (.@ router cpu-inflight-box) (memory-order acquire)))
         (lcap   (.@ router cpu-lane-cap))
         (cpu-ok (and (fx<= nt mcb) (fx< inf lcap)))
         (eff-res (if (and (eq? res-tier 'cold-nvme)
                           (or (eq? bp-st 'plane0) (eq? bp-st 'plane0+1)))
                    bp-st
                    res-tier)))
    (let-values (((v-route v-zero-evict? v-reason)
                  (cond
                    ;; 0. Fail closed on out-of-range `(layer, eid)` with ZERO telemetry pollution.
                    ((eq? bp-st 'invalid)
                     (values 'invalid-slot #t 'invalid-layer-or-expert-slot))
                    ;; 1. Already resident at full or high precision -> GPU resident path
                    ((or (eq? eff-res 'q4-hot) (eq? eff-res 'q2-eora) (eq? eff-res 'plane0+1))
                     (values 'gpu-resident #t 'already-resident-high))
                    ;; 2. Resident at Plane-0 (`10B/32`): either execute Plane-0 directly or
                    ;;    stream ONLY `+8B/32` Plane-1 residual when router importance is high
                    ;;    AND `resident_bytes + p1_bytes <= floor_budget_bytes`!
                    ((or (eq? eff-res 'plane0) (eq? eff-res 'q2-warm))
                     (cond
                       ((and (fx>= rw-bps 7000) (fx= pres 0) (<= (+ res-b p1b) bud-b))
                        (values 'bitplane-upgrade-plane1 #t 'high-importance-progressive-p1))
                       ((and (fx>= rw-bps 7000) (fx= pres 0))
                        (values 'gpu-resident-plane0 #t 'plane1-budget-saturated-keep-plane0))
                       (else
                        (values 'gpu-resident-plane0 #t 'coarse-plane0-sufficient))))
                    ;; 3. Admissible ExFold donor already resident -> 0B I/O, 0 FLOP
                    (exfold?
                     (atomic-fxbox-fetch-add! (.@ router exfold-routed-box) 1 (memory-order relaxed))
                     (values 'exfold-zero #t 'exfold-donor-resident))
                    ;; 4. Large prefill batch (`nt > max-cpu-batch`) -> NEVER starve on CPU!
                    ((fx> nt mcb)
                     (atomic-fxbox-fetch-add! (.@ router prefill-gpu-guards-box) 1 (memory-order relaxed))
                     (atomic-fxbox-fetch-add! (.@ router gpu-promoted-box) 1 (memory-order relaxed))
                     (values (if (fx>= pres 1) 'gpu-promote-bitplane-p0 'gpu-promote-q4)
                             #f 'prefill-batch-gpu-guard))
                    ;; 5. Small-batch cold expert: CPU-NEON/AMX in-place beats GPU page-in
                    ;;    OR host pressure / pinned hot pool prevents thrashing eviction!
                    ((and cpu-ok (or (<= cu gu) (fx>= pres 1) hot-sat?))
                     (atomic-fxbox-fetch-add! (.@ router cpu-routed-box) 1 (memory-order relaxed))
                     (values 'cpu-neon-in-place #t
                             (cond
                               ((<= cu gu) 'cpu-beats-pagein-crossover)
                               ((fx>= pres 1) 'pressure-zero-eviction-cpu)
                               (else 'hot-pool-saturated-cpu))))
                    ;; 6. CPU lanes full or multi-step reuse amortizes GPU promotion
                    (else
                     (when (and (fx<= nt mcb) (fx>= inf lcap))
                       (atomic-fxbox-fetch-add! (.@ router cpu-cap-rejects-box) 1 (memory-order relaxed)))
                     (atomic-fxbox-fetch-add! (.@ router gpu-promoted-box) 1 (memory-order relaxed))
                     (values (if (or (fx>= pres 1) (fx< rw-bps 7000))
                               'gpu-promote-bitplane-p0
                               'gpu-promote-q2-eora)
                             #f 'gpu-amortized-promotion)))))
      (.o route:          v-route
          reason:         v-reason
          zero-eviction?: v-zero-evict?
          cpu-us:         cu
          gpu-pagein-us:  gu
          crossover-n:    xn
          n-tokens:       nt
          cpu-inflight:   inf
          cpu-lane-cap:   lcap))))

(def (hybrid-router-telemetry router)
  (let* ((res-b (with-completion-fifo-gate (.@ router mu) (atomic-box-ref (.@ router resident-bytes-box))))
         (bud   (.@ router floor-budget-bytes)))
    (hash ("resident_bitplane_bytes" res-b)
          ("floor_budget_bytes"      bud)
          ("plane0_slots"            (atomic-fxbox-ref (.@ router p0-count-box) (memory-order acquire)))
          ("plane01_slots"           (atomic-fxbox-ref (.@ router p01-count-box) (memory-order acquire)))
          ("cpu_inflight"            (atomic-fxbox-ref (.@ router cpu-inflight-box) (memory-order acquire)))
          ("cpu_lane_cap"            (.@ router cpu-lane-cap))
          ("max_cpu_batch"           (.@ router max-cpu-batch))
          ("cpu_routed_total"        (atomic-fxbox-ref (.@ router cpu-routed-box) (memory-order acquire)))
          ("gpu_promoted_total"      (atomic-fxbox-ref (.@ router gpu-promoted-box) (memory-order acquire)))
          ("exfold_routed_total"     (atomic-fxbox-ref (.@ router exfold-routed-box) (memory-order acquire)))
          ("p1_upgrades_total"       (atomic-fxbox-ref (.@ router p1-upgrades-box) (memory-order acquire)))
          ("p1_idempotent_hits"      (atomic-fxbox-ref (.@ router p1-idempotent-hits-box) (memory-order acquire)))
          ("p1_budget_rejects"       (atomic-fxbox-ref (.@ router p1-budget-rejects-box) (memory-order acquire)))
          ("cpu_cap_rejects"         (atomic-fxbox-ref (.@ router cpu-cap-rejects-box) (memory-order acquire)))
          ("prefill_gpu_guards"      (atomic-fxbox-ref (.@ router prefill-gpu-guards-box) (memory-order acquire))))))

(register-hybrid-offload-router-port-capability!
  (make-hybrid-offload-router-port-capability
    'native-hybrid-offload-router-port
    (lambda (nl ne p0b p1b budget-b)
      (make-hybrid-compute-offload-router nl ne p0b p1b budget-b))))
