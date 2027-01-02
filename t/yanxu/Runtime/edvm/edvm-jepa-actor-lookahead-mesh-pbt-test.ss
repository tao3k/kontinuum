;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP (`-:p4`) Adversarial & Property-Based Verification Suite for
;;; `Runtime.Edvm` Direct Zero-Bridge `N:M` Actor JEPA-Quotient Mesh &
;;; Proactive `H-JEPA` `Plane-0` Sparse-MoE Lookahead Residency
;;; (`t/yanxu/Runtime/edvm/edvm-jepa-actor-lookahead-mesh-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/hierarchical-plastic-world
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
        :tao3k/kontinuum/runtime/edvm/jepa-actor-lookahead-mesh
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-jepa-actor-lookahead-mesh-pbt-test)

(def (%copy-token-embed! (emb : :f32vector) (hdim : :fixnum) (src-tok : :fixnum) (dst-toks : :list))
  (for-each
    (lambda (dt)
      (let lp ((i 0))
        (when (fx< i hdim)
          (f32vector-set! emb (fx+ (fx* dt hdim) i)
                          (f32vector-ref emb (fx+ (fx* src-tok hdim) i)))
          (lp (fx+ i 1)))))
    dst-toks))

(def edvm-jepa-actor-lookahead-mesh-pbt-test
  (test-suite "Runtime.Edvm x Runtime.Jepa: Multi-Core N:M Actor JEPA Mesh & H-JEPA MoE Lookahead"

    (test-case "Sealed EdvmScopeType & M=12 lexically divergent tasks across N=4 SMP lanes coalesce into 3 leaders with 0-ULP parity"
      (reset-jepa-actor-mesh-metrics!)
      (check (element? EdvmScopeType (.@ (.@ Edvm core) exports)) => #t)
      (check (engine-contract-admissible? EdvmJepaActorLookaheadMeshProto. 'jepa-mesh-test) => #t)
      (let* ((nl 6) (hdim 32) (moed 16) (nexp 4) (vsz 64)
             (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSGSG" nexp 2 moed 0 vsz 4 20261288))
             (emb (model-prop m 'tok-embed))
             (_g1 (%copy-token-embed! emb hdim 10 '(11 12 13)))
             (_g2 (%copy-token-embed! emb hdim 20 '(21 22 23)))
             (_g3 (%copy-token-embed! emb hdim 30 '(31 32 33)))
             (jrt (create-jepa-world-runtime hdim 4))
             (slab-a (make-u8vector 64 17))
             (slab-b (make-u8vector 64 29))
             (cand-toks '(10 20 30 11 21 31 12 22 32 13 23 33))
             (tasks
               (let lp ((xs cand-toks) (aid 0) (acc '()))
                 (if (null? xs)
                   (reverse acc)
                   (let* ((tk (car xs))
                          (cm (cond ((fx< tk 18) #b001)
                                    ((fx< tk 28) #b010)
                                    (else        #b100))))
                     (lp (cdr xs) (fx+ aid 1)
                         (cons (make-jepa-actor-epistemic-task-spec
                                 aid (list slab-a slab-b) '(3 5) tk
                                 premise-clause-id: 1
                                 causal-support-mask: cm
                                 hydration-floats: (if (fx= (fxmodulo aid 4) 0) 128 0))
                               acc))))))
             ;; Ground-truth full `[0..6)` reference winners for each of the 12 tasks
             (ar-ref (emmu-arena-create 16 (max 1024 (model-kv-block-bytes m))))
             (ref-wins
               (map (lambda (tk)
                      (let ((sq (emmu-seq-create ar-ref 8)))
                        (forward-row-step! m sq 0 3 0 #f 0 nl #f)
                        (forward-row-step! m sq 1 5 0 #f 0 nl #f)
                        (let-values (((w _l _f) (forward-row-step! m sq 2 tk 0 #t 0 nl #f)))
                          (emmu-seq-release-all! sq)
                          w)))
                    cand-toks)))
        (let-values (((eq-0ulp? par-rcpt ser-rcpt)
                      (edvm-verify-jepa-actor-mesh-vs-serial-0ulp!
                        jrt m tasks worker-lanes: 4 probe-layers: 1)))
          (check eq-0ulp? => #t)
          (check (jepa-actor-mesh-receipt-worker-lanes par-rcpt) => 4)
          (check (jepa-actor-mesh-receipt-agent-tasks par-rcpt) => 12)
          (check (jepa-actor-mesh-receipt-quotient-leader-waves par-rcpt) => 3)
          (check (jepa-actor-mesh-receipt-quotient-coalesced-followers par-rcpt) => 9)
          ;; 12 * 1 + 3 * 5 = 27 actual layer evals vs 12 * 6 = 72 naive layer evals (`2.67x` total, `4.0x` trunk)
          (check (jepa-actor-mesh-receipt-actual-layer-evals par-rcpt) => 27)
          (check (jepa-actor-mesh-receipt-naive-layer-evals par-rcpt) => 72)
          (check (> (jepa-actor-mesh-receipt-layer-shannon-gain par-rcpt) 2.5) => #t)
          (check (> (jepa-actor-mesh-receipt-canonical-shannon-gain par-rcpt) 10.0) => #t)
          (check (jepa-actor-mesh-receipt-stale-l0-hits par-rcpt) => 0)
          (check (jepa-actor-mesh-receipt-linear-dma-double-frees par-rcpt) => 0)
          (check (jepa-actor-mesh-receipt-preempt-copied-bytes par-rcpt) => 0)
          (check (jepa-actor-mesh-receipt-meets-interactive-slo? par-rcpt) => #t)
          (let* ((rvec (jepa-actor-mesh-receipt-results-vec par-rcpt))
                 (wins (let lp ((i 0) (acc '()))
                         (if (fx>= i 12) (reverse acc)
                           (lp (fx+ i 1)
                               (cons (jepa-actor-agent-result-winner-token (vector-ref rvec i)) acc))))))
            (check (equal? wins ref-wins) => #t)))
        (emmu-arena-destroy! ar-ref)
        (model-destroy! m)))

    (test-case "Universal subgoal L0 short-circuit & wait-free OESTM DRed cross-lane revocation prevent stale L0 hits"
      (let* ((nl 4) (hdim 32) (vsz 64)
             (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" 4 2 16 0 vsz 4 20261289))
             (jrt (create-jepa-world-runtime hdim 4))
             (ar (emmu-arena-create 16 (max 1024 (model-kv-block-bytes m))))
             (sq (emmu-seq-create ar 8))
             (hbuf (make-f32vector hdim 0.0)))
        (forward-row-step! m sq 0 4 0 #f 0 nl #f)
        (forward-row-step! m sq 1 9 0 #f 0 1 #f hbuf)
        (emmu-seq-release-all! sq)
        (emmu-arena-destroy! ar)
        (let ((cap (jepa-export-universal-subgoal-capsule
                     jrt 'mesh-subgoal-cap hbuf 42
                     macro-certified-horizon: 3 micro-certified-horizon: 2)))
          (check (jepa-import-universal-subgoal-capsule! jrt cap) => #t)
          (let* ((tasks
                   (list
                     ;; Task 0: live premise clause 2 -> certified L0 universal subgoal short-circuit (`winner = 42`)
                     (make-jepa-actor-epistemic-task-spec
                       0 '() '(4) 9 premise-clause-id: 2 l0-capsule-key: 'mesh-subgoal-cap)
                     ;; Task 1: defeats premise clause 7 via OESTM TX & also queries `mesh-subgoal-cap` under clause 7 ->
                     ;; MUST NOT hit stale L0 (`stale-l0-hits == 0`, `dred-revoked-fallbacks == 1`)!
                     (make-jepa-actor-epistemic-task-spec
                       1 '() '(4) 9 premise-clause-id: 7 l0-capsule-key: 'mesh-subgoal-cap
                       oestm-defeat-clauses: '(7))))
                 (rcpt (edvm-run-jepa-actor-quotient-mesh! jrt m tasks worker-lanes: 2 probe-layers: 1))
                 (rv   (jepa-actor-mesh-receipt-results-vec rcpt))
                 (r0   (vector-ref rv 0))
                 (r1   (vector-ref rv 1)))
            (check (jepa-actor-mesh-receipt-l0-short-circuits rcpt) => 1)
            (check (jepa-actor-mesh-receipt-stale-l0-hits rcpt) => 0)
            (check (jepa-actor-mesh-receipt-dred-revoked-fallbacks rcpt) => 1)
            (check (jepa-actor-agent-result-l0-short-circuited? r0) => #t)
            (check (jepa-actor-agent-result-winner-token r0) => 42)
            (check (jepa-actor-agent-result-l0-short-circuited? r1) => #f)
            (check (jepa-actor-agent-result-dred-revoked-fallback? r1) => #t)
            (check (jepa-actor-agent-result-oestm-committed? r1) => #t)))
        (model-destroy! m)))

    (test-case "Proactive H-JEPA Plane-0 sparse-MoE lookahead collapses cold fallbacks to 0 & unloads on causal DRed retraction"
      (let* ((nl 4) (hdim 32) (moed 16) (nexp 6) (vsz 64)
             (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" nexp 2 moed 0 vsz 4 20261290))
             (_sig (model-set-moe-routing-kind! m 1))
             (layers (model-prop m 'layers))
             ;; Force MoE router top-2 selection onto non-BaseCore experts `4` and `5`
             (_bias (let llp ((l 0))
                      (when (fx< l nl)
                        (let ((rb (layer-weights-moe-router-bias (vector-ref layers l))))
                          (when (f32vector? rb)
                            (f32vector-set! rb 4 14.0)
                            (f32vector-set! rb 5 12.0)))
                        (llp (fx+ l 1)))))
             (exp-b (* 3 hdim moed 4))
             (ar (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m))))
             (sq-cold (emmu-seq-create ar 8))
             (sq-look (emmu-seq-create ar 8))
             (mf-cold (create-edvm-seq-manifold 32 nl))
             (mf-look (create-edvm-seq-manifold 32 nl))
             ;; Bank A (reactive without H-JEPA lookahead, `promote-threshold: 3` -> cold experts 4,5 trigger host fallbacks)
             (bank-cold (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                          expert-bytes: exp-b promote-threshold: 3 tau-tail-bps: 0))
             (csg-cold  (create-conformal-spacetime-governor tau-cert-mnats: 100 moe-bank: bank-cold))
             ;; Bank B (proactive H-JEPA lookahead pre-staging + `:gerbil-ascent` causal DRed hook)
             (bank-look (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                          expert-bytes: exp-b promote-threshold: 3 tau-tail-bps: 0))
             (csg-look  (create-conformal-spacetime-governor tau-cert-mnats: 100 moe-bank: bank-look))
             (peng      (create-jepa-ascent-provenance-engine))
             (jrt       (create-jepa-world-runtime hdim 4 provenance-engine: peng)))
        (edvm-manifold-set-moe-residency-bank! mf-cold bank-cold)
        (edvm-manifold-set-moe-residency-bank! mf-look bank-look)
        (attach-edvm-manifold! sq-cold mf-cold)
        (attach-edvm-manifold! sq-look mf-look)
        ;; Baseline reactive step without H-JEPA lookahead suffers cold `host-simd-fallbacks > 0`
        (let ((fb-before (intent-moe-bank-host-simd-fallbacks bank-cold)))
          (conformal-spacetime-step-wave! csg-cold m sq-cold 0 7 allow-subdepth?: #f)
          (check (> (fx- (intent-moe-bank-host-simd-fallbacks bank-cold) fb-before) 0) => #t))
        ;; Bind clean premise fact `901 -> clause 14` and multi-hop tainted fact `950 -> 951 -> clause 19`
        (jepa-ascent-record-fact! peng 901 'authenticated-user-intent)
        (jepa-ascent-bind-clause-fact! peng 14 901)
        (jepa-ascent-record-fact! peng 950 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-fact! peng 951 'trusted-system-state)
        (jepa-ascent-record-derivation! peng 950 951)
        (jepa-ascent-bind-clause-fact! peng 19 951)
        (let* ((z0  (make-f32vector hdim 0.35))
               (zm1 (jepa-world-predict-next-latent jrt z0 11))
               (zg  (jepa-world-predict-next-latent jrt zm1 15))
               (mk  (lambda (ac preds)
                      (make-jepa-action-step-spec
                        ac ClickDesktopTargetAction. 'authenticated-user-intent #t 0 10 200 #t preds)))
               (mac-cands
                 (list (make-jepa-candidate-action-plan
                         'mac-opt #f #b01 (list (mk 11 '(14 19)) (mk 15 '())))
                       (make-jepa-candidate-action-plan
                         'mac-sub #f #b01 (list (mk 3 '()) (mk 5 '())))))
               (mic-cands
                 (list (make-jepa-candidate-action-plan
                         'mic-opt #f #b01 (list (mk 11 '(14))))
                       (make-jepa-candidate-action-plan
                         'mic-sub #f #b01 (list (mk 2 '()) (mk 4 '())))))
               (lrcpt (edvm-stage-hjepa-moe-lookahead-and-step!
                        jrt csg-look mf-look m sq-look 0 7 z0 zg
                        mac-cands mic-cands '((14 . (4 5)) (19 . (2 3))))))
          ;; Tainted clause `19` is firewalled out; clean clause `14` pre-stages experts `(4 5)` across all 4 layers!
          (check (hjepa-moe-lookahead-wave-receipt-prestaged-clauses lrcpt) => '(14))
          (check (hjepa-moe-lookahead-wave-receipt-prestaged-reloads lrcpt) => 8)
          ;; Cold `host-simd-fallbacks` collapse to `0`!
          (check (hjepa-moe-lookahead-wave-receipt-wave-cold-fallbacks lrcpt) => 0)
          (check (hjepa-moe-lookahead-wave-receipt-ledger-conserved? lrcpt) => #t)
          (check (hjepa-moe-lookahead-wave-receipt-base-core-intact? lrcpt) => #t)
          ;; Preempting / retracting root fact `901` via `Runtime.Jepa` duplex rollback under live LeanPoo capability causally unloads all 8 speculative MoE slots!
          (check (intent-moe-layer-live-count bank-look 0) => 4)
          (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
            (lambda ()
              (jepa-duplex-preempt-and-rollback!
                jrt (make-f32vector 64 0.5) (make-f32vector 64 0.0)
                0 14 (lambda () (void)) superseded-fact-id: 901)))
          (check (intent-moe-layer-live-count bank-look 0) => 2)
          (check (conformal-spacetime-audit-base-core-invariance csg-look) => #t))
        (emmu-seq-release-all! sq-cold)
        (emmu-seq-release-all! sq-look)
        (emmu-arena-destroy! ar)
        (model-destroy! m)))))
