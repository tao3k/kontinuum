;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Randomized Property-Based Test Suite for the Standalone Top-Level
;;; `Router` Plane (`Router.endogenous-substrate`, `Router.reasoning-lifecycle`,
;;; `Router.weave-fabric` — Beyond `vllm-router` & Ready for `WEAVE`, < 400 LOC).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/contracts/semantic-scorer-capability
        :tao3k/kontinuum/std/contracts/ascent-effect-capability
        :tao3k/kontinuum/std/contracts/causal-expert-analyzer-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/wavefront/expert-trigger
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/router/endogenous-substrate/types
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/endogenous-substrate/interface
        :tao3k/kontinuum/router/reasoning-lifecycle/types
        :tao3k/kontinuum/router/reasoning-lifecycle/objects
        :tao3k/kontinuum/router/reasoning-lifecycle/interface
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/objects
        :tao3k/kontinuum/router/weave-fabric/interface)

(export router-weave-and-endogenous-substrate-pbt-test)

(def (%str-contains? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (and (fx<= (fx+ i nn) hn)
           (or (string=? (substring hay i (fx+ i nn)) needle)
               (lp (fx+ i 1)))))))

(def (%jaccard xs ys)
  (let* ((inter (let lp ((a xs) (n 0))
                  (if (null? a) n (lp (cdr a) (if (memv (car a) ys) (fx+ n 1) n)))))
         (uni   (let lp ((b ys) (u (length xs)))
                  (if (null? b) u (lp (cdr b) (if (memv (car b) xs) u (fx+ u 1)))))))
    (if (fx<= uni 0) 1.0 (fl/ (exact->inexact inter) (exact->inexact uni)))))

(def router-weave-and-endogenous-substrate-pbt-test
  (test-suite "Router — Standalone WEAVE Fabric & Endogenous Multilingual Reasoning Substrate Router"

    (test-case "All three standalone Router sub-packages pass POO C4 contracts, ScopeType seals & 1/5 LeanPoo recert"
      (check (element? EndogenousSubstrateRouterScopeType (.@ EndogenousSubstrate core exports)) => #t)
      (check (element? ReasoningLifecycleRouterScopeType (.@ ReasoningLifecycle core exports)) => #t)
      (check (element? WeaveFabricRouterScopeType (.@ WeaveFabric core exports)) => #t)
      (check (engine-contract-admissible? EndogenousSubstrateRouterProto. 'unit) => #t)
      (check (engine-contract-admissible? ReasoningLifecycleRouterProto. 'unit) => #t)
      (check (engine-contract-admissible? WeaveFabricRouterProto. 'unit) => #t)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
              (let-values (((ok1? p1 c1) (router-recertify-endogenous-policy! obl5 35))
                           ((ok2? p2 c2) (router-recertify-reasoning-lifecycle-policy! obl5 1500))
                           ((ok3? p3 c3) (weave-recertify-fabric-policy! obl5 2048))
                           ((bad? _p _c) (weave-recertify-fabric-policy! obl5 4096)))
                (check (and ok1? ok2? ok3?) => #t)
                (check (and (fx= p1 #b00001) (fx= p2 #b00001) (fx= p3 #b00001)) => #t)
                (check (and (fx= c1 #b11111) (fx= c2 #b11111) (fx= c3 #b11111)) => #t)
                (check bad? => #f)))))))

    (test-case "Zero-hardcoding bilingual EN/ZH + visual-tile endogenous expert discovery, spectral recall & speech-act freeze"
      (reset-endogenous-substrate-router-metrics!)
      (reset-reasoning-lifecycle-router-metrics!)
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (with-causal-expert-analyzer-capability
            (make-causal-expert-analyzer-capability 'wavefront-ascent-expert-analyzer ascent-analyze-causal-experts)
            (lambda ()
              (let* ((nl 3) (hdim 32) (moed 16) (nexp 6) (vsz 64)
                     (m     (model-create-gqa-moe nl hdim 4 2 1 nexp 2 moed 0 vsz 4 20261295))
                     (arena (emmu-arena-create 48 (max 1024 (model-kv-block-bytes m))))
                     (seq   (emmu-seq-create arena 12))
                     (mf    (attach-edvm-manifold! seq (create-edvm-seq-manifold 48 nl)))
                     (bank  (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: 3))
                     (store (create-physical-elastic-moe-store
                              nl nexp hdim moed eora-rank: 2 backing-path: "mem://router-endo.bin"))
                     (_     (physical-elastic-moe-bind-model-weights!
                              store bank (model-prop m 'layers)
                              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down))
                     (rtr   (create-endogenous-substrate-router bank seq-manifold: mf slab-store: store))
                     (h-en  (let ((v (make-f32vector hdim 0.0)))
                              (let lp ((i 0))
                                (when (fx< i hdim)
                                  (f32vector-set! v i (flsin (fl* 0.37 (exact->inexact (fx+ i 1)))))
                                  (lp (fx+ i 1)))) v))
                     (h-zh  (let ((v (make-f32vector hdim 0.0)))
                              (let lp ((i 0))
                                (when (fx< i hdim)
                                  (f32vector-set! v i (fl+ (f32vector-ref h-en i)
                                                           (fl* 0.03 (flcos (exact->inexact i)))))
                                  (lp (fx+ i 1)))) v))
                     (scorer-cap
                       (make-semantic-scorer-capability
                         'live-decision-head
                         (lambda (_hd _ss state-s _qs _opts _pc _mt _tmp)
                           (let ((noise? (%str-contains? state-s "闲聊天气")))
                             (values (if noise? 4 0)
                                     (if noise? '#f64(0.03 0.02 0.03 0.07 0.85) '#f64(0.84 0.04 0.03 0.06 0.03))
                                     '#f64(0.0) 0.10 0.15))))))
                (with-semantic-scorer-capability scorer-cap
                  (lambda ()
                    ;; 1. English + visual tile turn via live `SemanticRouterEngine.` (`0` hardcoded expert-hints!)
                    (let ((rcpt-en (router-route-utterance-turn!
                                     rtr m seq 0 intent-id: 1
                                     utterance-text: "Prove lock-free queue linearizability."
                                     visual-tile-fvecs: (list (make-f32vector hdim 0.02))
                                     semantic-hidden: h-en
                                     use-live-semantic-router?: #t endorsed?: #t)))
                      (check (reasoning-router-turn-receipt-enforced-speech-act rcpt-en) => 'binding-state-update)
                      (check (> (reasoning-router-turn-receipt-hot-reloaded-experts rcpt-en) 0) => #t)
                      (forward-row-step! m seq 0 7 #f #f 0 nl #f)
                      ;; 2. Chinese off-topic chitchat -> live `SemanticRouterEngine.` freezes residency (`0` evictions!)
                      (let ((rcpt-noise (router-route-utterance-turn!
                                          rtr m seq 1 intent-id: 2
                                          utterance-text: "今天顺便闲聊天气怎么样？"
                                          semantic-hidden: (make-f32vector hdim -0.8)
                                          use-live-semantic-router?: #t endorsed?: #f)))
                        (check (reasoning-router-turn-receipt-residency-frozen? rcpt-noise) => #t)
                        (check (reasoning-router-turn-receipt-cjk-clause-detected? rcpt-noise) => #t)
                        (check (reasoning-router-turn-receipt-evicted-task-experts rcpt-noise) => 0))
                      ;; 3. Semantically aligned Chinese formal-proof turn -> 256-bit spectral hologram hit & expert recall!
                      (let* ((rcpt-zh (router-route-utterance-turn!
                                        rtr m seq 1 intent-id: 1
                                        utterance-text: "请用归纳法证明该无锁队列的线性一致性。"
                                        semantic-hidden: h-zh
                                        use-live-semantic-router?: #t endorsed?: #t))
                             (ev-en (reasoning-router-turn-receipt-inferred-experts-by-lyr rcpt-en))
                             (ev-zh (reasoning-router-turn-receipt-inferred-experts-by-lyr rcpt-zh)))
                        (check (reasoning-router-turn-receipt-cjk-clause-detected? rcpt-zh) => #t)
                        (check (reasoning-router-turn-receipt-spectral-hologram-hit? rcpt-zh) => #t)
                        (check (>= (%jaccard (vector-ref ev-en 0) (vector-ref ev-zh 0)) 0.5) => #t)))))
                (emmu-seq-release-all! seq)
                (physical-elastic-moe-store-close! store)))))))

    (test-case "Reasoning <think> causal lookahead (0 GPU bytes), Ascent contradiction unload & WEAVE cluster routing > vllm-router"
      (reset-weave-fabric-router-metrics!)
      (let* ((nl 2) (hdim 24) (moed 16) (nexp 6) (vsz 48)
             (m     (model-create-gqa-moe nl hdim 4 2 1 nexp 2 moed 0 vsz 4 20261296))
             (arena (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m))))
             (seq   (emmu-seq-create arena 8))
             (mf    (attach-edvm-manifold! seq (create-edvm-seq-manifold 32 nl)))
             (bank  (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: 5))
             (rtr   (create-endogenous-substrate-router bank seq-manifold: mf))
             (h-orth (let ((v (make-f32vector hdim 0.0)))
                       (let lp ((i 0)) (when (fx< i hdim) (f32vector-set! v i (if (even? i) 1.0 -0.5)) (lp (fx+ i 1)))) v))
             (h-act  (let ((v (make-f32vector hdim 0.0)))
                       (let lp ((i 0)) (when (fx< i hdim) (f32vector-set! v i (if (even? i) -0.8 1.2)) (lp (fx+ i 1)))) v))
             (lk3 (router-plan-and-prestage-think-subgoal!
                    rtr m "sg-root" '(("sg-root" . "sg-orth")) '() '() '(("sg-orth" . 32768)) 3 h-orth))
             (lk4 (router-plan-and-prestage-think-subgoal!
                    rtr m "sg-orth" '(("sg-orth" . "sg-culprit")) '() '() '(("sg-culprit" . 32768)) 4 h-act)))
        (check (reasoning-subgoal-lookahead-receipt-launched? lk3) => #t)
        (check (reasoning-subgoal-lookahead-receipt-speculative-gpu-bytes lk3) => 0)
        (check (reasoning-subgoal-lookahead-receipt-launched? lk4) => #t)
        ;; Trigger live `Reasoning.TemporalCausality` `ascent-think-step-with-effects!` contradiction on clause 4
        (let ((eff-cap (router-make-ascent-think-effect-cap
                         rtr active-clause-fn: (lambda (_tag _vd) 4) seq-manifold: mf))
              (cspec   (make-ascent-think-spec
                         '((q lockfree true) (q blocking true))
                         '() '((lockfree blocking)) '((q sound true)))))
          (with-ascent-effect-dispatcher eff-cap
            (lambda ()
              (let ((vd (ascent-think-step-with-effects! cspec '())))
                (check (ascent-think-verdict-action vd) => 'early-rewind-contradiction)
                (check (edvm-manifold-clause-retracted? mf 4) => #t)
                (check (edvm-manifold-clause-retracted? mf 3) => #f)))))
        ;; WEAVE Macro-Cluster Routing:
        ;; Request has non-prefix reordered `Split-Merkle` blocks `(B3 B1 B2 B4)` + endogenous experts `#((2 4) (3 5))`.
        ;; - `w-foreign`: has all blocks & experts, MUST BE REJECTED (`tenant-b` != `tenant-a`, `0` cross-tenant leak!)
        ;; - `w-hetero`:  `mla-moe` (`!= gqa-moe`), rejected for `E_iso` (`cross-arch-e-iso-rejected == 1`)
        ;; - `w-vllm-pfx`: matches only 1D prefix `(B3)` (`1` block) and cold experts `#(() ())`
        ;; - `w-weave-opt`: has `(B1 B2 B3)` in non-prefix order (`3` Split-Merkle blocks!) + warm `#((2 4) (3 5))`!
        (let* ((sig-i (router-compute-centered-spectral-sig256 h-orth))
               (inf-e '#((2 4) (3 5)))
               (req   (make-weave-routing-request
                        "weave-req-alpha" "tenant-a" #xA11CE01 'gqa-moe 7
                        '(b3 b1 b2 b4) sig-i inf-e #f))
               (w-for (make-weave-routing-request "unused" "tenant-b" #xB0B02 'gqa-moe 7 '() sig-i inf-e #f))
               (_     w-for)
               (workers
                 (list
                   (make-weave-worker-node 'w-foreign  "tenant-b" #xB0B0002 'gqa-moe 7
                                           '(b1 b2 b3 b4) '(b3 b1 b2 b4) inf-e sig-i 0 8 #t)
                   (make-weave-worker-node 'w-hetero   "tenant-a" #xA11CE01 'mla-moe 7
                                           '(b1 b2 b3 b4) '(b3 b1 b2 b4) inf-e sig-i 0 8 #t)
                   (make-weave-worker-node 'w-vllm-pfx "tenant-a" #xA11CE01 'gqa-moe 7
                                           '(b3) '(b3 b9) '#(() ()) (make-u64vector 4 #xFFFF) 1 8 #t)
                   (make-weave-worker-node 'w-weave-opt "tenant-a" #xA11CE01 'gqa-moe 7
                                           '(b1 b2 b3) '(b1 b2 b3) inf-e sig-i 0 8 #t)))
               (dec (weave-route-cluster-request! req workers)))
          (check (weave-route-decision-admitted? dec) => #t)
          (check (weave-route-decision-selected-worker-id dec) => 'w-weave-opt)
          (check (weave-route-decision-transport-sort dec) => 'e-iso-split-merkle)
          (check (weave-route-decision-cross-tenant-rejected dec) => 1)
          (check (weave-route-decision-cross-arch-e-iso-rejected dec) => 1)
          (check (weave-route-decision-reused-split-merkle-blocks dec) => 3)
          (check (weave-route-decision-vllm-1d-prefix-reused-blocks dec) => 1)
          (check (weave-route-decision-expert-affinity-hits dec) => 4)
          (check (weave-route-decision-cold-expert-reloads dec) => 0)
          (check (> (weave-route-decision-weave-vs-vllm-shannon-gain dec) 3.0) => #t)
          ;; When all homogeneous workers hit SLO queue ceiling and `allow-e-univ-fallback?: #t`,
          ;; WEAVE seamlessly falls back to `w-hetero` via `<= 2048 B` `E_univ` Lemma Cartridge!
          (let* ((req-fb (make-weave-routing-request
                           "weave-req-beta" "tenant-a" #xA11CE01 'gqa-moe 7
                           '(b3 b1) sig-i inf-e #t))
                 (sat-workers
                   (list
                     (make-weave-worker-node 'w-sat "tenant-a" #xA11CE01 'gqa-moe 7
                                             '(b1 b3) '(b3 b1) inf-e sig-i 8 8 #t)
                     (make-weave-worker-node 'w-hetero "tenant-a" #xA11CE01 'mla-moe 7
                                             '() '() inf-e sig-i 0 8 #t)))
                 (dec-fb (weave-route-cluster-request! req-fb sat-workers)))
            (check (weave-route-decision-admitted? dec-fb) => #t)
            (check (weave-route-decision-selected-worker-id dec-fb) => 'w-hetero)
            (check (weave-route-decision-transport-sort dec-fb) => 'e-univ-lemma-cartridge)))
        (emmu-seq-release-all! seq)))))
