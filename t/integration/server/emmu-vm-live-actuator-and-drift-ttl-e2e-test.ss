;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 53 Production Integration Suite (`emmu-vm-live-actuator-and-drift-ttl-e2e-test.ss`):
;;;   1. Live C11 `kont_emmu_vm_set_budget`: real `mmap` + `MADV_DONTNEED` + `mincore()`
;;;      hot budget resize, CRIT collapse (`new_budget = 0`), pinned-backbone preservation,
;;;      and tri-domain QSBR GPU fence race guard (`gpu_fence <= retire_epoch` refuses evict).
;;;   2. Full 6/6 Production `build-live-server-cadence-orchestrator` wired directly to a
;;;      live C11 `kont_emmu_expert_vm_t*` handle: normal-pressure residency scaling ->
;;;      CRIT host pressure (`>= 2`) immediate physical C11 cold-slab reclamation &
;;;      pinned-backbone non-truncation -> recovery + live Prometheus exposition.
;;;   3. Bounded Drift-Epoch TTL Auto-Relock (`ContextualMarkovFederatedBounds.lean` Thm 14):
;;;      proves stale drifting Markov rows automatically expire and fail-closed re-lock
;;;      after `drift-ttl` unrelated transitions with zero hits or evictions, while fresh
;;;      misses cleanly re-arm the thaw window.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/os/pid
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call .mix)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/std/algorithms/residency-vm
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/workload-feedback-mutator
        :tao3k/kontinuum/runtime/residency/composable-residency-mesh
        :tao3k/kontinuum/runtime/residency/lane-actuators
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/server/speculative-plane/spec-batch
        :tao3k/kontinuum/server/scheduler-plane/cadence-evolution-bootstrap)

(export emmu-vm-live-actuator-and-drift-ttl-e2e-test)

(def (%substr? hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((= nlen 0) #t)
     ((< hlen nlen) #f)
     (else
      (let lp ((i 0))
        (cond
         ((> (+ i nlen) hlen) #f)
         ((string=? (substring hay i (+ i nlen)) needle) #t)
         (else (lp (+ i 1)))))))))

(def (%write-temp-shard! path total-bytes)
  (let ((buf (make-u8vector total-bytes 90)))
    (call-with-output-file path
      (lambda (p) (write-u8vector buf p)))))

(def (%make-live-test-state name arena-blocks kv-bytes)
  (let* ((m     (c-kont-model-create 2 64 2 1 128 32 4 3053))
         (arena (emmu-arena-create arena-blocks kv-bytes))
         (eng   (c-kont-engine-create "cpu" m arena 4 64))
         (bctx  (c-kont-batch-ctx-create m 4 64))
         (radix (radix-create arena 16))
         (st    (make-server-state
                  name m m '#() arena eng bctx bctx radix
                  8 256 arena-blocks kv-bytes 16 64
                  (make-hash-table) (make-hash-table)
                  (make-live-fact-store) (create-graph-kv-store) #f
                  (make-completion-fifo-gate 'p53-q) #f '()
                  (make-atomic-fxbox 0) (make-atomic-fxbox 1)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  "audit" "metal-native" #t 1
                  '() '() (make-atomic-fxbox 0) #f -1 #f
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st arena eng bctx radix m)))

(def (%destroy-live-test-state! arena eng bctx radix m)
  (radix-destroy! radix)
  (c-kont-batch-ctx-destroy bctx)
  (c-kont-engine-destroy eng)
  (emmu-arena-destroy! arena)
  (c-kont-model-destroy m))

(def (%make-strat nm lw)
  (.mix (.o name: nm
            lane-weights: lw
            cooldown-epochs: 2
            host-reserve-bytes: 4096
            predicted-host-avail-bytes: 65536)
        OverclockStrategyCandidate.))

(def (%read-vm-stats vm)
  (let ((v (make-u64vector 14 0)))
    (check (residency-vm-stats! vm v) => 1)
    v))

(def emmu-vm-live-actuator-and-drift-ttl-e2e-test
  (test-suite "Phase 53: Live C11 EMMU Expert-VM 6/6 Closed-Loop & Bounded Drift-Epoch TTL"

    (test-case "1. Live C11 kont_emmu_vm_set_budget hot resize, CRIT collapse, pinned safety & QSBR race guard"
      (let* ((ps         (max 4096 (host-os-page-bytes)))
             (slot-bytes (* 4 ps))
             (tmp-dir    (or (getenv "TMPDIR" #f) "/tmp"))
             (shard-path (path-expand (string-append "kont-p53-emmu-vm-" (number->string (getpid)) "-t1.bin")
                                      tmp-dir))
             (vm         #f))
        (unwind-protect
          (begin
            (%write-temp-shard! shard-path (* 6 slot-bytes))
            (set! vm (residency-vm-create 16 (* 4 slot-bytes) os-page-bytes: ps))
            (check (and vm #t) => #t)
            (check (residency-vm-attach-shard! vm shard-path) => 0)
            ;; Slot 0 = pinned shared backbone; Slots 1..4 = demand-paged cold experts
            (check (residency-vm-register-slot! vm 0 0 slot-bytes 0 0 #t) => 0)
            (check (residency-vm-register-slot! vm 0 (* 1 slot-bytes) slot-bytes 0 1 #f) => 1)
            (check (residency-vm-register-slot! vm 0 (* 2 slot-bytes) slot-bytes 0 2 #f) => 2)
            (check (residency-vm-register-slot! vm 0 (* 3 slot-bytes) slot-bytes 0 3 #f) => 3)
            (check (residency-vm-register-slot! vm 0 (* 4 slot-bytes) slot-bytes 0 4 #f) => 4)
            ;; Fault in pinned backbone + all 4 cold experts
            (for-each (lambda (idx)
                        (check (residency-vm-admit-slot! vm idx 1 1 #t) => 1))
                      '(0 1 2 3 4))
            (let ((s0 (%read-vm-stats vm)))
              (check (u64vector-ref s0 4) => slot-bytes)
              (check (u64vector-ref s0 5) => (* 4 slot-bytes))
              (check (u64vector-ref s0 11) => 4)
              (check (> (residency-vm-slot-resident-bytes vm 0) 0) => #t))
            ;; QSBR race guard: GPU fence 0 <= retire_epoch 0 -> ZERO slabs evicted!
            (check (residency-vm-set-budget! vm (* 2 slot-bytes) 1 0) => 0)
            (let ((s1 (%read-vm-stats vm)))
              (check (u64vector-ref s1 5) => (* 4 slot-bytes))
              (check (u64vector-ref s1 13) => 0))
            ;; QSBR-safe shrink (`cpu_safe = 1, gpu_fence = 1`): reclaims 2 cold slabs!
            (check (residency-vm-set-budget! vm (* 2 slot-bytes) 1 1) => 2)
            (let ((s2 (%read-vm-stats vm)))
              (check (u64vector-ref s2 3) => (* 2 slot-bytes))
              (check (u64vector-ref s2 4) => slot-bytes)
              (check (u64vector-ref s2 5) => (* 2 slot-bytes))
              (check (u64vector-ref s2 11) => 2)
              (check (>= (u64vector-ref s2 13) 2) => #t)
              (check (>= (u64vector-ref s2 8) (* 2 slot-bytes)) => #t)
              (check (> (residency-vm-slot-resident-bytes vm 0) 0) => #t))
            ;; CRIT collapse (`new_budget = 0`): evicts remaining 2 non-pinned slabs, preserves 100% pinned backbone!
            (check (residency-vm-set-budget! vm 0 1 1) => 2)
            (let ((s3 (%read-vm-stats vm)))
              (check (u64vector-ref s3 3) => 0)
              (check (u64vector-ref s3 4) => slot-bytes)
              (check (u64vector-ref s3 5) => 0)
              (check (u64vector-ref s3 11) => 0)
              (check (> (residency-vm-slot-resident-bytes vm 0) 0) => #t)))
          (when vm (residency-vm-close! vm))
          (when (file-exists? shard-path) (delete-file shard-path)))))

    (test-case "2. Full 6/6 production cadence-evolution-bootstrap.ss live EMMU Expert-VM CRIT collapse & recovery"
      (let* ((ps         (max 4096 (host-os-page-bytes)))
             (slot-bytes (* 4 ps))
             (tmp-dir    (or (getenv "TMPDIR" #f) "/tmp"))
             (shard-path (path-expand (string-append "kont-p53-emmu-vm-" (number->string (getpid)) "-t2.bin")
                                      tmp-dir))
             (vm         #f)
             (pressure-b (box 0)))
        (let-values (((st arena eng bctx radix m) (%make-live-test-state "p53-boot" 16 4096)))
          (unwind-protect
            (begin
              (%write-temp-shard! shard-path (* 6 slot-bytes))
              (set! vm (residency-vm-create 16 (* 4 slot-bytes) os-page-bytes: ps))
              (check (residency-vm-attach-shard! vm shard-path) => 0)
              (check (residency-vm-register-slot! vm 0 0 slot-bytes 0 0 #t) => 0)
              (for-each (lambda (i)
                          (check (residency-vm-register-slot! vm 0 (* i slot-bytes) slot-bytes 0 i #f) => i)
                          (check (residency-vm-admit-slot! vm i 1 1 #t) => 1))
                        '(1 2 3 4))
              (check (residency-vm-admit-slot! vm 0 1 1 #t) => 1)
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 4
                              actuator-every: 1
                              reserve-bytes: (* 2 slot-bytes)
                              usable-bytes-fn: (lambda () (* 40 slot-bytes))
                              floor-bytes-fn: (lambda () (* 2 slot-bytes))
                              probe-fn: (lambda () (values (* 36 slot-bytes) (unbox pressure-b)))
                              emmu-vm: vm
                              emmu-min-budget-bytes: 0
                              emmu-max-budget-bytes: (* 5 slot-bytes))))
                ;; Wave 1 (normal pressure = 0): 15% of 36 slots = 5.4 -> clamped to 5*slot-bytes -> expert cap = 4*slot-bytes
                (.call orch .observe-wave! 4 8000)
                (let ((s-norm (%read-vm-stats vm)))
                  (check (u64vector-ref s-norm 3) => (* 4 slot-bytes))
                  (check (u64vector-ref s-norm 5) => (* 4 slot-bytes)))
                ;; Wave 2 (CRIT host pressure = 2): 6th actuator collapses EMMU budget to pinned -> expert cap = 0, evicts all 4!
                (set-box! pressure-b 2)
                (.call orch .observe-wave! 4 8000)
                (let* ((s-crit (%read-vm-stats vm))
                       (snap   (.call orch .telemetry-snapshot))
                       (hstage (hash-get (hash-get snap "stages") "host-lane-actuators"))
                       (acts   (and (hash-table? hstage) (hash-get hstage "actuators")))
                       (emv-s  (and (hash-table? acts) (hash-get acts "emmu-vm")))
                       (prom   (render-overclock-prometheus-text snap)))
                  (check (u64vector-ref s-crit 3) => 0)
                  (check (u64vector-ref s-crit 4) => slot-bytes)
                  (check (u64vector-ref s-crit 5) => 0)
                  (check (u64vector-ref s-crit 11) => 0)
                  (check (hash-table? emv-s) => #t)
                  (check (hash-get emv-s "target_budget_bytes") => slot-bytes)
                  (check (hash-get emv-s "crit_yields_total") => 1)
                  (check (%substr? prom (string-append "kontinuum_lane_emmu_vm_target_budget_bytes "
                                                       (number->string slot-bytes))) => #t))
                ;; Wave 3 (pressure returns to 0): budget scales back up and re-admits cold expert cleanly!
                (set-box! pressure-b 0)
                (.call orch .observe-wave! 4 8000)
                (check (u64vector-ref (%read-vm-stats vm) 3) => (* 4 slot-bytes))
                (check (residency-vm-admit-slot! vm 1 1 1 #t) => 1)
                (check (u64vector-ref (%read-vm-stats vm) 5) => slot-bytes)))
            (when vm (residency-vm-close! vm))
            (%destroy-live-test-state! arena eng bctx radix m)
            (when (file-exists? shard-path) (delete-file shard-path))))))

    (test-case "3. Bounded drift-epoch TTL auto-relocks stale drifting rows without hits or evictions"
      (let* ((mut   (make-default-tri-subsystem-mutator))
             (rules (:- (.@ mut rules) :list))
             ;; Set tight `drift-ttl-transitions = 6` to verify deterministic bounded expiry
             (rm    (make-regime-champion-memory rules 'p53-ttl 64 8 30 3 75 32 2 16 16 16 6 6))
             (lw-a  '((kv-paged . 45) (cow-prefix . 15) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 10)))
             (lw-b  '((kv-paged . 25) (cow-prefix . 20) (spec-tree . 20) (lookahead-ring . 20) (amx-pretrans . 15)))
             (lw-e  '((kv-paged . 15) (cow-prefix . 45) (spec-tree . 15) (lookahead-ring . 15) (amx-pretrans . 10)))
             (st-a  (%make-strat 'p53-a lw-a))
             (st-b  (%make-strat 'p53-b lw-b))
             (st-e  (%make-strat 'p53-e lw-e))
             (ex-a  (hash ("kv_dram_misses" 20) ("kv_dram_hits" 2)))
             (ex-b  (hash))
             (ex-e  (hash ("radix_live_entries" 10) ("radix_evicted_total" 4)))
             (ex-c  (hash ("prefill_chunk_clamped_waves" 5)))
             (win   (make-overclock-telemetry-window 120 0 0 0 0 0 65536 0 #t)))
        (.call rm .record-confirmed! st-a ex-a 140 4096 4)
        (.call rm .record-confirmed! st-b ex-b 135 4096 4)
        (.call rm .record-confirmed! st-e ex-e 145 4096 4)
        (let lp ((i 0))
          (when (< i 6)
            (.call rm .record-transition! "steady" "cow-prefix-reuse-boost" "kv-dram-pressure-boost")
            (lp (+ i 1))))
        ;; 1 local miss on `A->B` arms drift TTL window (`drifting_rows_count == 1`)
        (.call rm .propose st-a win 4096 1 ex-a (lambda _ (void)))
        (.call rm .propose st-b win 4096 1 ex-b (lambda _ (void)))
        (.call rm .propose st-b win 4096 1 ex-c (lambda _ (void)))
        (check (hash-get (.call rm .snapshot) "drifting_rows_count") => 1)
        ;; Advance unrelated transitions past TTL (`6` touches) with ZERO hits on `A->B`!
        (let lp ((i 0))
          (when (< i 5)
            (.call rm .record-transition! "spec-tree-reject-boost" "amx-prefill-clamp-boost" "steady")
            (lp (+ i 1))))
        ;; Stale drifting row MUST auto-expire and fail-closed RE-LOCK against contradicting peers!
        (check (.call rm .seed-federated-transition! "steady" "kv-dram-pressure-boost=>amx-prefill-clamp-boost" 1 "peer-late") => #f)
        (let* ((sn   (.call rm .snapshot))
               (prom (render-overclock-prometheus-text
                       (hash ("self_evolution" (hash ("regime_memory" sn)))))))
          (check (hash-get sn "drifting_rows_count") => 0)
          (check (>= (hash-get sn "drift_ttl_expirations_total") 1) => #t)
          (check (>= (hash-get sn "fed_conflict_blocks_total") 1) => #t)
          (check (%substr? prom "kontinuum_self_evolution_regime_drift_ttl_expirations_total 1") => #t))))

    (test-case "4. Phase 54: pressure-adaptive open strata Q4/IQ4_XS -> Q2 demotion & pinned invariance"
      (let* ((mesh (compose-strata-mesh (list NativeZeroCopyStratum. ImportanceQuantZeroCopyStratum. CompactLowbitStratum.)))
             (bps0 (compute-pressure-adaptive-stratum-bps 2000 0 80))
             (bps-tight (compute-pressure-adaptive-stratum-bps 2000 0 25))
             (bps1 (compute-pressure-adaptive-stratum-bps 2000 1 80))
             (bps2 (compute-pressure-adaptive-stratum-bps 2000 2 80)))
        ;; Monotonicity in pressure and shrinking headroom:
        (check bps0 => 2000)
        (check bps-tight => 3500)
        (check bps1 => 4000)
        (check bps2 => 10000)
        ;; Warm expert with 3000 bps hit rate across a 3-stratum open mesh (`Q4_0 -> IQ4_XS -> Q2`):
        ;;   - Normal pressure & healthy headroom (80%) -> Native Q4_0 zero-copy (`0`)
        ;;   - WARN pressure (`1`, hr=80: Q4 thresh=4000, IQ4_XS thresh=3000) -> steps down to IQ4_XS (`2`, 4.25 bpw)!
        ;;   - WARN + tight headroom (`1`, hr=25: IQ4_XS thresh=4500) -> steps down to on-chip `CompactLowbitStratum.` (`1`, 1.80x smaller!)
        ;;   - Pinned hot expert (`#t`) -> ALWAYS stays in Native Q4 (`0`) even under CRIT pressure (`2`)!
        (check (mesh-classify-expert-under-pressure mesh 3000 #f 0 80) => +stratum-native-zero-copy+)
        (check (mesh-classify-expert-under-pressure mesh 3000 #f 1 80) => +stratum-native-iq4-xs+)
        (check (mesh-classify-expert-under-pressure mesh 3000 #f 1 25) => +stratum-compact-q2+)
        (check (mesh-classify-expert-under-pressure mesh 3000 #t 2 10) => +stratum-native-zero-copy+)
        ;; Actuator integration: `adaptive_stratum_min_bps` updates live + exports to Prometheus!
        (let* ((gib 1073741824)
               (seen '())
               (emv (make-emmu-expert-vm-budget-actuator
                      (lambda () (* 4 gib))
                      #f
                      (* 4 gib)
                      (* 20 gib)
                      'emmu-vm
                      2000
                      (lambda (abps pr) (set! seen (cons (cons abps pr) seen))))))
          (.call emv .actuate! (* 16 gib) 0)
          (check (hash-get (.call emv .snapshot) "adaptive_stratum_min_bps") => 2000)
          (.call emv .actuate! (* 16 gib) 1)
          (check (hash-get (.call emv .snapshot) "adaptive_stratum_min_bps") => 4000)
          (.call emv .actuate! (* 16 gib) 2)
          (let* ((sn   (.call emv .snapshot))
                 (prom (render-overclock-prometheus-text (hash ("lane_actuators" (hash ("emmu-vm" sn)))))))
            (check (hash-get sn "adaptive_stratum_min_bps") => 10000)
            (check (caar seen) => 10000)
            (check (%substr? prom "kontinuum_lane_emmu_vm_adaptive_stratum_min_bps 10000") => #t)))))

    (test-case "5. Phase 54: open multi-target non-cannibalizing waterfill across 5-lane & 6-lane topologies"
      (let* ((mut   (make-default-tri-subsystem-mutator))
             (ex-em (hash ("emmu_vm_evictions" 20) ("emmu_vm_prefetch_hits" 3)))
             (win   (make-overclock-telemetry-window 120 0 0 0 0 0 65536 0 #t))
             (lw5   '((amx-pretrans . 35) (spec-tree . 15) (cow-prefix . 20) (lookahead-ring . 10) (kv-paged . 20)))
             (lw6   '((amx-pretrans . 25) (spec-tree . 15) (cow-prefix . 15) (lookahead-ring . 15) (kv-paged . 15) (emmu-vm . 15)))
             (c5    '())
             (c6    '()))
        ;; 5-lane topology (`'emmu-vm` absent): Rule #8 routes full +10% into `'lookahead-ring` (`10 -> 20`)!
        (.call mut .propose (%make-strat 'p54-5 lw5) win 4096 1 ex-em
               (lambda (nm lw _cd _res _pt _ha) (set! c5 (cons (cons nm lw) c5))))
        (check (length c5) => 1)
        (check (caar c5) => 'emmu-expert-vm-thrash-boost)
        (check (apply + (map cdr (cdar c5))) => 100)
        (check (cdr (assq 'lookahead-ring (cdar c5))) => 20)
        ;; 6-lane topology (`'emmu-vm` present): Rule #8 applies weighted 70/30 apportionment (`+7` / `+3`)
        ;; across `'emmu-vm` (`15 -> 22`) AND `'lookahead-ring` (`15 -> 18`) with ZERO cannibalization!
        (.call mut .propose (%make-strat 'p54-6 lw6) win 4096 1 ex-em
               (lambda (nm lw _cd _res _pt _ha) (set! c6 (cons (cons nm lw) c6))))
        (check (length c6) => 1)
        (check (caar c6) => 'emmu-expert-vm-thrash-boost)
        (let ((nlw (cdar c6)))
          (check (apply + (map cdr nlw)) => 100)
          (check (andmap (lambda (e) (>= (cdr e) 5)) nlw) => #t)
          (check (cdr (assq 'emmu-vm nlw)) => 22)
          (check (cdr (assq 'lookahead-ring nlw)) => 18))))

    (test-case "6. Phase 55: production bootstrap live EMMU actuator -> VPT pressure migration stage demotion & promotion"
      (let* ((ps         (max 4096 (host-os-page-bytes)))
             (slot-bytes (* 4 ps))
             (tmp-dir    (or (getenv "TMPDIR" #f) "/tmp"))
             (shard-path (path-expand (string-append "kont-p55-vpt-mig-" (number->string (getpid)) ".bin")
                                      tmp-dir))
             (vm         #f)
             (pressure-b (box 0))
             ;; Two live experts: expert 0 = pinned hot (stratum 0), expert 1 = warm 3000 bps (stratum 0)
             (exp1-sid-b (box +stratum-native-zero-copy+))
             (staged-log '())
             (bank-cnt-b (box 0))
             (mesh       (compose-strata-mesh (list NativeZeroCopyStratum. CompactLowbitStratum.)))
             (port       (.mix (.o vpt-stage-pte-fn:
                                     (lambda (_h cmd layer exp _pte _ep)
                                       (set! staged-log
                                         (cons (list layer exp (hash-get cmd "target_stratum_id")) staged-log))
                                       0)
                                   vpt-publish-bank-fn:
                                     (lambda (_h _cmd _ep)
                                       (let ((nxt (+ (unbox bank-cnt-b) 1)))
                                         (set-box! bank-cnt-b nxt)
                                         nxt)))
                               ActuatorPortProto.))
             (vpt-stage  (make-pressure-adaptive-vpt-migration-stage
                           mesh port
                           (lambda ()
                             (list (list 0 0 1500 #t 'pte-pin +stratum-native-zero-copy+)
                                   (list 0 1 3000 #f 'pte-warm (unbox exp1-sid-b)
                                         (lambda (nsid) (set-box! exp1-sid-b nsid)))))
                           migrate-cooldown-runs: 0)))
        (let-values (((st arena eng bctx radix m) (%make-live-test-state "p55-vpt" 16 4096)))
          (unwind-protect
            (begin
              (%write-temp-shard! shard-path (* 6 slot-bytes))
              (set! vm (residency-vm-create 16 (* 4 slot-bytes) os-page-bytes: ps))
              (check (residency-vm-attach-shard! vm shard-path) => 0)
              (check (residency-vm-register-slot! vm 0 0 slot-bytes 0 0 #t) => 0)
              (check (residency-vm-register-slot! vm 0 slot-bytes slot-bytes 0 1 #f) => 1)
              (check (residency-vm-admit-slot! vm 0 1 1 #t) => 1)
              (check (residency-vm-admit-slot! vm 1 1 1 #t) => 1)
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 8
                              actuator-every: 1
                              reserve-bytes: (* 2 slot-bytes)
                              usable-bytes-fn: (lambda () (* 40 slot-bytes))
                              floor-bytes-fn: (lambda () (* 2 slot-bytes))
                              probe-fn: (lambda () (values (* 36 slot-bytes) (unbox pressure-b)))
                              emmu-vm: vm
                              emmu-min-budget-bytes: 0
                              emmu-max-budget-bytes: (* 5 slot-bytes)
                              vpt-migration-stage: vpt-stage)))
                ;; Wave 1 (normal pressure = 0): both experts already in stratum 0 -> ZERO PTE churn!
                (.call orch .observe-wave! 4 8000)
                (let ((vs0 (.call vpt-stage .snapshot)))
                  (check (hash-get vs0 "migrations_total") => 0)
                  (check (hash-get vs0 "active_bank") => 0))
                ;; Wave 2 (WARN pressure = 1): threshold tightens 2000 -> 4000; warm expert 1 (3000 bps)
                ;; demotes automatically to CompactQ2 (`1`) & flips bank; pinned expert 0 stays in Q4 (`0`)!
                (set-box! pressure-b 1)
                (.call orch .observe-wave! 4 8000)
                (let ((vs1 (.call vpt-stage .snapshot)))
                  (check (unbox exp1-sid-b) => +stratum-compact-q2+)
                  (check (hash-get vs1 "last_threshold_bps") => 4000)
                  (check (hash-get vs1 "demotions_to_compact_total") => 1)
                  (check (hash-get vs1 "pinned_protected_total") => 1)
                  (check (hash-get vs1 "active_bank") => 1)
                  (check (car staged-log) => (list 0 1 +stratum-compact-q2+)))
                ;; Wave 3 (pressure returns to 0): threshold relaxes 4000 -> 2000; warm expert 1
                ;; automatically promotes back to Native Q4 (`0`) & flips bank (`active_bank == 2`)!
                (set-box! pressure-b 0)
                (.call orch .observe-wave! 4 8000)
                (let ((vs2 (.call vpt-stage .snapshot)))
                  (check (unbox exp1-sid-b) => +stratum-native-zero-copy+)
                  (check (hash-get vs2 "promotions_to_hot_total") => 1)
                  (check (hash-get vs2 "migrations_total") => 2)
                  (check (hash-get vs2 "active_bank") => 2))))
            (when vm (residency-vm-close! vm))
            (%destroy-live-test-state! arena eng bctx radix m)
            (when (file-exists? shard-path) (delete-file shard-path))))))

    (test-case "7. Phase 56: asymmetric VPT promotion hysteresis, cooldown anti-ping-pong, emergency bypass & Prometheus VPT metrics"
      (let* ((ps         (max 4096 (host-os-page-bytes)))
             (slot-bytes (* 4 ps))
             (tmp-dir    (or (getenv "TMPDIR" #f) "/tmp"))
             (shard-path (path-expand (string-append "kont-p56-vpt-hyst-" (number->string (getpid)) ".bin")
                                      tmp-dir))
             (vm         #f)
             (pressure-b (box 0))
             (hit-bps-b  (box 2200))
             (exp1-sid-b (box +stratum-native-zero-copy+))
             (bank-cnt-b (box 0))
             (mesh       (compose-strata-mesh (list NativeZeroCopyStratum. CompactLowbitStratum.)))
             (port       (.mix (.o vpt-stage-pte-fn: (lambda (_h _cmd _l _e _pte _ep) 0)
                                   vpt-publish-bank-fn:
                                     (lambda (_h _cmd _ep)
                                       (let ((nxt (+ (unbox bank-cnt-b) 1)))
                                         (set-box! bank-cnt-b nxt)
                                         nxt)))
                               ActuatorPortProto.))
             ;; Custom open stage name proves Prometheus auto-discovers VPT stage without hardcoded names.
             (vpt-stage  (make-pressure-adaptive-vpt-migration-stage
                           mesh port
                           (lambda ()
                             (list (list 0 0 1200 #t 'pte-pin +stratum-native-zero-copy+)
                                   (list 0 1 (unbox hit-bps-b) #f 'pte-warm (unbox exp1-sid-b)
                                         (lambda (nsid) (set-box! exp1-sid-b nsid)))))
                           promo-hyst-bps: 500
                           migrate-cooldown-runs: 2
                           stage-name: 'custom-vpt-hyst-stage)))
        (let-values (((st arena eng bctx radix m) (%make-live-test-state "p56-hyst" 16 4096)))
          (unwind-protect
            (begin
              (%write-temp-shard! shard-path (* 6 slot-bytes))
              (set! vm (residency-vm-create 16 (* 4 slot-bytes) os-page-bytes: ps))
              (check (residency-vm-attach-shard! vm shard-path) => 0)
              (check (residency-vm-register-slot! vm 0 0 slot-bytes 0 0 #t) => 0)
              (check (residency-vm-register-slot! vm 0 slot-bytes slot-bytes 0 1 #f) => 1)
              (check (residency-vm-admit-slot! vm 0 1 1 #t) => 1)
              (check (residency-vm-admit-slot! vm 1 1 1 #t) => 1)
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 8
                              actuator-every: 1
                              reserve-bytes: (* 2 slot-bytes)
                              usable-bytes-fn: (lambda () (* 40 slot-bytes))
                              floor-bytes-fn: (lambda () (* 2 slot-bytes))
                              probe-fn: (lambda () (values (* 36 slot-bytes) (unbox pressure-b)))
                              emmu-vm: vm
                              emmu-min-budget-bytes: 0
                              emmu-max-budget-bytes: (* 5 slot-bytes)
                              vpt-migration-stage: vpt-stage)))
                ;; Wave 1 (normal p=0, 2200 >= 2000): already in Native Q4 -> zero churn.
                (.call orch .observe-wave! 4 8000)
                (check (hash-get (.call vpt-stage .snapshot) "migrations_total") => 0)
                ;; Wave 2 (WARN p=1, thresh=4000): expert 1 (2200 < 4000) demotes with ZERO latency!
                (set-box! pressure-b 1)
                (.call orch .observe-wave! 4 8000)
                (let ((s2 (.call vpt-stage .snapshot)))
                  (check (unbox exp1-sid-b) => +stratum-compact-q2+)
                  (check (hash-get s2 "demotions_to_compact_total") => 1)
                  (check (hash-get s2 "pinned_protected_total") => 1)
                  (check (hash-get s2 "active_bank") => 1))
                ;; Wave 3 (p=0, thresh=2000, elapsed=1 < cooldown=2): blocked by cooldown (zero ping-pong)!
                (set-box! pressure-b 0)
                (.call orch .observe-wave! 4 8000)
                (let ((s3 (.call vpt-stage .snapshot)))
                  (check (unbox exp1-sid-b) => +stratum-compact-q2+)
                  (check (hash-get s3 "cooldown_blocks_total") => 1)
                  (check (hash-get s3 "hysteresis_blocks_total") => 0)
                  (check (hash-get s3 "active_bank") => 1))
                ;; Wave 4 (p=0, elapsed=2 >= cooldown=2, hit=2200 in deadband [2000, 2500)): blocked by hysteresis!
                (.call orch .observe-wave! 4 8000)
                (let ((s4 (.call vpt-stage .snapshot)))
                  (check (unbox exp1-sid-b) => +stratum-compact-q2+)
                  (check (hash-get s4 "hysteresis_blocks_total") => 1)
                  (check (hash-get s4 "promotions_to_hot_total") => 0)
                  (check (hash-get s4 "active_bank") => 1))
                ;; Wave 5 (p=0, hit heats to 2600 >= 2500): promotes cleanly back to Native Q4!
                (set-box! hit-bps-b 2600)
                (.call orch .observe-wave! 4 8000)
                (let ((s5 (.call vpt-stage .snapshot)))
                  (check (unbox exp1-sid-b) => +stratum-native-zero-copy+)
                  (check (hash-get s5 "promotions_to_hot_total") => 1)
                  (check (hash-get s5 "migrations_total") => 2)
                  (check (hash-get s5 "active_bank") => 2))
                ;; Wave 6 (emergency WARN p=1 immediately on next wave, elapsed=1 < cooldown=2):
                ;; emergency demotion BYPASSES cooldown so host safety never stalls!
                (set-box! pressure-b 1)
                (.call orch .observe-wave! 4 8000)
                (let* ((s6   (.call vpt-stage .snapshot))
                       (snap (.call orch .telemetry-snapshot))
                       (prom (render-overclock-prometheus-text snap)))
                  (check (unbox exp1-sid-b) => +stratum-compact-q2+)
                  (check (hash-get s6 "demotions_to_compact_total") => 2)
                  (check (hash-get s6 "migrations_total") => 3)
                  (check (hash-get s6 "active_bank") => 3)
                  (check (%substr? prom "kontinuum_vpt_pressure_migrations_total 3\n") => #t)
                  (check (%substr? prom "kontinuum_vpt_pressure_demotions_to_compact_total 2\n") => #t)
                  (check (%substr? prom "kontinuum_vpt_pressure_promotions_to_hot_total 1\n") => #t)
                  (check (%substr? prom "kontinuum_vpt_pressure_pinned_protected_total 2\n") => #t)
                  (check (%substr? prom "kontinuum_vpt_pressure_hysteresis_blocks_total 1\n") => #t)
                  (check (%substr? prom "kontinuum_vpt_pressure_cooldown_blocks_total 1\n") => #t))))
            (when vm (residency-vm-close! vm))
            (%destroy-live-test-state! arena eng bctx radix m)
            (when (file-exists? shard-path) (delete-file shard-path))))))

    (test-case "8. Phase 57: multi-stage Prometheus VPT sum, Rule #9 precision recovery (80/20) & pressure-aware I8MM spillover"
      ;; (a) Multi-stage Prometheus summation across 2 independent custom-named VPT stages
      (let* ((snap (hash ("stage_count" 2)
                         ("stages"
                          (hash ("vpt-domain-a" (hash ("migrations_total" 3)
                                                      ("demotions_to_compact_total" 2)
                                                      ("promotions_to_hot_total" 1)
                                                      ("pinned_protected_total" 4)
                                                      ("hysteresis_blocks_total" 2)
                                                      ("cooldown_blocks_total" 1)))
                                ("vpt-domain-b" (hash ("migrations_total" 5)
                                                      ("demotions_to_compact_total" 3)
                                                      ("promotions_to_hot_total" 2)
                                                      ("pinned_protected_total" 1)
                                                      ("hysteresis_blocks_total" 3)
                                                      ("cooldown_blocks_total" 2)))))))
             (prom (render-overclock-prometheus-text snap)))
        (check (%substr? prom "kontinuum_vpt_pressure_migrations_total 8\n") => #t)
        (check (%substr? prom "kontinuum_vpt_pressure_demotions_to_compact_total 5\n") => #t)
        (check (%substr? prom "kontinuum_vpt_pressure_promotions_to_hot_total 3\n") => #t)
        (check (%substr? prom "kontinuum_vpt_pressure_pinned_protected_total 5\n") => #t)
        (check (%substr? prom "kontinuum_vpt_pressure_hysteresis_blocks_total 5\n") => #t)
        (check (%substr? prom "kontinuum_vpt_pressure_cooldown_blocks_total 3\n") => #t))
      ;; (b) Bidirectional VPT precision-recovery Rule #9 (`80/20` weighted waterfill)
      (let* ((mut  (make-default-tri-subsystem-mutator))
             (win  (make-overclock-telemetry-window 120 0 0 0 0 0 65536 0 #t))
             (lw6  '((amx-pretrans . 25) (spec-tree . 15) (cow-prefix . 15)
                     (lookahead-ring . 15) (kv-paged . 15) (emmu-vm . 15)))
             (ex-v (hash ("vpt_demotions_to_compact" 2)
                         ("vpt_hysteresis_blocks" 1)
                         ("vpt_promotions_to_hot" 0)))
             (ex-ok (hash ("vpt_demotions_to_compact" 0)
                          ("vpt_hysteresis_blocks" 2)
                          ("vpt_promotions_to_hot" 0)))
             (c-hit '())
             (c-no  '()))
        (.call mut .propose (%make-strat 'p57-6 lw6) win 4096 1 ex-v
               (lambda (nm lw _cd _res _pt _ha) (set! c-hit (cons (cons nm lw) c-hit))))
        (check (length c-hit) => 1)
        (check (caar c-hit) => 'vpt-compact-demotion-precision-recovery)
        (let ((nlw (cdar c-hit)))
          (check (apply + (map cdr nlw)) => 100)
          (check (andmap (lambda (e) (>= (cdr e) 5)) nlw) => #t)
          (check (cdr (assq 'emmu-vm nlw)) => 23)
          (check (cdr (assq 'lookahead-ring nlw)) => 17))
        ;; Zero false trigger when `vpt_demotions_to_compact == 0`
        (.call mut .propose (%make-strat 'p57-no lw6) win 4096 1 ex-ok
               (lambda (nm lw _cd _res _pt _ha) (set! c-no (cons (cons nm lw) c-no))))
        (check (length c-no) => 0))
      ;; (c) Cross-ADR (ADR-0074 x ADR-0091) pressure-aware ARM64 I8MM CPU spillover monotonicity
      (let* ((sc0  (compute-pressure-gpu-scale-bps 0 0))
             (sc1  (compute-pressure-gpu-scale-bps 1 0))
             (sc1v (compute-pressure-gpu-scale-bps 1 1500))
             (sc2  (compute-pressure-gpu-scale-bps 2 0))
             (p0   (compile-heterogeneous-split-plan/pressure 256 1200.0 400.0 0 0 8))
             (p1   (compile-heterogeneous-split-plan/pressure 256 1200.0 400.0 1 0 8))
             (p1v  (compile-heterogeneous-split-plan/pressure 256 1200.0 400.0 1 1500 8))
             (p2   (compile-heterogeneous-split-plan/pressure 256 1200.0 400.0 2 0 8))
             (pfs  (compile-heterogeneous-split-plan/pressure 256 1200.0 0.0 2 5000 8)))
        (check sc0 => 10000)
        (check sc1 => 7500)
        (check sc1v => 6000)
        (check sc2 => 5000)
        ;; Exact partition & alignment-8 invariants + strictly monotone CPU I8MM spillover
        (check (heterogeneous-split-plan-gpu-row-lo p0) => 0)
        (check (heterogeneous-split-plan-gpu-row-hi p0) => (heterogeneous-split-plan-cpu-row-lo p0))
        (check (heterogeneous-split-plan-cpu-row-hi p0) => 256)
        (check (= (modulo (heterogeneous-split-plan-gpu-row-hi p1) 8) 0) => #t)
        (check (= (modulo (heterogeneous-split-plan-gpu-row-hi p2) 8) 0) => #t)
        (check (> (heterogeneous-split-plan-gpu-row-hi p0)
                  (heterogeneous-split-plan-gpu-row-hi p1)) => #t)
        (check (> (heterogeneous-split-plan-gpu-row-hi p1)
                  (heterogeneous-split-plan-gpu-row-hi p1v)) => #t)
        (check (>= (heterogeneous-split-plan-gpu-row-hi p1v)
                   (heterogeneous-split-plan-gpu-row-hi p2)) => #t)
        ;; Fail-safe: when CPU I8MM is unavailable (`cpu-gops == 0.0`), GPU keeps 100% of rows!
        (check (heterogeneous-split-plan-gpu-row-hi pfs) => 256)
        (check (heterogeneous-split-plan-cpu-row-lo pfs) => 256)))

    (test-case "9. Phase 58: last-mile lock-free spec-batch spillover & concurrent Rule #8 + Rule #9 storm conservation"
      ;; (a) Lossless SRFI-230 atomic bit-pack round-trip & normalized VPT pressure bps
      (check (pack-het-spillover-signal 0 0) => 0)
      (let ((w (pack-het-spillover-signal 1 2500)))
        (check (unpack-het-spillover-pressure w) => 1)
        (check (unpack-het-spillover-vpt-bps w) => 2500))
      (check (compute-vpt-demote-pressure-bps 0 0 1) => 0)
      (check (> (compute-vpt-demote-pressure-bps 2 0 2) 0) => #t)
      (check (<= (compute-vpt-demote-pressure-bps 100 0 1) 10000) => #t)
      ;; (b) Live last-mile loop: `cadence-evolution-bootstrap` -> atomic spillover -> `spec-batch`
      (let* ((ps         (max 4096 (host-os-page-bytes)))
             (slot-bytes (* 4 ps))
             (tmp-dir    (or (getenv "TMPDIR" #f) "/tmp"))
             (shard-path (path-expand (string-append "kont-p58-lastmile-" (number->string (getpid)) ".bin")
                                      tmp-dir))
             (vm         #f)
             (pressure-b (box 0))
             (exp1-sid-b (box +stratum-native-zero-copy+))
             (mesh       (compose-strata-mesh (list NativeZeroCopyStratum. CompactLowbitStratum.)))
             (port       (.mix (.o vpt-stage-pte-fn: (lambda (_h _cmd _l _e _pte _ep) 0)
                                   vpt-publish-bank-fn: (lambda (_h _cmd _ep) 1))
                               ActuatorPortProto.))
             (vpt-stage  (make-pressure-adaptive-vpt-migration-stage
                           mesh port
                           (lambda ()
                             (list (list 0 1 2200 #f 'pte-w (unbox exp1-sid-b)
                                         (lambda (nsid) (set-box! exp1-sid-b nsid))))))))
        (let-values (((st arena eng bctx radix m) (%make-live-test-state "p58-lm" 16 4096)))
          (unwind-protect
            (begin
              (reset-het-spillover-signal!)
              (%write-temp-shard! shard-path (* 6 slot-bytes))
              (set! vm (residency-vm-create 16 (* 4 slot-bytes) os-page-bytes: ps))
              (check (residency-vm-attach-shard! vm shard-path) => 0)
              (check (residency-vm-register-slot! vm 0 0 slot-bytes 0 0 #t) => 0)
              (check (residency-vm-admit-slot! vm 0 1 1 #t) => 1)
              (let-values (((orch _ctrl)
                            (build-live-server-cadence-orchestrator
                              st #f
                              cadence-waves: 8
                              actuator-every: 1
                              reserve-bytes: (* 2 slot-bytes)
                              usable-bytes-fn: (lambda () (* 40 slot-bytes))
                              floor-bytes-fn: (lambda () (* 2 slot-bytes))
                              probe-fn: (lambda () (values (* 36 slot-bytes) (unbox pressure-b)))
                              emmu-vm: vm
                              emmu-min-budget-bytes: 0
                              emmu-max-budget-bytes: (* 5 slot-bytes)
                              vpt-migration-stage: vpt-stage)))
                ;; Healthy wave (p=0): spillover word == 0, `spec-batch` keeps nominal 192/256 GPU rows!
                (.call orch .observe-wave! 4 8000)
                (check (current-het-spillover-signal) => 0)
                (let ((pl0 (spec-batch-compile-heterogeneous-split-plan 256 1200.0 400.0 8)))
                  (check (heterogeneous-split-plan-gpu-row-hi pl0) => 192))
                ;; WARN pressure (p=1): bootstrap publishes live atomic spillover -> `spec-batch`
                ;; automatically and lock-free shifts FFN rows onto ARM64 I8MM CPU!
                (set-box! pressure-b 1)
                (.call orch .observe-wave! 4 8000)
                (check (> (current-het-spillover-signal) 0) => #t)
                (let ((pl1 (spec-batch-compile-heterogeneous-split-plan 256 1200.0 400.0 8)))
                  (check (< (heterogeneous-split-plan-gpu-row-hi pl1) 192) => #t)
                  (check (= (modulo (heterogeneous-split-plan-gpu-row-hi pl1) 8) 0) => #t)
                  (check (heterogeneous-split-plan-cpu-row-hi pl1) => 256))
                ;; Clean teardown resets spillover signal back to 0 -> nominal 192 restored!
                (reset-het-spillover-signal!)
                (check (heterogeneous-split-plan-gpu-row-hi
                         (spec-batch-compile-heterogeneous-split-plan 256 1200.0 400.0 8))
                       => 192)))
            (reset-het-spillover-signal!)
            (when vm (residency-vm-close! vm))
            (%destroy-live-test-state! arena eng bctx radix m)
            (when (file-exists? shard-path) (delete-file shard-path)))))
      ;; (c) Concurrent Rule #8 (EMMU eviction thrash) + Rule #9 (VPT compact demotion) storm
      ;;     must strictly conserve sum == 100 and preserve `min-floor == 5` on every lane!
      (let* ((mut   (make-default-tri-subsystem-mutator))
             (win   (make-overclock-telemetry-window 120 0 0 0 0 0 65536 0 #t))
             (lw6   '((amx-pretrans . 25) (spec-tree . 15) (cow-prefix . 15)
                      (lookahead-ring . 15) (kv-paged . 15) (emmu-vm . 15)))
             (storm (hash ("emmu_vm_evictions" 20)
                          ("emmu_vm_prefetch_hits" 2)
                          ("vpt_demotions_to_compact" 3)
                          ("vpt_hysteresis_blocks" 1)
                          ("vpt_promotions_to_hot" 0)))
             (cands '()))
        (.call mut .propose (%make-strat 'p58-storm lw6) win 4096 1 storm
               (lambda (nm lw _cd _res _pt _ha) (set! cands (cons (cons nm lw) cands))))
        ;; Must emit BOTH individual rules AND their composite candidate (3 total), ALL conserving 100 & >= 5!
        (check (>= (length cands) 3) => #t)
        (for-each
          (lambda (c)
            (let ((nlw (cdr c)))
              (check (apply + (map cdr nlw)) => 100)
              (check (andmap (lambda (e) (>= (cdr e) 5)) nlw) => #t)
              (check (> (cdr (assq 'emmu-vm nlw)) 15) => #t)))
          cands)))))
