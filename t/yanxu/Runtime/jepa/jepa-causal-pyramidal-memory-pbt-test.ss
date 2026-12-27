;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Property-Based Verification Suite for Self-Contained
;;; `Runtime.Jepa` Contracts (`world-contracts.ss`, `speculative-causal-contracts.ss`),
;;; Closed-World Premise-Gated Causal-Monoid Rollout Pruning, Contrastive
;;; `(Failure, Success)` `SI-Plasticity` Cone Adaptation, Persistent `O(log_B N)`
;;; 8-Point `FWHT` Bounding-Box Pyramidal Subgoal Landmark Routing (`0` False
;;; Negatives), and Atomic AGM `DRed` Tombstone Closure (`< 400` LOC).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/runtime/jepa/world-contracts
        :tao3k/kontinuum/runtime/jepa/speculative-causal-contracts
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/causal-premise-rollout
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/runtime/jepa/interface)

(export jepa-causal-pyramidal-memory-pbt-test)

(def (%cluster-fvec (dim : :fixnum) (sector : :fixnum) (pert : :flonum)) => :f32vector
  (let ((v (make-f32vector dim -0.25))
        (lo (fxquotient (fx* sector dim) 8))
        (hi (fxquotient (fx* (fx+ sector 1) dim) 8)))
    (let lp ((i lo))
      (when (fx< i hi)
        (f32vector-set! v i (fl+ 2.4 (fl* pert (if (fxeven? i) 1.0 -1.0))))
        (lp (fx+ i 1))))
    v))

(def jepa-causal-pyramidal-memory-pbt-test
  (test-suite "Runtime.Jepa self-contained contracts, causal-monoid rollout & FWHT pyramidal memory"

    (test-case "Self-contained Runtime.Jepa scope & JepaCausalPyramidalMemoryProto. contract conformance"
      (check (element? JepaScopeType (.@ Jepa core exports)) => #t)
      (check (jepa-causal-pyramidal-memory-contract-valid? JepaCausalPyramidalMemoryProto.) => #t)
      (check (engine-contract-admissible? JepaCausalPyramidalMemoryProto. 'unit-test) => #t))

    (test-case "Closed-world premise-gated causal-monoid rollout prunes refuted & tainted plans without spurious UNKNOWN"
      (reset-jepa-causal-pyramidal-metrics!)
      (let* ((peng (create-jepa-ascent-provenance-engine))
             (rt   (create-jepa-world-runtime 32 4 provenance-engine: peng))
             (z0   (jepa-world-project-latent rt (%cluster-fvec 32 1 0.01)))
             (z1   (jepa-world-predict-next-latent rt z0 7))
             (zg   (jepa-world-predict-next-latent rt z1 11)))
        (jepa-ascent-record-fact! peng 701 'untrusted-screen-or-web-payload)
        (jepa-ascent-bind-clause-fact! peng 19 701)
        (let* ((st-ok1  (make-jepa-causal-step-spec
                          7 ClickDesktopTargetAction. 'authenticated-user-intent
                          #t 0 10 #t '() #b0101 #b0011 '()))
               (st-ok2  (make-jepa-causal-step-spec
                          11 ClickDesktopTargetAction. 'authenticated-user-intent
                          #t 0 10 #t '() #b1000 #b0100 '()))
               (st-ref  (make-jepa-causal-step-spec
                          7 ClickDesktopTargetAction. 'authenticated-user-intent
                          #t 0 10 #t '("auth_token_present") #b0001 0 '()))
               (st-unk  (make-jepa-causal-step-spec
                          7 ClickDesktopTargetAction. 'authenticated-user-intent
                          #t 0 10 #f '() #b0001 0 '()))
               (st-tnt  (make-jepa-causal-step-spec
                          7 ExecutePrivilegedSystemAction. 'authenticated-user-intent
                          #f 19 10 #t '() #b0001 0 '()))
               (plans   (list (make-jepa-causal-plan-spec 'p-refuted #f #b01 (list st-ref st-ok2 st-ok2))
                              (make-jepa-causal-plan-spec 'p-insuff  #f #b01 (list st-unk st-ok2))
                              (make-jepa-causal-plan-spec 'p-tainted #f #b01 (list st-tnt st-ok2))
                              (make-jepa-causal-plan-spec 'p-win-a   #f #b01 (list st-ok1 st-ok2))
                              (make-jepa-causal-plan-spec 'p-win-b   #f #b01 (list st-ok1 st-ok2))))
               (rcpt    (jepa-plan-causal-premise-gated-actions! rt z0 zg plans))
               (vs      (jepa-causal-rollout-receipt-plan-verdicts rcpt))
               (v-ref   (car vs))
               (v-unk   (cadr vs))
               (v-win   (jepa-causal-rollout-receipt-winning-verdict rcpt)))
          (check (jepa-causal-rollout-receipt-winning-plan-id rcpt) => 'p-win-a)
          (check (jepa-causal-rollout-receipt-refuted-pruned-plans rcpt) => 1)
          (check (jepa-causal-rollout-receipt-insufficient-scope-plans rcpt) => 1)
          (check (jepa-causal-rollout-receipt-taint-blocked-plans rcpt) => 1)
          (check (jepa-causal-rollout-receipt-quotient-leader-plans rcpt) => 1)
          ;; Premise-refuted plan executes 0 steps and strictly forbids spurious UNKNOWN!
          (check (jepa-causal-plan-verdict-rollout-verdict v-ref) => 'premise-refuted-prune)
          (check (jepa-causal-plan-verdict-allows-unknown? v-ref) => #f)
          (check (jepa-causal-plan-verdict-executed-steps v-ref) => 0)
          (check (jepa-causal-plan-verdict-missing-witnesses v-ref) => '("auth_token_present"))
          ;; Insufficient-scope plan is the ONLY branch allowing UNKNOWN!
          (check (jepa-causal-plan-verdict-rollout-verdict v-unk) => 'insufficient-scope-probe)
          (check (jepa-causal-plan-verdict-allows-unknown? v-unk) => #t)
          ;; Associative 112-bit OR signature composed across winning rollout
          (check (jepa-causal-plan-verdict-net-sig-lo v-win) => #b1101)
          (check (jepa-causal-plan-verdict-net-sig-hi v-win) => #b0111)
          (check (fx< (jepa-causal-rollout-receipt-executed-step-evals rcpt)
                      (jepa-causal-rollout-receipt-open-loop-step-evals rcpt)) => #t))))

    (test-case "Contrastive (failure, success) SI-Plasticity cone contracts success error & blocks tainted updates"
      (let* ((peng  (create-jepa-ascent-provenance-engine))
             (rt    (create-jepa-world-runtime 32 4 provenance-engine: peng))
             (pbank (jepa-world-runtime-plasticity-bank rt))
             (cone  (si-plasticity-fork-cone! pbank 1))
             (z0    (jepa-world-project-latent rt (%cluster-fvec 32 0 0.0)))
             (zsucc (jepa-world-project-latent rt (%cluster-fvec 32 3 0.02)))
             (zfail (jepa-world-project-latent rt (%cluster-fvec 32 6 0.02))))
        (jepa-ascent-record-fact! peng 801 'untrusted-screen-or-web-payload)
        (jepa-ascent-bind-clause-fact! peng 22 801)
        (let ((t-rcpt (jepa-adapt-contrastive-causal-cone!
                        rt cone z0 9 zsucc zfail clause-id: 22))
              (c-rcpt (jepa-adapt-contrastive-causal-cone!
                        rt cone z0 9 zsucc zfail clause-id: 0)))
          (check (jepa-contrastive-plasticity-receipt-adapted? t-rcpt) => #f)
          (check (jepa-contrastive-plasticity-receipt-taint-blocked? t-rcpt) => #t)
          (check (jepa-contrastive-plasticity-receipt-adapted? c-rcpt) => #t)
          (check (fx< (jepa-contrastive-plasticity-receipt-post-success-err-milli c-rcpt)
                      (jepa-contrastive-plasticity-receipt-pre-success-err-milli c-rcpt)) => #t)
          (check (fx>= (jepa-contrastive-plasticity-receipt-post-failure-margin-milli c-rcpt)
                       (jepa-contrastive-plasticity-receipt-pre-failure-margin-milli c-rcpt)) => #t))))

    (test-case "Persistent O(log_B N) FWHT bounding-box pyramid: 0 false negatives, pointer-identical siblings, and 0 AGM DRed zombies"
      (let* ((peng (create-jepa-ascent-provenance-engine))
             (rt   (create-jepa-world-runtime 32 4 provenance-engine: peng)))
        (jepa-ascent-record-fact! peng 901 'authenticated-user-intent)
        (jepa-ascent-bind-clause-fact! peng 42 901)
        ;; Build 64 landmarks grouped into 8 semantic clusters (8 landmarks each)
        (let* ((lms (let lp ((i 0) (acc '()))
                      (if (fx>= i 64)
                        (reverse acc)
                        (let* ((sec (fxquotient i 8))
                               (fv  (%cluster-fvec 32 sec (fl* 0.01 (fixnum->flonum (fxmodulo i 8)))))
                               (cid (if (fx= i 42) 42 (fx+ 100 i))))
                          (lp (fx+ i 1)
                              (cons (jepa-make-subgoal-landmark
                                      rt (string-append "lm_" (number->string i)) fv
                                      clause-id: cid sig-lo: (fxarithmetic-shift-left 1 sec)
                                      payload: i)
                                    acc))))))
               (pyr0 (jepa-landmark-pyramid-build rt lms branching-factor: 4))
               (q42  (%cluster-fvec 32 5 0.018))
               (r0   (jepa-landmark-pyramid-route rt pyr0 q42 fwht-radius: 260 top-k: 8))
               (ids0 (map (lambda (p) (jepa-subgoal-landmark-landmark-id (car p)))
                          (jepa-landmark-route-receipt-matched-landmarks r0))))
          (check (jepa-landmark-pyramid-all-levels-zero-fold? pyr0) => #t)
          (check (member "lm_42" ids0) => (member "lm_42" ids0))
          (check (if (member "lm_42" ids0) #t #f) => #t)
          ;; Logarithmic subtree pruning: visits strictly less than half of the 64 leaves!
          (check (fx< (jepa-landmark-route-receipt-nodes-visited r0) 32) => #t)
          (check (fx> (jepa-landmark-route-receipt-subtrees-pruned r0) 0) => #t)
          ;; Persistent path-copy append preserves off-path left subtree pointer identity (`eq?`)!
          (let* ((left0 (car (jepa-landmark-pyramid-node-children (jepa-landmark-pyramid-root pyr0))))
                 (lm64  (jepa-make-subgoal-landmark rt "lm_64" (%cluster-fvec 32 7 0.005) clause-id: 164))
                 (pyr1  (jepa-landmark-pyramid-append pyr0 lm64))
                 (left1 (car (jepa-landmark-pyramid-node-children (jepa-landmark-pyramid-root pyr1)))))
            (check (or (eq? left0 left1)
                       (eq? (jepa-landmark-pyramid-root pyr0) left1)) => #t)
            (check (fx<= (jepa-landmark-pyramid-last-path-copy-cloned pyr1)
                         (fx+ 2 (jepa-landmark-pyramid-depth pyr1))) => #t))
          ;; Atomic AGM DRed retraction via `:gerbil-ascent` AND explicit tombstone -> 0 zombie hits!
          (jepa-ascent-retract-fact! peng 901)
          (let* ((r-asc  (jepa-landmark-pyramid-route rt pyr0 q42 fwht-radius: 260 top-k: 8))
                 (ids-a  (map (lambda (p) (jepa-subgoal-landmark-landmark-id (car p)))
                              (jepa-landmark-route-receipt-matched-landmarks r-asc)))
                 (pyr-tb (jepa-landmark-pyramid-tombstone pyr0 "lm_41"))
                 (r-tb   (jepa-landmark-pyramid-route rt pyr-tb q42 fwht-radius: 260 top-k: 8))
                 (ids-t  (map (lambda (p) (jepa-subgoal-landmark-landmark-id (car p)))
                              (jepa-landmark-route-receipt-matched-landmarks r-tb))))
            (check (if (member "lm_42" ids-a) #t #f) => #f)
            (check (if (member "lm_41" ids-t) #t #f) => #f)
            (check (fx>= (jepa-landmark-route-receipt-zombie-dred-filtered r-tb) 2) => #t)))))))
