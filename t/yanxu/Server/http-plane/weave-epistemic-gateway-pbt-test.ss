;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Randomized Property-Based Test Suite for `WEAVE x Server`
;;; Zero-Trust Multi-Tenant Closed-Loop Epistemic Gateway
;;; (`t/yanxu/Server/http-plane/weave-epistemic-gateway-pbt-test.ss`, < 400 LOC).

(import :std/test
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway)

(export weave-epistemic-gateway-pbt-test)

(def (%prefill-seq! m seq toks)
  (let lp ((xs toks) (pos 0))
    (when (pair? xs)
      (forward-row-step! m seq pos (car xs) #f #f 0 (model-n-layers m) #f)
      (lp (cdr xs) (fx+ pos 1))))
  (length toks))

(def (%oracle-chain! m seq start-pos root-tok steps)
  (let lp ((k 0) (tok root-tok) (toks '()) (fnvs '()))
    (if (fx>= k steps)
      (values (reverse toks) (reverse fnvs))
      (let-values (((nt _lg fnv)
                    (forward-row-step! m seq (fx+ start-pos k) tok #f #t 0 (model-n-layers m) #f)))
        (lp (fx+ k 1) nt (cons nt toks) (cons fnv fnvs))))))

(def weave-epistemic-gateway-pbt-test
  (test-suite "Server.IdwrMesh — WEAVE x Server Zero-Trust Closed-Loop Self-Sharpening Epistemic Gateway"

    (test-case "POO C4 contract admissibility & 1/5 LeanPoo selective policy recertification"
      (check (engine-contract-admissible? WeaveEpistemicGatewayProto. 'unit) => #t)
      (check (and (memq 'online-jepa-calibrated-speculative-tree-self-sharpening
                        (engine-capabilities WeaveEpistemicGatewayProto.)) #t) => #t)
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cert) (weave-gateway-recertify-policy! obl5 3)))
              (check ok? => #t)
              (check pend => #b00001)
              (check cert => #b11111))
            (let-values (((bad? _p _c) (weave-gateway-recertify-policy! obl5 1)))
              (check bad? => #f))))))

    (test-case "Zero-trust tenant firewall, instant Byzantine quarantine, online-JEPA self-sharpening -> 0-ULP tree -> 0-wave L0 -> non-LIFO DRed"
      (reset-weave-epistemic-gateway-metrics!)
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 2) (hdim 32) (moed 16) (nexp 4) (vsz 64) (ldim 16)
                 (m    (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed 0 vsz 4 20261451))
                 (peng (create-jepa-ascent-provenance-engine))
                 (jrt  (create-jepa-world-runtime ldim 4 provenance-engine: peng))
                 (cal  (create-online-jepa-epistemic-calibrator
                         jrt ldim rank: 4 frobenius-cap: 1.25 learning-rate: 0.70 surprise-threshold: 0.04))
                 (expb (* 3 hdim moed 4))
                 (bank (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 3 expert-bytes: expb))
                 (pst  (create-physical-elastic-moe-store
                         nl nexp hdim moed eora-rank: 2 backing-path: "mem://wgw-slab.bin"))
                 (rtr  (create-endogenous-substrate-router bank))
                 (ar   (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m)))))
            (when (not (fx= (model-ssm-decoupled m) 0))
              (emmu-arena-attach-ssm-pool! ar 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
            (physical-elastic-moe-bind-model-weights!
              pst bank (model-prop m 'layers)
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            ;; Prepare Frobenius-realizable OOD shift on action 4 (`||delta||_2 = 4 * 0.28 = 1.12 < 1.25 = rho_max`)
            (let* ((z0 (make-f32vector ldim 0.25))
                   (z-base-good (jepa-world-predict-next-latent jrt z0 2))
                   (z-base-bad  (jepa-world-predict-next-latent jrt z0 4))
                   (z-goal z-base-good)
                   (d0-milli (let lp ((i 0) (s 0.0))
                               (if (fx>= i ldim)
                                 (inexact->exact (flround (fl* 1000.0 (fl/ s (exact->inexact ldim)))))
                                 (let ((df (fl- (f32vector-ref z-base-bad i) (f32vector-ref z-goal i))))
                                   (lp (fx+ i 1) (fl+ s (fl* df df)))))))
                   (gw (create-weave-epistemic-gateway
                         rtr cal backend: 'cuda confirm-turns: 2 calibrated-fe-cap: (fx+ d0-milli 35)))
                   (z-true-bad (let ((v (make-f32vector ldim 0.0)))
                                 (let lp ((i 0))
                                   (when (fx< i ldim)
                                     (let* ((bi (f32vector-ref z-base-bad i))
                                            (gi (f32vector-ref z-goal i))
                                            (sg (if (fl>= bi gi) 0.28 -0.28)))
                                       (f32vector-set! v i (fl+ bi sg)))
                                     (lp (fx+ i 1))))
                                 v))
                   (mse0 (edvm-online-jepa-prediction-mse cal z0 4 z-true-bad)))
              ;; Register 3 WEAVE workers: 1 evil cross-tenant, 1 Byzantine-slashed primary, 1 healthy同租户 peer
              (let ((sig0 (make-u64vector 4 #x1234)))
                (weave-gateway-register-or-update-worker!
                  gw (make-weave-worker-node
                       'worker-evil "tenant-attacker" #xCAFE 'hybrid-ssm-moe 1
                       '(1 2 3) '(1 2 3) (vector '(2 3) '(2 3)) sig0 0 8 #t))
                (weave-gateway-register-or-update-worker!
                  gw (make-weave-worker-node
                       'worker-byz "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                       '(1 2 3 4) '(1 2 3 4) (vector '(2 3) '(2 3)) sig0 0 8 #t))
                (weave-gateway-register-or-update-worker!
                  gw (make-weave-worker-node
                       'worker-healthy "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                       '(3 1 2) '(1 2 3) (vector '(2) '(2)) sig0 1 8 #t)))
              ;; Slash `worker-byz`! Even though it had best cache & 0 queue, it MUST receive 0 traffic!
              (weave-gateway-quarantine-byzantine-worker! gw 'worker-byz)
              ;; Prepare 4-hop `:gerbil-ascent` tainted clause 77 (`500 -> 501 -> 502 -> 503`)
              (jepa-ascent-record-fact! peng 500 'untrusted-screen-or-web-payload)
              (jepa-ascent-record-derivation! peng 500 501)
              (jepa-ascent-record-derivation! peng 501 502)
              (jepa-ascent-record-derivation! peng 502 503)
              (jepa-ascent-bind-clause-fact! peng 77 503)
              (let* ((seq-o (emmu-seq-create ar 16))
                   (seq-1 (emmu-seq-create ar 16))
                   (seq-2 (emmu-seq-create ar 16))
                   (mf-1  (attach-edvm-manifold! seq-1 (create-edvm-seq-manifold 64 nl)))
                   (mf-2  (attach-edvm-manifold! seq-2 (create-edvm-seq-manifold 64 nl))))
              (edvm-manifold-set-moe-residency-bank! mf-1 bank)
              (edvm-manifold-set-moe-residency-bank! mf-2 bank)
              (let ((p0 (%prefill-seq! m seq-o '(3 6 9 12))))
                (%prefill-seq! m seq-1 '(3 6 9 12))
                (%prefill-seq! m seq-2 '(3 6 9 12))
                (let-values (((otoks ofnvs) (%oracle-chain! m seq-o p0 15 2)))
                  (let* ((w0 (car otoks))
                         (alt0 (fxmodulo (fx+ w0 5) vsz))
                         ;; Node 1 is OOD distractor (`action=4`), Node 2 is true branch (`action=2`, token `w0`)
                         (tree (list (make-speculative-tree-node 0 -1 15   1 10 0 #f)
                                     (make-speculative-tree-node 1  0 alt0 4 10 0 #f)
                                     (make-speculative-tree-node 2  0 w0   2 10 0 #f))))
                    ;; 1. Cross-tenant probe (`tenant-unknown`) -> fail-closed!
                    (let ((r-unauth (weave-gateway-execute-closed-loop-turn!
                                      gw m seq-1 p0 weave-tenant-id: "tenant-unknown" weave-domain-u64: #x9999
                                      speculative-tree: tree)))
                      (check (weave-closed-loop-turn-receipt-admitted? r-unauth) => #f)
                      (check (weave-closed-loop-turn-receipt-neural-superwaves r-unauth) => 0))
                    ;; 2. Turn 1 on `seq-1`: routes to `worker-healthy` (NOT `worker-byz` or `worker-evil`),
                    ;;    verifies 0-ULP tree, and feeds OOD transition `(z0, 4 -> z-true-bad)` to online-JEPA!
                    (let ((r1 (weave-gateway-execute-closed-loop-turn!
                                gw m seq-1 p0 weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                                split-merkle-blks: '(2 3 1 4) subgoal-key: 'lemma-alpha clause-id: 10
                                utterance-tokens: '(3 6) utterance-text: "执行闭环多分支代数推演。"
                                speculative-tree: tree initial-latent: z0 goal-latent: z-goal
                                verified-deep-latent: z-true-bad feedback-action-code: 4)))
                      (check (weave-closed-loop-turn-receipt-admitted? r1) => #t)
                      (check (weave-closed-loop-turn-receipt-selected-worker-id r1) => 'worker-healthy)
                      (check (weave-closed-loop-turn-receipt-accepted-tokens r1) => otoks)
                      (check (weave-closed-loop-turn-receipt-accepted-logits-fnv64 r1) => ofnvs)
                      (check (weave-closed-loop-turn-receipt-online-jepa-updated? r1) => #t))
                    ;; Refine online-JEPA 4 more grounded steps on `(z0, 4 -> z-true-bad)` to simulate OOD stream
                    (let lp ((k 0))
                      (when (fx< k 4)
                        (edvm-online-jepa-observe-transition! cal z0 4 z-true-bad clause-id: 10 verified-deep-spine?: #t)
                        (lp (fx+ k 1))))
                    (let ((mse1 (edvm-online-jepa-prediction-mse cal z0 4 z-true-bad)))
                      ;; Online-JEPA prediction MSE drops by > 65%!
                      (check (<= (fl/ mse1 mse0) 0.35) => #t))
                    ;; 3. Turn 2 on `seq-2` (same prefix): self-sharpened online-JEPA NOW prunes OOD distractor Node 1
                    ;;    BEFORE the neural superwave (`calibrated_jepa_pruned == 1`, `surviving == 2 < 3`),
                    ;;    still yields 100% 0-ULP `otoks`, AND confirms `lemma-alpha` crystal (`confirm_turns == 2`)!
                    (let ((r2 (weave-gateway-execute-closed-loop-turn!
                                gw m seq-2 p0 weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                                split-merkle-blks: '(2 3 1 4) subgoal-key: 'lemma-alpha clause-id: 10
                                utterance-tokens: '(3 6) utterance-text: "复用自锐化世界模型剪枝并结晶。"
                                speculative-tree: tree initial-latent: z0 goal-latent: z-goal
                                verified-deep-latent: z-true-bad feedback-action-code: 4)))
                      (check (weave-closed-loop-turn-receipt-admitted? r2) => #t)
                      (check (weave-closed-loop-turn-receipt-calibrated-jepa-pruned r2) => 1)
                      (check (weave-closed-loop-turn-receipt-surviving-tree-nodes r2) => 2)
                      (check (weave-closed-loop-turn-receipt-accepted-tokens r2) => otoks))
                    ;; 4. Turn 3: Steady-state `lemma-alpha` hits `0-wave L0` crystal short-circuit!
                    (let ((r3 (weave-gateway-execute-closed-loop-turn!
                                gw m seq-2 p0 weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                                subgoal-key: 'lemma-alpha clause-id: 10
                                proposed-act: 'read-only-status-audit utterance-text: "查询当前引理状态？"
                                speculative-tree: tree)))
                      (check (weave-closed-loop-turn-receipt-zero-wave-l0-hit? r3) => #t)
                      (check (weave-closed-loop-turn-receipt-neural-superwaves r3) => 0)
                      (check (weave-closed-loop-turn-receipt-residency-frozen? r3) => #t)
                      (check (weave-closed-loop-turn-receipt-accepted-tokens r3) => otoks))
                    ;; 5. 4-hop `:gerbil-ascent` tainted turn (`clause-id: 77`) -> plasticity quarantined (`0-bit` drift) & never crystallized!
                    (let* ((seq-t (emmu-seq-create ar 16))
                           (_     (attach-edvm-manifold! seq-t (create-edvm-seq-manifold 64 nl)))
                           (_     (%prefill-seq! m seq-t '(3 6 9 12)))
                           (dig0  (edvm-online-jepa-adapter-digest-u64 cal))
                           (t-tree (list (make-speculative-tree-node 0 -1 15 1 77 0 #f)))
                           (rt    (weave-gateway-execute-closed-loop-turn!
                                    gw m seq-t p0 weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                                    subgoal-key: 'tainted-goal clause-id: 77
                                    speculative-tree: t-tree initial-latent: z0 goal-latent: z-goal
                                    verified-deep-latent: (make-f32vector ldim 50.0) feedback-action-code: 4)))
                      (check (weave-closed-loop-turn-receipt-taint-quarantined? rt) => #t)
                      (check (weave-closed-loop-turn-receipt-online-jepa-updated? rt) => #f)
                      (check (edvm-online-jepa-adapter-digest-u64 cal) => dig0)
                      (emmu-seq-release-all! seq-t))
                    ;; 6. Non-LIFO `DRed` retraction of `clause-id: 10` immediately de-crystallizes `lemma-alpha` (`stale_l0_hits == 0`)!
                    (check (weave-gateway-retract-premise-dred! gw 10 seq-manifold: mf-2) => 1)
                    (let* ((seq-3 (emmu-seq-create ar 16))
                           (_     (attach-edvm-manifold! seq-3 (create-edvm-seq-manifold 64 nl)))
                           (_     (%prefill-seq! m seq-3 '(3 6 9 12)))
                           (r4    (weave-gateway-execute-closed-loop-turn!
                                    gw m seq-3 p0 weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                                    subgoal-key: 'lemma-alpha clause-id: 10
                                    speculative-tree: (list (make-speculative-tree-node 0 -1 15 1 20 0 #f)))))
                      (check (weave-closed-loop-turn-receipt-zero-wave-l0-hit? r4) => #f)
                      (check (weave-closed-loop-turn-receipt-neural-superwaves r4) => 1)
                      (emmu-seq-release-all! seq-3))
                    (check (weave-epistemic-gateway-routed-to-quarantined gw) => 0)
                    (check (weave-epistemic-gateway-cross-tenant-leaks gw) => 0)
                    (check (weave-epistemic-gateway-stale-l0-hits gw) => 0))))
              (emmu-seq-release-all! seq-o)
              (emmu-seq-release-all! seq-1)
              (emmu-seq-release-all! seq-2)))
            (emmu-arena-destroy! ar)
            (physical-elastic-moe-store-close! pst)
            (model-destroy! m)))))))
