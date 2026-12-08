;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live End-to-End Post-Bandwidth Serving Spine Bridge (Ceilings I-XXIV)
;;; (`server/scheduler-plane/post-bandwidth-live-bridge.ss`, ADR-0193 Wave-10D).
;;;
;;; Unifies ALL Post-Bandwidth Epistemic Convergence planes into the live
;;; `Server.scheduler-plane` wave loop (`scheduler-core.ss`) and
;;; `Server.http-plane` `/metrics` & bi-temporal fact-mutation path
;;; (`metrics-routes.ss`) with strictly ZERO C/FFI imports:
;;;   - Ceilings I-VI:     `EpistemicFrameScheduler` (Stage 0 P-core, L0 Seqlock
;;;                        TLB, Closed-Set, 120Hz FrameQuantumBank, VCV/NSR)
;;;   - Ceilings VII-XIV:  `FrontierGovernanceCoord` attached to live server
;;;                        `LineagePoolDrafter.` (Graph-Diff, Ceiling XIV rewind,
;;;                        Ceiling X Unsat-Core auto-quarantine, Byzantine CRDT)
;;;   - Ceilings XVI-XVIII: `+single-node-lowmem-energy-engine` (Asymmetric
;;;                        Host/Vector/Matrix energy-optimal routing, TDP cap)
;;;   - Ceilings XIX-XXI:  `LongHorizonCoordinator` (sub-horizon drift collapse,
;;;                        Ascent Defect M6 fence, Pareto Defect M7 firewall)
;;;   - Ceilings XXII-XXIV: `+long-horizon-resumable-branch-governor` (A/B crash-
;;;                        resumable milestone ring, Defect M8 branch firewall,
;;;                        Defect M9 surgical dirty-cone world-drift fence)

(import :std/sync/atomic
        :tao3k/kontinuum/server/scheduler-plane/epistemic-frame-scheduler
        :tao3k/kontinuum/server/epistemic-plane/frontier-governance
        :tao3k/kontinuum/server/kv-tiering-plane/lineage-pool
        :tao3k/kontinuum/runtime/evolution/long-horizon-coordinator
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor)

(export
  (struct-out post-bandwidth-live-bridge)
  post-bandwidth-live-bridge-create
  default-post-bandwidth-live-bridge
  reset-default-post-bandwidth-live-bridge!
  fact-id->cone-mask
  post-bandwidth-scheduler-tick!
  post-bandwidth-on-fact-mutation!
  post-bandwidth-reverify-cone!
  post-bandwidth-dispatch-request!
  post-bandwidth-live-metrics-payload)

(def +pb-cone-bits+ 52) ;; stay strictly inside 56-bit world-drift mask

(defstruct post-bandwidth-live-bridge
  ((mu                  : :t)
   (frame-sched         : epistemic-frame-scheduler)
   (frontier            : frontier-governance-coord)
   (long-horizon        : :t)
   (resume-ring         : :t)
   (branch-gov          : :t)
   (world-drift         : :t)
   (scheduler-ticks     : :t)
   (fact-mutations-seen : :t)
   (dirty-blocks-seen   : :t)
   (last-island-code    : :t)
   (thermal-cap-mw      : :fixnum))
  final: #t)

;; Deterministic 1-bit surgical cone mask in [0, 51] derived from fact ID string.
(def (fact-id->cone-mask (fact-id : :string)) => :fixnum
  (let ((n (string-length fact-id)))
    (let lp ((i 0) (h 2166136261))
      (if (fx>= i n)
        (fxarithmetic-shift-left 1 (fxremainder (fxand h #x7FFFFFFF) +pb-cone-bits+))
        (lp (fx+ i 1)
            (fxand (fx* (fxxor h (char->integer (string-ref fact-id i))) 16777619)
                   #x3FFFFFFF))))))

;; Map island code to stable telemetry string.
(def (%island-code->name (code : :fixnum)) => :string
  (cond ((fx= code 0) "host_cpu")
        ((fx= code 2) "matrix_cube")
        (else "vector_simd")))

(def (post-bandwidth-live-bridge-create
       (tlb-cap : :fixnum := 64)
       (thermal-cap-mw : :fixnum := +SILICON-TDP-CAP-MW+)
       (lpool #f))
  (let* ((lp (or lpool (ensure-lineage-pool!)))
         (fs (epistemic-frame-scheduler-create tlb-cap))
         (fg (frontier-governance-create 64 512 #b0111 #b1111 lp))
         (lh (make-long-horizon-coordinator))
         (rr (resume-ring-create +HLHR-DEFAULT-MAX-SLOTS+ +HLHR-DEFAULT-SLOT-BYTES+))
         (bg (branch-gov-create +SLBI-DEFAULT-MAX-BRANCHES+))
         ;; Initialize all 52 fact-cone bits sealed cleanly at world-epoch 1.
         (wd (world-drift-create (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1))))
    (make-post-bandwidth-live-bridge
      (make-mutex 'post-bandwidth-live-bridge)
      fs fg lh rr bg wd
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      thermal-cap-mw)))

(def %default-pb-bridge-mu (make-mutex 'default-pb-bridge))
(def %default-pb-bridge #f)

(def (default-post-bandwidth-live-bridge)
  (let ((cur %default-pb-bridge))
    (if (post-bandwidth-live-bridge? cur)
      cur
      (begin
        (mutex-lock! %default-pb-bridge-mu)
        (let ((b (or %default-pb-bridge
                     (let ((nb (post-bandwidth-live-bridge-create)))
                       (set! %default-pb-bridge nb)
                       nb))))
          (mutex-unlock! %default-pb-bridge-mu)
          b)))))

(def (reset-default-post-bandwidth-live-bridge!)
  (mutex-lock! %default-pb-bridge-mu)
  (let ((nb (post-bandwidth-live-bridge-create)))
    (set! %default-pb-bridge nb)
    (mutex-unlock! %default-pb-bridge-mu)
    nb))

;; Live per-wave hook invoked by `Server.scheduler-plane/scheduler-core.ss`:
;;   1. Begins fresh 120Hz VSync FrameQuantumBank tick (`<= 4000 us` GPU, `>= 4333 us` UI headroom).
;;   2. Routes workload across Host CPU / Vector SIMD / Matrix Cube under TDP cap (Ceiling XVII).
;;   3. Advances Long-Horizon Coordinator step + seals milestone on k-max boundary (Ceilings XIX-XXI)
;;      and appends durable checkpoint to Ceiling XXII A/B Resume Ring.
(def (post-bandwidth-scheduler-tick! (br : post-bandwidth-live-bridge)
                                     (step-gpu-ms : :flonum)
                                     (active-reqs : :fixnum)
                                     (pending-reqs : :fixnum)) => :void
  (let* ((tick-n (fx+ (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-scheduler-ticks br) 1
                                               (memory-order relaxed))
                      1))
         (gpu-us (if (> step-gpu-ms 0.0)
                   (inexact->exact (round (* step-gpu-ms 1000.0)))
                   0))
         (k-ops  (fxmax 1 (fx+ (fx* (fxmax 1 active-reqs) 16)
                               (fxquotient gpu-us 32))))
         (island (asymmetric-island-route
                   k-ops (post-bandwidth-live-bridge-thermal-cap-mw br)
                   10 4 5 2 6000
                   45 2 18 1 18000
                   120 1 40 1 28000))
         (mu     (post-bandwidth-live-bridge-mu br)))
    (atomic-fxbox-set! (post-bandwidth-live-bridge-last-island-code br) island (memory-order release))
    (epistemic-scheduler-begin-vsync-frame!
      (post-bandwidth-live-bridge-frame-sched br)
      (if (fx> (fx+ active-reqs pending-reqs) 0) 1 0)
      (if (fx> gpu-us 3000) 1 0))
    (mutex-lock! mu)
    (let* ((lh (post-bandwidth-live-bridge-long-horizon br))
           (rr (post-bandwidth-live-bridge-resume-ring br))
           (ep (lh-coord-epoch lh))
           (drift (fxmin 10 (fxmax 1 (fxquotient gpu-us 500))))
           (bit   (fxarithmetic-shift-left 1 (fxremainder tick-n 16)))
           (ok?   (lh-coord-step! lh drift bit ep #t)))
      (unless ok?
        (lh-coord-seal-milestone! lh #t 1024)
        (resume-ring-append-commit! rr bit)))
    (mutex-unlock! mu)
    (void)))

;; Live bi-temporal fact mutation hook invoked by `Server.http-plane/metrics-routes.ss`:
;;   1. Computes exact 1-bit surgical cone mask (`clean-cone-wasted == 0`).
;;   2. Surgically invalidates ONLY matching entries in L0 Seqlock TLB.
;;   3. Triggers Ceiling XXIV `world-drift-external-shift!` (Defect M9 fence).
;;   4. When `valid?` is `#f` (retraction), logs verified Unsat-Core refutation in
;;      `FrontierGovernanceCoord`, automatically quarantining the dead cone in the
;;      live `LineagePoolDrafter.`.
(def (post-bandwidth-on-fact-mutation! (br : post-bandwidth-live-bridge)
                                       (fact-id : :string)
                                       (valid? : :boolean)
                                       (lineage-key : :fixnum := 0))
  (let* ((mask (fact-id->cone-mask fact-id))
         (fs   (post-bandwidth-live-bridge-frame-sched br))
         (fg   (post-bandwidth-live-bridge-frontier br))
         (wd   (post-bandwidth-live-bridge-world-drift br))
         (mu   (post-bandwidth-live-bridge-mu br)))
    (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-fact-mutations-seen br) 1
                             (memory-order relaxed))
    (let ((tlb-inv (epistemic-scheduler-invalidate-cone! fs mask)))
      (mutex-lock! mu)
      (world-drift-external-shift! wd mask)
      (let ((new-ep (world-drift-epoch wd)))
        (mutex-unlock! mu)
        (when (not valid?)
          (frontier-refute-and-quarantine!
            fg (if (fx> lineage-key 0) lineage-key mask) #t #t #t #t))
        (values mask tlb-inv new-ep)))))

;; Surgical re-verification after external fact mutation: clears ONLY the
;; re-verified cone mask back into `sealed-mask`, restoring Defect M9 commit eligibility.
(def (post-bandwidth-reverify-cone! (br : post-bandwidth-live-bridge)
                                    (cone-mask : :fixnum)
                                    (verified? : :boolean)) => :boolean
  (let ((mu (post-bandwidth-live-bridge-mu br))
        (wd (post-bandwidth-live-bridge-world-drift br)))
    (mutex-lock! mu)
    (let ((ok? (world-drift-surgical-reverify! wd cone-mask verified?)))
      (mutex-unlock! mu)
      ok?)))

;; Unified live Post-Bandwidth request dispatch with Ceiling XXIV Defect M9 guard:
;; blocks stale commits touching a dirty mutated fact cone BEFORE wasting GPU or
;; committing stale state, then delegates clean requests to 4-stage `EpistemicFrameScheduler`.
(def (post-bandwidth-dispatch-request! (br : post-bandwidth-live-bridge)
                                       (req : epistemic-request-desc)
                                       (seal-world-epoch : :fixnum := 0))
  (let* ((mu       (post-bandwidth-live-bridge-mu br))
         (wd       (post-bandwidth-live-bridge-world-drift br))
         (req-mask (epistemic-request-desc-inv-mask req))
         (clean?
           (if (fx= req-mask 0)
             #t
             (begin
               (mutex-lock! mu)
               (let* ((eff-ep (if (fx> seal-world-epoch 0) seal-world-epoch (world-drift-epoch wd)))
                      (ok?    (world-drift-attempt-commit! wd eff-ep req-mask)))
                 (mutex-unlock! mu)
                 ok?)))))
    (if (not clean?)
      (begin
        (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1
                                 (memory-order relaxed))
        (make-epistemic-dispatch-verdict 'dirty-cone-reverify-required 0 #t -1 8333 #t))
      (epistemic-scheduler-admit-request! (post-bandwidth-live-bridge-frame-sched br) req))))

;; JSON-ready `/metrics` payload exported under `"post_bandwidth_convergence"`.
(def (post-bandwidth-live-metrics-payload (br : post-bandwidth-live-bridge))
  (let* ((ftel (epistemic-scheduler-telemetry (post-bandwidth-live-bridge-frame-sched br)))
         (gtel (frontier-governance-telemetry (post-bandwidth-live-bridge-frontier br)))
         (al   (lambda (a k d) (let ((p (assq k a))) (if p (cdr p) d))))
         (mu   (post-bandwidth-live-bridge-mu br))
         (lh   (post-bandwidth-live-bridge-long-horizon br))
         (rr   (post-bandwidth-live-bridge-resume-ring br))
         (bg   (post-bandwidth-live-bridge-branch-gov br))
         (wd   (post-bandwidth-live-bridge-world-drift br)))
    (mutex-lock! mu)
    (let ((lh-ep   (lh-coord-epoch lh))
          (lh-st   (lh-coord-total-steps lh))
          (lh-dr   (lh-coord-peak-drift lh))
          (lh-by   (lh-coord-peak-bytes lh))
          (lh-m6   (lh-coord-m6-blocked lh))
          (lh-m7   (lh-coord-m7-rejected lh))
          (rr-dur  (resume-ring-durable-milestones rr))
          (rr-by   (resume-ring-active-bytes rr))
          (bg-act  (branch-gov-active-branches bg))
          (bg-lk   (branch-gov-cross-branch-leaks bg))
          (wd-ep   (world-drift-epoch wd))
          (wd-dty  (world-drift-dirty-mask wd))
          (wd-stl  (world-drift-stale-commits wd))
          (wd-blk  (world-drift-blocked-stale wd))
          (wd-wst  (world-drift-clean-cone-wasted wd)))
      (mutex-unlock! mu)
      (hash
        ("paradigm" "post_bandwidth_epistemic_convergence")
        ("scheduler_ticks" (atomic-fxbox-ref (post-bandwidth-live-bridge-scheduler-ticks br) (memory-order acquire)))
        ("fact_mutations_seen" (atomic-fxbox-ref (post-bandwidth-live-bridge-fact-mutations-seen br) (memory-order acquire)))
        ("dirty_cone_blocks" (atomic-fxbox-ref (post-bandwidth-live-bridge-dirty-blocks-seen br) (memory-order acquire)))
        ("active_silicon_island" (%island-code->name (atomic-fxbox-ref (post-bandwidth-live-bridge-last-island-code br) (memory-order acquire))))
        ("thermal_cap_mw" (post-bandwidth-live-bridge-thermal-cap-mw br))
        ("nsr" (al ftel 'nsr 0.0))
        ("vcv_bits_per_sec" (al ftel 'vcv-bits-per-sec 0.0))
        ("ui_headroom_us" (al ftel 'ui-headroom-us 8333))
        ("dram_bytes_avoided" (al ftel 'dram-bytes-avoided 0))
        ("total_requests" (al ftel 'total-requests 0))
        ("pcore_bypass" (al ftel 'silent-pcore-hits 0))
        ("tlb_hits" (al ftel 'tlb-hits 0))
        ("closed_set_hits" (al ftel 'closed-set-hits 0))
        ("l3_gpu_fallbacks" (al ftel 'l3-gpu-fallbacks 0))
        ("slc_within_ceiling" (al ftel 'slc-within-ceiling #t))
        ("waves_committed" (al gtel 'waves-committed 0))
        ("cones_rewound" (al gtel 'cones-rewound 0))
        ("motifs_refuted" (al gtel 'motifs-refuted 0))
        ("unsat_core_size" (al gtel 'unsat-core-size 0))
        ("long_horizon_epoch" lh-ep)
        ("long_horizon_steps" lh-st)
        ("long_horizon_peak_drift" lh-dr)
        ("long_horizon_peak_bytes" lh-by)
        ("defect_m6_blocked" lh-m6)
        ("defect_m7_rejected" lh-m7)
        ("resumable_milestones" rr-dur)
        ("resumable_active_bytes" rr-by)
        ("spec_branches_active" bg-act)
        ("defect_m8_cross_branch_leaks" bg-lk)
        ("world_drift_epoch" wd-ep)
        ("world_drift_dirty_mask" wd-dty)
        ("defect_m9_stale_commits" wd-stl)
        ("defect_m9_blocked_stale" wd-blk)
        ("defect_m9_clean_cone_wasted" wd-wst)))))
