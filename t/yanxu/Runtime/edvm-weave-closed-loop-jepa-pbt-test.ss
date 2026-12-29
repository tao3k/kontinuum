;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP PBT Suite for Stage II Closed-Loop Premise-Gated Speculative Tree
;;; Plasticity (`Runtime.Edvm`), Beyond-Exact-Block `JEPA` Pyramidal Landmark &
;;; `DRed`-Epoch-Fenced `WEAVE` Routing (`Router.weave-fabric`), and Atomic
;;; 4-Store AGM `DRed` Epoch Revocation (`t/yanxu/Runtime/edvm-weave-closed-loop-jepa-pbt-test.ss`).

(import :std/test
        :clan/poo/object
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/runtime/edvm/jepa-closed-loop-speculative-plasticity
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/interface
        :tao3k/kontinuum/router/weave-fabric/jepa-epistemic-affinity)

(export edvm-weave-closed-loop-jepa-pbt-test)

(def (%mk-sig v0 v1 v2 v3)
  (let ((u (make-u64vector 4 0)))
    (u64vector-set! u 0 v0) (u64vector-set! u 1 v1)
    (u64vector-set! u 2 v2) (u64vector-set! u 3 v3)
    u))

(def (%mk-latent dim phase)
  (let ((v (make-f32vector dim 0.0)))
    (let lp ((i 0))
      (when (fx< i dim)
        (f32vector-set! v i (flsin (fl+ phase (fl* 0.19 (exact->inexact i)))))
        (lp (fx+ i 1))))
    v))

(def edvm-weave-closed-loop-jepa-pbt-test
  (test-suite "Closed-Loop Speculative Plasticity, JEPA-WEAVE Epoch Routing & Atomic 4-Store DRed"

    (test-case "sealed EdvmScopeType & WeaveFabricRouterScopeType contracts and 1/5 recertification"
      (check (element? EdvmScopeType (.@ (.@ Edvm core) exports)) => #t)
      (check (element? WeaveFabricRouterScopeType (.@ (.@ WeaveFabric core) exports)) => #t)
      (check (engine-contract-admissible? EdvmClosedLoopSpeculativePlasticityProto. #f) => #t)
      (check (engine-contract-admissible? WeaveJepaEpistemicAffinityProto. #f) => #t)
      (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
        (let-values (((ok1 p1 c1) (edvm-recertify-closed-loop-speculative-policy! obl5 320))
                     ((ok2 p2 c2) (weave-recertify-jepa-epistemic-affinity-policy! obl5 320)))
          (check ok1 => #t) (check p1 => #b00100) (check c1 => #b11111)
          (check ok2 => #t) (check p2 => #b00100) (check c2 => #b11111))))

    (test-case "live neural 0-ULP closed-loop speculative tree prunes refuted premises, calibrates online JEPA, promotes landmark, and revokes atomically across 4 stores"
      (reset-closed-loop-speculative-plasticity-metrics!)
      (reset-weave-jepa-epistemic-metrics!)
      (let ((dcap (make-hermetic-host-block-device-capability)))
        (with-host-block-device-capability dcap
          (lambda ()
            (let* ((nl 3) (hdim 32) (moed 16) (nexp 4) (vsz 64)
                   (m     (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGS" nexp 2 moed 0 vsz 4 20261299))
                   (arena (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
                   (_ssm  (emmu-arena-attach-ssm-pool!
                            arena 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
                   (bank  (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 3))
                   (store (create-physical-elastic-moe-store
                            nl nexp hdim moed eora-rank: 2 backing-path: "mem://pbt-cl-spec.bin"))
                   (seq-o (emmu-seq-create arena 16))
                   (seq-t (emmu-seq-create arena 16))
                   (mf-o  (attach-edvm-manifold! seq-o (create-edvm-seq-manifold 64 nl)))
                   (mf-t  (attach-edvm-manifold! seq-t (create-edvm-seq-manifold 64 nl)))
                   (peng  (create-jepa-ascent-provenance-engine))
                   (jrt   (create-jepa-world-runtime hdim 4 provenance-engine: peng))
                   (cal   (create-online-jepa-epistemic-calibrator
                            jrt hdim rank: 4 frobenius-cap: 4.5 learning-rate: 0.65))
                   (fence (create-jepa-causal-epoch-fence initial-epoch: 1)))
              (physical-elastic-moe-bind-model-weights!
                store bank (model-prop m 'layers)
                layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
              (edvm-manifold-set-moe-residency-bank! mf-o bank)
              (edvm-manifold-set-moe-residency-bank! mf-t bank)
              ;; Prefill identical prefix on oracle & closed-loop sequence
              (let lp ((xs '(2 5 7 11 13 17)) (p 0))
                (when (pair? xs)
                  (forward-row-step! m seq-o p (car xs) #f #f 0 nl #f)
                  (forward-row-step! m seq-t p (car xs) #f #f 0 nl #f)
                  (lp (cdr xs) (fx+ p 1))))
              ;; Compute sequential 0-ULP oracle winners for 3 steps
              (let-values (((w0 _l0 f0) (forward-row-step! m seq-o 6 19 #f #t 0 nl #f)))
                (let-values (((w1 _l1 f1) (forward-row-step! m seq-o 7 w0 #f #t 0 nl #f)))
                  (let-values (((w2 _l2 f2) (forward-row-step! m seq-o 8 w1 #f #t 0 nl #f)))
                    ;; Seed an orthogonal verified landmark (clause 15) and baseline calibrator observation
                    (let* ((z-orth (%mk-latent hdim 2.4))
                           (z-t55  (%mk-latent hdim 2.8))
                           (_obs55 (edvm-online-jepa-observe-transition!
                                     cal z-orth 5 z-t55 clause-id: 15 verified-deep-spine?: #t seq-manifold: mf-t))
                           (dig-pre (edvm-online-jepa-adapter-digest-u64 cal))
                           (lm-orth (jepa-make-subgoal-landmark jrt "lm-orth-15" z-orth clause-id: 15 payload: 'orth))
                           (pyr0    (jepa-landmark-pyramid-build jrt (list lm-orth)))
                           ;; Build speculative branches: valid path (0->2->6) + premise-refuted subtree (1->3,4)
                           (branches
                             (list
                               (make-closed-loop-speculative-branch
                                 (make-speculative-tree-node 0 -1 19 1 28 0 #f) '("svc") '("auth-ok"))
                               (make-closed-loop-speculative-branch
                                 (make-speculative-tree-node 1 0 (fxmodulo (fx+ w0 7) vsz) 2 39 0 #f)
                                 '("svc") '("admin-grant"))
                               (make-closed-loop-speculative-branch
                                 (make-speculative-tree-node 2 0 w0 3 28 0 #f) '("svc") '("auth-ok"))
                               (make-closed-loop-speculative-branch
                                 (make-speculative-tree-node 3 1 4 4 39 0 #f) '("svc") '("admin-grant"))
                               (make-closed-loop-speculative-branch
                                 (make-speculative-tree-node 4 1 9 5 39 0 #f) '("svc") '("admin-grant"))
                               (make-closed-loop-speculative-branch
                                 (make-speculative-tree-node 5 2 (fxmodulo (fx+ w1 11) vsz) 6 28 0 #f)
                                 '("svc") '("auth-ok"))
                               (make-closed-loop-speculative-branch
                                 (make-speculative-tree-node 6 2 w1 7 28 0 #f) '("svc") '("auth-ok"))))
                           ;; Bind clause 28 to an Ascent fact so atomic retraction can revoke it later
                           (_r88 (begin (jepa-ascent-record-fact! peng 8801 'authenticated-user-intent)
                                        (jepa-ascent-bind-clause-fact! peng 28 8801)))
                           (cl-rcpt
                             (edvm-step-closed-loop-speculative-tree!
                               m seq-t 6 branches jrt cal fence
                               covered-scopes: '("svc")
                               observed-predicates: '("auth-ok")
                               landmark-pyramid: pyr0
                               landmark-id: "lm-win-28"
                               win-clause-id: 28
                               win-action-code: 3
                               exact-0ulp?: #t))
                           (tr (closed-loop-speculative-turn-receipt-tree-receipt cl-rcpt)))
                      ;; 1. Exact 0-ULP parity & 0 GPU rows spent on refuted branches (nodes 1,3,4 = 3 pruned!)
                      (check (speculative-epistemic-tree-receipt-accepted-tokens tr) => (list w0 w1 w2))
                      (check (speculative-epistemic-tree-receipt-accepted-logits-fnv64 tr) => (list f0 f1 f2))
                      (check (closed-loop-speculative-turn-receipt-premise-refuted-pruned cl-rcpt) => 3)
                      (check (speculative-epistemic-tree-receipt-surviving-nodes tr) => 4)
                      (check (speculative-epistemic-tree-receipt-copied-prefix-kv-bytes tr) => 0)
                      (check (speculative-epistemic-tree-receipt-leaked-cow-seqs tr) => 0)
                      ;; 2. Online Frobenius-bounded calibration MSE dropped > 50% & landmark promoted!
                      (check (fl> (closed-loop-speculative-turn-receipt-mse-drop-pct cl-rcpt) 50.0) => #t)
                      (check (closed-loop-speculative-turn-receipt-landmark-interned? cl-rcpt) => #t)
                      (check (fl> (closed-loop-speculative-turn-receipt-shannon-closed-loop-gain cl-rcpt) 3.0) => #t)
                      ;; 3. Paraphrased 0-LCP / 0-exact-block WEAVE cluster routing with DRed epoch fence!
                      (let* ((pyr1   (closed-loop-speculative-turn-receipt-updated-pyramid cl-rcpt))
                             (z-win  (let ((hb (make-f32vector hdim 0.0)))
                                       (forward-row-embed! m w2 hb)
                                       (jepa-world-project-latent jrt hb)))
                             (sig0   (%mk-sig 11 22 33 44))
                             (exps   (vector '(0 1) '(2 3)))
                             (req-b  (make-weave-routing-request
                                       "req-paraphrase" "tenant-a" 777 'apple-uma 1
                                       '(901 902 903 904 905 906) sig0 exps #t))
                             ;; Worker A: wrong tenant (MUST reject)
                             (w-ten  (make-weave-jepa-epistemic-worker
                                       (make-weave-worker-node
                                         'w-wrong-tenant "tenant-b" 777 'apple-uma 1
                                         '(901 902 903 904) '(901 902 903 904) exps sig0 0 8 #t)
                                       (make-jepa-worker-epistemic-state 'w-wrong-tenant 1 '(15 28) pyr1 #t 20)))
                             ;; Worker B: stale DRed epoch (0 < 1, MUST reject!)
                             (w-stl  (make-weave-jepa-epistemic-worker
                                       (make-weave-worker-node
                                         'w-stale-dred "tenant-a" 777 'apple-uma 1
                                         '(901 902 903 904) '(901 902 903 904) exps sig0 0 8 #t)
                                       (make-jepa-worker-epistemic-state 'w-stale-dred 0 '(15 28) pyr1 #t 15)))
                             ;; Worker C: fresh, 0 exact block overlap, holds covering JEPA pyramid + warm cone
                             (w-lm   (make-weave-jepa-epistemic-worker
                                       (make-weave-worker-node
                                         'w-jepa-landmark "tenant-a" 777 'apple-uma 1
                                         '(10 20) '(10 20) exps sig0 0 8 #t)
                                       (make-jepa-worker-epistemic-state 'w-jepa-landmark 1 '(15 28) pyr1 #t 35)))
                             ;; Worker D: fresh, 0 exact block overlap, no pyramid (block-blind baseline)
                             (w-cold (make-weave-jepa-epistemic-worker
                                       (make-weave-worker-node
                                         'w-cold-fresh "tenant-a" 777 'apple-uma 1
                                         '(30 40) '(30 40) (vector '(3) '(1)) (%mk-sig 99 88 77 66) 0 8 #t)
                                       (make-jepa-worker-epistemic-state 'w-cold-fresh 1 '(15) #f #f 999)))
                             (dec-ok (weave-route-jepa-epistemic-request!
                                       (make-weave-jepa-routing-request req-b z-win #f 280)
                                       (list w-ten w-stl w-lm w-cold) jrt fence))
                             ;; Refuted-premise ingress short-circuit (0 wire bytes!)
                             (dec-ref (weave-route-jepa-epistemic-request!
                                        (make-weave-jepa-routing-request req-b z-win #t 280)
                                        (list w-ten w-stl w-lm w-cold) jrt fence)))
                        (check (weave-jepa-route-decision-admitted? dec-ok) => #t)
                        (check (weave-jepa-route-decision-selected-worker-id dec-ok) => 'w-jepa-landmark)
                        (check (weave-jepa-route-decision-transport-sort dec-ok) => 'e-iso-jepa-pyramidal-landmark)
                        (check (weave-jepa-route-decision-cross-tenant-rejected dec-ok) => 1)
                        (check (weave-jepa-route-decision-stale-dred-rejected dec-ok) => 1)
                        (check (weave-jepa-route-decision-matched-landmark-id dec-ok) => "lm-win-28")
                        (check (fl> (weave-jepa-route-decision-gain-vs-block-blind dec-ok) 2.0) => #t)
                        (check (fl> (weave-jepa-route-decision-gain-vs-vllm-1d dec-ok) 3.0) => #t)
                        (check (weave-jepa-route-decision-admitted? dec-ref) => #f)
                        (check (weave-jepa-route-decision-premise-short-circuited? dec-ref) => #t)
                        (check (weave-jepa-route-decision-weave-epistemic-cost-bytes dec-ref) => 0)
                        ;; 4. Atomic 4-Store AGM DRed Epoch Revocation of clause 28!
                        (let* ((rev (edvm-retract-atomic-causal-epoch!
                                      28 jrt fence cal
                                      landmark-pyramid: pyr1
                                      ascent-fact-key: 8801
                                      seq-manifold: mf-t
                                      worker-states: (list (weave-jepa-epistemic-worker-epistemic-state w-lm))))
                               (pyr2 (atomic-dred-revocation-receipt-updated-pyramid rev))
                               (rt-culp (jepa-landmark-pyramid-route jrt pyr2 z-win fwht-radius: 280))
                               (rt-orth (jepa-landmark-pyramid-route jrt pyr2 z-orth fwht-radius: 280)))
                          (check (atomic-dred-revocation-receipt-new-dred-epoch rev) => 2)
                          (check (atomic-dred-revocation-receipt-ascent-retracted? rev) => #t)
                          (check (fx>= (atomic-dred-revocation-receipt-calibrator-excised-obs rev) 1) => #t)
                          (check (atomic-dred-revocation-receipt-calibrator-post-digest-u64 rev) => dig-pre)
                          (check (atomic-dred-revocation-receipt-stale-workers-flagged rev) => 1)
                          (check (atomic-dred-revocation-receipt-remaining-zombies rev) => 0)
                          ;; Culprit landmark 88 is dead (0 matches), orthogonal landmark 55 still recalls!
                          (check (null? (jepa-landmark-route-receipt-matched-landmarks rt-culp)) => #t)
                          (check (pair? (jepa-landmark-route-receipt-matched-landmarks rt-orth)) => #t)
                          ;; Re-routing after revocation rejects stale worker `w-lm` immediately!
                          (let ((dec-post (weave-route-jepa-epistemic-request!
                                            (make-weave-jepa-routing-request req-b z-win #f 280)
                                            (list w-lm) jrt fence)))
                            (check (weave-jepa-route-decision-admitted? dec-post) => #f)
                            (check (weave-jepa-route-decision-stale-dred-rejected dec-post) => 1)))))))
                (emmu-seq-release-all! seq-o)
                (emmu-seq-release-all! seq-t)
                (check (emmu-arena-live-blocks arena) => 0)
                (physical-elastic-moe-store-close! store)
                (emmu-arena-destroy! arena)
                (model-destroy! m)))))))))
