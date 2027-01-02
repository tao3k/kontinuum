;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Property-Based Verification Suite for Direct
;;; `Runtime.Edvm -> Runtime.Jepa` Causal-Monoid Premise-Refuted `H-JEPA`
;;; Self-Accelerating Session, Contrastive Cone World Adaptation, Beyond-SWA
;;; Pyramidal Landmark Canonical `EMUU-KV` Hydration (`0-ULP` Parity), and Atomic
;;; AGM `DRed` Tombstone Closure Across Landmarks & `L0` Crystals (`< 400` LOC).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
        :tao3k/kontinuum/runtime/edvm/duplex-epistemic-director
        :tao3k/kontinuum/runtime/edvm/self-accelerating-session
        :tao3k/kontinuum/runtime/edvm/jepa-causal-landmark-session
        :tao3k/kontinuum/runtime/edvm/interface)

(export jepa-causal-landmark-session-pbt-test)

(def (%sector-fvec (dim : :fixnum) (sec : :fixnum) (pert : :flonum)) => :f32vector
  (let ((v  (make-f32vector dim -0.20))
        (lo (fxquotient (fx* sec dim) 8))
        (hi (fxquotient (fx* (fx+ sec 1) dim) 8)))
    (let lp ((i lo))
      (when (fx< i hi)
        (f32vector-set! v i (fl+ 2.4 (fl* pert (if (fxeven? i) 1.0 -1.0))))
        (lp (fx+ i 1))))
    v))

(def jepa-causal-landmark-session-pbt-test
  (test-suite "Runtime.Edvm direct causal-monoid H-JEPA session & Beyond-SWA pyramidal KV hydration"

    (test-case "Sealed EdvmScopeType conformance & 1/5 LeanPoo selective recertification"
      (check (element? EdvmScopeType (.@ Edvm core exports)) => #t)
      (let ((cap  (make-native-leanpoo-proof-kernel-capability))
            (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((ok? pend cert) (edvm-recertify-jepa-causal-landmark-policy! obl5 320)))
              (check ok? => #t)
              (check pend => #b00001)
              (check cert => #b11111))))))

    (test-case "Closed-world premise refutation wakes 0 layers; Beyond-SWA pyramidal landmark hydrates canonical KV at 0-ULP; AGM DRed revokes landmark & L0 crystal"
      (reset-jepa-causal-landmark-metrics!)
      (let* ((nl   4) (hdim 32) (vsz 96) (tpb 4)
             (m    (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" 6 2 16 0 vsz tpb 20261401))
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
             (csg  (create-conformal-spacetime-governor tau-cert-mnats: 160))
             (dir  (create-duplex-epistemic-director jrt csg mf))
             (sess (create-self-accelerating-session dir sgpt))
             (cpool (emuu-canonical-pool-create))
             ;; Seed 24 distractor landmarks across sectors 0..5 so pyramid has depth >= 3
             (bg-lms (let lp ((i 0) (acc '()))
                       (if (fx>= i 24)
                         (reverse acc)
                         (lp (fx+ i 1)
                             (cons (jepa-make-subgoal-landmark
                                     jrt (string-append "bg_" (number->string i))
                                     (%sector-fvec hdim (fxmodulo i 6) 0.01)
                                     clause-id: (fx+ 200 i) payload: '())
                                   acc)))))
             (pyr0 (jepa-landmark-pyramid-build jrt bg-lms branching-factor: 4)))
        (for-each (lambda (s) (attach-edvm-manifold! s mf)) (list sq1 sq4))
        (jepa-ascent-record-fact! peng 601 'authenticated-user-intent)
        (jepa-ascent-bind-clause-fact! peng 9 601)
        ;; Prefill 8 canonical prefix tokens into `sq1` so `sq1` holds 2 full canonical KV blocks
        (let lp ((p 0))
          (when (fx< p 8)
            (forward-row-step! m sq1 p (fx+ 3 p) 0 #f 0 nl #f)
            (lp (fx+ p 1))))
        ;; Reference full-prefix decode at pos=8 tok=14 on `sq1` fork (2 completed canonical blocks [0..7])
        (let ((sq-ref (emmu-seq-fork sq1))
              (sq2    (edvm-seq-fork-with-manifold sq1))
              (sq3    (edvm-seq-fork-with-manifold sq1)))
          (let-values (((ref-wt _lg ref-fnv)
                        (forward-row-step! m sq-ref 8 14 0 #t 0 nl #f)))
            (let* ((z0    (jepa-world-project-latent jrt (%sector-fvec hdim 7 0.0)))
                   (zsucc (jepa-world-project-latent jrt (%sector-fvec hdim 7 0.02)))
                   (zfail (jepa-world-project-latent jrt (%sector-fvec hdim 2 0.02)))
                   (p-ref (edvm-build-causal-plan-from-transitions
                            'plan-refuted
                            (list (make-edvm-causal-transition-step
                                    7 ClickDesktopTargetAction.
                                    '("idle") '("deploying")
                                    '("prod_db") '("backup_snapshot_ok" "schema_lock_held")
                                    '("prod_db") '("backup_snapshot_ok")
                                    9 10 'authenticated-user-intent #t))))
                   ;; 1. All-refuted call wakes 0 neural layers and forbids spurious UNKNOWN!
                   (tr0   (edvm-step-causal-premise-hjepa-session!
                            sess m ar sq1 8 14 'causal-deploy z0 zsucc
                            (list p-ref) pyr0 cpool premise-clause: 9))
                   ;; 2. Supported plan + contrastive cone adaptation interns canonical KV landmark & crystallizes!
                   (p-ok  (edvm-build-causal-plan-from-transitions
                            'plan-supported
                            (list (make-edvm-causal-transition-step
                                    7 ClickDesktopTargetAction.
                                    '("idle") '("backup_snapshot_ok" "schema_lock_held")
                                    '("prod_db") '("backup_snapshot_ok" "schema_lock_held")
                                    '("prod_db") '("backup_snapshot_ok" "schema_lock_held")
                                    9 10 'authenticated-user-intent #t))
                            plasticity-cone: cone))
                   (tr1   (edvm-step-causal-premise-hjepa-session!
                            sess m ar sq1 8 14 'causal-deploy z0 zsucc
                            (list p-ref p-ok) pyr0 cpool
                            landmark-id: "lm_deploy_kv" premise-clause: 9
                            contrastive-cone: cone contrastive-action: 7
                            contrastive-success: zsucc contrastive-failure: zfail
                            tokens-per-block: tpb))
                   (pyr1  (edvm-causal-hjepa-turn-receipt-updated-pyramid tr1))
                   (tr2   (edvm-step-causal-premise-hjepa-session!
                            sess m ar sq2 8 14 'causal-deploy z0 zsucc
                            (list p-ok) pyr1 cpool premise-clause: 9))
                   (tr3   (edvm-step-causal-premise-hjepa-session!
                            sess m ar sq3 8 14 'causal-deploy z0 zsucc
                            (list p-ok) pyr1 cpool premise-clause: 9))
                   (wv1   (:- (edvm-causal-hjepa-turn-receipt-winning-verdict tr1)
                              jepa-causal-plan-verdict))
                   (q-par (jepa-causal-plan-verdict-terminal-latent wv1))
                   ;; 3. Hydrate canonical KV blocks [0..7] from pyramidal landmark into empty `sqh` -> 0-ULP parity at pos=8!
                   (hyd   (edvm-recall-pyramidal-landmark-and-hydrate-kv!
                            m ar sqh jrt pyr1 q-par 8 14 fwht-radius: 260 want-logits?: #t)))
              (check (edvm-causal-hjepa-turn-receipt-neural-layers-woken tr0) => 0)
              (check (edvm-causal-hjepa-turn-receipt-allows-unknown? tr0) => #f)
              (check (jepa-contrastive-plasticity-receipt-adapted?
                       (edvm-causal-hjepa-turn-receipt-contrastive-receipt tr1)) => #t)
              (check (edvm-causal-hjepa-turn-receipt-interned-slab-count tr1) => 2)
              (check (self-accelerating-turn-receipt-crystallized-l0?
                       (edvm-causal-hjepa-turn-receipt-session-receipt tr2)) => #t)
              (check (self-accelerating-turn-receipt-phase
                       (edvm-causal-hjepa-turn-receipt-session-receipt tr3)) => 'zero-wave-l0-hit)
              (check (edvm-causal-hjepa-turn-receipt-neural-layers-woken tr3) => 0)
              ;; Beyond-SWA canonical KV hydration achieves 0-ULP parity at O(log_B N) pyramid visits!
              (check (edvm-landmark-kv-hydration-receipt-matched-landmark-id hyd) => "lm_deploy_kv")
              (check (edvm-landmark-kv-hydration-receipt-hydrated-blocks hyd) => 2)
              (check (edvm-landmark-kv-hydration-receipt-winner-token hyd) => ref-wt)
              (check (edvm-landmark-kv-hydration-receipt-logits-fnv64 hyd) => ref-fnv)
              (check (fx< (jepa-landmark-route-receipt-nodes-visited
                            (edvm-landmark-kv-hydration-receipt-route-receipt hyd)) 18) => #t)
              ;; 4. Atomic AGM DRed revocation purges BOTH pyramidal landmark AND L0 crystal!
              (let-values (((pyr2 ov)
                            (edvm-retract-agm-dred-across-landmarks-and-crystals!
                              sess pyr1 9 fact-id: 601 landmark-id: "lm_deploy_kv")))
                (check (oestm-commit-verdict-committed? ov) => #t)
                (let* ((hyd2 (edvm-recall-pyramidal-landmark-and-hydrate-kv!
                               m ar sq4 jrt pyr2 q-par 8 14 fwht-radius: 260))
                       (tr4  (edvm-step-causal-premise-hjepa-session!
                               sess m ar sq4 0 14 'causal-deploy z0 zsucc
                               (list p-ok) pyr2 cpool premise-clause: 9)))
                  ;; After fact 601 retraction, clause 9 is DRed-retracted so rollout blocks & landmark returns #f!
                  (check (edvm-landmark-kv-hydration-receipt-matched-landmark-id hyd2) => #f)
                  (check (edvm-causal-hjepa-turn-receipt-neural-layers-woken tr4) => 0)
                  (let ((s4 (self-accelerating-session-step!
                              sess m sq4 0 14 'causal-deploy
                              (jepa-world-compute-universal-fwht-lanes q-par)
                              premise-clause: 9)))
                    (check (self-accelerating-turn-receipt-phase s4) => 'decrystallized-dred-fallback)
                    (check (self-accelerating-turn-receipt-stale-l0-hits s4) => 0))))))
          (for-each emmu-seq-release-all! (list sq-ref sq2 sq3)))
        (for-each emmu-seq-release-all! (list sq1 sq4 sqh))
        (check (emmu-arena-live-blocks ar) => 0)
        (emmu-arena-destroy! ar)
        (model-destroy! m)))))
