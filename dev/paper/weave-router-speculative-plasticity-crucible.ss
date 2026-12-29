;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Zero-Copy `EMUU-KV` Speculative Epistemic Tree (`REQ-EDVM-30`), Standalone
;;; Top-Level `Router` (`Router.endogenous-substrate` + `Router.reasoning-lifecycle` +
;;; `Router.weave-fabric`, `REQ-EDVM-31`), and Online Frobenius-Bounded Taint-Immune
;;; `JEPA` World-Model Epistemic Plasticity (`REQ-EDVM-32`) Paper Crucible (< 400 LOC).

(import :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/contracts/semantic-scorer-capability
        :tao3k/kontinuum/std/contracts/ascent-effect-capability
        :tao3k/kontinuum/std/contracts/causal-expert-analyzer-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/wavefront/expert-trigger
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/reasoning-lifecycle/objects
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/objects)

(export run-live-weave-router-speculative-tree-and-online-plasticity-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%str-has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (and (fx<= (fx+ i nn) hn)
           (or (string=? (substring hay i (fx+ i nn)) needle)
               (lp (fx+ i 1)))))))

(def (run-live-weave-router-speculative-tree-and-online-plasticity-crucible)
  (let* ((dcap  (make-hermetic-host-block-device-capability))
         (obl5  (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (st-ok? #f) (st-gain 1.0)
         (rw-ok? #f) (wv-gain 1.0)
         (jp-ok? #f) (jp-drop-pct 0.0))
    ;; 1. Zero-Copy `EMUU-KV` Speculative Epistemic Tree (`REQ-EDVM-30`)
    (with-host-block-device-capability dcap
      (lambda ()
        (let* ((nl 3) (hdim 32) (moed 16) (nexp 4) (vsz 64)
               (m     (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGS" nexp 2 moed 0 vsz 4 20261291))
               (arena (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
               (_ssm  (emmu-arena-attach-ssm-pool!
                        arena 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
               (bank  (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 3))
               (store (create-physical-elastic-moe-store
                        nl nexp hdim moed eora-rank: 2 backing-path: "mem://paper-spec-tree.bin"))
               (seq-o (emmu-seq-create arena 16))
               (seq-t (emmu-seq-create arena 16))
               (mf-o  (attach-edvm-manifold! seq-o (create-edvm-seq-manifold 64 nl)))
               (mf-t  (attach-edvm-manifold! seq-t (create-edvm-seq-manifold 64 nl))))
          (physical-elastic-moe-bind-model-weights!
            store bank (model-prop m 'layers)
            layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
          (edvm-manifold-set-moe-residency-bank! mf-o bank)
          (edvm-manifold-set-moe-residency-bank! mf-t bank)
          (let lp ((xs '(2 5 7 11 13 17)) (p 0))
            (when (pair? xs)
              (forward-row-step! m seq-o p (car xs) #f #f 0 nl #f)
              (forward-row-step! m seq-t p (car xs) #f #f 0 nl #f)
              (lp (cdr xs) (fx+ p 1))))
          (let-values (((w0 _l0 f0) (forward-row-step! m seq-o 6 19 #f #t 0 nl #f)))
            (let-values (((w1 _l1 f1) (forward-row-step! m seq-o 7 w0 #f #t 0 nl #f)))
              (let-values (((w2 _l2 f2) (forward-row-step! m seq-o 8 w1 #f #t 0 nl #f))
                           ((rec-ok? _p _c) (edvm-recertify-speculative-tree-policy! obl5 8)))
                (let* ((tree (list (make-speculative-tree-node 0 -1 19 1 0 0 #f)
                                   (make-speculative-tree-node 1 0 (fxmodulo (fx+ w0 7) vsz) 2 0 0 #f)
                                   (make-speculative-tree-node 2 0 w0 3 0 0 #f)
                                   (make-speculative-tree-node 3 1 4  4 0 0 #f)
                                   (make-speculative-tree-node 4 1 9  5 0 0 #f)
                                   (make-speculative-tree-node 5 2 (fxmodulo (fx+ w1 11) vsz) 6 0 0 #f)
                                   (make-speculative-tree-node 6 2 w1 7 0 0 #f)))
                       (rcpt (edvm-verify-speculative-epistemic-tree! m seq-t 6 tree exact-0ulp?: #t)))
                  (set! st-gain (speculative-epistemic-tree-receipt-shannon-tree-gain rcpt))
                  (emmu-seq-release-all! seq-o)
                  (emmu-seq-release-all! seq-t)
                  (set! st-ok?
                    (and rec-ok?
                         (equal? (speculative-epistemic-tree-receipt-accepted-tokens rcpt) (list w0 w1 w2))
                         (equal? (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt) (list f0 f1 f2))
                         (fx= (speculative-epistemic-tree-receipt-neural-superwaves rcpt) 1)
                         (fx= (speculative-epistemic-tree-receipt-copied-prefix-kv-bytes rcpt) 0)
                         (fx= (speculative-epistemic-tree-receipt-leaked-cow-seqs rcpt) 0)
                         (fx= (emmu-arena-live-blocks arena) 0)
                         (fl> st-gain 2.5)))))))
          (physical-elastic-moe-store-close! store)
          (emmu-arena-destroy! arena)
          (model-destroy! m))))
    ;; 2. Standalone `Router` Plane: Zero-Hardcoding EN/ZH + Visual Endogenous Probing & `WEAVE` Fabric (`REQ-EDVM-31`)
    (with-host-block-device-capability dcap
      (lambda ()
        (with-causal-expert-analyzer-capability
          (make-causal-expert-analyzer-capability 'paper-wf-analyzer ascent-analyze-causal-experts)
          (lambda ()
            (let* ((nl 3) (hdim 32) (moed 16) (nexp 6) (vsz 64)
                   (m     (model-create-gqa-moe nl hdim 4 2 1 nexp 2 moed 0 vsz 4 20261295))
                   (arena (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m))))
                   (seq   (emmu-seq-create arena 12))
                   (mf    (attach-edvm-manifold! seq (create-edvm-seq-manifold 32 nl)))
                   (bank  (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: 3))
                   (store (create-physical-elastic-moe-store
                            nl nexp hdim moed eora-rank: 2 backing-path: "mem://paper-router.bin"))
                   (_bind (physical-elastic-moe-bind-model-weights!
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
                                (f32vector-set! v i (fl+ (f32vector-ref h-en i) (fl* 0.03 (flcos (exact->inexact i)))))
                                (lp (fx+ i 1)))) v))
                   (scap  (make-semantic-scorer-capability
                            'paper-decision-head
                            (lambda (_hd _ss st-s _qs _opts _pc _mt _tmp)
                              (let ((noise? (%str-has? st-s "闲聊天气")))
                                (values (if noise? 4 0)
                                        (if noise? '#f64(0.03 0.02 0.03 0.07 0.85) '#f64(0.84 0.04 0.03 0.06 0.03))
                                        '#f64(0.0) 0.1 0.15))))))
              (with-semantic-scorer-capability scap
                (lambda ()
                  (let* ((r-en (router-route-utterance-turn!
                                 rtr m seq 0 intent-id: 1
                                 utterance-text: "Prove lock-free queue linearizability."
                                 visual-tile-fvecs: (list (make-f32vector hdim 0.02))
                                 semantic-hidden: h-en use-live-semantic-router?: #t endorsed?: #t))
                         (_fw  (forward-row-step! m seq 0 7 #f #f 0 nl #f))
                         (r-ns (router-route-utterance-turn!
                                 rtr m seq 1 intent-id: 2 utterance-text: "今天顺便闲聊天气怎么样？"
                                 semantic-hidden: (make-f32vector hdim -0.8)
                                 use-live-semantic-router?: #t endorsed?: #f))
                         (r-zh (router-route-utterance-turn!
                                 rtr m seq 1 intent-id: 1 utterance-text: "请用归纳法证明该无锁队列的线性一致性。"
                                 semantic-hidden: h-zh use-live-semantic-router?: #t endorsed?: #t))
                         (lk4  (router-plan-and-prestage-think-subgoal!
                                 rtr m "sg-0" '(("sg-0" . "sg-4")) '() '() '(("sg-4" . 32768)) 4 h-en))
                         (ecap (router-make-ascent-think-effect-cap
                                 rtr active-clause-fn: (lambda (_t _v) 4) seq-manifold: mf))
                         (_thk (with-ascent-effect-dispatcher ecap
                                 (lambda ()
                                   (ascent-think-step-with-effects!
                                     (make-ascent-think-spec
                                       '((q lockfree true) (q blocking true))
                                       '() '((lockfree blocking)) '((q sound true))) '()))))
                         (sig  (router-compute-centered-spectral-sig256 h-en))
                         (infe '#((2 4) (3 5) (2 3)))
                         (req  (make-weave-routing-request
                                 "paper-weave-1" "tenant-a" #xA11CE01 'gqa-moe 7
                                 '(b3 b1 b2 b4) sig infe #f))
                         (wrks (list (make-weave-worker-node 'w-foreign "tenant-b" #xB0B0002 'gqa-moe 7
                                                             '(b1 b2 b3 b4) '(b3 b1 b2 b4) infe sig 0 8 #t)
                                     (make-weave-worker-node 'w-hetero "tenant-a" #xA11CE01 'mla-moe 7
                                                             '(b1 b2 b3 b4) '(b3 b1 b2 b4) infe sig 0 8 #t)
                                     (make-weave-worker-node 'w-vllm "tenant-a" #xA11CE01 'gqa-moe 7
                                                             '(b3) '(b3 b9) '#(() () ()) (make-u64vector 4 #xFFFF) 1 8 #t)
                                     (make-weave-worker-node 'w-weave "tenant-a" #xA11CE01 'gqa-moe 7
                                                             '(b1 b2 b3) '(b1 b2 b3) infe sig 0 8 #t)))
                         (wdec (weave-route-cluster-request! req wrks)))
                    (let-values (((ok1? _p1 _c1) (router-recertify-endogenous-policy! obl5 35))
                                 ((ok2? _p2 _c2) (weave-recertify-fabric-policy! obl5 2048)))
                      (set! wv-gain (weave-route-decision-weave-vs-vllm-shannon-gain wdec))
                      (set! rw-ok?
                        (and ok1? ok2?
                             (fx> (reasoning-router-turn-receipt-hot-reloaded-experts r-en) 0)
                             (reasoning-router-turn-receipt-residency-frozen? r-ns)
                             (fx= (reasoning-router-turn-receipt-evicted-task-experts r-ns) 0)
                             (reasoning-router-turn-receipt-cjk-clause-detected? r-zh)
                             (reasoning-router-turn-receipt-spectral-hologram-hit? r-zh)
                             (fx= (reasoning-subgoal-lookahead-receipt-speculative-gpu-bytes lk4) 0)
                             (edvm-manifold-clause-retracted? mf 4)
                             (eq? (weave-route-decision-selected-worker-id wdec) 'w-weave)
                             (fx= (weave-route-decision-cross-tenant-rejected wdec) 1)
                             (fx= (weave-route-decision-cross-arch-e-iso-rejected wdec) 1)
                             (fl> wv-gain 3.0)))))))
              (emmu-seq-release-all! seq)
              (physical-elastic-moe-store-close! store)
              (emmu-arena-destroy! arena)
              (model-destroy! m))))))
    ;; 3. Online Frobenius-Bounded Taint-Immune `JEPA` World-Model Plasticity (`REQ-EDVM-32`)
    (let* ((dim  16)
           (peng (create-jepa-ascent-provenance-engine))
           (jrt  (create-jepa-world-runtime dim 4 provenance-engine: peng))
           (mf   (create-edvm-seq-manifold 32 2))
           (cal  (create-online-jepa-epistemic-calibrator
                   jrt dim rank: 4 frobenius-cap: 1.20 learning-rate: 0.65 surprise-threshold: 0.05))
           (cref (create-online-jepa-epistemic-calibrator
                   jrt dim rank: 4 frobenius-cap: 1.20 learning-rate: 0.65 surprise-threshold: 0.05))
           (z0   (let ((v (make-f32vector dim 0.0)))
                   (let lp ((i 0))
                     (when (fx< i dim)
                       (f32vector-set! v i (fl* 0.2 (flsin (exact->inexact (fx+ i 1)))))
                       (lp (fx+ i 1)))) v))
           (base (jepa-world-predict-next-latent jrt z0 3))
           (zt   (let ((v (make-f32vector dim 0.0)))
                   (let lp ((i 0))
                     (when (fx< i dim)
                       (f32vector-set! v i (fl+ (f32vector-ref base i)
                                                (fl+ 0.22 (fl* 0.35 (f32vector-ref z0 i)))))
                       (lp (fx+ i 1)))) v))
           (m0   (edvm-online-jepa-prediction-mse cal z0 3 zt)))
      (jepa-ascent-record-fact! peng 300 'untrusted-screen-or-web-payload)
      (jepa-ascent-record-derivation! peng 300 301)
      (jepa-ascent-record-derivation! peng 301 302)
      (jepa-ascent-record-derivation! peng 302 303)
      (jepa-ascent-bind-clause-fact! peng 44 303)
      (let lp ((k 0))
        (when (fx< k 6)
          (edvm-online-jepa-observe-transition! cal z0 3 zt clause-id: 10 verified-deep-spine?: #t seq-manifold: mf)
          (lp (fx+ k 1))))
      (let* ((m1  (edvm-online-jepa-prediction-mse cal z0 3 zt))
             (z2  (make-f32vector dim -0.20))
             (t2  (jepa-world-predict-next-latent jrt z2 6))
             (_u2 (edvm-online-jepa-observe-transition! cal z2 6 t2 clause-id: 20 verified-deep-spine?: #t seq-manifold: mf))
             (_r2 (edvm-online-jepa-observe-transition! cref z2 6 t2 clause-id: 20 verified-deep-spine?: #t))
             (d-pre (edvm-online-jepa-adapter-digest-u64 cal))
             (rt  (edvm-online-jepa-observe-transition!
                    cal z0 3 (make-f32vector dim 99.0) clause-id: 44 verified-deep-spine?: #t seq-manifold: mf))
             (d-post (edvm-online-jepa-adapter-digest-u64 cal))
             (_ex (edvm-online-jepa-retract-clause-dred! cal 10 seq-manifold: mf))
             (d-exc (edvm-online-jepa-adapter-digest-u64 cal))
             (rs  (edvm-online-jepa-observe-transition!
                    cal (make-f32vector dim 5000.0) 5 (make-f32vector dim -9000.0)
                    clause-id: 21 verified-deep-spine?: #t)))
        (let-values (((ok3? _p3 _c3) (edvm-recertify-online-jepa-plasticity-policy! obl5 1.20)))
          (set! jp-drop-pct (if (fl> m0 0.0) (fl* 100.0 (fl/ (fl- m0 m1) m0)) 0.0))
          (set! jp-ok?
            (and ok3?
                 (fl> jp-drop-pct 70.0)
                 (online-jepa-calibration-receipt-taint-quarantined? rt)
                 (= d-pre d-post)
                 (= d-exc (edvm-online-jepa-adapter-digest-u64 cref))
                 (<= (online-jepa-calibration-receipt-bucket-frobenius-norm rs) 1.20001))))))
    (values st-ok? st-gain rw-ok? wv-gain jp-ok? jp-drop-pct)))
