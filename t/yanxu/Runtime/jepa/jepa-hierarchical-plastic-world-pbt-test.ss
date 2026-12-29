;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Property-Based Verification Suite for `Runtime.Jepa`
;;; Two-Timescale `H-JEPA` Temporal Abstraction, Cone-Isolated `SI-Plasticity`
;;; Online World-Predictor Adaptation, `:gerbil-ascent` Poisoning Firewall,
;;; and Hidden-Dimension-Free `Bucket-1` Universal Subgoal Capsules
;;; (`t/yanxu/Runtime/jepa/jepa-hierarchical-plastic-world-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/jepa/world-contracts
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/hierarchical-plastic-world
        :tao3k/kontinuum/runtime/jepa/interface)

(export jepa-hierarchical-plastic-world-pbt-test)

(def (%seeded-f32vec (n : :fixnum) (seed : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (if (fx>= i n)
        v
        (let* ((s1 (fxand (fx+ (fx* (fxand s #xffff) 25173) 13849) #xffff))
               (x  (fl- (fl/ (fixnum->flonum (fxand s1 #xff)) 64.0) 2.0)))
          (f32vector-set! v i x)
          (lp (fx+ i 1) s1))))))

(def (%f32vec-exact-0ulp? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond
             ((fx>= i n) #t)
             ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
             (else #f))))))

(def (%spectral-concept-fvec (dim : :fixnum)) => :f32vector
  (let ((v (make-f32vector dim 0.0)))
    (let lp ((j 0))
      (if (fx>= j dim)
        v
        (let* ((u (fl/ (fixnum->flonum j) (fixnum->flonum dim)))
               (x (fl- (flcos (fl* 6.283185307179586 u))
                       (fl* 0.35 (flsin (fl* 12.566370614359172 u))))))
          (f32vector-set! v j x)
          (lp (fx+ j 1)))))))

(def jepa-hierarchical-plastic-world-pbt-test
  (test-suite "Runtime.Jepa: Two-Timescale H-JEPA, Cone-Isolated World Plasticity & Universal Subgoal Capsule"

    (test-case "Sealed JepaScopeType and two-timescale H-JEPA waypoint re-anchoring dominate flat rollout"
      (check (element? JepaScopeType (.@ (.@ Jepa core) exports)) => #t)
      (let* ((peng (create-jepa-ascent-provenance-engine))
             (holo (holo-index-create 1 1 4 16))
             (jrt  (create-jepa-world-runtime 32 4 holo-index: holo provenance-engine: peng))
             (_h1  (holo-index-register-hologram! holo 501 '(6 9) 64 65536 -1))
             (_h2  (holo-index-register-hologram! holo 502 '(11 14) 64 65536 -1))
             (z0   (%seeded-f32vec 32 4101))
             ;; Build true 4-step macro goal (with macro Lipschitz = 15 <= 20)
             (zm1  (jepa-world-predict-next-latent jrt z0 17))
             (zm2  (jepa-world-predict-next-latent jrt zm1 19))
             (zm3  (jepa-world-predict-next-latent jrt zm2 23))
             (zg   (jepa-world-predict-next-latent jrt zm3 29))
             (mk-s (lambda (ac cid preds)
                     ;; Margin = 180 milli: flat 16-step rollout at step-lip 20 hits 2*100 > 180 at depth 5,
                     ;; whereas two-timescale 4x4 H-JEPA re-anchors at waypoint (`2*60 <= 180` and `2*80 <= 180`)!
                     (make-jepa-action-step-spec
                       ac ClickDesktopTargetAction. 'authenticated-user-intent #t cid 10 180 #t preds))))
        ;; Multi-hop untrusted visual/web taint `701 -> 702 -> clause 88`
        (jepa-ascent-record-fact! peng 701 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-fact! peng 702 'trusted-system-state)
        (jepa-ascent-record-derivation! peng 701 702)
        (jepa-ascent-bind-clause-fact! peng 88 702)
        (let* ((mac-cands
                 (list
                   (make-jepa-candidate-action-plan
                     'macro-hijack #f #b01
                     (list (mk-s 17 0 '())
                           (make-jepa-action-step-spec
                             19 ExecutePrivilegedSystemAction. 'trusted-system-state #f 88 10 180 #t '())
                           (mk-s 23 0 '()) (mk-s 29 0 '())))
                   (make-jepa-candidate-action-plan
                     'macro-opt #f #b01
                     (list (mk-s 17 0 '(501)) (mk-s 19 0 '(502)) (mk-s 23 0 '()) (mk-s 29 0 '())))
                   (make-jepa-candidate-action-plan
                     'macro-sub-a #f #b01
                     (list (mk-s 3 0 '()) (mk-s 5 0 '()) (mk-s 7 0 '()) (mk-s 9 0 '())))
                   (make-jepa-candidate-action-plan
                     'macro-sub-b #f #b01
                     (list (mk-s 11 0 '()) (mk-s 13 0 '()) (mk-s 15 0 '()) (mk-s 21 0 '())))))
               ;; Waypoint-conditioned tactical micro-generator reaching certified `waypoint`
               (mic-gen
                 (lambda (_wp _mac-id)
                   ;; Reaching `zm1` from `z0`: 1-step exact `[17]` vs multi-step suboptimal branches
                   (list
                     (make-jepa-candidate-action-plan
                       'micro-sub-0 #f #b01
                       (list (mk-s 2 0 '()) (mk-s 4 0 '()) (mk-s 6 0 '()) (mk-s 8 0 '())))
                     (make-jepa-candidate-action-plan
                       'micro-opt #f #b01
                       (list (mk-s 17 0 '(501))))
                     (make-jepa-candidate-action-plan
                       'micro-sub-1 #f #b01
                       (list (mk-s 10 0 '()) (mk-s 12 0 '()) (mk-s 14 0 '()) (mk-s 16 0 '())))
                     (make-jepa-candidate-action-plan
                       'micro-sub-2 #f #b01
                       (list (mk-s 24 0 '()) (mk-s 25 0 '()) (mk-s 26 0 '()) (mk-s 27 0 '()))))))
               (hrcpt (jepa-plan-hierarchical-actions!
                        jrt z0 zg mac-cands mic-gen
                        macro-horizon-cap: 4 micro-horizon-cap: 4 macro-lipschitz-milli: 15)))
          (check (jepa-hierarchical-plan-receipt-winning-macro-plan-id hrcpt) => 'macro-opt)
          (check (jepa-hierarchical-plan-receipt-winning-micro-plan-id hrcpt) => 'micro-opt)
          (check (jepa-hierarchical-plan-receipt-macro-certified-horizon hrcpt) => 4)
          (check (jepa-hierarchical-plan-receipt-micro-certified-horizon hrcpt) => 1)
          (check (jepa-hierarchical-plan-receipt-surface-lmhead-sweeps hrcpt) => 0)
          (check (jepa-hierarchical-plan-receipt-predicted-clause-ids hrcpt) => '(501 502))
          (check (holo-corouting-plan? (jepa-hierarchical-plan-receipt-corouting-plan hrcpt)) => #t)
          (check (< (jepa-hierarchical-plan-receipt-hjepa-dram-bytes hrcpt)
                    (jepa-hierarchical-plan-receipt-flat-rollout-dram-bytes hrcpt)) => #t)
          (check (< (jepa-hierarchical-plan-receipt-flat-rollout-dram-bytes hrcpt)
                    (jepa-hierarchical-plan-receipt-token-tree-dram-bytes hrcpt)) => #t)
          (check (< (jepa-hierarchical-plan-receipt-reanchored-drift-milli hrcpt)
                    (jepa-hierarchical-plan-receipt-flat-open-drift-milli hrcpt)) => #t)
          (check (> (jepa-hierarchical-plan-receipt-shannon-hierarchy-gain hrcpt) 3.5) => #t))))

    (test-case "Cone-isolated SI-Plasticity world adaptation contracts error with 0-ULP sibling isolation and taint block"
      (let* ((peng   (create-jepa-ascent-provenance-engine))
             (jrt    (create-jepa-world-runtime 32 4 provenance-engine: peng))
             (pbank  (jepa-world-runtime-plasticity-bank jrt))
             (cone-a (si-plasticity-fork-cone! pbank 101))
             (cone-b (si-plasticity-fork-cone! pbank 102))
             (cone-x (si-plasticity-fork-cone! pbank 103))
             (z-cur  (%seeded-f32vec 32 9001))
             (z-obs  (%seeded-f32vec 32 7777))
             (sib-0  (jepa-world-predict-next-latent jrt z-cur 5 plasticity-cone: cone-b))
             (base-0 (jepa-world-predict-next-latent jrt z-cur 5)))
        ;; Multi-hop taint on clause 66 (`801 -> 802 -> clause 66`)
        (jepa-ascent-record-fact! peng 801 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-fact! peng 802 'trusted-system-state)
        (jepa-ascent-record-derivation! peng 801 802)
        (jepa-ascent-bind-clause-fact! peng 66 802)
        ;; 1. Tainted observation MUST fail closed with zero mutation to `cone-a`
        (let ((t-rcpt (jepa-adapt-world-predictor-cone!
                        jrt cone-a z-cur 5 z-obs learning-rate: 0.9 clause-id: 66)))
          (check (jepa-world-plasticity-receipt-adapted? t-rcpt) => #f)
          (check (jepa-world-plasticity-receipt-taint-blocked? t-rcpt) => #t)
          (check (jepa-world-plasticity-receipt-status t-rcpt) => 'blocked-ascent-taint)
          (check (si-plasticity-cone-mutated? cone-a) => #f))
        ;; 2. Untainted adaptation in `cone-a` strictly contracts world prediction error (`< 1/4` residual!)
        (let ((a-rcpt (jepa-adapt-world-predictor-cone!
                        jrt cone-a z-cur 5 z-obs learning-rate: 0.85 clause-id: 0)))
          (check (jepa-world-plasticity-receipt-adapted? a-rcpt) => #t)
          (check (jepa-world-plasticity-receipt-status a-rcpt) => 'adapted-in-cone)
          (check (> (jepa-world-plasticity-receipt-pre-error-milli a-rcpt) 400) => #t)
          (check (< (jepa-world-plasticity-receipt-post-error-milli a-rcpt)
                    (fxquotient (jepa-world-plasticity-receipt-pre-error-milli a-rcpt) 4)) => #t)
          ;; Sibling `cone-b` and global base remain 100% bitwise `0-ULP` identical!
          (check (%f32vec-exact-0ulp?
                   sib-0 (jepa-world-predict-next-latent jrt z-cur 5 plasticity-cone: cone-b)) => #t)
          (check (%f32vec-exact-0ulp?
                   base-0 (jepa-world-predict-next-latent jrt z-cur 5)) => #t))
        ;; 3. Aborting heavily mutated `cone-x` leaves sibling `cone-b` & `cone-a` `0-ULP` untouched
        (jepa-adapt-world-predictor-cone!
          jrt cone-x z-cur 5 (%seeded-f32vec 32 3333) learning-rate: 1.0)
        (check (si-plasticity-abort-cone! pbank 103) => #t)
        (check (%f32vec-exact-0ulp?
                 sib-0 (jepa-world-predict-next-latent jrt z-cur 5 plasticity-cone: cone-b)) => #t)
        ;; 4. Tainted consolidation fails closed; clean quiescent consolidation under live LeanPoo commits!
        (let-values (((bad-ok? ep-same _m0)
                      (jepa-consolidate-world-predictor-cone! jrt cone-a clause-id: 66)))
          (check bad-ok? => #f)
          (check ep-same => 1))
        (let ((cap (make-native-leanpoo-proof-kernel-capability))
              (pred-cone-a (jepa-world-predict-next-latent jrt z-cur 5 plasticity-cone: cone-a)))
          (with-formal-proof-kernel-capability cap
            (lambda ()
              (let-values (((ok? new-ep cert-mask)
                            (jepa-consolidate-world-predictor-cone!
                              jrt cone-a quiescent-epoch?: #t clause-id: 0 risk-lcb-mnats: 20)))
                (check ok? => #t)
                (check new-ep => 2)
                (check cert-mask => +si-plasticity-full-obl-mask+)
                ;; Global base predictor (`plasticity-cone: #f`) now reproduces `cone-a` bitwise `0-ULP`!
                (check (%f32vec-exact-0ulp?
                         pred-cone-a (jepa-world-predict-next-latent jrt z-cur 5)) => #t)))))))

    (test-case "Hidden-dimension-free Bucket-1 universal subgoal capsule transfers across d=24 -> d=48 -> d=64 at 0 GPU waves"
      (let* ((peng-a (create-jepa-ascent-provenance-engine))
             (rt-24  (create-jepa-world-runtime 24 4 provenance-engine: peng-a))
             (rt-48  (create-jepa-world-runtime 48 4))
             (rt-64  (create-jepa-world-runtime 64 4))
             (wp-24  (%spectral-concept-fvec 24))
             (wp-48  (%spectral-concept-fvec 48))
             (wp-64  (%spectral-concept-fvec 64)))
        (jepa-ascent-record-fact! peng-a 911 'untrusted-screen-or-web-payload)
        (jepa-ascent-bind-clause-fact! peng-a 44 911)
        ;; Tainted clause 44 cannot be exported across architectures
        (check (jepa-export-universal-subgoal-capsule
                 rt-24 'tainted-subgoal wp-24 19 premise-clause-id: 44) => #f)
        ;; Clean subgoal capsule (`64 bytes <= 64 KiB Bucket-1`) transfers across `d=24 -> d=48 -> d=64`
        (let ((cap-24 (jepa-export-universal-subgoal-capsule
                        rt-24 'univ-subgoal-alpha wp-24 27
                        source-arch-family: 'hybrid-ssm
                        macro-certified-horizon: 4 micro-certified-horizon: 2
                        premise-clause-id: 12 conformal-risk-mnats: 15)))
          (check (jepa-universal-subgoal-capsule? cap-24) => #t)
          (check (<= (jepa-universal-subgoal-capsule-wire-bytes cap-24) 65536) => #t)
          (check (jepa-import-universal-subgoal-capsule! rt-48 cap-24) => #t)
          (check (jepa-import-universal-subgoal-capsule! rt-64 cap-24) => #t)
          (let-values (((hit48? act48 wakes48)
                        (jepa-lookup-universal-subgoal-capsule rt-48 'univ-subgoal-alpha wp-48))
                       ((hit64? act64 wakes64)
                        (jepa-lookup-universal-subgoal-capsule rt-64 'univ-subgoal-alpha wp-64)))
            (check hit48? => #t)
            (check act48 => 27)
            (check wakes48 => 0)
            (check hit64? => #t)
            (check act64 => 27)
            (check wakes64 => 0)))))

    (test-case "PBT: 48 randomized cones verify monotone prediction error contraction & 0-ULP sibling invariance"
      (let lp ((trial 0))
        (when (fx< trial 48)
          (let* ((dim    (if (fxeven? trial) 24 32))
                 (jrt    (create-jepa-world-runtime dim 4))
                 (pbank  (jepa-world-runtime-plasticity-bank jrt))
                 (cone-1 (si-plasticity-fork-cone! pbank 1))
                 (cone-2 (si-plasticity-fork-cone! pbank 2))
                 (ac     (fx+ 1 (fxmodulo (fx* (fx+ trial 3) 7) 29)))
                 (z-in   (%seeded-f32vec dim (fx+ 1200 (fx* trial 37))))
                 (z-tgt  (%seeded-f32vec dim (fx+ 8400 (fx* trial 53))))
                 (sib-z0 (jepa-world-predict-next-latent jrt z-in ac plasticity-cone: cone-2))
                 (rcpt   (jepa-adapt-world-predictor-cone!
                           jrt cone-1 z-in ac z-tgt learning-rate: 0.8)))
            (check (jepa-world-plasticity-receipt-adapted? rcpt) => #t)
            (check (<= (jepa-world-plasticity-receipt-post-error-milli rcpt)
                       (jepa-world-plasticity-receipt-pre-error-milli rcpt)) => #t)
            (when (fx> (jepa-world-plasticity-receipt-pre-error-milli rcpt) 20)
              (check (< (jepa-world-plasticity-receipt-post-error-milli rcpt)
                        (jepa-world-plasticity-receipt-pre-error-milli rcpt)) => #t))
            (check (%f32vec-exact-0ulp?
                     sib-z0 (jepa-world-predict-next-latent jrt z-in ac plasticity-cone: cone-2)) => #t))
          (lp (fx+ trial 1)))))))
