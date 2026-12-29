;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neuro-Algebraic Causal-Monoid Premise-Refuted `H-JEPA` Rollout,
;;; Contrastive `(Failure, Success)` Cone Plasticity, Zero-Lexical-Overlap
;;; `O(log_B N)` `FWHT` Pyramidal Beyond-SWA Canonical `EMUU-KV` Hydration (`0-ULP`),
;;; and Atomic AGM `DRed` Tombstone Closure Crucible
;;; (`dev/paper/jepa-causal-pyramidal-crucible.ss`, `< 400` LOC).

(import :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/pyramidal-monoid-directory-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/jepa-pyramidal-dred-memory
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
        :tao3k/kontinuum/runtime/edvm/duplex-epistemic-director
        :tao3k/kontinuum/runtime/edvm/self-accelerating-session
        :tao3k/kontinuum/runtime/edvm/jepa-causal-landmark-session)

(export run-live-jepa-causal-monoid-and-pyramidal-dred-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%sector-vec (dim : :fixnum) (sec : :fixnum) (pert : :flonum)) => :f32vector
  (let ((v  (make-f32vector dim -0.20))
        (lo (fxquotient (fx* sec dim) 8))
        (hi (fxquotient (fx* (fx+ sec 1) dim) 8)))
    (let lp ((i lo))
      (when (fx< i hi)
        (f32vector-set! v i (fl+ 2.4 (fl* pert (if (fxeven? i) 1.0 -1.0))))
        (lp (fx+ i 1))))
    v))

(def (run-live-jepa-causal-monoid-and-pyramidal-dred-crucible)
  (let ((obl5         (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
        (rollout-ok?  #f)
        (rollout-gain 1.0)
        (dred-ok?     #f))
    ;; 1. Live Premise-Refuted Causal-Monoid `H-JEPA` + Beyond-SWA Canonical `EMUU-KV` `0-ULP` Hydration
    (let* ((nl 4) (hdim 32) (vsz 96) (tpb 4)
           (m    (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" 6 2 16 0 vsz tpb 20261488))
           (lmh  (model-prop m 'lm-head))
           (_cal (let lp ((i 0))
                   (when (fx< i (fx* vsz hdim))
                     (let ((row (fxquotient i hdim)))
                       (f32vector-set! lmh i
                         (cond ((fx= row 6) (fl* 4.0 (flabs (f32vector-ref lmh i))))
                               ((fx< row 16) (fl* 0.5 (f32vector-ref lmh i)))
                               (else (fl* 0.05 (f32vector-ref lmh i))))))
                     (lp (fx+ i 1)))))
           (_vq  (model-attach-vocab-quotient! m '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 16))
           (bpb  (fxmax 1024 (model-kv-block-bytes m)))
           (ar   (emmu-arena-create 48 bpb))
           (sq1  (emmu-seq-create ar 8))
           (sq4  (emmu-seq-create ar 8))
           (sqh  (emmu-seq-create ar 8))
           (mf   (create-edvm-seq-manifold 24 nl))
           (sgpt (sgpt-plasticity-runtime-create hdim 4))
           (peng (create-jepa-ascent-provenance-engine))
           (jrt  (create-jepa-world-runtime hdim 4 provenance-engine: peng))
           (cone (si-plasticity-fork-cone! (jepa-world-runtime-plasticity-bank jrt) 1))
           (dir  (create-duplex-epistemic-director
                   jrt (create-conformal-spacetime-governor tau-cert-mnats: 160) mf))
           (sess (create-self-accelerating-session dir sgpt))
           (cpool (emuu-canonical-pool-create))
           (bg   (let lp ((i 0) (acc '()))
                   (if (fx>= i 24) (reverse acc)
                       (lp (fx+ i 1)
                           (cons (jepa-make-subgoal-landmark
                                   jrt (string-append "bg_" (number->string i))
                                   (%sector-vec hdim (fxmodulo i 6) 0.01)
                                   clause-id: (fx+ 200 i) payload: '())
                                 acc)))))
           (pyr0 (jepa-landmark-pyramid-build jrt bg branching-factor: 4)))
      (for-each (lambda (s) (attach-edvm-manifold! s mf)) (list sq1 sq4))
      (jepa-ascent-record-fact! peng 611 'authenticated-user-intent)
      (jepa-ascent-bind-clause-fact! peng 9 611)
      (let lp ((p 0))
        (when (fx< p 8) (forward-row-step! m sq1 p (fx+ 3 p) 0 #f 0 nl #f) (lp (fx+ p 1))))
      (let ((sq-ref (emmu-seq-fork sq1))
            (sq2    (edvm-seq-fork-with-manifold sq1))
            (sq3    (edvm-seq-fork-with-manifold sq1)))
        (let-values (((ref-wt _lg ref-fnv) (forward-row-step! m sq-ref 8 14 0 #t 0 nl #f))
                     ((rec-ok? _p _c) (edvm-recertify-jepa-causal-landmark-policy! obl5 320)))
          (let* ((z0    (jepa-world-project-latent jrt (%sector-vec hdim 7 0.0)))
                 (zsucc (jepa-world-project-latent jrt (%sector-vec hdim 7 0.02)))
                 (zfail (jepa-world-project-latent jrt (%sector-vec hdim 2 0.02)))
                 (mkst  (lambda (req obs)
                          (make-edvm-causal-transition-step
                            7 ClickDesktopTargetAction. '("idle") obs
                            '("prod_db") req '("prod_db") obs
                            9 10 'authenticated-user-intent #t)))
                 (p-ref (edvm-build-causal-plan-from-transitions
                          'p-ref (list (mkst '("snap_ok" "lock_held") '("snap_ok")))))
                 (p-r2  (edvm-build-causal-plan-from-transitions
                          'p-r2 (list (mkst '("snap_ok" "quorum_ok") '("snap_ok")))))
                 (p-ok  (edvm-build-causal-plan-from-transitions
                          'p-ok (list (mkst '("snap_ok" "lock_held") '("snap_ok" "lock_held")))
                          plasticity-cone: cone))
                 (tr0   (edvm-step-causal-premise-hjepa-session!
                          sess m ar sq1 8 14 'paper-causal z0 zsucc
                          (list p-ref p-r2) pyr0 cpool premise-clause: 9))
                 (tr1   (edvm-step-causal-premise-hjepa-session!
                          sess m ar sq1 8 14 'paper-causal z0 zsucc
                          (list p-ref p-r2 p-ok) pyr0 cpool
                          landmark-id: "paper_lm_kv" premise-clause: 9
                          contrastive-cone: cone contrastive-action: 7
                          contrastive-success: zsucc contrastive-failure: zfail
                          tokens-per-block: tpb))
                 (pyr1  (edvm-causal-hjepa-turn-receipt-updated-pyramid tr1))
                 (tr2   (edvm-step-causal-premise-hjepa-session!
                          sess m ar sq2 8 14 'paper-causal z0 zsucc
                          (list p-ok) pyr1 cpool premise-clause: 9))
                 (tr3   (edvm-step-causal-premise-hjepa-session!
                          sess m ar sq3 8 14 'paper-causal z0 zsucc
                          (list p-ok) pyr1 cpool premise-clause: 9))
                 (q-par (jepa-causal-plan-verdict-terminal-latent
                          (:- (edvm-causal-hjepa-turn-receipt-winning-verdict tr1)
                              jepa-causal-plan-verdict)))
                 (hyd   (edvm-recall-pyramidal-landmark-and-hydrate-kv!
                          m ar sqh jrt pyr1 q-par 8 14 fwht-radius: 260 want-logits?: #t)))
            (set! rollout-gain
              (jepa-causal-rollout-receipt-shannon-rollout-gain
                (edvm-causal-hjepa-turn-receipt-rollout-receipt tr1)))
            (let-values (((pyr2 ov)
                          (edvm-retract-agm-dred-across-landmarks-and-crystals!
                            sess pyr1 9 fact-id: 611 landmark-id: "paper_lm_kv")))
              (let ((hyd2 (edvm-recall-pyramidal-landmark-and-hydrate-kv!
                            m ar sq4 jrt pyr2 q-par 8 14 fwht-radius: 260))
                    (s4   (self-accelerating-session-step!
                            sess m sq4 0 14 'paper-causal
                            (jepa-world-compute-universal-fwht-lanes q-par)
                            premise-clause: 9)))
                (set! rollout-ok?
                  (and rec-ok?
                       (fx= (edvm-causal-hjepa-turn-receipt-neural-layers-woken tr0) 0)
                       (not (edvm-causal-hjepa-turn-receipt-allows-unknown? tr0))
                       (jepa-contrastive-plasticity-receipt-adapted?
                         (edvm-causal-hjepa-turn-receipt-contrastive-receipt tr1))
                       (self-accelerating-turn-receipt-crystallized-l0?
                         (edvm-causal-hjepa-turn-receipt-session-receipt tr2))
                       (eq? (self-accelerating-turn-receipt-phase
                              (edvm-causal-hjepa-turn-receipt-session-receipt tr3))
                            'zero-wave-l0-hit)
                       (fx= (edvm-landmark-kv-hydration-receipt-winner-token hyd) ref-wt)
                       (= (edvm-landmark-kv-hydration-receipt-logits-fnv64 hyd) ref-fnv)
                       (fx< (jepa-landmark-route-receipt-nodes-visited
                              (edvm-landmark-kv-hydration-receipt-route-receipt hyd)) 18)
                       (oestm-commit-verdict-committed? ov)
                       (not (edvm-landmark-kv-hydration-receipt-matched-landmark-id hyd2))
                       (eq? (self-accelerating-turn-receipt-phase s4) 'decrystallized-dred-fallback)
                       (fx= (self-accelerating-turn-receipt-stale-l0-hits s4) 0)
                       (fl>= rollout-gain 3.0)))))))
        (for-each emmu-seq-release-all! (list sq-ref sq2 sq3)))
      (for-each emmu-seq-release-all! (list sq1 sq4 sqh))
      (emmu-arena-destroy! ar)
      (model-destroy! m))
    ;; 2. Live Direct `InferenceContext` Zero-Lexical-Overlap Paraphrase Recall & AGM `DRed` Scrub
    (let* ((peng (create-jepa-ascent-provenance-engine))
           (jrt  (create-jepa-world-runtime 32 4 provenance-engine: peng))
           (mem  (ics-create-jepa-dual-pyramidal-memory jrt branching-factor: 4)))
      (let lp ((i 0))
        (when (fx< i 32)
          (let* ((sec (fxquotient i 4))
                 (fv  (%sector-vec 32 sec (fl* 0.01 (fixnum->flonum (fxmodulo i 4)))))
                 (txt (if (fx= i 21)
                        "cluster tls rotation secret_vault_k9x quorum"
                        (string-append "bg_unit_" (number->string i))))
                 (pr  (if (fx= i 21) '("quorum_ready") (list (string-append "p_" (number->string i)))))
                 (fc  (if (fx= i 21) '(("vault_secret" "secret_vault_k9x")) '())))
            (ics-ingest-jepa-causal-episode!
              mem (string-append "ep_" (number->string i)) "prod_cluster" txt fv
              observed-predicates: pr entity-facts: fc
              clause-id: (fx+ 100 i) fact-id: (fx+ 500 i) valid-ts: (fx+ 1700000000 i))
            (lp (fx+ i 1)))))
      (let* ((q-cjk "集群证书仲裁状态")
             (q-fv  (%sector-vec 32 5 0.012))
             (r0    (ics-route-jepa-dual-pyramidal-query
                      mem q-cjk q-fv scope-atoms: '("prod_cluster")
                      required-predicates: '("quorum_ready") fwht-radius: 260 top-k: 6))
             (_ret  (ics-retract-jepa-agm-dred-entity!
                      mem "vault_secret" deleted-value: "secret_vault_k9x" valid-ts: 1700000999))
             (r1    (ics-route-jepa-dual-pyramidal-query
                      mem q-cjk q-fv scope-atoms: '("prod_cluster")
                      required-predicates: '("quorum_ready") fwht-radius: 260 top-k: 6))
             (org-s (ics-render-jepa-pyramidal-dred-org mem)))
        (set! dred-ok?
          (and (null? (ics-jepa-dual-route-receipt-structural-hit-ids r0))
               (if (member "ep_21" (ics-jepa-dual-route-receipt-latent-paraphrase-ids r0)) #t #f)
               (fx< (ics-jepa-dual-route-receipt-landmark-nodes-visited r0) 20)
               (eq? (closed-world-premise-receipt-verdict
                      (ics-jepa-dual-route-receipt-premise-receipt r0)) 'supported)
               (not (member "ep_21" (ics-jepa-dual-route-receipt-latent-paraphrase-ids r1)))
               (eq? (closed-world-premise-receipt-verdict
                      (ics-jepa-dual-route-receipt-premise-receipt r1)) 'premise-refuted)
               (if (string-contains org-s "RETRACTED") #t #f)
               (not (string-contains org-s "secret_vault_k9x"))))))
    (values rollout-ok? rollout-gain dred-ok?)))
