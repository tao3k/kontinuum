;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3, Red-Negative, ABBA Dispatch Guard, and Vyzo 26.02 Parity PBT
;;; (`t/yanxu/Runtime/memory-floor-reclaim-uma-elastic-hybrid-router-and-vyzo-pbt-test.ss`):
;;;   - Gate-A: Memory-Floor two-phase Stage-3 full-slice conservation,
;;;             ABBA-free re-entrant `evict-slices-fn` callback, zero spurious
;;;             Stage-4 aux eviction, and dual-channel `floor-governor-admit-spec-guarded`
;;;             ABBA dispatch speedup + live `defmethod/tracked` `:around` invalidation.
;;;   - Gate-B: Host-UMA cross-process remaining-cap elastic admission under
;;;             co-resident peer reservation + 6-generic revision-guarded ABBA
;;;             speedup + live `.defmethod :around` invalidation + slot observation.
;;;   - Gate-C: HybridComputeOffloadRouter out-of-range slot fail-closed
;;;             admissibility, Plane-1 budget-saturated fallback, and live
;;;             Metal 3 buffer write/readback residency check.
;;;   - Gate-D: Vyzo 26.02 4-split module parity (`host-uma-process-lease`,
;;;             `counterfactual-causal-refutation`, `failover-migration`,
;;;             `prefix-directory`).

(import :std/test
        (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/mop .defmethod prototype qualifier)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 make-host-memory-telemetry)
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/std/lease/host-uma-weight-profile
        :tao3k/kontinuum/std/lease/host-uma-process-lease
        :tao3k/kontinuum/std/lease/hybrid-compute-offload-router
        :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/reasoning/evolution/failover-migration
        :tao3k/kontinuum/reasoning/evolution/prefix-directory
        :tao3k/kontinuum/std/algorithms/counterfactual-causal-refutation)

(export memory-floor-reclaim-uma-elastic-hybrid-router-and-vyzo-pbt-test)

(def (%measure-us iters thunk)
  (let ((t0 (##current-time-point)))
    (let lp ((i 0))
      (when (fx< i iters)
        (thunk)
        (lp (fx+ i 1))))
    (* (- (##current-time-point) t0) 1e6)))

(def (%abba-speedup iters unguarded-thunk guarded-thunk)
  (let* ((_w1 (unguarded-thunk))
         (_w2 (guarded-thunk))
         (a1  (%measure-us iters unguarded-thunk))
         (b1  (%measure-us iters guarded-thunk))
         (b2  (%measure-us iters guarded-thunk))
         (a2  (%measure-us iters unguarded-thunk))
         (ua  (/ (+ a1 a2) 2.0))
         (ga  (/ (+ b1 b2) 2.0)))
    (values ua ga (/ ua (max 0.001 ga)))))

(def memory-floor-reclaim-uma-elastic-hybrid-router-and-vyzo-pbt-test
  (test-suite "memory-floor-reclaim-uma-elastic-hybrid-router-and-vyzo-pbt"

    ;; ------------------------------------------------------------------------
    ;; Gate-A: Memory-Floor Two-Phase Stage-3 Conservation, ABBA-Free Re-Entrant
    ;;         Actuator, Zero Spurious Stage-4 Eviction & Dual-Channel Guard
    ;; ------------------------------------------------------------------------
    (test-case "Gate-A: Memory-Floor Stage-3 conservation, ABBA-free re-entry, and dual-channel guard"
      (let* ((gov (make-memory-floor-governor
                    32768 SingleMachineCoResidencyFloorPolicy.
                    memory-floor-mib: 8192
                    live-avail-mib: 24576))
             (prim-spec (make-floor-model-spec 'primary-main 'primary 1024 1024 256 16384))
             (aux-spec  (make-floor-model-spec 'aux-helper 'aux-decision 512 0 128 2048))
             (v-prim    (floor-governor-admit-model! gov prim-spec))
             (v-aux     (floor-governor-admit-model! gov aux-spec))
             (reentrant-state #f)
             (reentrant-snap-conserved? #f)
             (aux-hibernated? #f))
        (check (floor-admission-verdict-admitted? v-prim) => #t)
        (check (floor-admission-verdict-admitted? v-aux) => #t)
        (check (floor-governor-register-model-actuator!
                 gov 'primary-main
                 evict-slices-fn:
                 (lambda (req-mib)
                   ;; Re-enter `floor-governor` lock from inside physical actuator:
                   ;; would immediately deadlock if Stage 3 held `fg.mu`!
                   (set! reentrant-state (floor-governor-model-state gov 'primary-main))
                   (set! reentrant-snap-conserved? (hash-get (floor-governor-snapshot gov) "conserved"))
                   req-mib))
               => #t)
        (check (floor-governor-register-model-actuator!
                 gov 'aux-helper
                 hibernate-fn: (lambda () (set! aux-hibernated? #t) #t))
               => #t)
        (let ((avail-before (hash-get (floor-governor-snapshot gov) "live_avail_mib")))
          ;; Request full 1024 MiB cold-layer-slice eviction with `allow-aux-hibernate? = #t`:
          ;; Pre-fix read-after-zero reported 0 MiB and spuriously evicted `aux-helper`!
          (let-values (((reclaimed trace)
                        (floor-governor-run-reclaim-ladder! gov 1024 #t)))
            (let ((snap (floor-governor-snapshot gov)))
              (check reclaimed => 1024)
              (check reentrant-state => 'evicting-slices)
              (check reentrant-snap-conserved? => #t)
              (check aux-hibernated? => #f)
              (check (floor-governor-model-state gov 'aux-helper) => 'active)
              (check (floor-governor-model-state gov 'primary-main) => 'active)
              (check (hash-get snap "reclaim_layer_slice_evicted_mib") => 1024)
              (check (hash-get snap "reclaim_aux_hibernated_mib") => 0)
              (check (hash-get snap "live_avail_mib") => (fx+ avail-before 1024))
              (check (hash-get snap "conserved") => #t)
              (check (equal? trace '((cold-layer-slice-evict primary-main 1024))) => #t))))
        ;; ABBA speedup of dual-channel `floor-governor-admit-spec-guarded` on deterministic duplicate reject
        (let ((dup-spec (make-floor-model-spec 'primary-main 'primary 1024 0 256 16384)))
          (let-values (((ua ga ratio)
                        (%abba-speedup
                          300
                          (lambda () (floor-governor-admit-spec UnifiedMemoryFloorGovernorEngine. gov dup-spec))
                          (lambda () (floor-governor-admit-spec-guarded UnifiedMemoryFloorGovernorEngine. gov dup-spec)))))
            (displayln "GATE-A floor-governor-admit-spec ABBA: unguarded=" ua
                       "us guarded=" ga "us ratio=" ratio "x")
            (check (> ratio 1.0) => #t)))
        ;; Live `defmethod/tracked` `:around` invalidation test on `floor-governor-admit-spec`
        (let ((around-hits 0))
          (defmethod/tracked (floor-governor-admit-spec
                               (_eng (prototype UnifiedMemoryFloorGovernorEngine.))
                               gov spec)
            (qualifier around)
            (set! around-hits (fx+ around-hits 1))
            (call-next-method))
          (let ((v-ov (floor-governor-admit-spec-guarded
                        UnifiedMemoryFloorGovernorEngine. gov
                        (make-floor-model-spec 'primary-main 'primary 1024 0 256 16384))))
            (check (floor-admission-verdict-admitted? v-ov) => #f)
            (check around-hits => 1)))
        (floor-governor-close! gov)))

    ;; ------------------------------------------------------------------------
    ;; Gate-B: Host-UMA Remaining-Cap Elastic Admission & 6-Generic DispatchGuard
    ;; ------------------------------------------------------------------------
    (test-case "Gate-B: Host-UMA co-resident remaining-cap elastic admission and 6-generic DispatchGuard"
      (let* ((tel (make-host-memory-telemetry
                    32768 18000 20500 4096 1024 8192 2048 0 0
                    0 62 20000 0 0 0 0 12 8 4 #t))
             (wp  (host-uma-compute-weight-profile-guarded
                    HostUmaWeightResidencyEstimator.
                    18500 500 #t #t 128 8 "qwen3moe"))
             (peer (make-host-uma-process-reservation
                     "uma-peer-aux" 99999 'aux 3500 500 4000 "aux-peer" 1000)))
        (check (host-uma-weight-profile-verified-sparse-moe? wp) => #t)
        (check (host-uma-weight-profile-committed-pool-mib wp) => 19000)
        ;; With co-resident peer holding 4000 MiB out of 20000 MiB cap (`rem-cap = 16000`):
        ;; Pre-fix passed total 20000 -> picked `inram-full` (19000) -> 4000+19000=23000>20000 -> STALLED!
        ;; Fixed passes `rem-cap = 16000` -> picks `elastic-warm` -> ADMITS IMMEDIATELY!
        (let-values (((verdict regime eff-ws)
                      (host-uma-classify-admission-with-elastic-profile
                        HostUmaCrossProcessGuard. tel (list peer) 'primary wp #t 5.0 #t)))
          (check (host-uma-admission-verdict-action verdict) => 'admit-now)
          (check regime => 'elastic-warm)
          (check (fx<= (fx+ 4000 eff-ws) 20000) => #t)
          (check (host-uma-admission-verdict-projected-used-mib verdict) => (fx+ 4000 eff-ws)))
        ;; Slot-dependency observation stays live across all slots
        (check (>= (length (host-uma-cross-process-slot-dependencies)) 6) => #t)
        (check (>= (length (host-uma-weight-profile-slot-dependencies)) 4) => #t)
        ;; ABBA dispatch speedup on `HostUmaCrossProcessGuard.` + `HostUmaWeightResidencyEstimator.`
        (let-values (((ua ga ratio)
                      (%abba-speedup
                        500
                        (lambda ()
                          (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel)
                          (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 18500 500 #t #t 128 8 "qwen3moe"))
                        (lambda ()
                          (host-uma-effective-cap-mib-guarded HostUmaCrossProcessGuard. tel)
                          (host-uma-compute-weight-profile-guarded HostUmaWeightResidencyEstimator. 18500 500 #t #t 128 8 "qwen3moe")))))
          (displayln "GATE-B HostUma 6-generic ABBA: unguarded=" ua
                     "us guarded=" ga "us ratio=" ratio "x")
          (check (> ratio 5.0) => #t))
        ;; Live `.defmethod :around` invalidation on both modules
        (let ((uma-ov 0) (est-ov 0))
          (.defmethod (host-uma-windowserver-reserve-mib
                        (p (prototype HostUmaCrossProcessGuard.))
                        total-ram-mib unified?)
            (qualifier around)
            (set! uma-ov (fx+ uma-ov 1))
            (call-next-method))
          (.defmethod (host-uma-verified-sparse-moe?
                        (est (prototype HostUmaWeightResidencyEstimator.))
                        mmap? sliced? ec eu)
            (qualifier around)
            (set! est-ov (fx+ est-ov 1))
            (call-next-method))
          (check (> (host-uma-effective-cap-mib-guarded HostUmaCrossProcessGuard. tel) 0) => #t)
          (check (host-uma-weight-profile-verified-sparse-moe?
                   (host-uma-compute-weight-profile-guarded
                     HostUmaWeightResidencyEstimator. 18500 500 #t #t 128 8 "qwen3moe"))
                 => #t)
          (check uma-ov => 1)
          (check est-ov => 1))))

    ;; ------------------------------------------------------------------------
    ;; Gate-C: HybridComputeOffloadRouter Admissibility & Live Metal 3 Residency
    ;; ------------------------------------------------------------------------
    (test-case "Gate-C: HybridComputeOffloadRouter invalid-slot & budget-aware Plane-1 + live Metal 3"
      (let* ((rtr (make-hybrid-compute-offload-router 4 16 1000 800 1200)))
        ;; 1. Out-of-range slot must fail closed with ZERO telemetry mutations
        (let ((d-inv (hybrid-router-decide-expert rtr 99 0 1 resident-tier: 'cold-nvme)))
          (check (.@ d-inv route) => 'invalid-slot)
          (check (.@ d-inv reason) => 'invalid-layer-or-expert-slot)
          (let ((tel (hybrid-router-telemetry rtr)))
            (check (hash-get tel "cpu_routed_total") => 0)
            (check (hash-get tel "gpu_promoted_total") => 0)
            (check (hash-get tel "prefill_gpu_guards") => 0)))
        ;; 2. Plane-0 resident (1000B / 1200B budget); +800B Plane-1 exceeds 1200B budget!
        ;;    Must fall back to `'gpu-resident-plane0` instead of recommending doomed upgrade.
        (check (hybrid-router-register-bitplane-p0! rtr 0 3) => 'admitted-plane0)
        (let ((d-sat (hybrid-router-decide-expert rtr 0 3 1 router-weight-bps: 9000 pressure: 0)))
          (check (.@ d-sat route) => 'gpu-resident-plane0)
          (check (.@ d-sat reason) => 'plane1-budget-saturated-keep-plane0))
        ;; 3. With ample budget (2500B), high-importance Plane-0 cleanly recommends Plane-1 upgrade
        (let ((rtr-ok (make-hybrid-compute-offload-router 4 16 1000 800 2500)))
          (check (hybrid-router-register-bitplane-p0! rtr-ok 0 3) => 'admitted-plane0)
          (let ((d-up (hybrid-router-decide-expert rtr-ok 0 3 1 router-weight-bps: 9000 pressure: 0)))
            (check (.@ d-up route) => 'bitplane-upgrade-plane1)
            (check (hybrid-router-upgrade-bitplane-p1! rtr-ok 0 3) => 'upgraded-plane1)))
        ;; 4. Live Apple Silicon Metal 3 buffer write/readback smoke verification
        (dock-blind-gpu-device-capability!)
        (let* ((prog (gpu-prog-create #f 128))
               (bid  (gpu-prog-alloc-raw-buf! prog 256 0)))
          (unwind-protect
            (begin
              (check (fx>= bid 0) => #t)
              (let ((in-f32  (f32vector 1.25 2.5 3.75 4.0))
                    (out-f32 (make-f32vector 4 0.0)))
                (gpu-prog-write-f32! prog bid 0 in-f32 4)
                (gpu-prog-read-f32! prog bid 0 out-f32 4)
                (check (f32vector-ref out-f32 0) => 1.25)
                (check (f32vector-ref out-f32 3) => 4.0)))
            (gpu-prog-close! prog)))))

    ;; ------------------------------------------------------------------------
    ;; Gate-D: Vyzo 26.02 4-Split Parity Verification
    ;; ------------------------------------------------------------------------
    (test-case "Gate-D: Vyzo 26.02 4-split parity across failover, prefix-directory, cccr, and host-uma"
      (check (host-uma-pid-stat-zombie? " Z+ ") => #t)
      (check (host-uma-pid-stat-zombie? " S ") => #f)
      (check (host-uma-procfs-stat-zombie? "1234 (worker) Z 1 1 1") => #t)
      (check (prefix-directory-sealed?) => #t)
      (check (.@ EvolvableFailoverMigrationPolicy. evolvable_domain) => "failover-migration-policy")
      (check (.@ EvolvablePrefixDirectoryPolicy. evolvable_domain) => "prefix-directory-policy")
      (let* ((st (cccr-store-create 64 80 12000))
             (u8 (encode-cccr-refutation-u8 7 3 'refuted-pre-exec "00000000000000ff" 1 1 0 12000))
             (pk (decode-cccr-refutation-u8 u8)))
        (check (cccr-safe? st) => #t)
        (check (.@ pk motif-id) => 7)
        (check (.@ pk verdict) => "refuted-pre-exec")
        (check (.@ pk avoided-build-us) => 12000)))
  ))
