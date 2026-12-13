;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Machine Low-Memory Floor & Dual-Track Residency Planner
;;; (`runtime/residency-guard/dual-track-residency-plan.ss`, `REQ-DELC-26`):
;;;   - Pure Plane-2 `:clan/poo/object` + CLOS-MOP planner (ZERO C/FFI, ZERO
;;;     `server/` imports, ZERO hardcoded model names).
;;;   - Selects `SingleMachineFiveGigFloorPolicy.` vs `SingleMachineCoResidencyFloorPolicy.`
;;;     from live OS physical RAM, OS safety reserve (`>= 31%`), and operator
;;;     memory budget.
;;;   - Computes conservative streaming `floor-model-spec` tuples (`weight-spine`,
;;;     `layer-slice`, `scratch`) from real mmap/file sizes, rolling cold-layer
;;;     ratios, and arena/SSM pool reservations so dual-track co-residency NEVER
;;;     exceeds the single-machine memory floor or host OS reserve.

(import :clan/poo/object
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
        "objects.ss"
        :tao3k/kontinuum/runtime/substrate-bridge/memory-floor-governor
        "adaptive-circuit-breaker.ss")

(export DualTrackResidencyPlanner.
        AdaptiveFiveGigFloorPolicy.
        AdaptiveCoResidencyFloorPolicy.
        select-single-machine-floor-policy
        derive-streaming-model-floor-spec
        derive-aux-decision-floor-spec
        make-host-probed-memory-floor-governor
        dual-track-co-residency-feasible?)

;; RT-125: Concave hardware-adaptive single-machine floor policies (`5.95 GiB` on 32 GiB,
;; `~12.8 GiB` on 64 GiB) eliminating linear 31% desktop headroom false rejections while
;; strictly enforcing OS safety reserve (`adaptive-os-reserve-mib`).
(.def (AdaptiveFiveGigFloorPolicy. @ AdaptiveHardwareResidencyPolicy.)
  policy-id: "adaptive-single-machine-five-gib-streaming-floor"
  memory-floor-mib: 5120
  min-working-scratch-mib: 256
  default-aux-cap-mib: 2800
  max-pin-ratio-pct: 75)

(.def (AdaptiveCoResidencyFloorPolicy. @ AdaptiveHardwareResidencyPolicy.)
  policy-id: "adaptive-single-machine-dual-role-co-residency-floor"
  memory-floor-mib: 16384
  min-working-scratch-mib: 512
  default-aux-cap-mib: 3200
  max-pin-ratio-pct: 75)

(.def (DualTrackResidencyPlanner. @ [])
  feature-name: 'single-machine-dual-track-residency-planner
  implementation-name: 'host-probed-low-memory-floor-and-dual-track-spec-planner
  zero-ffi?: #t
  five-gib-threshold-mib: 6144
  default-streaming-spine-pct: 55
  default-aux-spine-pct: 75
  min-aux-scratch-mib: 128)

(.defgeneric select-single-machine-floor-policy (planner host-total-mib requested-budget-mib))

(defmethod/tracked (select-single-machine-floor-policy
                     (planner (prototype DualTrackResidencyPlanner.))
                     host-total-mib
                     requested-budget-mib)
  (let* ((thr      (.@ planner five-gib-threshold-mib))
         (req-mib  (if (and (fixnum? requested-budget-mib) (fx> requested-budget-mib 0))
                     requested-budget-mib
                     0))
         (five-pol AdaptiveFiveGigFloorPolicy.)
         (co-pol   AdaptiveCoResidencyFloorPolicy.)
         ;; RT-125: Compute each candidate policy's OWN concave OS reserve & host-cap!
         (os-rsv-5  (.call five-pol .compute-os-reserve-mib five-pol host-total-mib))
         (cap-5     (fxmax 0 (fx- host-total-mib os-rsv-5)))
         (os-rsv-co (.call co-pol .compute-os-reserve-mib co-pol host-total-mib))
         (cap-co    (fxmax 0 (fx- host-total-mib os-rsv-co))))
    (cond
      ((and (fx> req-mib 0) (fx<= req-mib thr))
       (values five-pol (fxmin cap-5 req-mib)))
      ((and (fx> req-mib thr) (fx>= cap-co thr))
       (values co-pol (fxmin cap-co req-mib)))
      ((fx>= cap-co (.@ co-pol memory-floor-mib))
       (values co-pol (fxmin cap-co (.@ co-pol memory-floor-mib))))
      (else
       (values five-pol (fxmin cap-5 (.@ five-pol memory-floor-mib)))))))

;; Derive conservative streaming UMA `floor-model-spec` for a primary generative model.
;; When `rolling-cold-layers > 0` out of `n-layers`, the rolling tail maps to evictable
;; `layer-slice-mib` while the hot/looped spine stays pinned in `weight-spine-mib`.
(def (derive-streaming-model-floor-spec (model-id : :symbol)
                                        (disk-or-mmap-mib : :fixnum)
                                        (arena-and-ssm-mib : :fixnum)
                                        (n-layers : :fixnum := 0)
                                        (rolling-cold-layers : :fixnum := 0)
                                        (effective-floor-mib : :fixnum := 5120))
  => floor-model-spec
  (let* ((full-mib   (fxmax 64 disk-or-mmap-mib))
         (min-scr    (fxmin 128 (fxmax 32 (fxquotient (fxmax 64 effective-floor-mib) 64))))
         (scratch    (fxmax min-scr arena-and-ssm-mib))
         (has-cold?  (and (fx> n-layers 0) (fx> rolling-cold-layers 0) (fx< rolling-cold-layers n-layers)))
         (cold-pct   (if has-cold?
                       (fxmax 10 (fxmin 70 (quotient (* rolling-cold-layers 100) n-layers)))
                       (if (fx> full-mib effective-floor-mib) 45 20)))
         ;; When checkpoint exceeds the streaming floor, model operates in layer-streaming window
         ;; capped to `(effective-floor - scratch)` so admission reflects real streaming footprint.
         (stream-wt  (if (and has-cold? (fx> full-mib effective-floor-mib))
                       (fxmax 256 (fx- effective-floor-mib scratch))
                       full-mib))
         (slice-mib  (quotient (* stream-wt cold-pct) 100))
         (spine-mib  (fxmax 64 (fx- stream-wt slice-mib))))
    (make-floor-model-spec model-id 'primary spine-mib slice-mib scratch full-mib)))

;; Derive conservative `floor-model-spec` for an auxiliary decision-head track from
;; its on-disk GGUF size + GDN/prefix-cache scratch footprint.
(def (derive-aux-decision-floor-spec (model-id : :symbol)
                                     (gguf-bytes : :integer)
                                     (gdn-slots : :fixnum := 12)
                                     (max-seq : :fixnum := 4096))
  => floor-model-spec
  (let* ((full-mib  (fxmax 64 (quotient (+ (max 0 gguf-bytes) (* 1024 1024) -1) (* 1024 1024))))
         (spine-pct (.@ DualTrackResidencyPlanner. default-aux-spine-pct))
         (spine-mib (fxmax 64 (quotient (* full-mib spine-pct) 100)))
         (slice-mib (fxmax 0 (fx- full-mib spine-mib)))
         (gdn-mib   (fxmax 32 (fx+ (fx* (fxmax 4 gdn-slots) 12)
                                   (quotient (fxmax 512 max-seq) 64))))
         (min-scr   (fxmin (.@ DualTrackResidencyPlanner. min-aux-scratch-mib)
                           (fxmax 32 (fxquotient full-mib 8))))
         (scratch   (fxmax min-scr gdn-mib)))
    (make-floor-model-spec model-id 'aux-decision spine-mib slice-mib scratch full-mib)))

;; Construct a single-authority `MemoryFloorGovernor` directly from live OS host RAM telemetry.
;; Fails closed if live OS telemetry reports invalid/0 total RAM.
(def (make-host-probed-memory-floor-governor (requested-budget-mib : :fixnum := 0)
                                             (planner DualTrackResidencyPlanner.))
  (let-values (((host-tot host-avail host-pres) (host-os-memory-headroom-snapshot)))
    (if (fx<= host-tot 0)
      (values #f 'host-ram-probe-failed 0 0 'critical)
      (let-values (((policy eff-floor) (select-single-machine-floor-policy planner host-tot requested-budget-mib)))
        (let* ((os-rsv   (.call policy .compute-os-reserve-mib policy host-tot))
               (host-cap (fx- host-tot os-rsv))
               (min-scr  (.@ policy min-working-scratch-mib)))
          (if (or (fx<= host-cap min-scr) (fx<= eff-floor min-scr))
            (values #f 'insufficient-single-machine-headroom host-tot host-avail host-pres)
            (let ((gov (make-memory-floor-governor
                         host-tot policy
                         memory-floor-mib: eff-floor
                         live-avail-mib: host-avail)))
              (floor-governor-update-live-telemetry! gov host-avail host-pres)
              (values gov 'ok host-tot host-avail host-pres))))))))

;; Pure dry-run feasibility check for dual-track co-residency on the current single machine.
;; RT-125: Strictly rejects negative spec fields (eliminating negative-slice cancellation)
;; and accounts for active `delc_kv_mib` floor allocations!
(def (%spec-nonneg? (s : floor-model-spec)) => :boolean
  (using (sp s :- floor-model-spec)
    (and (fx>= sp.weight-spine-mib 0)
         (fx>= sp.layer-slice-mib 0)
         (fx>= sp.scratch-mib 0))))

(def (dual-track-co-residency-feasible? (gov : memory-floor-gov)
                                        (pri-spec : floor-model-spec)
                                        (aux-spec : floor-model-spec)) => :boolean
  (if (or (floor-governor-closed? gov)
          (not (%spec-nonneg? pri-spec))
          (not (%spec-nonneg? aux-spec)))
    #f
    (using ((p pri-spec :- floor-model-spec)
            (a aux-spec :- floor-model-spec))
      (let* ((snap    (floor-governor-snapshot gov))
             (eff-fl  (hash-get snap "effective_floor_mib"))
             (max-pin (hash-get snap "max_pinned_mib"))
             (os-rsv  (hash-get snap "os_reserve_mib"))
             (lav     (hash-get snap "live_avail_mib"))
             (pres    (hash-get snap "pressure_level"))
             (kv-used (let ((v (hash-ref snap "delc_kv_mib" 0)))
                        (if (and (fixnum? v) (fx> v 0)) v 0)))
             (aux-cap (memory-floor-gov-aux-cap-mib gov))
             (pri-tot (fx+ p.weight-spine-mib (fx+ p.layer-slice-mib p.scratch-mib)))
             (aux-tot (fx+ a.weight-spine-mib (fx+ a.layer-slice-mib a.scratch-mib)))
             (sum-tot (fx+ kv-used (fx+ pri-tot aux-tot)))
             (sum-pin (fx+ p.weight-spine-mib a.weight-spine-mib)))
        (and (eq? pres 'nominal)
             (fx<= aux-tot aux-cap)
             (fx<= sum-tot eff-fl)
             (fx<= sum-pin max-pin)
             (live-available-ram-admit? sum-tot lav os-rsv pres))))))
