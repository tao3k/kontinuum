;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Randomized Property-Based & Live Multi-Core `N:M` Verification Suite for:
;;;   1. Conformal Risk-Governed Spacetime & Physical Elastic MoE Engine Closure (`CSAM-1`, `CSAM-3`),
;;;   2. Two-Phase Lock-Free Multi-Core Gerbil Actor & `SRFI-226` `N:M` Epistemic Wave Mesh (`CSAM-2`),
;;;   3. Sub-400-LOC `manifold-block-envelope` / `manifold-state` orthogonal modularity parity.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 make-host-memory-telemetry)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 make-hermetic-host-block-device-capability
                 with-host-block-device-capability)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-bitset
                 vocab-bitset-create vocab-bitset-allow!)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 l0-morphism-tlb-create l0-morphism-tlb-install!)
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                 emmu-arena-create emmu-seq-create emmu-seq-release-all! emmu-arena-destroy!)
        (only-in :tao3k/kontinuum/runtime/edvm/interface Edvm)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-block-envelope
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
        :tao3k/kontinuum/runtime/edvm/actor-epistemic-mesh)

(export edvm-conformal-spacetime-and-actor-mesh-pbt-test)

(def (%apply-zipfian-cold-tail! m (hot-cutoff : :fixnum) (scale : :flonum)) => :void
  (let* ((hdim (model-hidden-dim m))
         (vsz  (model-vocab-size m))
         (lmh  (model-prop m 'lm-head)))
    (let lp ((i (fx* hot-cutoff hdim)))
      (when (fx< i (fx* vsz hdim))
        (f32vector-set! lmh i (fl* scale (f32vector-ref lmh i)))
        (lp (fx+ i 1)))))
  (void))

(def edvm-conformal-spacetime-and-actor-mesh-pbt-test
  (test-suite "edvm-conformal-spacetime-and-actor-mesh-pbt"

    (test-case "POO C4 Shannon contracts, Runtime.Edvm exports & modular manifold re-export parity"
      (check (engine-contract-admissible? EdvmConformalSpacetimeGovernorProto. #f) => #t)
      (check (engine-contract-admissible? EdvmActorEpistemicMeshProto. #f) => #t)
      (let ((csg-caps (engine-capabilities EdvmConformalSpacetimeGovernorProto.))
            (aem-caps (engine-capabilities EdvmActorEpistemicMeshProto.))
            (ex       (.@ Edvm core exports)))
        (check (and (memq 'shannon-conformal-risk-conservation csg-caps) #t) => #t)
        (check (and (memq 'fail-closed-lossy-tier-downgrade csg-caps) #t) => #t)
        (check (and (memq 'true-multicore-nm-actor-epistemic-scheduling aem-caps) #t) => #t)
        (check (and (memq 'waitfree-oestm-dred-cross-lane-revocation aem-caps) #t) => #t)
        (check (procedure? (.@ ex create-conformal-spacetime-governor)) => #t)
        (check (procedure? (.@ ex conformal-spacetime-step-wave!)) => #t)
        (check (procedure? (.@ ex edvm-run-actor-epistemic-mesh!)) => #t)
        (check (procedure? (.@ ex edvm-verify-actor-mesh-vs-serial-0ulp!)) => #t))
      (let ((pol (make-edvm-manifold-policy-from-proto EdvmManifoldPolicyProto.)))
        (check (edvm-manifold-policy? pol) => #t)))

    (test-case "Conformal risk-ledger conservation, budget-exhaustion & grammar 0-ULP fail-closed, and zero-budget VQ gain"
      (reset-conformal-spacetime-metrics!)
      (let* ((nl 4) (hdim 64) (moed 32) (nexp 6) (topk 2) (vsz 256)
             (m (model-create-gqa-moe nl hdim 4 2 1 nexp topk moed 0 vsz 4 20261251))
             (_zipf (%apply-zipfian-cold-tail! m 16 0.05))
             (exp-b (* 3 hdim moed 4))
             (q2-b  (* 3 (elastic-slab-q2-bytes (quotient (* hdim moed) 32))))
             (eo-b  (* 3 (elastic-slab-eora-factor-bytes moed hdim 2 4)))
             (ar (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (seq-test (emmu-seq-create ar 16))
             (mf-test  (create-edvm-seq-manifold 64 nl))
             (dev-cap  (make-hermetic-host-block-device-capability)))
        (model-attach-vocab-quotient! m '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 16)
        (with-host-block-device-capability dev-cap
          (lambda ()
            (let* ((bank (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                           expert-bytes: exp-b q2-bytes: q2-b eora-bytes: eo-b
                           tau-tail-bps: 800 exact-lossless?: #f))
                   (ugov (create-uma-coexistent-moe-governor ring-cap-bytes: 4096))
                   (pstore (create-physical-elastic-moe-store
                             nl nexp hdim moed backing-path: "pbt-csg-slab.bin"
                             eora-rank: 2 ring-cap-bytes: 4096)))
              (uma-coexist-attach-bank! ugov bank auto-prewave-sync?: #f)
              (physical-elastic-moe-bind-model-weights!
                pstore bank (model-prop m 'layers)
                layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
              (intent-moe-bind-user-intent! bank 1 'coding '(2 3))
              (intent-moe-enter-reasoning-phase! bank 2 'deduce '(4))
              (edvm-manifold-set-moe-residency-bank! mf-test bank)
              (attach-edvm-manifold! seq-test mf-test)
              (let* ((tel-trim (make-host-memory-telemetry
                                 24576 11000 11000 4000 1000 2000 6000 0 0
                                 0 45 18432 0 0 100 640 12 8 4 #t))
                     (csg (create-conformal-spacetime-governor
                            tau-cert-mnats: 100 subdepth-risk-mnats: 30
                            adaptive-k-risk-mnats: 20 q2-eora-risk-mnats: 20
                            q2-warm-risk-mnats: 35
                            moe-bank: bank uma-governor: ugov slab-store: pstore))
                     (r0 (conformal-spacetime-step-wave!
                           csg m seq-test 0 5 want-logits?: #f
                           moe-exit-layer: 2 host-telemetry: tel-trim))
                     (r1 (conformal-spacetime-step-wave!
                           csg m seq-test 1 9 want-logits?: #f moe-exit-layer: 2)))
                (check (conformal-spacetime-wave-receipt-elastic-moe-admitted? r0) => #t)
                (check (conformal-spacetime-wave-receipt-subdepth-admitted? r0) => #t)
                (check (conformal-spacetime-wave-receipt-total-admitted-mnats r0) => 70)
                (check (conformal-spacetime-wave-receipt-remaining-budget-mnats r0) => 30)
                (check (conformal-spacetime-wave-receipt-ledger-conserved? r0) => #t)
                (check (conformal-spacetime-wave-receipt-base-core-intact? r0) => #t)
                (check (> (conformal-spacetime-wave-receipt-shannon-engine-gain r0) 2.5) => #t)
                ;; Critical boundary: rem=30 < moe-req(40) => MoE fails closed; subdepth(30)==30 => admitted!
                (check (conformal-spacetime-wave-receipt-elastic-moe-admitted? r1) => #f)
                (check (conformal-spacetime-wave-receipt-subdepth-admitted? r1) => #t)
                (check (conformal-spacetime-wave-receipt-total-admitted-mnats r1) => 100)
                (check (conformal-spacetime-wave-receipt-remaining-budget-mnats r1) => 0)
                ;; Exhausted budget (`rem = 0`) forces 0-ULP parity with dense FP32 while VQ still gives >1.0x gain!
                (let ((sq-dense (emmu-seq-create ar 16))
                      (sq-exh   (emmu-seq-create ar 16))
                      (mf-exh   (create-edvm-seq-manifold 64 nl)))
                  (edvm-manifold-set-moe-residency-bank! mf-exh bank)
                  (attach-edvm-manifold! sq-exh mf-exh)
                  (let-values (((td _ld fnv-d) (forward-row-step! m sq-dense 0 7 0 #t 0 nl #f))
                               ((td1 _ld1 _fnv-d1) (forward-row-step! m sq-dense 1 11 0 #t 0 nl #f)))
                    (let ((r-exh (conformal-spacetime-step-wave!
                                   csg m sq-exh 0 7 want-logits?: #t moe-exit-layer: 2))
                          (r-vq  (conformal-spacetime-step-wave!
                                   csg m sq-exh 1 11 want-logits?: #f moe-exit-layer: 2)))
                      (check (conformal-spacetime-wave-receipt-exact-0ulp-mode? r-exh) => #t)
                      (check (conformal-spacetime-wave-receipt-winner-token r-exh) => td)
                      (check (conformal-spacetime-wave-receipt-logits-fnv64 r-exh) => fnv-d)
                      (check (conformal-spacetime-wave-receipt-winner-token r-vq) => td1)
                      (check (> (conformal-spacetime-wave-receipt-shannon-engine-gain r-vq) 1.02) => #t)
                      (check (< (conformal-spacetime-wave-receipt-physical-shannon-bytes r-vq)
                                (conformal-spacetime-wave-receipt-logical-dense-bytes r-vq)) => #t))
                    ;; Grammar mask fails closed even after resetting risk budget to 200 mnats!
                    (let ((bs (vocab-bitset-create vsz)))
                      (vocab-bitset-allow! bs 3)
                      (vocab-bitset-allow! bs 19)
                      (conformal-spacetime-reset-ledger! csg tau-cert-mnats: 200)
                      (let-values (((tg _lg fnv-g) (forward-row-step! m sq-dense 2 13 bs #t 0 nl #f)))
                        (let ((r-gram (conformal-spacetime-step-wave!
                                        csg m sq-exh 2 13 mask-or-u64: bs want-logits?: #t moe-exit-layer: 2)))
                          (check (conformal-spacetime-wave-receipt-exact-0ulp-mode? r-gram) => #t)
                          (check (conformal-spacetime-wave-receipt-wave-risk-admitted-mnats r-gram) => 0)
                          (check (conformal-spacetime-wave-receipt-winner-token r-gram) => tg)
                          (check (conformal-spacetime-wave-receipt-logits-fnv64 r-gram) => fnv-g))))
                    (emmu-seq-release-all! sq-dense)
                    (emmu-seq-release-all! sq-exh)))
                (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
                  (let-values (((rec-ok? pend cert) (conformal-spacetime-recertify-policy! obl5 110)))
                    (check rec-ok? => #t)
                    (check pend => #b00001)
                    (check cert => #b11111))))
              (physical-elastic-moe-store-close! pstore))))
        (emmu-seq-release-all! seq-test)
        (emmu-arena-destroy! ar)
        (model-destroy! m)))

    (test-case "Randomized 48-trial conformal risk schedule conservation fuzzing"
      (let tlp ((trial 0) (seed 20261255))
        (when (fx< trial 48)
          (let* ((s1  (modulo (+ (* seed 1103515245) 12345) 2147483647))
                 (tau (fx+ 20 (modulo s1 160)))
                 (csg (create-conformal-spacetime-governor tau-cert-mnats: tau)))
            (let slp ((step 0) (sd s1))
              (when (fx< step 8)
                (let* ((sd2 (modulo (+ (* sd 1103515245) 12345) 2147483647))
                       (rk  (fx+ 1 (modulo sd2 55)))
                       (ex? (= (modulo (quotient sd2 7) 5) 0))
                       (gr? (= (modulo (quotient sd2 13) 5) 0))
                       (rem0 (conformal-spacetime-governor-remaining-budget-mnats csg))
                       (adm? (conformal-spacetime-admit-lossy-stage! csg rk ex? gr?)))
                  (check (conformal-spacetime-ledger-conserved? csg) => #t)
                  (when (or ex? gr? (fx< rem0 rk))
                    (check adm? => #f)
                    (check (conformal-spacetime-governor-remaining-budget-mnats csg) => rem0))
                  (slp (fx+ step 1) sd2))))
            (tlp (fx+ trial 1) s1)))))

    (test-case "Multi-core Actor N:M epistemic wave mesh (N=4, M=20): 0-ULP parity, 15x canonical dedup & zero stale L0"
      (reset-actor-epistemic-mesh-metrics!)
      (let* ((m (model-create-gqa-moe 4 32 4 2 1 4 2 32 0 128 4 20261252))
             (c0 (u8vector 11 22 33 44 55 66 77 88))
             (c1 (u8vector 21 32 43 54 65 76 87 98))
             (c2 (u8vector 31 42 53 64 75 86 97 108))
             (c3 (u8vector 41 52 63 74 85 96 107 118))
             (lanes (vector 1 -1 1 -1 1 -1 1 -1))
             (tlb (l0-morphism-tlb-create capacity: 16))
             (_i1 (l0-morphism-tlb-install! tlb 'lemma-live lanes 1 0 5 #t (lambda (_a) 42)))
             (_i2 (l0-morphism-tlb-install! tlb 'lemma-defeated lanes 1 0 5 #t (lambda (_a) 77)))
             (tasks
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 20)
                   (reverse acc)
                   (let* ((cls (case (modulo i 4)
                                 ((0) (list c0 c1 c2))
                                 ((1) (list c2 c0 c3))
                                 ((2) (list c3 c1 c0))
                                 (else (list c1 c3 c2))))
                          (sem  (if (fx< i 12) (fx+ 100 (modulo i 4)) 0))
                          (traj (list (fx+ 2 (modulo i 4)) (fx+ 7 (modulo i 4)) (fx+ 3 (modulo i 4))))
                          (pcid (if (fx>= i 16) 2 1))
                          (l0k  (cond ((fx= i 14) 'lemma-live)
                                      ((fx>= i 16) 'lemma-defeated)
                                      (else #f)))
                          (o-rd (cond ((fx= i 0) '(3)) ((fx= i 1) '(5)) ((fx= i 2) '(2)) (else '())))
                          (o-df (cond ((fx= i 0) '(2)) ((fx= i 1) '(6)) (else '())))
                          (o-rk (cond ((fx= i 0) '(0)) ((fx= i 1) '(1)) ((fx= i 2) '(0)) (else '())))
                          (hyd  (if (fx= (modulo i 5) 0) 256 0)))
                     (lp (fx+ i 1)
                         (cons (make-actor-epistemic-task-spec
                                 i cls traj
                                 premise-clause-id: pcid
                                 semantic-promise-digest: sem
                                 l0-query-key: l0k
                                 l0-fwht-lanes: (and l0k lanes)
                                 oestm-read-clauses: o-rd
                                 oestm-defeat-clauses: o-df
                                 oestm-rank-indices: o-rk
                                 oestm-rank-delta: (if (null? o-rk) 0 3)
                                 hydration-floats: hyd)
                               acc)))))))
        (let-values (((eq-0ulp? par-p _ser-p)
                      (edvm-verify-actor-mesh-vs-serial-0ulp! m tasks 4)))
          (check eq-0ulp? => #t)
          (check (actor-epistemic-mesh-receipt-worker-lanes par-p) => 4)
          (check (actor-epistemic-mesh-receipt-agent-fibers par-p) => 20)
          (check (actor-epistemic-mesh-receipt-sf-leader-waves par-p) => 4)
          (check (actor-epistemic-mesh-receipt-sf-coalesced-followers par-p) => 8)
          (check (actor-epistemic-mesh-receipt-canonical-logical-refs par-p) => 60)
          (check (actor-epistemic-mesh-receipt-canonical-physical-slabs par-p) => 4)
          (check (fl>= (actor-epistemic-mesh-receipt-canonical-shannon-gain par-p) 15.0) => #t)
          (check (actor-epistemic-mesh-receipt-oestm-committed-count par-p) => 2)
          (check (actor-epistemic-mesh-receipt-oestm-rejected-count par-p) => 1)
          (check (actor-epistemic-mesh-receipt-linear-dma-double-frees par-p) => 0)
          (check (actor-epistemic-mesh-receipt-preempt-copied-bytes par-p) => 0)
          (check (actor-epistemic-mesh-receipt-meets-interactive-slo? par-p) => #t))
        (let ((par-l0 (edvm-run-actor-epistemic-mesh!
                        m tasks worker-lanes: 4 shared-l0-tlb: tlb
                        l0-plasticity-epoch: 1 l0-base-dred-epoch: 0)))
          (check (actor-epistemic-mesh-receipt-dred-revoked-fallbacks par-l0) => 4)
          (check (actor-epistemic-mesh-receipt-stale-l0-hits par-l0) => 0))
        (model-destroy! m)))))
