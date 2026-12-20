;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Finite-Choice Wave-Level Co-Scheduling & 4 MiB SLC Relay Spill Solver
;;; (`WaveScheduleSolver.`), Cross-Node Failover Gate & DVFS-Normalized
;;; Pareto Drift Estimator (`kernel/tile-crucible/wave-schedule-solver.ss`).
;;;
;;; Evaluates `{split-2stage, fused-direct} x {serial-aux, co-schedule-aux}` under:
;;;   1. Linear DPS hazard-free concurrency (`Write(Main) \cap RW(Aux) = \emptyset`)
;;;      with shared read-only `x_in` cold-DRAM deduplication.
;;;   2. 4 MiB SLC thermal relay residency vs. cold-DRAM + TLB spill phase transition.
;;;   3. Orthogonal 2-resource Pareto overlap (TensorCore/ALU compute vs. DRAM transfer)
;;;      under finite-codebook (`SRAM <= 32 KiB`, `I-Cache <= 64 ops`), single-owner
;;;      CoW, cross-tier isolation, and the `6.5 us` SM co-scheduling net-gain gate.
;;;   4. 120Hz host VSync `<= 1500 us` Chunked-M micro-quantum slicing.
;;;   5. Homogeneous `Audit0ULP` `memcmp == 0` vs. heterogeneous Tier-C margin-witness
;;;      cross-node failover & clock/power-normalized Pareto drift.
;;;
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes, `< 800L`.

(import :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :clan/poo/object .def .o .@ .cc .call .has? object? force-object)
        (only-in :clan/poo/type define-type Record Symbol Bool Or Exactly List)
        (only-in :clan/poo/number Real)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  Ascend910BPhysics.
  NpuGanttEventContract
  NpuPipeGanttReceiptContract
  simulate-npu-5pipe-gantt
  simulate-c-tree-npu-5pipe-gantt
  analyze-cst-npu-bottleneck
  npu-bottleneck-report->hash
  auto-tune-npu-tile-schedule
  npu-pareto-receipt->hash
  npu-pipe-gantt-receipt->hash
  SolverSyncModeSymbol
  WaveMainTopologySymbol
  WaveAuxScheduleSymbol
  FailoverConsistencyTierSymbol
  WaveSolverLimits.
  WaveCandidateReceiptContract
  WaveSchedulePlanContract
  CrossNodeFailoverReceiptContract
  WaveScheduleSolver.
  wave-dps-ranges-hazard-free?
  compute-wave-relay-latency-us
  solve-wave-schedule-plan
  validate-cross-node-failover-witness
  compute-normalized-pareto-drift-bps)

;; ---------------------------------------------------------------------------
;; 1. Closed-Alphabet Domain Symbols & Composable `Record` Contracts (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type SolverSyncModeSymbol
  (Or (Exactly 'fused-in-register)
      (Exactly 'tile-lamport-overlap)
      (Exactly 'aic-aiv-workspace-pingpong)
      (Exactly 'completion-drain)
      (Exactly 'anti-preempt-delayed)))

(define-type WaveMainTopologySymbol
  (Or (Exactly 'split-2stage)
      (Exactly 'fused-direct)))

(define-type WaveAuxScheduleSymbol
  (Or (Exactly 'serial-aux)
      (Exactly 'co-schedule-aux)))

(define-type FailoverConsistencyTierSymbol
  (Or (Exactly 'homogeneous-audit-0ulp)
      (Exactly 'heterogeneous-tier-c-envelope)))

(.def (WaveSolverLimits. self [])
  max-sram-bytes:          32768
  max-icache-ops:          64
  max-ln-z-drift-milli:    20
  tau-cert-milli-nats:     105
  max-ttft-regression-bps: 10300
  max-vsync-slice-us:      1500
  max-inflight-cmdbufs:    2
  max-host-jitter-pct:     15
  matrix-knee-rows:        16
  max-failover-tail-toks:  16)

(define-type WaveCandidateReceiptContract
  (.cc (Record main-topology:            [WaveMainTopologySymbol]
               aux-schedule:             [WaveAuxScheduleSymbol]
               sync-mode:                [SolverSyncModeSymbol]
               admitted?:                [Bool]
               reason:                   [Symbol]
               slc-spilled?:             [Bool]
               shared-input-dedup-bytes: [NonNegativeInt]
               effective-weight-bytes:   [NonNegativeInt]
               materialized-relay-bytes: [NonNegativeInt]
               relay-latency-us:         [NonNegativeReal]
               predicted-wave-us:        [PositiveReal]
               bpat-bytes-per-token:     [PositiveReal]
               chunked-m-slices:         [PositiveInt])
       identity: 'kontinuum.kernel.tile-crucible.wave-candidate-receipt))

(define-type WaveSchedulePlanContract
  (.cc (Record wave-id:                  [Symbol]
               admitted?:                [Bool]
               reason:                   [Symbol]
               winner-main-topology:     [WaveMainTopologySymbol]
               winner-aux-schedule:      [WaveAuxScheduleSymbol]
               winner-sync-mode:         [SolverSyncModeSymbol]
               slc-spilled?:             [Bool]
               co-schedule-net-gain-us:  [Real]
               winner-wave-us:           [PositiveReal]
               split-serial-baseline-us: [PositiveReal]
               saved-vs-split-serial-us: [NonNegativeReal]
               bpat-bytes-per-token:     [PositiveReal]
               chunked-m-slices:         [PositiveInt]
               candidates:               [(List WaveCandidateReceiptContract)])
       identity: 'kontinuum.kernel.tile-crucible.wave-schedule-plan))

(define-type CrossNodeFailoverReceiptContract
  (.cc (Record admitted?:            [Bool]
               reason:               [Symbol]
               consistency-tier:     [FailoverConsistencyTierSymbol]
               replayed-tail-tokens: [NonNegativeInt]
               bitwise-exact?:       [Bool])
       identity: 'kontinuum.kernel.tile-crucible.cross-node-failover-receipt))

;; ---------------------------------------------------------------------------
;; 2. Linear DPS Concurrency Disjointness & 4 MiB SLC Relay Spill Physics
;; ---------------------------------------------------------------------------

(def (%finite-real? x) => :boolean
  (if (and (real? x) (finite? x)) #t #f))

(def (%to-fl x) => :flonum
  (unless (%finite-real? x)
    (error "wave-schedule-solver: expected finite real" x))
  (:- (if (flonum? x) x (exact->inexact x)) :flonum))

(def (%round-3 (v : :flonum)) => :flonum
  (:- (fl/ (flround (fl* v 1000.0)) 1000.0) :flonum))

(def (%obj? v) => :boolean
  (if (or (hash-table? v) (WAList? v) (pair? v)) #t #f))

(def (%get tbl (kstr : :string) (ksym : :symbol) default)
  (cond
    ((WAList? tbl)
     (let* ((al (json->alist tbl)) (p1 (assoc kstr al)))
       (if p1 (cdr p1) (let ((p2 (assq ksym al))) (if p2 (cdr p2) default)))))
    ((hash-table? tbl)
     (if (hash-key? tbl kstr)
       (hash-ref tbl kstr)
       (hash-ref tbl ksym default)))
    ((list? tbl)
     (let ((p1 (assoc kstr tbl)))
       (if p1 (cdr p1) (let ((p2 (assq ksym tbl))) (if p2 (cdr p2) default)))))
    (else default)))

(def (%range-valid? r) => :boolean
  (if (and (pair? r)
           (fixnum? (car r)) (fixnum? (cdr r))
           (fx>= (car r) 0) (fx>= (cdr r) 0))
    #t #f))

(def (%ranges-all-valid? (xs : :list)) => :boolean
  (let lp ((rs xs)) => :boolean
    (cond
      ((null? rs) #t)
      ((%range-valid? (car rs)) (lp (cdr rs)))
      (else #f))))

(def (%range-pair-disjoint? (r1 : :pair) (r2 : :pair)) => :boolean
  (let ((o1 (car r1)) (l1 (cdr r1))
        (o2 (car r2)) (l2 (cdr r2)))
    (if (and (%range-valid? r1) (%range-valid? r2)
             (or (<= (+ o1 l1) o2)
                 (<= (+ o2 l2) o1)))
      #t #f)))

(def (%ranges-all-disjoint? (xs : :list) (ys : :list)) => :boolean
  (let outer ((as xs)) => :boolean
    (if (null? as)
      #t
      (let inner ((bs ys)) => :boolean
        (cond
          ((null? bs) (outer (cdr as)))
          ((not (and (pair? (car as)) (pair? (car bs)))) #f)
          ((%range-pair-disjoint? (car as) (car bs)) (inner (cdr bs)))
          (else #f))))))

(def (wave-dps-ranges-hazard-free? (main-reads  : :list)
                                   (main-writes : :list)
                                   (aux-reads   : :list)
                                   (aux-writes  : :list))
  => :boolean
  (if (and (pair? main-writes)
           (pair? aux-writes)
           (%ranges-all-valid? main-reads)
           (%ranges-all-valid? main-writes)
           (%ranges-all-valid? aux-reads)
           (%ranges-all-valid? aux-writes)
           (%ranges-all-disjoint? main-writes aux-reads)
           (%ranges-all-disjoint? main-writes aux-writes)
           (%ranges-all-disjoint? aux-writes main-reads))
    #t #f))

(def (compute-wave-relay-latency-us
       (mid-bytes        : :fixnum)
       (slc-bytes        : :fixnum := 4194304)
       (bw-slc-gbps      : :real   := 800.0)
       (bw-dram-gbps     : :real   := 200.0)
       barrier-us:       (barrier-us 1.2)
       tlb-spill-us:     (tlb-spill-us 4.5)
       hot-weight-bytes: (hot-w-bytes 0))
  (when (or (fx< mid-bytes 0) (fx<= slc-bytes 0)
            (not (fixnum? hot-w-bytes)) (fx< hot-w-bytes 0))
    (error "compute-wave-relay-latency-us: invalid negative or non-positive byte parameters"
           mid-bytes slc-bytes hot-w-bytes))
  (let* ((mb      mid-bytes)
         (cap     (fxmax 65536 slc-bytes))
         (hw-b    hot-w-bytes)
         (b-slc   (flmax 10.0 (%to-fl bw-slc-gbps)))
         (b-dram  (flmax 5.0  (%to-fl bw-dram-gbps)))
         (bar-u   (flmax 0.0  (%to-fl barrier-us)))
         (sp-u    (flmax 0.0  (%to-fl tlb-spill-us)))
         (spill?  (> (+ mb hw-b) cap)))
    (if (fx= mb 0)
      (values 0.0 #f)
      (if (not spill?)
        (values (%round-3 (fl+ bar-u (fl/ (fl* 2.0 (%to-fl mb)) (fl* b-slc 1000.0)))) #f)
        (values (%round-3 (fl+ bar-u (fl+ sp-u (fl/ (fl* 2.0 (%to-fl mb)) (fl* b-dram 1000.0))))) #t)))))

;; ---------------------------------------------------------------------------
;; 3. Finite-Choice Wave Schedule Solver (`WaveScheduleSolver.`)
;; ---------------------------------------------------------------------------

(def (%dtype-bytes-approx (dt : :symbol)) => :flonum
  (case dt
    ((q2_lm64) 0.28125)
    ((q4_0 iq4_xs q4_k) 0.5625)
    ((q5_k) 0.6875)
    ((q6_k) 0.8203125)
    ((q8_0) 1.0625)
    ((fp16 bf16) 2.0)
    (else 4.0)))

(def (%op-dtype-bytes op-opt (fallback : :symbol)) => :flonum
  (if (and (object? op-opt) (.has? op-opt dtype-sym))
    (%dtype-bytes-approx (.@ op-opt dtype-sym))
    (%dtype-bytes-approx fallback)))

(def (%op-staged-w op-opt) => :fixnum
  (if (and (object? op-opt) (.has? op-opt staged-weights))
    (fxmax 1 (.@ op-opt staged-weights))
    1))

(def (%op-shortlist? op-opt (wave-stat : :symbol)) => :boolean
  (or (eq? wave-stat 'closed-set-shortlist)
      (and (object? op-opt) (.has? op-opt shortlist?) (and (.@ op-opt shortlist?) #t))))

(def (%compute-us (flops : :flonum) (peak-tflops : :flonum)) => :flonum
  (:- (fl/ flops (fl* (flmax 0.5 peak-tflops) 1.0e6)) :flonum))

(def (%dram-us (io-bytes : :flonum) (bw-dram-gbps : :flonum)) => :flonum
  (:- (fl/ io-bytes (fl* (flmax 5.0 bw-dram-gbps) 1000.0)) :flonum))

(def (%solo-op-us (comp-us : :flonum) (bw-us : :flonum) (launch-us : :flonum)) => :flonum
  (:- (fl+ launch-us (flmax comp-us bw-us)) :flonum))

(def (%hw-bw-dram hw-opt) => :flonum
  (:- (if (and (object? hw-opt) (.has? hw-opt bandwidth-gbps))
        (flmax 10.0 (%to-fl (.@ hw-opt bandwidth-gbps)))
        200.0)
      :flonum))

(def (%hw-bw-slc hw-opt) => :flonum
  (:- (if (and (object? hw-opt) (.has? hw-opt l2-bandwidth-gbps))
        (flmax 40.0 (%to-fl (.@ hw-opt l2-bandwidth-gbps)))
        800.0)
      :flonum))

(def (%hw-peak-tflops hw-opt) => :flonum
  (:- (if (and (object? hw-opt) (.has? hw-opt mma-tflops-x10))
        (flmax 1.0 (fl* 0.2 (%to-fl (.@ hw-opt mma-tflops-x10))))
        27.2)
      :flonum))

(def (%rejected-wave-plan (wid : :symbol) (why : :symbol))
  (.o wave-id: wid admitted?: #f reason: why
      winner-main-topology: 'split-2stage winner-aux-schedule: 'serial-aux
      winner-sync-mode: 'completion-drain slc-spilled?: #f
      co-schedule-net-gain-us: 0.0 winner-wave-us: 1.0
      split-serial-baseline-us: 1.0 saved-vs-split-serial-us: 0.0
      bpat-bytes-per-token: 1.0 chunked-m-slices: 1 candidates: '()))

(def (solve-wave-schedule-plan
       wave-spec
       hw-profile:                (hw-opt #f)
       fused-algebraically-valid?:(fused-valid? #t)
       dps-disjoint?:             (dps-ok? #t)
       launch-overhead-us:        (launch-us 2.4)
       limits:                    (lims WaveSolverLimits.))
  (if (or (not (object? wave-spec))
          (not (object? lims))
          (not (%finite-real? launch-us))
          (< launch-us 0.0))
    (%rejected-wave-plan 'invalid-wave 'invalid-wave-spec)
    (let* ((wid        (if (.has? wave-spec wave-id) (.@ wave-spec wave-id) 'unnamed-wave))
           (raw-B      (and (.has? wave-spec batch-m) (.@ wave-spec batch-m)))
           (raw-K      (and (.has? wave-spec dim-in)  (.@ wave-spec dim-in)))
           (raw-Dm     (and (.has? wave-spec dim-mid) (.@ wave-spec dim-mid)))
           (raw-Do     (and (.has? wave-spec dim-out) (.@ wave-spec dim-out)))
           (raw-Da     (if (.has? wave-spec aux-dim-out) (.@ wave-spec aux-dim-out) 64))
           (raw-sk     (if (.has? wave-spec shortlist-k) (.@ wave-spec shortlist-k) raw-Do))
           (raw-slc    (if (.has? wave-spec slc-bytes) (.@ wave-spec slc-bytes) 4194304))
           (raw-sram   (if (.has? wave-spec combined-sram-bytes) (.@ wave-spec combined-sram-bytes) 24576))
           (raw-icache (if (.has? wave-spec combined-icache-ops) (.@ wave-spec combined-icache-ops) 36))
           (raw-thrash (if (.has? wave-spec concurrent-sm-thrash-us)
                         (.@ wave-spec concurrent-sm-thrash-us) 6.5)))
      (if (not (and (symbol? wid)
                    (fixnum? raw-B)      (fx> raw-B 0)
                    (fixnum? raw-K)      (fx> raw-K 0)
                    (fixnum? raw-Dm)     (fx> raw-Dm 0)
                    (fixnum? raw-Do)     (fx> raw-Do 0)
                    (fixnum? raw-Da)     (fx> raw-Da 0)
                    (fixnum? raw-sk)     (fx> raw-sk 0)
                    (fixnum? raw-slc)    (fx> raw-slc 0)
                    (fixnum? raw-sram)   (fx>= raw-sram 0)
                    (fixnum? raw-icache) (fx>= raw-icache 0)
                    (%finite-real? raw-thrash) (>= raw-thrash 0.0)))
        (%rejected-wave-plan (if (symbol? wid) wid 'invalid-wave) 'invalid-wave-dimensions)
        (let* ((B          raw-B)
               (K-in       raw-K)
               (D-mid      raw-Dm)
               (D-out      raw-Do)
               (D-aux      raw-Da)
               (short-k    raw-sk)
               (ov-stat    (if (.has? wave-spec overlap-sufficient-stat)
                             (.@ wave-spec overlap-sufficient-stat) 'full-tile))
               (slc-b      (fxmax 65536 raw-slc))
               (ptier      (if (.has? wave-spec prod-tier) (.@ wave-spec prod-tier) 'hot-gpu))
               (ctier      (if (.has? wave-spec cons-tier) (.@ wave-spec cons-tier) 'hot-gpu))
               (pcow?      (and (.has? wave-spec prod-cow?) (.@ wave-spec prod-cow?) #t))
               (ccow?      (and (.has? wave-spec cons-cow?) (.@ wave-spec cons-cow?) #t))
               (sram-b     raw-sram)
               (icache-ops raw-icache)
               (thrash-us  (flmax 0.0 (%to-fl raw-thrash)))
         (prod-op    (and (.has? wave-spec producer-op) (.@ wave-spec producer-op)))
         (cons-op    (and (.has? wave-spec consumer-op) (.@ wave-spec consumer-op)))
         (fus-op     (and (.has? wave-spec fused-op) (.@ wave-spec fused-op)))
         (aux-op     (and (.has? wave-spec aux-op) (.@ wave-spec aux-op)))
         (bw-dram    (%hw-bw-dram hw-opt))
         (bw-slc     (%hw-bw-slc hw-opt))
         (peak-tf    (%hw-peak-tflops hw-opt))
         (l-us       (flmax 0.2 (%to-fl launch-us)))
         (max-slice  (fxmax 100 (.@ lims max-vsync-slice-us)))
         (eff-n-cons (if (%op-shortlist? cons-op ov-stat) (fxmin D-out short-k) D-out))
         (eff-n-fus  (if (%op-shortlist? fus-op ov-stat)  (fxmin D-out short-k) D-out))
         (x-in-b     (fx* B (fx* K-in 2)))
         (raw-mid-b  (fx* B (fx* D-mid 2)))
         (w-prod-b   (inexact->exact
                       (ceiling (* (%to-fl (%op-staged-w prod-op))
                                   (%to-fl D-mid) (%to-fl K-in)
                                   (%op-dtype-bytes prod-op 'q4_0)))))
         (w-cons-b   (inexact->exact
                       (ceiling (* (%to-fl (%op-staged-w cons-op))
                                   (%to-fl eff-n-cons) (%to-fl D-mid)
                                   (%op-dtype-bytes cons-op 'q6_k)))))
         (w-fus-b    (inexact->exact
                       (ceiling (* (%to-fl (%op-staged-w fus-op))
                                   (%to-fl eff-n-fus) (%to-fl K-in)
                                   (%op-dtype-bytes fus-op 'q4_0)))))
         (w-aux-b    (inexact->exact
                       (ceiling (* (%to-fl (%op-staged-w aux-op))
                                   (%to-fl D-aux) (%to-fl K-in)
                                   (%op-dtype-bytes aux-op 'q8_0)))))
         (codebook-ok? (and (fx>= sram-b 0)
                            (fx>= icache-ops 0)
                            (fx<= sram-b (.@ lims max-sram-bytes))
                            (fx<= icache-ops (.@ lims max-icache-ops))))
         (fuse-adm?  (and fused-valid? (object? fus-op) (eq? ptier ctier)
                          (not (and pcow? ccow?)) codebook-ok?))
         (fuse-why   (cond
                       ((not (and fused-valid? (object? fus-op))) 'no-fused-operator-supplied)
                       ((not (eq? ptier ctier)) 'silent-cross-tier-edge-forbidden)
                       ((and pcow? ccow?) 'destructive-stateful-cow-fusion-forbidden)
                       ((not codebook-ok?) 'megakernel-codebook-ceiling-exceeded)
                       (else 'admitted)))
         (co-adm?    (and dps-ok? (not (and pcow? ccow?)) codebook-ok?))
         (co-why     (cond
                       ((not dps-ok?) 'dps-write-hazard-detected)
                       ((and pcow? ccow?) 'destructive-stateful-cow-fusion-forbidden)
                       ((not codebook-ok?) 'megakernel-codebook-ceiling-exceeded)
                       (else 'admitted)))
         (c-prod     (%compute-us (* 2.0 (%to-fl (%op-staged-w prod-op))
                                     (%to-fl B) (%to-fl D-mid) (%to-fl K-in)) peak-tf))
         (b-prod     (%dram-us (%to-fl (+ w-prod-b x-in-b raw-mid-b)) bw-dram))
         (t-prod     (%solo-op-us c-prod b-prod l-us))
         (c-cons     (%compute-us (* 2.0 (%to-fl (%op-staged-w cons-op))
                                     (%to-fl B) (%to-fl eff-n-cons) (%to-fl D-mid)) peak-tf))
         (b-cons     (%dram-us (%to-fl (+ w-cons-b (* B eff-n-cons 4))) bw-dram))
         (t-cons     (%solo-op-us c-cons b-cons l-us))
         (c-fus      (%compute-us (* 2.0 (%to-fl (%op-staged-w fus-op))
                                     (%to-fl B) (%to-fl eff-n-fus) (%to-fl K-in)) peak-tf))
         (b-fus      (%dram-us (%to-fl (+ w-fus-b x-in-b (* B eff-n-fus 4))) bw-dram))
         (t-fus      (%solo-op-us c-fus b-fus l-us))
         (c-aux      (%compute-us (* 2.0 (%to-fl (%op-staged-w aux-op))
                                     (%to-fl B) (%to-fl D-aux) (%to-fl K-in)) peak-tf))
         (b-aux-ded  (%dram-us (%to-fl (+ w-aux-b (* B D-aux 4))) bw-dram))
         (t-aux-ded  (flmax c-aux b-aux-ded))
         (build-candidate
           (lambda (m-topo a-sched)
             (let* ((is-fus?  (eq? m-topo 'fused-direct))
                    (is-co?   (eq? a-sched 'co-schedule-aux))
                    (adm?     (and (if is-fus? fuse-adm? #t) (if is-co? co-adm? #t)))
                    (why      (cond
                                ((and is-fus? (not fuse-adm?)) fuse-why)
                                ((and is-co?  (not co-adm?))   co-why)
                                (else 'admitted)))
                    (w-main   (if is-fus? w-fus-b (fx+ w-prod-b w-cons-b)))
                    (w-tot    (fx+ w-main w-aux-b))
                    (x-reread (if (and (not is-co?) (fx> w-main slc-b)) x-in-b 0))
                    (dedup-b  (if is-co? x-in-b (if (fx= x-reread 0) x-in-b 0)))
                    (hot-win  (fxmin w-prod-b (fxquotient slc-b 2))))
               (let-values (((rel-us spilled?)
                             (if is-fus?
                               (values 0.0 #f)
                               (compute-wave-relay-latency-us
                                 raw-mid-b slc-b bw-slc bw-dram hot-weight-bytes: hot-win))))
                 (let* ((main-us    (if is-fus? t-fus (+ t-prod rel-us t-cons)))
                        (c-tail     (if is-fus? c-fus c-cons))
                        (tail-solo  (if is-fus? t-fus t-cons))
                        (b-aux-ser  (fl+ b-aux-ded (%dram-us (%to-fl x-reread) bw-dram)))
                        (aux-ser    (fl+ l-us (flmax c-aux b-aux-ser)))
                        (comp-joint (fl+ c-tail c-aux))
                        (bw-joint   (%dram-us
                                      (%to-fl
                                        (+ (if is-fus? w-fus-b w-cons-b) w-aux-b
                                           (if is-fus? x-in-b 0)
                                           (* B (+ (if is-fus? eff-n-fus eff-n-cons) D-aux) 4)))
                                      bw-dram))
                        (tail-co    (fl+ (max tail-solo
                                              (fl+ l-us comp-joint)
                                              (fl+ l-us bw-joint))
                                         thrash-us))
                        (tot-raw    (if is-co?
                                      (if is-fus? tail-co (+ t-prod rel-us tail-co))
                                      (+ main-us aux-ser)))
                        (slices     (fxmax 1 (inexact->exact
                                               (ceiling (/ tot-raw (%to-fl max-slice))))))
                        (smode      (cond
                                      (is-fus? 'fused-in-register)
                                      (is-co?  'tile-lamport-overlap)
                                      ((and (not is-co?) (< t-aux-ded thrash-us)) 'anti-preempt-delayed)
                                      ((fx> slices 1) 'tile-lamport-overlap)
                                      (else 'completion-drain)))
                        (tot-b      (+ w-tot x-in-b x-reread
                                       (if is-fus? 0 (if spilled? (fx* 2 raw-mid-b) 0))
                                       (* B (+ (if is-fus? eff-n-fus eff-n-cons) D-aux) 4)))
                        (bpat       (%round-3 (%to-fl (/ (%to-fl (fxmax 1 tot-b))
                                                         (%to-fl B))))))
                   (.o main-topology:            m-topo
                       aux-schedule:             a-sched
                       sync-mode:                smode
                       admitted?:                adm?
                       reason:                   why
                       slc-spilled?:             spilled?
                       shared-input-dedup-bytes: dedup-b
                       effective-weight-bytes:   w-tot
                       materialized-relay-bytes: (if is-fus? 0 raw-mid-b)
                       relay-latency-us:         rel-us
                       predicted-wave-us:        (%round-3 (flmax 0.1 (%to-fl tot-raw)))
                       bpat-bytes-per-token:     (flmax 0.1 bpat)
                       chunked-m-slices:         slices))))))
         (c-ss  (build-candidate 'split-2stage 'serial-aux))
         (c-sc  (build-candidate 'split-2stage 'co-schedule-aux))
         (c-fs  (build-candidate 'fused-direct 'serial-aux))
         (c-fc  (build-candidate 'fused-direct 'co-schedule-aux))
         (cands (list c-ss c-sc c-fs c-fc))
         (adm-cs (let lp ((xs cands) (acc '()))
                   (cond ((null? xs) (reverse acc))
                         ((.@ (car xs) admitted?) (lp (cdr xs) (cons (car xs) acc)))
                         (else (lp (cdr xs) acc))))))
    (if (null? adm-cs)
      (.o wave-id: wid admitted?: #f reason: 'no-admissible-wave-topology
          winner-main-topology: 'split-2stage winner-aux-schedule: 'serial-aux
          winner-sync-mode: 'completion-drain slc-spilled?: (.@ c-ss slc-spilled?)
          co-schedule-net-gain-us: 0.0 winner-wave-us: (.@ c-ss predicted-wave-us)
          split-serial-baseline-us: (.@ c-ss predicted-wave-us) saved-vs-split-serial-us: 0.0
          bpat-bytes-per-token: (.@ c-ss bpat-bytes-per-token)
          chunked-m-slices: (.@ c-ss chunked-m-slices) candidates: cands)
      (let* ((win     (let lp ((xs (cdr adm-cs)) (best (car adm-cs)))
                        (if (null? xs)
                          best
                          (let ((c (car xs)))
                            (lp (cdr xs)
                                (if (or (< (.@ c predicted-wave-us) (.@ best predicted-wave-us))
                                        (and (= (.@ c predicted-wave-us) (.@ best predicted-wave-us))
                                             (< (.@ c bpat-bytes-per-token) (.@ best bpat-bytes-per-token))))
                                  c
                                  best))))))
             (base-u  (.@ c-ss predicted-wave-us))
             (win-u   (.@ win predicted-wave-us))
             (co-ref  (if (eq? (.@ win main-topology) 'fused-direct)
                        (cons c-fs c-fc)
                        (cons c-ss c-sc)))
             (co-gain (if (.@ (cdr co-ref) admitted?)
                        (%round-3 (%to-fl (- (.@ (car co-ref) predicted-wave-us)
                                             (.@ (cdr co-ref) predicted-wave-us))))
                        0.0)))
        (.o wave-id: wid admitted?: #t reason: 'admitted
            winner-main-topology: (.@ win main-topology)
            winner-aux-schedule: (.@ win aux-schedule)
            winner-sync-mode: (.@ win sync-mode)
            slc-spilled?: (.@ win slc-spilled?)
            co-schedule-net-gain-us: co-gain
            winner-wave-us: win-u
            split-serial-baseline-us: base-u
            saved-vs-split-serial-us: (%round-3 (flmax 0.0 (%to-fl (- base-u win-u))))
            bpat-bytes-per-token: (.@ win bpat-bytes-per-token)
            chunked-m-slices: (.@ win chunked-m-slices)
            candidates: cands))))))))

(.def (WaveScheduleSolver. self [])
  limits: WaveSolverLimits.
  .co-schedule-admissible?:
    (lambda (wave (dps-disjoint? #t))
      (if (not (object? wave))
        #f
        (let ((lim (.@ self limits))
              (sram (.@ wave combined-sram-bytes))
              (ic (.@ wave combined-icache-ops)))
          (and dps-disjoint?
               (not (and (.@ wave prod-cow?) (.@ wave cons-cow?)))
               (fixnum? sram) (fx>= sram 0) (fx<= sram (.@ lim max-sram-bytes))
               (fixnum? ic) (fx>= ic 0) (fx<= ic (.@ lim max-icache-ops))))))
  .relay-latency-us:
    (lambda (wave mid-bytes bw-slc-gbps bw-dram-gbps)
      (compute-wave-relay-latency-us
        mid-bytes (.@ wave slc-bytes) bw-slc-gbps bw-dram-gbps))
  .solve-wave-plan:
    (lambda (wave (hw-profile #f) (fused-valid? #t) (dps-disjoint? #t))
      (solve-wave-schedule-plan
        wave
        hw-profile: hw-profile
        fused-algebraically-valid?: fused-valid?
        dps-disjoint?: dps-disjoint?
        limits: (.@ self limits))))

;; ---------------------------------------------------------------------------
;; 4. Second-Order Boundary Closures `R2-2` & `R2-5`
;; ---------------------------------------------------------------------------

(def (validate-cross-node-failover-witness spec (lims WaveSolverLimits.))
  (if (or (not (%obj? spec)) (not (object? lims)))
    (.o admitted?: #f reason: 'invalid-failover-spec
        consistency-tier: 'homogeneous-audit-0ulp
        replayed-tail-tokens: 0 bitwise-exact?: #f)
    (let* ((raw-same  (%get spec "same_silicon_backend"      'same-silicon-backend #t))
           (tail-toks (%get spec "replayed_tail_tokens"      'replayed-tail-tokens 0))
           (mem-diff  (%get spec "memcmp_diff_bytes"         'memcmp-diff-bytes 0))
           (margin-m  (%get spec "logit_margin_milli"        'logit-margin-milli 50))
           (hw-eps-m  (%get spec "hw_eps_milli"              'hw-eps-milli 8))
           (raw-reanch (%get spec "tie_reanchored"           'tie-reanchored #f))
           (lnz-m     (%get spec "ln_z_drift_milli"          'ln-z-drift-milli 0))
           (risk-m    (%get spec "risk_milli_nats"           'risk-milli-nats 0))
           (max-tail  (if (.has? lims max-failover-tail-toks)
                        (.@ lims max-failover-tail-toks) 16))
           (same-hw?  (eq? raw-same #t))
           (reanch?   (eq? raw-reanch #t))
           (tier      (if same-hw?
                        'homogeneous-audit-0ulp
                        'heterogeneous-tier-c-envelope)))
      (cond
        ((not (and (boolean? raw-same)
                   (boolean? raw-reanch)
                   (fixnum? tail-toks) (fx>= tail-toks 0)
                   (fixnum? mem-diff)  (fx>= mem-diff 0)
                   (fixnum? margin-m)  (fx>= margin-m 0)
                   (fixnum? hw-eps-m)  (fx>= hw-eps-m 0)
                   (fixnum? lnz-m)     (fx>= lnz-m 0)
                   (fixnum? risk-m)    (fx>= risk-m 0)))
         (.o admitted?: #f reason: 'malformed-failover-scalars
             consistency-tier: tier replayed-tail-tokens: 0 bitwise-exact?: #f))
        ((fx>= tail-toks max-tail)
         (.o admitted?: #f reason: 'failover-tail-replay-budget-exceeded
             consistency-tier: tier replayed-tail-tokens: tail-toks bitwise-exact?: #f))
        (same-hw?
         (if (fx= mem-diff 0)
           (.o admitted?: #t reason: 'admitted
               consistency-tier: 'homogeneous-audit-0ulp
               replayed-tail-tokens: tail-toks bitwise-exact?: #t)
           (.o admitted?: #f reason: 'homogeneous-memcmp-0ulp-violated
               consistency-tier: 'homogeneous-audit-0ulp
               replayed-tail-tokens: tail-toks bitwise-exact?: #f)))
        ((fx> lnz-m (.@ lims max-ln-z-drift-milli))
         (.o admitted?: #f reason: 'softcap-partition-drift-exceeded
             consistency-tier: 'heterogeneous-tier-c-envelope
             replayed-tail-tokens: tail-toks bitwise-exact?: #f))
        ((fx> risk-m (.@ lims tau-cert-milli-nats))
         (.o admitted?: #f reason: 'conformal-risk-ceiling-exceeded
             consistency-tier: 'heterogeneous-tier-c-envelope
             replayed-tail-tokens: tail-toks bitwise-exact?: #f))
        ((and (fx<= margin-m (fx* 2 hw-eps-m)) (not reanch?))
         (.o admitted?: #f reason: 'heterogeneous-unanchored-tie-margin-flip
             consistency-tier: 'heterogeneous-tier-c-envelope
             replayed-tail-tokens: tail-toks bitwise-exact?: #f))
        (else
         (.o admitted?: #t reason: 'admitted
             consistency-tier: 'heterogeneous-tier-c-envelope
             replayed-tail-tokens: tail-toks bitwise-exact?: (fx= mem-diff 0)))))))

(def (compute-normalized-pareto-drift-bps
       (ewma-us           : :fixnum)
       (expected-us       : :fixnum)
       clock-ratio-bps:   (clk-bps 10000)
       power-cap-ratio-bps:(pwr-bps 10000))
  => :fixnum
  (when (or (fx<= ewma-us 0) (fx<= expected-us 0)
            (not (fixnum? clk-bps)) (fx<= clk-bps 0)
            (not (fixnum? pwr-bps)) (fx<= pwr-bps 0))
    (error "compute-normalized-pareto-drift-bps: latency and ratio inputs must be positive"
           ewma-us expected-us clk-bps pwr-bps))
  (let* ((c-eff (fxmax 1000 (fxmin 15000 clk-bps)))
         (p-eff (fxmax 1000 (fxmin 15000 pwr-bps)))
         (env-b (fxmin c-eff p-eff)))
    (:- (quotient (* ewma-us env-b) expected-us) :fixnum)))

;; Eagerly materialize module-level POO prototypes so concurrent multi-processor
;; threads never race on lazy effective-slots computation.
(force-object WaveSolverLimits.)
(force-object WaveScheduleSolver.)
