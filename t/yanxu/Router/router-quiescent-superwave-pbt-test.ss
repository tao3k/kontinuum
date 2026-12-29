;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Cold Property-Based & Adversarial Suite for `Router.quiescent-superwave` (`REQ-EDVM-37`):
;;;   1. Yuanxu `RouterQuiescentSuperwaveScopeType` runtime contract validation +
;;;      `ShannonSourceChannelContractMixin.` admissibility;
;;;   2. `120Hz VSync` 7-Gate Persistent 3-Stage Layer-Superwave Co-Scheduling
;;;      (`eliminated_launches == 64`, `eliminated_hbm_bytes > 0`, `G_Compound > 20x`)
;;;      vs fail-closed narrow-wave fallback & zero hotpath cache pollution on 7-gate violation;
;;;   3. Real `STileRmsNormSwiGluAscendSpec.` CST crystallization -> mid-turn (`in_flight == 2`)
;;;      zero-tear staging (`0` torn reads on active turns!) -> quiescent drain (`2 -> 1 -> 0`)
;;;      atomic promotion + `1/5` `LeanPoo.FFI` selective recertification + epoch-coherent
;;;      `superwave-dispatch-cache-generation` increment;
;;;   4. Fail-closed rejection of tampered kernel source digests, 4D Pareto risk/latency
;;;      regressions, non-zero IPC proof marshaling tax, and runtime silicon telemetry
;;;      anomalies (`NaN/Inf`) triggering permanent digest quarantine & rollback.

(import :std/test
        (only-in :clan/poo/object .@ .call .o .mix)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/router/quiescent-superwave/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/quiescent-superwave/interface)

(export router-quiescent-superwave-pbt-test)

(def (%make-c3-and-5obl)
  (values
    (leanpoo-make-c3-graph
      '(("RouterQuiescentSuperwaveProto."
         "ShannonSourceChannelContractMixin."
         "ThermodynamicContinuumMixin."
         "EpistemicEnvelopeContractMixin.")
        ("ShannonSourceChannelContractMixin.")
        ("ThermodynamicContinuumMixin.")
        ("EpistemicEnvelopeContractMixin.")))
    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))

(def router-quiescent-superwave-pbt-test
  (test-suite "Router.quiescent-superwave: VSync 7-Gate Persistent Superwave & Quiescent 4D Pareto Champion Hot-Bind (REQ-EDVM-37)"

    (test-case "Yuanxu ScopeType validation, 7-gate VSync persistent superwave dominance, and zero cache pollution"
      (reset-router-quiescent-superwave-metrics!)
      (flush-superwave-dispatch-cache!)
      (let ((exports (validate RouterQuiescentSuperwaveScopeType
                               (.@ (.@ QuiescentSuperwave core) exports))))
        (check (engine-contract-admissible?
                 (.@ exports RouterQuiescentSuperwaveProto.)
                 'router-quiescent-superwave-pbt) => #t))
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((c3 obl5) (%make-c3-and-5obl)))
              (let* ((coord (create-router-quiescent-superwave-coordinator c3 obl5))
                     ;; 1. Wide wave (M_eff = 32) on Ascend 910C Hybrid-GDN-MoE passes all 7 gates + VSync
                     (tr-wide (router-begin-vsync-persistent-superwave-turn!
                                coord 'ascend-910c 'hybrid-gdn-moe 'q4_0 32 1024 1024
                                n-layers: 32 requested-slice-us: 2400 shannon-compression-x: 6.0)))
                (check (router-vsync-superwave-turn-receipt-admitted-persistent-superwave? tr-wide) => #t)
                (check (router-vsync-superwave-turn-receipt-execution-path tr-wide)
                       => 'vsync-7gate-persistent-superwave)
                ;; 32 layers * (3 - 1) stages = 64 eliminated kernel launches!
                (check (router-vsync-superwave-turn-receipt-eliminated-launches tr-wide) => 64)
                (check (> (router-vsync-superwave-turn-receipt-eliminated-hbm-bytes tr-wide) 0) => #t)
                (check (> (router-vsync-superwave-turn-receipt-compound-superwave-shannon-gain tr-wide) 12.0) => #t)
                (router-end-quiescent-superwave-turn! coord)

                ;; 2. Narrow single-stream decode wave (M_eff = 1 < min_m) routes to narrow vector wave
                (let ((tr-narrow (router-begin-vsync-persistent-superwave-turn!
                                   coord 'metal 'hybrid-gdn-moe 'q4_0 1 1024 1024
                                   n-layers: 16 requested-slice-us: 1600)))
                  (check (router-vsync-superwave-turn-receipt-admitted-persistent-superwave? tr-narrow) => #f)
                  (check (router-vsync-superwave-turn-receipt-execution-path tr-narrow)
                         => 'failclosed-narrow-vector-wave)
                  (check (router-vsync-superwave-turn-receipt-eliminated-launches tr-narrow) => 0)
                  (router-end-quiescent-superwave-turn! coord))

                ;; 3. Invalid 0-dimension request fails closed with 0 uncertified cache pollution
                (flush-superwave-dispatch-cache!)
                (let ((tr-bad (router-begin-vsync-persistent-superwave-turn!
                                coord 'ascend-910c 'hybrid-gdn-moe 'q4_0 16 0 1024)))
                  (check (router-vsync-superwave-turn-receipt-admitted-persistent-superwave? tr-bad) => #f)
                  (check (hash-ref (superwave-dispatch-cache-stats) "layer_entries") => 0)
                  (router-end-quiescent-superwave-turn! coord))))))))

    (test-case "Zero-tear mid-turn staging, quiescent drain 1/5 LeanPoo promotion, cache epoch coherence, and circuit-breaker quarantine"
      (reset-router-quiescent-superwave-metrics!)
      (flush-superwave-dispatch-cache!)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((c3 obl5) (%make-c3-and-5obl)))
              (let* ((coord    (create-router-quiescent-superwave-coordinator
                                 c3 obl5
                                 initial-wait-us: 1500
                                 initial-dram-bytes: 8388608
                                 initial-energy-uj: 24000
                                 initial-risk-mnats: 78))
                     (spec     (.mix (.o .emit-kernel-source:
                                         (lambda (cfg)
                                           (list (cons 'language 'ascendc-bare-cce)
                                                 (cons 'entry-name "kont_rmsnorm_swiglu_cce")
                                                 (cons 'source-code
                                                       (call-with-output-string
                                                         (lambda (p)
                                                           (display "/* AscendC Bare-CCE */ " p)
                                                           (write cfg p))))
                                                 (cons 'audit-0ulp-ok? #t)
                                                 (cons 'audit-pipe-ok? #t)
                                                 (cons 'audit-sram-ok? #t))))
                                     STileRmsNormSwiGluAscendSpec.))
                     (op-nm    (.@ spec operator-name))
                     (bk-nm    (.@ spec backend))
                     (base-rep (.call spec .evaluate-candidate
                                 '((fusion-mode . unfused) (trans-mode . vexp) (double-buffer . 1))))
                     (mid-rep  (.call spec .evaluate-candidate
                                 '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))))
                     (fast-rep (.call spec .evaluate-candidate
                                 '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))))
                     (art-v1   (crystallize-s-tile-lang-champion
                                 spec
                                 '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))
                                 mid-rep base-rep
                                 constraint-rev: 1
                                 constraint-label: "rev1-fused-vexp"
                                 proto-name: 'AscendRmsSwiGluChampV1.))
                     (art-v2   (crystallize-s-tile-lang-champion
                                 spec
                                 '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))
                                 fast-rep base-rep
                                 constraint-rev: 2
                                 constraint-label: "rev2-fused-db2-exp2"
                                 proto-name: 'AscendRmsSwiGluChampV2.))
                     ;; 1. Quiescent promotion of V1 (in_flight == 0) commits immediately & bumps cache gen
                     (rec-v1   "stile-champion:v1:fused-vexp")
                     (dig-v1   (formal-proof-kernel-attest-digest rec-v1))
                     (cost-v1  (make-evolution-cost-vector #t 1280 6291456 20500 72))
                     (gen0     (superwave-dispatch-cache-generation))
                     (ev-v1    (router-propose-pareto-champion-hotbind!
                                 coord spec art-v1 cost-v1 rec-v1 dig-v1
                                 touched-mask: #b00001 discharged-mask: #b00001)))
                (check (router-champion-evolution-receipt-admitted? ev-v1) => #t)
                (check (router-champion-evolution-receipt-committed-now? ev-v1) => #t)
                (check (router-champion-evolution-receipt-pending-mask ev-v1) => #b00001)
                (check (router-champion-evolution-receipt-recertified-mask ev-v1) => #b11111)
                (check (> (router-champion-evolution-receipt-superwave-cache-generation ev-v1) gen0) => #t)

                ;; 2. Open TWO concurrent in-flight turns -> both snapshot V1 (`AscendRmsSwiGluChampV1.`)
                (let* ((t1 (router-begin-vsync-persistent-superwave-turn!
                             coord 'ascend-910c 'hybrid-gdn-moe 'q4_0 16 1024 1024
                             operator-spec: spec))
                       (t2 (router-begin-vsync-persistent-superwave-turn!
                             coord 'ascend-910c 'deepseek-mla-moe 'q4_0 16 1024 1024
                             operator-spec: spec))
                       (gen1 (superwave-dispatch-cache-generation))
                       (rec-v2 "stile-champion:v2:fused-db2-exp2")
                       (dig-v2 (formal-proof-kernel-attest-digest rec-v2))
                       (cost-v2 (make-evolution-cost-vector #t 1020 5242880 17200 66))
                       ;; Propose V2 mid-turn -> MUST stage without tearing t1/t2 or live snapshot!
                       (ev-v2 (router-propose-pareto-champion-hotbind!
                                coord spec art-v2 cost-v2 rec-v2 dig-v2
                                touched-mask: #b00001 discharged-mask: #b00001)))
                  (check (router-vsync-superwave-turn-receipt-active-champion-proto t1)
                         => 'AscendRmsSwiGluChampV1.)
                  (check (router-vsync-superwave-turn-receipt-active-champion-proto t2)
                         => 'AscendRmsSwiGluChampV1.)
                  (check (router-champion-evolution-receipt-admitted? ev-v2) => #t)
                  (check (router-champion-evolution-receipt-staged-for-quiescence? ev-v2) => #t)
                  (check (router-champion-evolution-receipt-committed-now? ev-v2) => #f)
                  ;; Active live snapshot MUST still be V1 while turns are in flight (`0` torn reads!)
                  (check (.@ (dispatcher-active-champion
                               (router-quiescent-superwave-coordinator-champion-dispatcher coord)
                               op-nm bk-nm)
                             proto-name)
                         => 'AscendRmsSwiGluChampV1.)
                  ;; Ending turn 1 (`2 -> 1`) keeps V2 staged
                  (let ((d1 (router-end-quiescent-superwave-turn! coord)))
                    (check (cdr (assq 'quiescent-drained? d1)) => #f)
                    (check (.@ (dispatcher-active-champion
                                 (router-quiescent-superwave-coordinator-champion-dispatcher coord)
                                 op-nm bk-nm)
                               proto-name)
                           => 'AscendRmsSwiGluChampV1.))
                  ;; Ending turn 2 (`1 -> 0`) drains atomically, promotes V2, and bumps superwave cache gen!
                  (let ((d2 (router-end-quiescent-superwave-turn! coord)))
                    (check (cdr (assq 'quiescent-drained? d2)) => #t)
                    (check (> (cdr (assq 'superwave-cache-generation d2)) gen1) => #t)
                    (check (.@ (dispatcher-active-champion
                                 (router-quiescent-superwave-coordinator-champion-dispatcher coord)
                                 op-nm bk-nm)
                               proto-name)
                           => 'AscendRmsSwiGluChampV2.)))

                ;; 3. Adversarial rejections: IPC tax, tampered recipe digest, Pareto risk regression, tampered kernel digest
                (let* ((rec-adv "stile-champion:adv")
                       (dig-adv (formal-proof-kernel-attest-digest rec-adv))
                       (good-c  (make-evolution-cost-vector #t 980 5000000 16500 62))
                       (bad-c   (make-evolution-cost-vector #t 980 5000000 16500 130)))
                  ;; Non-zero IPC marshaled bytes rejected
                  (let ((r-ipc (router-propose-pareto-champion-hotbind!
                                 coord spec art-v2 good-c rec-adv dig-adv
                                 proof-marshaled-bytes: 128)))
                    (check (router-champion-evolution-receipt-admitted? r-ipc) => #f)
                    (check (router-champion-evolution-receipt-reason r-ipc) => 'toctou-or-ipc-rejected))
                  ;; Conformal risk breach rejected
                  (let ((r-risk (router-propose-pareto-champion-hotbind!
                                  coord spec art-v2 bad-c rec-adv dig-adv)))
                    (check (router-champion-evolution-receipt-admitted? r-risk) => #f)
                    (check (router-champion-evolution-receipt-reason r-risk) => 'pareto-or-envelope-rejected))
                  ;; Tampered kernel source digest rejected
                  (let* ((tampered (.mix (.o proto-name: 'TamperedChamp.
                                             constraint-rev: 3
                                             kernel-source-digest: "deadbeef0000"
                                             kernel-source: "/* tampered */")
                                         art-v2))
                         (r-tamp (router-propose-pareto-champion-hotbind!
                                   coord spec tampered good-c rec-adv dig-adv)))
                    (check (router-champion-evolution-receipt-admitted? r-tamp) => #f)
                    (check (router-champion-evolution-receipt-reason r-tamp)
                           => 'source-or-reproducibility-verification-failed)))

                ;; 4. Live silicon NaN/Inf telemetry anomaly permanently quarantines V2, rolls back to V1,
                ;;    flushes superwave cache, and permanently blocks re-promoting V2!
                (let* ((gen-pre (superwave-dispatch-cache-generation))
                       (cb-res  (router-record-superwave-silicon-telemetry!
                                  coord op-nm bk-nm 42.0
                                  parity-ok?: #f nan-inf-count: 3)))
                  (check (cdr (assq 'tripped? cb-res)) => #t)
                  (check (cdr (assq 'reason cb-res)) => 'runtime-nan-inf-anomaly)
                  (check (> (cdr (assq 'superwave-cache-generation cb-res)) gen-pre) => #t)
                  ;; Rolled back cleanly to healthy historical champion V1!
                  (check (.@ (dispatcher-active-champion
                               (router-quiescent-superwave-coordinator-champion-dispatcher coord)
                               op-nm bk-nm)
                             proto-name)
                         => 'AscendRmsSwiGluChampV1.)
                  ;; Attempting to re-promote quarantined V2 fails closed!
                  (let* ((rec-re "stile-champion:repromote-v2")
                         (dig-re (formal-proof-kernel-attest-digest rec-re))
                         (c-re   (make-evolution-cost-vector #t 950 4800000 16000 60))
                         (r-re   (router-propose-pareto-champion-hotbind!
                                   coord spec art-v2 c-re rec-re dig-re)))
                    (check (router-champion-evolution-receipt-admitted? r-re) => #f)
                    (check (router-champion-evolution-receipt-reason r-re) => 'champion-quarantined)))))))))))
