;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-16 (Ceiling XXXIII / ADR-0201 Convergence) Hygienic `Std.Testing`
;;; POO PBT, Complexity & Live `Std.{Types,Contracts,Telemetry,Pipelines}`
;;; Integration Suite (`t/yanxu/Std/std-wave-sixteen-governors-mop-and-pipeline-pbt-test.ss`).
;;;
;;; Verifies:
;;;   1. Governors #28 (`TurnQuiescentConfigEngine.`), #29 (`CoherentServingLeaseEngine.`),
;;;      and #30 (`DecisionHeadUmaLeaseEngine.`) compile through `Std.Types`
;;;      `define-still-slab-schema` with Gambit 8B header-padded 128B alignment,
;;;      `StillSlabIface` vtable, and `:std/iter` `in-still-slab-slots`.
;;;   2. All three Yuanxu feature scopes pass sealed `:clan/poo/type` `Record` + `.mix` contracts.
;;;   3. `Std.Contracts` CLOS `contract-and`, `policy-append`, 2-arg `engine-specialize`,
;;;      `ReactiveConfigLensMixin.` semantic-vs-resource causal-cone isolation,
;;;      and `ProtocolBundleRegistry.` idempotent `.defmethod-bundle` activation.
;;;   4. `Std.Telemetry` 128B-isolated `still-telemetry-sink` + `telemetry-collect`
;;;      / `telemetry-prometheus-lines` integration.
;;;   5. `Std.Pipelines` `PostBandwidthLiveServingPipeline.` SRFI-226 short-circuit
;;;      escape (`0 B` DRAM), fail-closed guard blocking, and `ColdNoveltyServingRegime.`
;;;      zero-probe bypass.

(import :std/test
        :std/interface
        :std/iter
        (only-in :clan/poo/object .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor
        :tao3k/kontinuum/std/algorithms/features/turn-quiescent-config-governor/types
        :tao3k/kontinuum/std/algorithms/features/turn-quiescent-config-governor/objects
        :tao3k/kontinuum/std/algorithms/features/coherent-serving-lease-governor/types
        :tao3k/kontinuum/std/algorithms/features/coherent-serving-lease-governor/objects
        :tao3k/kontinuum/std/algorithms/features/decision-head-uma-lease-governor/types
        :tao3k/kontinuum/std/algorithms/features/decision-head-uma-lease-governor/objects
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-pipeline)

(export wave-sixteen-governor-convergence-pbt-test
        wave-sixteen-live-pipeline-and-mop-test)

(define-algorithm-spec GovernorSlabAndClosConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: CoherentServingLeaseEngine.)
  (properties
    (property "still-slab-header-alignment-and-iter-exact" (spec)
      (trials: 128) (seed: 1601)
      ((cap (gen-fixnum-range 1 16))
       (gdn (gen-fixnum-range 1 8)))
      (let* ((cf    (turn-config-fence-create cap #t +TQCE-PROJ-DFA+))
             (cl    (coherent-lease-create #t 1 gdn))
             (ul    (uma-lease-create))
             (slabs (list cf cl (uma-lease-cell ul))))
        (let lp ((xs slabs))
          (if (null? xs)
            #t
            (let* ((s      (car xs))
                   (iface  (cast StillSlabIface s))
                   (pad    (StillSlabIface-pad-words iface))
                   (stride (StillSlabIface-stride-words iface))
                   (bases  (for/collect ((b (in-still-slab-slots s))) b)))
              (and (fx= stride 16)
                   (fx= pad 15)
                   (fx= (fxmodulo (slab-cell-aligned-byte-addr 8 pad 0 stride) 128) 0)
                   (equal? bases (list pad))
                   (lp (cdr xs))))))))

    (property "clos-contract-and-dominates-dirty-or-stale-contexts" (spec)
      (trials: 160) (seed: 1602)
      ((rmask (gen-fixnum-range 0 15))
       (smask (gen-fixnum-range 0 15))
       (dmask (gen-fixnum-range 0 15))
       (spe   (gen-fixnum-range 1 4))
       (cpe   (gen-fixnum-range 1 4))
       (jit   (gen-fixnum-range 0 30)))
      (let* ((ctx    (list (cons 'req-cone-mask rmask)
                           (cons 'slot-cone-mask smask)
                           (cons 'dirty-mask dmask)
                           (cons 'slot-policy-epoch spe)
                           (cons 'cur-policy-epoch cpe)
                           (cons 'host-jitter-pct jit)
                           (cons 'gdn-target 4)
                           (cons 'phys-slot-cap 8)))
             (t-ok?  (engine-contract-admissible? TurnQuiescentConfigEngine. ctx))
             (c-ok?  (engine-contract-admissible? CoherentServingLeaseEngine. ctx))
             (exp-t? (fx<= jit +TQCE-MAX-HOST-JITTER-PCT+))
             (exp-c? (and (fx= (fxand rmask dmask) 0)
                          (fx= (fxand smask dmask) 0)
                          (fx= spe cpe))))
        (and (eq? t-ok? exp-t?)
             (eq? c-ok? exp-c?))))

    (property "uma-anchor-contract-and-enforces-watermark-aba-and-epochs" (spec)
      (trials: 160) (seed: 1603)
      ((sid  (gen-fixnum-range 0 7))
       (slim (gen-fixnum-range 1 8))
       (cse  (gen-fixnum-range 1 3))
       (bse  (gen-fixnum-range 1 3))
       (cwe  (gen-fixnum-range 1 3))
       (bwe  (gen-fixnum-range 1 3))
       (cpe  (gen-fixnum-range 1 3))
       (bpe  (gen-fixnum-range 1 3)))
      (let* ((ctx (list (cons 'slot-id sid)
                        (cons 'soft-limit slim)
                        (cons 'cur-slot-epoch cse)
                        (cons 'bound-slot-epoch bse)
                        (cons 'cur-world-epoch cwe)
                        (cons 'bound-world-epoch bwe)
                        (cons 'cur-policy-epoch cpe)
                        (cons 'bound-policy-epoch bpe)))
             (ok? (engine-contract-admissible? DecisionHeadUmaLeaseEngine. ctx))
             (exp (and (fx< sid slim) (fx= cse bse) (fx= cwe bwe) (fx= cpe bpe))))
        (eq? ok? exp))))

  (complexity
    (complexity-law "still-slab-coherent-serve-gate-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((slab (coherent-lease-create #t 1 8)))
          (let lp ((i 0))
            (when (fx< i n)
              (coherent-lease-inc-http-hits! slab)
              (lp (fx+ i 1))))
          slab))
      (op: (slab _n)
        (coherent-lease-check-serve! slab 0 #b1010 0 1))))

  (benchmarks
    (benchmark "still-slab-coherent-serve-gate-hot" (spec)
      (iters: 8000)
      (warmup: 500)
      (samples: 5)
      (max-us-per-op: 15.0)
      (setup: () (coherent-lease-create #t 1 8))
      (op: (slab) (coherent-lease-check-serve! slab 0 #b1010 0 1)))))

(define-algorithm-test-suite wave-sixteen-governor-convergence-pbt-test
  "Wave-16 ADR-0201 Still-Slab & CLOS-MOP Governor Convergence PBT"
  GovernorSlabAndClosConvergenceSpec.)

(def wave-sixteen-live-pipeline-and-mop-test
  (test-suite "Wave-16 ADR-0201 Canonical Std Domains & Live Serving Pipeline"
    (test-case "Yuanxu Feature Specs #28-#30 satisfy sealed native Record + .mix contracts"
      (let ((s28 (EnableTurnQuiescentConfig (.o)))
            (s29 (EnableCoherentServingLease (.o)))
            (s30 (EnableDecisionHeadUmaLease (.o))))
        (check (element? TurnQuiescentConfigFeatureScopeType s28) => #t)
        (check (element? CoherentServingLeaseFeatureScopeType s29) => #t)
        (check (element? DecisionHeadUmaLeaseFeatureScopeType s30) => #t)
        (check (.call TurnQuiescentConfigEngine. run-self-check) => #t)
        (check (.call CoherentServingLeaseEngine. run-self-check) => #t)
        (check (.call DecisionHeadUmaLeaseEngine. run-self-check) => #t)))

    (test-case "CLOS policy-append capabilities, 2-arg engine-specialize & idempotent .defmethod-bundle"
      (let ((caps28 (engine-capabilities TurnQuiescentConfigEngine.))
            (caps29 (engine-capabilities CoherentServingLeaseEngine.))
            (caps30 (engine-capabilities DecisionHeadUmaLeaseEngine.)))
        (check (and (memq 'reactive-config-lens-causal-cone caps28) #t) => #t)
        (check (and (memq 'dual-mask-dirty-cone-fence caps29) #t) => #t)
        (check (and (memq 'srfi-atomic-exclusive-uma-lease caps30) #t) => #t))
      (check (cdr (assq 'strategy (engine-specialize CoherentServingLeaseEngine. PostBandwidthServingRegime.)))
             => 'dual-mask-and-semantic-policy-epoch-gate)
      (check (cdr (assq 'strategy (engine-specialize CoherentServingLeaseEngine. ColdNoveltyServingRegime.)))
             => 'zero-probe-bypass-to-exact-l3)
      (check (cdr (assq 'strategy (engine-specialize DecisionHeadUmaLeaseEngine. RecurrentBarrierServingRegime.)))
             => 'watermark-and-aba-fenced-gdn-anchor-reuse)
      ;; Idempotent bundle activation via `ProtocolBundleRegistry.`
      (activate-post-bandwidth-live-governors-bundle!)
      (check (activate-post-bandwidth-live-governors-bundle!) => #f)
      (check (contract-bundle-activated? 'post-bandwidth-live-governors-tags) => #t)
      (check (and (memq 'dual-mask-dirty-fence (engine-extension-tags CoherentServingLeaseEngine.)) #t) => #t)
      (check (and (memq 'watermark-aba-anchor (engine-extension-tags DecisionHeadUmaLeaseEngine.)) #t) => #t))

    (test-case "ReactiveConfigLensMixin. isolates semantic vs resource-only config mutations"
      (check (live-config-semantic-cone-affected? '(gdn-soft-limit)) => #f)
      (check (live-config-semantic-cone-affected? '(thermal-cap-mw)) => #f)
      (check (live-config-semantic-cone-affected? '(gdn-soft-limit thermal-cap-mw)) => #f)
      (check (live-config-semantic-cone-affected? '(enable-thinking?)) => #t)
      (check (live-config-semantic-cone-affected? '(proj-mode)) => #t))

    (test-case "PostBandwidthLiveServingPipeline. SRFI-226 short-circuit, guard block, cold-novelty bypass & Std.Telemetry"
      (let* ((br (post-bandwidth-live-bridge-create))
             (ul (uma-lease-create))
             (ph 161601)
             (ch 161602))
        (post-bandwidth-boot-serving-plane! br)
        (post-bandwidth-install-short-circuit!
          br ph ch #b0010 (lambda (_ctx) "W16_ZERO_DRAM_OK") 1601 1601)
        ;; 1. Uniform `StillSlabIface` + `:std/iter` audit across all 3 live slabs
        (let ((audit (live-bridge-still-slabs-audit br ul)))
          (check (length audit) => 3)
          (check (andmap (lambda (e) (cdr (assq 'cacheline-aligned? e))) audit) => #t))
        ;; 2. Clean PostBandwidthServingRegime -> SRFI-226 L0 short-circuit (`0 B` DRAM!)
        (let* ((out (run-post-bandwidth-live-pipeline!
                      (list (cons 'bridge br)
                            (cons 'uma-lease ul)
                            (cons 'prompt-hash ph)
                            (cons 'ctx-hash ch)
                            (cons 'req-cone-mask #b0010)
                            (cons 'slot-cone-mask #b0010)
                            (cons 'dirty-mask 0)
                            (cons 'slot-policy-epoch 1)
                            (cons 'cur-policy-epoch 1)
                            (cons 'spec-complete? #t)
                            (cons 'query "wave16"))
                      PostBandwidthServingRegime.))
               (val (pipeline-outcome-value out)))
          (check (pipeline-outcome-status out) => 'short-circuited)
          (check (pipeline-outcome-short-circuited? out) => #t)
          (check (pipeline-outcome-terminal-stage out) => 'live-graduated-short-circuit)
          (check (cdr (assq 'mode val)) => 'l0-short-circuit)
          (check (cdr (assq 'answer val)) => "W16_ZERO_DRAM_OK")
          (check (cdr (assq 'dram-bytes val)) => 0))
        ;; 3. Dirty-cone context -> CLOS `contract-and` guard rejects BEFORE short-circuit!
        (let ((out (run-post-bandwidth-live-pipeline!
                     (list (cons 'bridge br)
                           (cons 'uma-lease ul)
                           (cons 'prompt-hash ph)
                           (cons 'ctx-hash ch)
                           (cons 'req-cone-mask #b0010)
                           (cons 'slot-cone-mask #b0010)
                           (cons 'dirty-mask #b0010)
                           (cons 'slot-policy-epoch 1)
                           (cons 'cur-policy-epoch 1)
                           (cons 'spec-complete? #t)
                           (cons 'query "wave16"))
                     PostBandwidthServingRegime.)))
          (check (pipeline-outcome-status out) => 'rejected)
          (check (pipeline-outcome-terminal-stage out) => 'live-config-coherency-guard)
          (check (pipeline-outcome-visited-stages out) => '(live-config-coherency-guard)))
        ;; 4. ColdNoveltyServingRegime -> 2-arg `stage-dispatch` zero-probe bypass!
        (let ((out (run-post-bandwidth-live-pipeline!
                     (list (cons 'bridge br)
                           (cons 'uma-lease ul)
                           (cons 'prompt-hash ph)
                           (cons 'ctx-hash ch)
                           (cons 'req-cone-mask 0)
                           (cons 'slot-cone-mask 0)
                           (cons 'dirty-mask 0)
                           (cons 'slot-policy-epoch 1)
                           (cons 'cur-policy-epoch 1)
                           (cons 'spec-complete? #t)
                           (cons 'query "cold"))
                     ColdNoveltyServingRegime.)))
          (check (pipeline-outcome-status out) => 'completed)
          (check (pipeline-outcome-short-circuited? out) => #f)
          (check (pipeline-outcome-terminal-stage out) => 'live-uma-anchor-audit)
          (check (cdr (assq 'short-circuit-status (pipeline-outcome-value out))) => 'cold-novelty-bypass)
          (check (cdr (assq 'uma-anchor-safe? (pipeline-outcome-value out))) => #t))
        ;; 5. `Std.Telemetry` collector records runs + short-circuit hits cleanly
        (let ((t-rows (telemetry-collect PostBandwidthLiveTelemetryCollector.))
              (prom   (telemetry-prometheus-lines PostBandwidthLiveTelemetryCollector.)))
          (check (pair? t-rows) => #t)
          (check (pair? prom) => #t)
          (let-values (((c0 _s0 _mx0 _l0)
                        (telemetry-sink-read-slot default-live-bridge-telemetry-sink 0))
                       ((c3 _s3 _mx3 _l3)
                        (telemetry-sink-read-slot default-live-bridge-telemetry-sink 3)))
            (check (fx>= c0 3) => #t)
            (check (fx>= c3 1) => #t)))))))
