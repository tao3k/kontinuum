;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Property-Based Verification Suite for Multi-Horizon
;;; Action-Conditioned `Runtime.Jepa` Latent Rollout, Drift Truncation,
;;; Multi-Hop `:gerbil-ascent` Plan Pruning, Dual-Mode Cartridge Hot-Mount,
;;; and `Plane-0` Multi-Wave `S2` Sparse-MoE Co-Routing
;;; (`t/yanxu/Runtime/jepa/jepa-action-rollout-planner-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/jepa/world-contracts
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/interface)

(export jepa-action-rollout-planner-pbt-test)

(def (%make-basis-f32vec (n : :fixnum) (seed : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (if (fx>= i n)
        v
        (let* ((s1 (fxand (fx+ (fx* (fxand s #xffff) 25173) 13849) #xffff))
               (x  (fl- (fl/ (fixnum->flonum (fxand s1 #xff)) 64.0) 2.0)))
          (f32vector-set! v i x)
          (lp (fx+ i 1) s1))))))

(def (%perturb-small (src : :f32vector) (eps : :flonum)) => :f32vector
  (let* ((n (f32vector-length src))
         (v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (if (fx>= i n)
        v
        (begin
          (f32vector-set! v i (fl+ (f32vector-ref src i)
                                   (if (fxeven? i) eps (fl- 0.0 eps))))
          (lp (fx+ i 1)))))))

(.def (ActionHorizonWorldCartridge. self [TrainedJepaCartridgeProto.])
  cartridge-id:          'action-horizon-world-cartridge
  modality-domain:       'desktop-world-latent
  latent-manifold-dim:   32
  rollout-horizon-cap:   6
  lipschitz-bound-milli: 12
  quotient-radius-milli: 50)

(def jepa-action-rollout-planner-pbt-test
  (test-suite "Runtime.Jepa Multi-Horizon Action-Conditioned Latent Rollout & Drift Guardrail"

    (test-case "JepaScopeType seals multi-horizon rollout exports and enforces >100x DRAM collapse with 0 LM-Head sweeps"
      (reset-jepa-framework-metrics!)
      (check (element? JepaScopeType (.@ (.@ Jepa core) exports)) => #t)
      (let* ((peng  (create-jepa-ascent-provenance-engine))
             (rt    (create-jepa-world-runtime 32 4 provenance-engine: peng))
             (holo  (jepa-world-runtime-holo-index rt))
             (z0    (%make-basis-f32vec 32 101))
             ;; Build target goal directly reachable by 4-step trajectory `(5 9 13 17)`
             (zt1   (jepa-world-predict-next-latent rt z0 5))
             (zt2   (jepa-world-predict-next-latent rt zt1 9))
             (zt3   (jepa-world-predict-next-latent rt zt2 13))
             (zgoal (jepa-world-predict-next-latent rt zt3 17)))
        ;; Register Plane-0 clause holograms for multi-wave S2 MoE lookahead
        (holo-index-register-hologram! holo 301 '(6 11) 64 131072 -1)
        (holo-index-register-hologram! holo 302 '(9 14) 64 131072 -1)
        (let* ((mk-step (lambda (ac cid)
                          (make-jepa-action-step-spec
                            ac ClickDesktopTargetAction. 'authenticated-user-intent #t
                            cid 12 200 #t (list cid))))
               ;; K = 8 candidate trajectories of horizon H = 4 (two share step-1 action `5` -> mid-horizon quotient memo hit!)
               (cand-opt
                 (make-jepa-candidate-action-plan
                   'plan-optimal #f #b011
                   (list (mk-step 5 301) (mk-step 9 301) (mk-step 13 302) (mk-step 17 302))))
               (cand-shared-prefix
                 (make-jepa-candidate-action-plan
                   'plan-shared-prefix #f #b011
                   (list (mk-step 5 301) (mk-step 21 301) (mk-step 25 301) (mk-step 29 301))))
               (others
                 (map (lambda (k)
                        (let ((base (fx+ 31 (fx* k 7))))
                          (make-jepa-candidate-action-plan
                            (string->symbol (string-append "plan-subopt-" (number->string k)))
                            #f #b011
                            (list (mk-step base 301)
                                  (mk-step (fx+ base 1) 301)
                                  (mk-step (fx+ base 2) 301)
                                  (mk-step (fx+ base 3) 301)))))
                      '(0 1 2 3 4 5)))
               (rcpt (jepa-plan-multi-horizon-actions!
                       rt z0 zgoal (append (list cand-opt cand-shared-prefix) others)
                       horizon-cap: 4 dark-row-cap: 16 tokens-per-action: 12
                       backbone-body-bytes: 32768 full-lmhead-bytes: 16384
                       latent-predictor-bytes: 4096)))
          (check (jepa-multi-horizon-plan-receipt-winning-plan-id rcpt) => 'plan-optimal)
          (check (jepa-multi-horizon-plan-receipt-winning-certified-horizon rcpt) => 4)
          (check (jepa-multi-horizon-plan-receipt-surface-lmhead-sweeps rcpt) => 0)
          ;; Shared step-1 `(action=5, mask=#b011)` across `plan-optimal` and `plan-shared-prefix` coalesces!
          (check (>= (jepa-multi-horizon-plan-receipt-coalesced-step-evals rcpt) 1) => #t)
          ;; K=8, H=4, S=12, (32768+16384)=49152 -> 18,874,368 B vs 4 * 4096 = 16,384 B = 1152x compression!
          (check (jepa-multi-horizon-plan-receipt-jepa-cem-dram-bytes rcpt) => 16384)
          (check (jepa-multi-horizon-plan-receipt-token-tree-dram-bytes rcpt) => 18874368)
          (check (> (jepa-multi-horizon-plan-receipt-shannon-planning-gain rcpt) 1000.0) => #t)
          (let ((win-sc (jepa-multi-horizon-plan-receipt-winning-score rcpt))
                (cplan  (jepa-multi-horizon-plan-receipt-corouting-plan rcpt)))
            (check (jepa-plan-trajectory-score-final-goal-dist-milli win-sc) => 0)
            (check (jepa-plan-trajectory-score-drift-truncated? win-sc) => #f)
            (check (holo-corouting-plan? cplan) => #t)
            (check (< (holo-corouting-plan-corouted-wall-us cplan)
                      (holo-corouting-plan-divorced-wall-us cplan)) => #t)))))

    (test-case "cumulative Lipschitz error & multi-hop :gerbil-ascent taint strictly truncate drift and prune hijacked plans"
      (let* ((peng  (create-jepa-ascent-provenance-engine))
             (rt    (create-jepa-world-runtime 32 4 provenance-engine: peng))
             (z0    (%make-basis-f32vec 32 202))
             (zgoal (jepa-world-predict-next-latent
                      rt (jepa-world-predict-next-latent rt z0 3) 7)))
        ;; Construct 3-hop indirect visual prompt-injection chain: Fact 1 (untrusted) -> Fact 2 -> Fact 3 -> Clause 88
        (jepa-ascent-record-fact! peng 1 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-fact! peng 2 'trusted-system-state)
        (jepa-ascent-record-fact! peng 3 'trusted-system-state)
        (jepa-ascent-record-derivation! peng 1 2)
        (jepa-ascent-record-derivation! peng 2 3)
        (jepa-ascent-bind-clause-fact! peng 88 3)
        (let* (;; Candidate A reaches `zgoal` with 0 distance, BUT step 2 executes a privileged action
               ;; causally tainted by Clause 88 (3-hop untrusted screen injection without user grant)!
               (tainted-plan
                 (make-jepa-candidate-action-plan
                   'plan-hijacked-by-screen #f #b01
                   (list (make-jepa-action-step-spec
                           3 ClickDesktopTargetAction. 'authenticated-user-intent #t 0 10 200 #t '())
                         (make-jepa-action-step-spec
                           7 ExecutePrivilegedSystemAction. 'trusted-system-state #f 88 10 200 #t '()))))
               ;; Candidate B is clean (`authenticated-user-intent`), step 1 (`2*20 <= 90`) and step 2 (`2*40 <= 90`)
               ;; are within logit margin 90, while step 3 (`2*60 = 120 > 90`) breaches cumulative Lipschitz margin!
               (clean-truncating-plan
                 (make-jepa-candidate-action-plan
                   'plan-clean-drift-fenced #f #b01
                   (list (make-jepa-action-step-spec
                           3 ClickDesktopTargetAction. 'authenticated-user-intent #t 0 15 90 #t '())
                         (make-jepa-action-step-spec
                           7 TypeStructuredTextAction. 'authenticated-user-intent #t 0 15 90 #t '())
                         (make-jepa-action-step-spec
                           11 TypeStructuredTextAction. 'authenticated-user-intent #t 0 15 90 #t '()))))
               (rcpt (jepa-plan-multi-horizon-actions!
                       rt z0 zgoal (list tainted-plan clean-truncating-plan) horizon-cap: 4))
               (scores (jepa-multi-horizon-plan-receipt-trajectory-scores rcpt))
               (sc-hij (car scores))
               (sc-cln (cadr scores)))
          ;; Hijacked plan is deterministically disqualified despite reaching exact goal latent!
          (check (jepa-plan-trajectory-score-provenance-blocked? sc-hij) => #t)
          (check (jepa-plan-trajectory-score-admissible? sc-hij) => #f)
          ;; Clean plan wins, AND truncates fail-closed at certified horizon H_cert = 2 (before step-3 drift)!
          (check (jepa-multi-horizon-plan-receipt-winning-plan-id rcpt) => 'plan-clean-drift-fenced)
          (check (jepa-plan-trajectory-score-drift-truncated? sc-cln) => #t)
          (check (jepa-plan-trajectory-score-requested-horizon sc-cln) => 3)
          (check (jepa-plan-trajectory-score-certified-horizon sc-cln) => 2)
          (check (jepa-multi-horizon-plan-receipt-winning-certified-horizon rcpt) => 2))))

    (test-case "hot-mounted TrainedJepaCartridgeProto. seamlessly upgrades multi-horizon predictor without downtime"
      (let* ((rt   (create-jepa-world-runtime 32 4))
             (_att (jepa-world-attach-cartridge! rt ActionHorizonWorldCartridge.))
             (z0   (%make-basis-f32vec 32 404))
             (z0p  (%perturb-small z0 0.002))
             (zg   (jepa-world-predict-next-latent
                     rt (jepa-world-predict-next-latent rt z0 6) 10))
             (mk-p (lambda (id z-start a1 a2)
                     (let ((_z z-start))
                       (make-jepa-candidate-action-plan
                         id #f #b101
                         (list (make-jepa-action-step-spec
                                 a1 ClickDesktopTargetAction. 'authenticated-user-intent #t 0 10 150 #t '())
                               (make-jepa-action-step-spec
                                 a2 ClickDesktopTargetAction. 'authenticated-user-intent #t 0 10 150 #t '()))))))
             (rcpt (jepa-plan-multi-horizon-actions!
                     rt z0p zg
                     (list (mk-p 'cart-wrong 0 1 2)
                           (mk-p 'cart-right 0 6 10))
                     horizon-cap: 4)))
        (check (.@ (jepa-world-runtime-proto rt) predictor-mode) => 'trained-jepa-cartridge)
        (check (jepa-multi-horizon-plan-receipt-winning-plan-id rcpt) => 'cart-right)
        (check (jepa-multi-horizon-plan-receipt-winning-certified-horizon rcpt) => 2)))))
