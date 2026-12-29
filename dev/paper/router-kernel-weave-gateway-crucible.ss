;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `Router.kernel-superwave` (`Router x Kernel.STileLang` `256B` Superwave
;;; Co-Scheduler & Sub-Turn `<think>` Spectral Drift `WEAVE` Handoff, `REQ-EDVM-33`)
;;; and `WEAVE x Server` Zero-Trust Closed-Loop Self-Sharpening Epistemic Gateway
;;; (`REQ-EDVM-34`) Paper Crucible (`< 400 LOC`).

(import :tao3k/kontinuum/std/contracts/host-device-port-capability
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
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/kernel-superwave/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway)

(export run-live-router-kernel-superwave-and-weave-gateway-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-router-kernel-superwave-and-weave-gateway-crucible)
  (let* ((dcap    (make-hermetic-host-block-device-capability))
         (obl5    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (rks-ok? #f) (rks-gain 1.0)
         (wgw-ok? #f) (wgw-gain 1.0))
    ;; 1. `Router.kernel-superwave` (`REQ-EDVM-33`)
    (with-host-block-device-capability dcap
      (lambda ()
        (let* ((nl 2) (nexp 6) (hdim 32) (moed 32)
               (m    (model-create-gqa-moe nl hdim 4 2 1 nexp 2 moed 0 64 4 20261401))
               (expb (* 3 hdim moed 4))
               (q2b  (* 3 (elastic-slab-q2-bytes (quotient (* hdim moed) 32))))
               (eob  (* 3 (elastic-slab-eora-factor-bytes moed hdim 2 4)))
               (tape (make-u8vector (* 16 256) 0))
               (bank (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                       expert-bytes: expb q2-bytes: q2b eora-bytes: eob))
               (pst  (create-physical-elastic-moe-store
                       nl nexp hdim moed backing-path: "mem://paper-rks.bin" eora-rank: 2 ring-cap-bytes: 4096)))
          (physical-elastic-moe-bind-model-weights!
            pst bank (model-prop m 'layers)
            layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
          (intent-moe-enter-reasoning-phase! bank 1 'paper-superwave (vector '(2 3) '(2 3)))
          (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank 0 2))
          (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank 0 3))
          (let* ((c3? (and (router-certify-stile-router-0ulp? 'metal)
                           (router-certify-stile-router-0ulp? 'cuda)
                           (router-certify-stile-router-0ulp? 'ascend)))
                 (rn  (router-co-schedule-kernel-superwave! pst bank 0 '(2 3) 'metal tape group-sizes: '(1 1)))
                 (rw  (router-co-schedule-kernel-superwave! pst bank 0 '(2 3) 'cuda  tape group-sizes: '(16 16)))
                 (rg  (router-co-schedule-kernel-superwave!
                        pst bank 0 '(2 3) 'ascend tape group-sizes: '(4 4) grammar-constrained?: #t))
                 (sl2 (physical-elastic-moe-slab-ref pst 0 2)))
            (set! (physical-expert-slab-seal-valid? sl2) #f)
            (let ((rbad (router-co-schedule-kernel-superwave! pst bank 0 '(2 3) 'cuda tape group-sizes: '(4 4))))
              (set! (physical-expert-slab-seal-valid? sl2) #t)
              (let* ((m2   (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 64 4 20261409))
                     (bnk2 (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 4 expert-bytes: 65536))
                     (rtr2 (create-endogenous-substrate-router bnk2))
                     (h0   (make-f32vector hdim 0.75))
                     (h1   (let ((v (make-f32vector hdim 0.0)))
                             (let lp ((i 0))
                               (when (fx< i hdim)
                                 (f32vector-set! v i (if (even? i) -0.90 0.85))
                                 (lp (fx+ i 1)))) v))
                     (sig0 (router-compute-centered-spectral-sig256 h0)))
                (let-values (((e1 sig1 _h _d) (router-infer-endogenous-experts rtr2 m2 h1))
                             ((rec-ok? _p _c) (router-recertify-kernel-superwave-policy! obl5 42)))
                  (let* ((we (make-weave-worker-node 'worker-evil "tenant-attacker" #xCAFE 'hybrid-ssm-moe 1
                               '(101 102 103 104) '(101 102 103 104) e1 sig1 0 8 #t))
                         (wl (make-weave-worker-node 'worker-a "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                               '(101) '(101) (vector '() '()) sig0 2 8 #t))
                         (wp (make-weave-worker-node 'worker-b "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                               '(103 101 102) '(101 102 103) e1 sig1 0 8 #t))
                         (vw (router-evaluate-subturn-think-drift-and-handoff!
                               rtr2 m2 h1 sig0 8 piece-text: "转向远端热驻节点继续零拷贝推演。"
                               current-worker-id: 'worker-a weave-workers: (list we wl wp)
                               weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                               source-arch-sort: 'hybrid-ssm-moe model-epoch: 1
                               split-merkle-blks: '(102 103 101 104))))
                    (set! rks-gain (router-kernel-superwave-receipt-shannon-superwave-gain rw))
                    (set! rks-ok?
                      (and c3? rec-ok?
                           (eq? (router-kernel-superwave-receipt-compute-wave-path rn) 'asymmetric-vector-or-amx)
                           (eq? (router-kernel-superwave-receipt-compute-wave-path rw) 'ping-pong-matrix-or-cube)
                           (fx= (router-kernel-superwave-receipt-interstage-hbm-spill-bytes rw) 0)
                           (fx= (router-kernel-superwave-receipt-exact-dispatches rg) 2)
                           (not (router-kernel-superwave-receipt-admitted? rbad))
                           (fx= (router-kernel-superwave-receipt-tape-records-emitted rbad) 0)
                           (eq? (router-subturn-drift-verdict-action vw) 'handoff-to-weave-peer)
                           (eq? (router-subturn-drift-verdict-selected-worker-id vw) 'worker-b)
                           (< (router-subturn-drift-verdict-handoff-shannon-cost-bytes vw)
                              (router-subturn-drift-verdict-local-cold-reload-bytes vw))
                           (fl> rks-gain 50.0)))))
                (model-destroy! m2))))
          (physical-elastic-moe-store-close! pst)
          (model-destroy! m))))
    ;; 2. `WEAVE x Server` Zero-Trust Closed-Loop Self-Sharpening Gateway (`REQ-EDVM-34`)
    (with-host-block-device-capability dcap
      (lambda ()
        (let* ((nl 2) (hdim 32) (moed 16) (nexp 4) (vsz 64) (ldim 16)
               (m    (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed 0 vsz 4 20261451))
               (peng (create-jepa-ascent-provenance-engine))
               (jrt  (create-jepa-world-runtime ldim 4 provenance-engine: peng))
               (cal  (create-online-jepa-epistemic-calibrator
                       jrt ldim rank: 4 frobenius-cap: 1.25 learning-rate: 0.70 surprise-threshold: 0.04))
               (bank (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 3
                       expert-bytes: (* 3 hdim moed 4)))
               (pst  (create-physical-elastic-moe-store
                       nl nexp hdim moed eora-rank: 2 backing-path: "mem://paper-wgw.bin"))
               (rtr  (create-endogenous-substrate-router bank))
               (ar   (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
               (sig0 (make-u64vector 4 #x1234))
               (z0   (make-f32vector ldim 0.25))
               (zg   (jepa-world-predict-next-latent jrt z0 2))
               (zb   (jepa-world-predict-next-latent jrt z0 4))
               (d0m  (let lp ((i 0) (s 0.0))
                       (if (fx>= i ldim)
                         (inexact->exact (flround (fl* 1000.0 (fl/ s (exact->inexact ldim)))))
                         (let ((df (fl- (f32vector-ref zb i) (f32vector-ref zg i))))
                           (lp (fx+ i 1) (fl+ s (fl* df df)))))))
               (gw   (create-weave-epistemic-gateway
                       rtr cal backend: 'cuda confirm-turns: 2 calibrated-fe-cap: (fx+ d0m 35))))
          (when (not (fx= (model-ssm-decoupled m) 0))
            (emmu-arena-attach-ssm-pool! ar 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
          (physical-elastic-moe-bind-model-weights!
            pst bank (model-prop m 'layers)
            layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
          (weave-gateway-register-or-update-worker!
            gw (make-weave-worker-node 'worker-byz "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                 '(1 2 3 4) '(1 2 3 4) (vector '(2 3) '(2 3)) sig0 0 8 #t))
          (weave-gateway-register-or-update-worker!
            gw (make-weave-worker-node 'worker-healthy "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                 '(3 1 2) '(1 2 3) (vector '(2) '(2)) sig0 1 8 #t))
          (weave-gateway-quarantine-byzantine-worker! gw 'worker-byz)
          (jepa-ascent-record-fact! peng 500 'untrusted-screen-or-web-payload)
          (jepa-ascent-record-derivation! peng 500 501)
          (jepa-ascent-record-derivation! peng 501 502)
          (jepa-ascent-record-derivation! peng 502 503)
          (jepa-ascent-bind-clause-fact! peng 77 503)
          (let* ((zt (let ((v (make-f32vector ldim 0.0)))
                       (let lp ((i 0))
                         (when (fx< i ldim)
                           (let* ((bi (f32vector-ref zb i))
                                  (gi (f32vector-ref zg i))
                                  (sg (if (fl>= bi gi) 0.28 -0.28)))
                             (f32vector-set! v i (fl+ bi sg)))
                           (lp (fx+ i 1)))) v))
                 (so (emmu-seq-create ar 16))
                 (s1 (emmu-seq-create ar 16))
                 (s2 (emmu-seq-create ar 16))
                 (m1 (attach-edvm-manifold! s1 (create-edvm-seq-manifold 64 nl)))
                 (m2 (attach-edvm-manifold! s2 (create-edvm-seq-manifold 64 nl))))
            (edvm-manifold-set-moe-residency-bank! m1 bank)
            (edvm-manifold-set-moe-residency-bank! m2 bank)
            (let lp ((xs '(3 6 9 12)) (p 0))
              (when (pair? xs)
                (forward-row-step! m so p (car xs) #f #f 0 nl #f)
                (forward-row-step! m s1 p (car xs) #f #f 0 nl #f)
                (forward-row-step! m s2 p (car xs) #f #f 0 nl #f)
                (lp (cdr xs) (fx+ p 1))))
            (let-values (((w0 _l0 f0) (forward-row-step! m so 4 15 #f #t 0 nl #f)))
              (let-values (((w1 _l1 f1) (forward-row-step! m so 5 w0 #f #t 0 nl #f))
                           ((rec2? _p2 _c2) (weave-gateway-recertify-policy! obl5 3)))
                (let* ((tree (list (make-speculative-tree-node 0 -1 15 1 10 0 #f)
                                   (make-speculative-tree-node 1 0 (fxmodulo (fx+ w0 5) vsz) 4 10 0 #f)
                                   (make-speculative-tree-node 2 0 w0 2 10 0 #f)))
                       (r1 (weave-gateway-execute-closed-loop-turn!
                             gw m s1 4 weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                             split-merkle-blks: '(2 3 1 4) subgoal-key: 'lemma-alpha clause-id: 10
                             utterance-tokens: '(3 6) utterance-text: "执行闭环多分支代数推演。"
                             speculative-tree: tree initial-latent: z0 goal-latent: zg
                             verified-deep-latent: zt feedback-action-code: 4)))
                  (let lp ((k 0))
                    (when (fx< k 4)
                      (edvm-online-jepa-observe-transition! cal z0 4 zt clause-id: 10 verified-deep-spine?: #t)
                      (lp (fx+ k 1))))
                  (let* ((r2 (weave-gateway-execute-closed-loop-turn!
                               gw m s2 4 weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                               split-merkle-blks: '(2 3 1 4) subgoal-key: 'lemma-alpha clause-id: 10
                               utterance-tokens: '(3 6) utterance-text: "复用自锐化世界模型剪枝并结晶。"
                               speculative-tree: tree initial-latent: z0 goal-latent: zg
                               verified-deep-latent: zt feedback-action-code: 4))
                         (r3 (weave-gateway-execute-closed-loop-turn!
                               gw m s2 4 weave-tenant-id: "tenant-alpha" weave-domain-u64: #xBEEF
                               subgoal-key: 'lemma-alpha clause-id: 10
                               proposed-act: 'read-only-status-audit utterance-text: "查询当前引理状态？"
                               speculative-tree: tree)))
                    (set! wgw-gain (weave-closed-loop-turn-receipt-closed-loop-shannon-gain r3))
                    (weave-gateway-retract-premise-dred! gw 10 seq-manifold: m2)
                    (set! wgw-ok?
                      (and rec2?
                           (eq? (weave-closed-loop-turn-receipt-selected-worker-id r1) 'worker-healthy)
                           (equal? (weave-closed-loop-turn-receipt-accepted-tokens r1) (list w0 w1))
                           (equal? (weave-closed-loop-turn-receipt-accepted-logits-fnv64 r1) (list f0 f1))
                           (fx= (weave-closed-loop-turn-receipt-calibrated-jepa-pruned r2) 1)
                           (fx= (weave-closed-loop-turn-receipt-surviving-tree-nodes r2) 2)
                           (weave-closed-loop-turn-receipt-zero-wave-l0-hit? r3)
                           (fx= (weave-closed-loop-turn-receipt-neural-superwaves r3) 0)
                           (weave-closed-loop-turn-receipt-residency-frozen? r3)
                           (fx= (weave-epistemic-gateway-routed-to-quarantined gw) 0)
                           (fx= (weave-epistemic-gateway-cross-tenant-leaks gw) 0)
                           (fx= (weave-epistemic-gateway-stale-l0-hits gw) 0)
                           (fl> wgw-gain 100.0)))))))
            (emmu-seq-release-all! so)
            (emmu-seq-release-all! s1)
            (emmu-seq-release-all! s2))
          (emmu-arena-destroy! ar)
          (physical-elastic-moe-store-close! pst)
          (model-destroy! m))))
    (values rks-ok? rks-gain wgw-ok? wgw-gain)))
