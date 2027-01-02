;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Multi-VP Verification Suite for `Server.SpeculativePlane`
;;; Zero-Bridge Live Neural JEPA Speculative Draft Quotient Cascade &
;;; Reusable-Pool Layer-Major SMP `0-ULP` Target Verification
;;; (`t/yanxu/Server/scheduler-plane/jepa-speculative-cascade-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/types
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/interface
        (except-in :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/interface Feature)
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/jepa-speculative-cascade)

(export jepa-speculative-cascade-pbt-test)

(def (%perturb-f32 (base : :f32vector) (delta : :flonum)) => :f32vector
  (let* ((n   (f32vector-length base))
         (out (make-f32vector n 0.0)))
    (let lp ((i 0))
      (if (fx>= i n)
        out
        (begin
          (f32vector-set! out i (fl+ (f32vector-ref base i) delta))
          (lp (fx+ i 1)))))))

(def (%flip-f32 (base : :f32vector)) => :f32vector
  (let* ((n   (f32vector-length base))
         (out (make-f32vector n 0.0)))
    (let lp ((i 0))
      (if (fx>= i n)
        out
        (begin
          (f32vector-set! out i (fl- 0.0 (f32vector-ref base i)))
          (lp (fx+ i 1)))))))

(def jepa-speculative-cascade-pbt-test
  (test-suite "Server.SpeculativePlane: Zero-Bridge Live Neural JEPA Speculative Draft Quotient Cascade"

    (test-case "Live Hybrid-SSM 6-branch speculative wave prunes off-manifold tails, coalesces 6->2 leaders, and preserves 0-ULP target parity"
      (reset-jepa-spec-cascade-metrics!)
      (check (element? DomainScopeType (.@ (.@ SpeculativePlane core) exports)) => #t)
      (let* ((nl   4)
             (hdim 32)
             (vsz  96)
             (m    (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGSG" 6 2 16 0 vsz 4 20261301))
             (ar   (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (peng (create-jepa-ascent-provenance-engine))
             (jrt  (create-jepa-world-runtime hdim 4 provenance-engine: peng))
             ;; Warm two reference prefixes (Cluster A token 5, Cluster B token 14) to extract exact target tokens!
             (ref-a0 (emmu-seq-create ar 8))
             (ref-b0 (emmu-seq-create ar 8))
             (_pa    (forward-row-step! m ref-a0 0 3 #f #f 0 nl #f))
             (_pb    (forward-row-step! m ref-b0 0 9 #f #f 0 nl #f))
             (chk-a  (emmu-seq-fork ref-a0))
             (chk-b  (emmu-seq-fork ref-b0)))
        (let-values (((ta0 _la0 _fa0) (forward-row-step! m chk-a 1 5 #f #t 0 nl #f))
                     ((tb0 _lb0 _fb0) (forward-row-step! m chk-b 1 14 #f #t 0 nl #f)))
          (emmu-seq-release-all! chk-a)
          (emmu-seq-release-all! chk-b)
          ;; Project shallow-probe anchor latents into unit-RMS JEPA world coordinates
          (let* ((za0 (jepa-world-project-latent
                        jrt (let ((hb (make-f32vector hdim 0.0)) (fk (emmu-seq-fork ref-a0)))
                              (forward-row-step! m fk 1 5 #f #f 0 1 #f hb)
                              (emmu-seq-release-all! fk) hb)))
                 (zb0 (jepa-world-project-latent
                        jrt (let ((hb (make-f32vector hdim 0.0)) (fk (emmu-seq-fork ref-b0)))
                              (forward-row-step! m fk 1 14 #f #f 0 1 #f hb)
                              (emmu-seq-release-all! fk) hb)))
                 (za1 (jepa-world-predict-next-latent jrt za0 ta0))
                 (zb1 (jepa-world-predict-next-latent jrt zb0 tb0))
                 (z-off-a (%flip-f32 za1))
                 (z-off-b (%flip-f32 zb1))
                 (sq-a0 (emmu-seq-fork ref-a0)) (sq-a1 (emmu-seq-fork ref-a0))
                 (sq-a2 (emmu-seq-fork ref-a0)) (sq-a3 (emmu-seq-fork ref-a0))
                 (sq-b0 (emmu-seq-fork ref-b0)) (sq-b1 (emmu-seq-fork ref-b0))
                 (reqs
                   (list
                     (make-jepa-spec-wave-request-spec
                       'req-a0 sq-a0 1 5 (list ta0 41 42)
                       causal-support-mask: #b01
                       anchor-latent-override: za0
                       draft-latent-overrides: (list za1 z-off-a z-off-a))
                     (make-jepa-spec-wave-request-spec
                       'req-a1 sq-a1 1 6 (list ta0 43 44)
                       causal-support-mask: #b01
                       anchor-latent-override: (%perturb-f32 za0 0.006)
                       draft-latent-overrides: (list (%perturb-f32 za1 0.006) z-off-a z-off-a))
                     (make-jepa-spec-wave-request-spec
                       'req-a2 sq-a2 1 7 (list ta0 45 46)
                       causal-support-mask: #b01
                       anchor-latent-override: (%perturb-f32 za0 -0.007)
                       draft-latent-overrides: (list (%perturb-f32 za1 -0.007) z-off-a z-off-a))
                     (make-jepa-spec-wave-request-spec
                       'req-a3 sq-a3 1 8 (list ta0 47 48)
                       causal-support-mask: #b01
                       anchor-latent-override: (%perturb-f32 za0 0.009)
                       draft-latent-overrides: (list (%perturb-f32 za1 0.009) z-off-a z-off-a))
                     (make-jepa-spec-wave-request-spec
                       'req-b0 sq-b0 1 14 (list tb0 51 52)
                       causal-support-mask: #b10
                       anchor-latent-override: zb0
                       draft-latent-overrides: (list zb1 z-off-b z-off-b))
                     (make-jepa-spec-wave-request-spec
                       'req-b1 sq-b1 1 15 (list tb0 53 54)
                       causal-support-mask: #b10
                       anchor-latent-override: (%perturb-f32 zb0 -0.006)
                       draft-latent-overrides: (list (%perturb-f32 zb1 -0.006) z-off-b z-off-b))))
                 (wrcpt (spec-cascade-filter-and-verify-jepa-wave!
                          jrt m reqs probe-layers: 1 smp-workers: 4))
                 (cms   (jepa-spec-neural-wave-receipt-branch-commits wrcpt))
                 (cm-a0 (car cms))
                 (cm-b0 (list-ref cms 4)))
            ;; 6 raw branches * 4 rows = 24 blind verify rows -> 2 leaders * 2 rows = 4 executed rows (`6.0x` gain)!
            (check (jepa-spec-neural-wave-receipt-raw-branches wrcpt) => 6)
            (check (jepa-spec-neural-wave-receipt-quotient-leader-waves wrcpt) => 2)
            (check (jepa-spec-neural-wave-receipt-coalesced-followers wrcpt) => 4)
            (check (jepa-spec-neural-wave-receipt-blind-verify-rows wrcpt) => 24)
            (check (jepa-spec-neural-wave-receipt-actual-executed-rows wrcpt) => 4)
            (check (fl>= (jepa-spec-neural-wave-receipt-shannon-verify-row-gain wrcpt) 6.0) => #t)
            ;; Both leaders accepted exact draft token 0 + emitted exact bonus token 1 (2 committed tokens each) at 0-ULP!
            (check (jepa-spec-branch-commit-accepted-draft-count cm-a0) => 1)
            (check (length (jepa-spec-branch-commit-committed-tokens cm-a0)) => 2)
            (check (spec-cascade-verify-0ulp-target-equivalence! m ref-a0 1 5 #f cm-a0) => #t)
            (check (spec-cascade-verify-0ulp-target-equivalence! m ref-b0 1 14 #f cm-b0) => #t)
            ;; Grammar-constrained (`vocab-bitset`) discontinuity cliff test: fail-closed 0-ULP exactness!
            (let* ((bs   (vocab-bitset-create vsz))
                   (_b1  (vocab-bitset-allow! bs 11))
                   (_b2  (vocab-bitset-allow! bs 27))
                   (sq-g (emmu-seq-fork ref-a0))
                   (z-hi (%perturb-f32 za0 0.85))
                   (greq (make-jepa-spec-wave-request-spec
                           'req-gram-cliff sq-g 1 5 '(11 27)
                           mask-or-u64: bs
                           causal-support-mask: #b11
                           step-margins-milli: '(15 15)
                           draft-latent-overrides: (list z-hi z-hi)))
                   (grcpt (spec-cascade-filter-and-verify-jepa-wave! jrt m (list greq) smp-workers: 2))
                   (gcm   (car (jepa-spec-neural-wave-receipt-branch-commits grcpt))))
              ;; Under grammar mask + tight margin, `Runtime.Jepa` NEVER prunes latently (`surviving = 2`) and preserves 0-ULP!
              (check (jepa-spec-branch-commit-surviving-draft-len gcm) => 2)
              (check (jepa-spec-branch-commit-cliff-exact-verify? gcm) => #t)
              (check (spec-cascade-verify-0ulp-target-equivalence! m ref-a0 1 5 bs gcm) => #t)
              (for-each emmu-seq-release-all!
                        (list sq-a0 sq-a1 sq-a2 sq-a3 sq-b0 sq-b1 sq-g ref-a0 ref-b0))
              ;; Zero leaked arena blocks!
              (check (emmu-arena-live-blocks ar) => 0))))
        (emmu-arena-destroy! ar)
        (model-destroy! m)))))
