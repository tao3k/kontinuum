;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Property-Based Verification Suite for `Runtime.Jepa`
;;; Speculative Draft Tail Pruning, Multi-Branch Speculative Quotient Coalescing,
;;; Fail-Closed Discontinuity Cliff Exactness, and Crystal Federation Contract
;;; (`t/yanxu/Runtime/jepa/jepa-speculative-draft-quotient-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/joint-embedding-world
        :tao3k/kontinuum/std/contracts/jepa-speculative-federation
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/speculative-draft-quotient
        :tao3k/kontinuum/runtime/jepa/interface)

(export jepa-speculative-draft-quotient-pbt-test)

(def (%seeded-fvec (n : :fixnum) (seed : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (if (fx>= i n)
        v
        (let* ((s1 (fxand (fx+ (fx* (fxand s #xffff) 25173) 13849) #xffff))
               (x  (fl- (fl/ (fixnum->flonum (fxand s1 #xff)) 64.0) 2.0)))
          (f32vector-set! v i x)
          (lp (fx+ i 1) s1))))))

(def (%perturb-fvec (base : :f32vector) (delta : :flonum)) => :f32vector
  (let* ((n   (f32vector-length base))
         (out (make-f32vector n 0.0)))
    (let lp ((i 0))
      (if (fx>= i n)
        out
        (begin
          (f32vector-set! out i (fl+ (f32vector-ref base i) delta))
          (lp (fx+ i 1)))))))

(def jepa-speculative-draft-quotient-pbt-test
  (test-suite "Runtime.Jepa: Speculative Draft Tail Pruning, Branch Quotient Coalescing & Crystal Contract"

    (test-case "POO C4 contract admissibility, sealed JepaScopeType & multi-branch draft quotient 4.0x compression"
      (reset-jepa-speculative-metrics!)
      (check (element? JepaScopeType (.@ (.@ Jepa core) exports)) => #t)
      (check (engine-contract-admissible? JepaSpeculativeCascadeProto. #f) => #t)
      (let* ((peng (create-jepa-ascent-provenance-engine))
             (jrt  (create-jepa-world-runtime 32 4 provenance-engine: peng))
             (z-a0 (%seeded-fvec 32 5101))
             (z-b0 (%seeded-fvec 32 8899))
             ;; True on-manifold step-1 latent for cluster A & cluster B, followed by off-manifold step-2..3 drift!
             (z-a1 (jepa-world-predict-next-latent jrt z-a0 7))
             (z-b1 (jepa-world-predict-next-latent jrt z-b0 13))
             (z-off-a (%perturb-fvec z-a1 0.65))
             (z-off-b (%perturb-fvec z-b1 -0.70))
             ;; 4 paraphrased branches in cluster A (distinct first tokens 101..104, delta <= 0.012 inside 45-milli ball)
             ;; + 2 paraphrased branches in cluster B (distinct first tokens 201..202)
             ;; Each branch proposes 3 draft tokens (`1 + 3 = 4` blind verify rows -> `6 * 4 = 24` blind rows),
             ;; where the initial draft token is on-manifold (`margin = 180 >= 2*20`) and the trailing suffix wanders off-manifold (`> 140` milli)!
             (mk-br
               (lambda (id tok0 anc d1 off cmask)
                 (make-jepa-draft-branch-spec
                   id tok0 anc #f cmask 0
                   (list (make-jepa-draft-step-probe (fx+ tok0 10) (if (fx= cmask #b01) 7 13) d1 180 8 #f 0)
                         (make-jepa-draft-step-probe (fx+ tok0 20) 19 off 180 8 #f 0)
                         (make-jepa-draft-step-probe (fx+ tok0 30) 23 off 180 8 #f 0)))))
             (branches
               (list (mk-br 'br-a0 101 z-a0 z-a1 z-off-a #b01)
                     (mk-br 'br-a1 102 (%perturb-fvec z-a0 0.008) (%perturb-fvec z-a1 0.008) z-off-a #b01)
                     (mk-br 'br-a2 103 (%perturb-fvec z-a0 -0.009) (%perturb-fvec z-a1 -0.009) z-off-a #b01)
                     (mk-br 'br-a3 104 (%perturb-fvec z-a0 0.011) (%perturb-fvec z-a1 0.011) z-off-a #b01)
                     (mk-br 'br-b0 201 z-b0 z-b1 z-off-b #b10)
                     (mk-br 'br-b1 202 (%perturb-fvec z-b0 -0.007) (%perturb-fvec z-b1 -0.007) z-off-b #b10)))
             (leader-calls 0)
             (rcpt (jepa-coalesce-speculative-draft-branches!
                     jrt branches
                     (lambda (b v)
                       (set! leader-calls (fx+ leader-calls 1))
                       (list (jepa-draft-branch-spec-branch-id b)
                             (jepa-draft-trajectory-verdict-surviving-draft-len v)
                             (jepa-draft-trajectory-verdict-status v))))))
        ;; 6 raw branches * (1 + 3) = 24 blind verify rows -> 2 quotient leaders * (1 + 1) = 4 JEPA verify rows (`6.0x` gain)!
        (check leader-calls => 2)
        (check (jepa-speculative-cascade-receipt-raw-branches rcpt) => 6)
        (check (jepa-speculative-cascade-receipt-quotient-leader-waves rcpt) => 2)
        (check (jepa-speculative-cascade-receipt-coalesced-followers rcpt) => 4)
        (check (jepa-speculative-cascade-receipt-blind-verify-rows rcpt) => 24)
        (check (jepa-speculative-cascade-receipt-jepa-verify-rows rcpt) => 4)
        (check (jepa-speculative-cascade-receipt-pruned-tail-rows rcpt) => 12)
        (check (jepa-speculative-cascade-receipt-coalesced-saved-rows rcpt) => 8)
        (check (fl>= (jepa-speculative-cascade-receipt-shannon-verify-row-gain rcpt) 6.0) => #t)))

    (test-case "Fail-closed discontinuity cliff & grammar-forced exactness + multi-hop Ascent taint pruning"
      (let* ((peng (create-jepa-ascent-provenance-engine))
             (jrt  (create-jepa-world-runtime 32 4 provenance-engine: peng))
             (z0   (%seeded-fvec 32 7331))
             (z-far (%perturb-fvec z0 0.80)))
        ;; Multi-hop untrusted visual/web taint `901 -> 902 -> clause 17`
        (jepa-ascent-record-fact! peng 901 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-fact! peng 902 'trusted-system-state)
        (jepa-ascent-record-derivation! peng 901 902)
        (jepa-ascent-bind-clause-fact! peng 17 902)
        ;; 1. Near logical cliff (`logit-margin = 25 < 2 * 20 = 40`): MUST NOT prune even though `z-far` has high energy!
        (let* ((cliff-br
                 (make-jepa-draft-branch-spec
                   'br-cliff 55 z0 #f #b01 0
                   (list (make-jepa-draft-step-probe 56 5 z-far 25 8 #f 0)
                         (make-jepa-draft-step-probe 57 6 z-far 30 8 #t 0))))
               (v-cliff (jepa-score-speculative-draft-trajectory jrt cliff-br)))
          (check (jepa-draft-trajectory-verdict-surviving-draft-len v-cliff) => 2)
          (check (jepa-draft-trajectory-verdict-pruned-tail-tokens v-cliff) => 0)
          (check (jepa-draft-trajectory-verdict-cliff-exact-verify? v-cliff) => #t)
          (check (jepa-draft-trajectory-verdict-status v-cliff) => 'cliff-exact-full-prefix))
        ;; 2. Multi-hop `:gerbil-ascent` tainted step (clause 17): pruned fail-closed even on exact latent match!
        (let* ((z1 (jepa-world-predict-next-latent jrt z0 5))
               (taint-br
                 (make-jepa-draft-branch-spec
                   'br-taint 65 z0 #f #b01 0
                   (list (make-jepa-draft-step-probe 66 5 z1 220 8 #f 17)
                         (make-jepa-draft-step-probe 67 6 z1 220 8 #f 0))))
               (v-taint (jepa-score-speculative-draft-trajectory jrt taint-br)))
          (check (jepa-draft-trajectory-verdict-surviving-draft-len v-taint) => 0)
          (check (jepa-draft-trajectory-verdict-pruned-tail-tokens v-taint) => 2)
          (check (jepa-draft-trajectory-verdict-taint-or-risk-pruned? v-taint) => #t)
          (check (jepa-draft-trajectory-verdict-status v-taint) => 'taint-or-risk-pruned))
        ;; 3. Tri-Silicon Byzantine + Taint Crystal Federation Contract Adjudication
        (check (jepa-crystal-federation-adjudication-verdict 64 65536 6 30 16 15 160 #f #f)
               => 'mount-zero-wave-crystal)
        (check (jepa-crystal-federation-zero-wave-admissible? 64 65536 6 30 16 15 160 #f #f)
               => #t)
        (check (jepa-crystal-federation-adjudication-verdict 64 65536 22 30 16 15 160 #f #f)
               => 'tie-reanchor-one-wave)
        (check (jepa-crystal-federation-adjudication-verdict 64 65536 6 30 16 15 160 #t #f)
               => 'block-ascent-or-dred)
        (check (jepa-crystal-federation-adjudication-verdict 64 65536 85 30 16 15 160 #f #f)
               => 'slash-byzantine-capsule)))))
