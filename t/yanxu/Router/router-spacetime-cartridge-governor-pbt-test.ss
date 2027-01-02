;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Live Neural Test Suite for `Router.spacetime-cartridge-governor`
;;; (`t/yanxu/Router/router-spacetime-cartridge-governor-pbt-test.ss`, `< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/runtime/edvm/two-sided-spacetime
        :tao3k/kontinuum/router/spacetime-cartridge-governor/types
        :tao3k/kontinuum/router/spacetime-cartridge-governor/objects
        :tao3k/kontinuum/router/spacetime-cartridge-governor/interface)

(export router-spacetime-cartridge-governor-pbt-test)

(def (%mk-think-steps n goal-at refute-at)
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (let* ((tk (fx+ 5 (fxmodulo i 29)))
             (pc (cond
                   ((fx= i 0) "<think> ")
                   ((fx= i refute-at) "bad_branch(a, b).")
                   ((fx= i goal-at) "fact(tx, signed, alice).")
                   (else " reasoning_step")))
             (rf? (fx= i refute-at)))
        (lp (fx+ i 1) (cons (list tk pc rf?) acc))))))

(def router-spacetime-cartridge-governor-pbt-test
  (test-suite "Router.spacetime-cartridge-governor — Bellman Spacetime Thinking & Bucket-1 E_univ Cartridge PBT"

    (test-case "SCG-0: Yuanxu ScopeType contract, ShannonSourceChannel inheritance, asymmetric channel & 1/5 LeanPoo recert"
      (dock-blind-interconnect-port-capability!)
      (def cap (make-native-leanpoo-proof-kernel-capability))
      (with-formal-proof-kernel-capability cap
        (lambda ()
          (def exports (.@ (.@ SpacetimeCartridgeGovernor core) exports))
          (check (element? RouterSpacetimeCartridgeGovernorScopeType exports) => #t)
          (check (eq? (.@ (validate RouterSpacetimeCartridgeGovernorScopeType exports)
                          RouterSpacetimeCartridgeGovernorProto.)
                      RouterSpacetimeCartridgeGovernorProto.) => #t)
          (check (shannon-source-channel-contract-valid?
                   RouterSpacetimeCartridgeGovernorProto.) => #t)
          (check (and (engine-contract-admissible?
                        RouterSpacetimeCartridgeGovernorProto. 'pbt-audit) #t) => #t)
          (check (router-select-asymmetric-kernel-wave-channel 1) => 'asymmetric-vector-or-amx)
          (check (router-select-asymmetric-kernel-wave-channel 16) => 'ping-pong-matrix-or-cube)
          (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pm cm)
                          (router-recertify-spacetime-cartridge-governor-policy! obl5 32 105))
                         ((bad? _bp bc)
                          (router-recertify-spacetime-cartridge-governor-policy! obl5 8 105)))
              (check ok? => #t)
              (check pm => #b00001)
              (check cm => #b11111)
              (check bad? => #f)
              (check (< bc #b11111) => #t))))))

    (test-case "SCG-2 & SCG-3: exact-lossless firewall vs certified-shortcircuit Bellman gdnRoMode=1, 0-ULP CoT KV isolation & spine sub-depth"
      (reset-router-spacetime-cartridge-governor-metrics!)
      (let* ((nl 4) (hdim 16) (vsz 96)
             (m-unc (model-create-hybrid-ssm nl hdim 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 vsz 4 20262801))
             (m     (model-create-hybrid-ssm nl hdim 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 vsz 4 20262801))
             ;; Install a confident trained semantic direction on row 0 of `m`'s `lm-head` + `rms-final`
             ;; while keeping `m-unc` uncalibrated high-entropy to test BOTH sides of the Shannon gate!
             (_shrp (let ((lmh (model-prop m 'lm-head))
                          (rmf (model-prop m 'rms-final)))
                      (let clp ((i 0))
                        (when (fx< i (f32vector-length lmh))
                          (f32vector-set! lmh i 0.0)
                          (clp (fx+ i 1))))
                      (let dlp ((d 0))
                        (when (fx< d hdim)
                          (f32vector-set! rmf d 4.0)
                          (f32vector-set! lmh d 18.0)
                          (f32vector-set! lmh (fx+ hdim d) -18.0)
                          (dlp (fx+ d 1))))))
             (akv (emmu-arena-create 192 (max 1024 (model-kv-block-bytes m))))
             (spec (make-ascent-think-spec
                     '() '((signed verified)) '() '((tx verified alice))))
             (steps (%mk-think-steps 48 31 6)))
        ;; Ensure deterministic positive hidden projection at exit-layer on `m` by probing sign once:
        (let* ((p-seq (emmu-seq-create akv 8))
               (hp    (make-f32vector hdim 0.0)))
          (forward-row-step! m p-seq 0 23 #f #f 0 2 #f hp)
          (emmu-seq-release-all! p-seq)
          (let ((lmh (model-prop m 'lm-head)))
            (let dlp ((d 0))
              (when (fx< d hdim)
                (let ((sgn (if (>= (f32vector-ref hp d) 0.0) 18.0 -18.0)))
                  (f32vector-set! lmh d sgn)
                  (f32vector-set! lmh (fx+ hdim d) (- sgn)))
                (dlp (fx+ d 1))))))
        (let ((seq-unc (emmu-seq-create akv 24))
              (seq-ll (emmu-seq-create akv 24))
              (seq-cs (emmu-seq-create akv 24))
              (seq-clean (emmu-seq-create akv 24))
              (mf-unc (create-edvm-seq-manifold 64 nl))
              (mf-ll (create-edvm-seq-manifold 64 nl))
              (mf-cs (create-edvm-seq-manifold 64 nl))
              (mf-cl (create-edvm-seq-manifold 64 nl)))
          (try
            (attach-edvm-manifold! seq-unc mf-unc)
            (attach-edvm-manifold! seq-ll mf-ll)
            (attach-edvm-manifold! seq-cs mf-cs)
            (attach-edvm-manifold! seq-clean mf-cl)
            ;; 0. Uncalibrated high-entropy model (`H > 750 mbits`) fail-closes sub-depth to full depth!
            (let ((r-unc (router-execute-spacetime-thinking-turn!
                           m-unc seq-unc 0 3 steps 19
                           followup-tok: 23 mode: 'certified-shortcircuit
                           min-think-budget: 32 max-think-budget: 128
                           ascent-spec: spec subdepth-exit-layer: 2)))
              (check (router-spacetime-think-receipt-think-tokens-emitted r-unc) => 32)
              (check (router-spacetime-think-receipt-subdepth-admitted? r-unc) => #f)
              (check (router-spacetime-think-receipt-effective-moe-layers r-unc) => nl))
            ;; 1. Exact-lossless firewall on confident model `m`: NEVER early-closes, NEVER retracts KV, NEVER skips MoE layers!
            (let ((r-ll (router-execute-spacetime-thinking-turn!
                          m seq-ll 0 3 steps 19
                          followup-tok: 23 mode: 'exact-lossless
                          min-think-budget: 32 max-think-budget: 128
                          ascent-spec: spec subdepth-exit-layer: 2)))
              (check (router-spacetime-think-receipt-exact-lossless-firewall? r-ll) => #t)
              (check (router-spacetime-think-receipt-think-tokens-emitted r-ll) => 48)
              (check (router-spacetime-think-receipt-think-kv-retracted? r-ll) => #f)
              (check (router-spacetime-think-receipt-subdepth-admitted? r-ll) => #f)
              (check (router-spacetime-think-receipt-effective-moe-layers r-ll) => nl)
              (check (router-spacetime-think-receipt-coordinates-locked? r-ll) => #t))
            ;; 2. Certified-shortcircuit on confident model `m`: Ascent closes at 32 (< 48, < 128), tombstones 1 dead branch,
            ;;    retracts CoT KV, locks gdnRoMode=1 coordinates (`kvPos == gdnSteps == ropePos`), and admits spine sub-depth!
            (let ((r-cs (router-execute-spacetime-thinking-turn!
                          m seq-cs 0 3 steps 19
                          followup-tok: 23 mode: 'certified-shortcircuit
                          min-think-budget: 32 max-think-budget: 128
                          ascent-spec: spec subdepth-exit-layer: 2
                          effective-batch-m: 2 tau-cert-mnats: 105 stage-risk-mnats: 24)))
              (check (router-spacetime-think-receipt-exact-lossless-firewall? r-cs) => #f)
              (check (router-spacetime-think-receipt-think-tokens-emitted r-cs) => 32)
              (check (router-spacetime-think-receipt-think-close-reason r-cs) => 'ascent-goal-certified)
              (check (router-spacetime-think-receipt-dead-branches-tombstoned r-cs) => 1)
              (check (router-spacetime-think-receipt-think-kv-retracted? r-cs) => #t)
              (check (router-spacetime-think-receipt-coordinates-locked? r-cs) => #t)
              (check (router-spacetime-think-receipt-kv-pos-after r-cs) =>
                     (router-spacetime-think-receipt-gdn-steps-after r-cs))
              (check (router-spacetime-think-receipt-kv-pos-after r-cs) =>
                     (router-spacetime-think-receipt-rope-pos-after r-cs))
              (check (router-spacetime-think-receipt-subdepth-admitted? r-cs) => #t)
              (check (> (router-spacetime-think-receipt-moe-bytes-saved r-cs) 0) => #t)
              (check (router-spacetime-think-receipt-kernel-wave-channel r-cs) => 'asymmetric-vector-or-amx)
              (check (> (router-spacetime-think-receipt-shannon-spacetime-gain r-cs) 3.5) => #t)
              (check (<= (router-spacetime-think-receipt-conformal-risk-mnats r-cs)
                         (router-spacetime-think-receipt-tau-cert-mnats r-cs)) => #t))
            ;; 3. Conformal risk breach on confident model `m` fail-closes sub-depth back to full depth (`nl`)!
            (let ((r-hi (router-execute-spacetime-thinking-turn!
                          m seq-clean 0 3 (%mk-think-steps 34 31 -1) 19
                          followup-tok: 23 mode: 'certified-shortcircuit
                          min-think-budget: 32 max-think-budget: 128
                          ascent-spec: spec subdepth-exit-layer: 2
                          tau-cert-mnats: 20 stage-risk-mnats: 45)))
              (check (router-spacetime-think-receipt-subdepth-admitted? r-hi) => #f)
              (check (router-spacetime-think-receipt-effective-moe-layers r-hi) => nl))
            ;; 4. Pure GqaMoe 0-ULP ephemeral CoT KV zero-bleed parity vs clean non-CoT reference!
            (let* ((mg (model-create-gqa-moe 2 32 4 2 1 4 2 16 16 64 8 20262802))
                   (ag (emmu-arena-create 96 (max 1024 (model-kv-block-bytes mg))))
                   (s1 (emmu-seq-create ag 16))
                   (s2 (emmu-seq-create ag 16)))
              (try
                (let ((rc1 (router-execute-spacetime-thinking-turn!
                             mg s1 0 5 '((13 " <think>") (17 " draft1") (19 " draft2")) 41
                             mode: 'certified-shortcircuit min-think-budget: 32 max-think-budget: 64))
                      (rc2 (router-execute-spacetime-thinking-turn!
                             mg s2 0 5 '((2 " <think>") (2 " pad") (2 " pad")) 41
                             mode: 'certified-shortcircuit min-think-budget: 32 max-think-budget: 64)))
                  (check (not (= (router-spacetime-think-receipt-audit-recall-fnv64 rc1)
                                 (router-spacetime-think-receipt-audit-recall-fnv64 rc2))) => #t)
                  (check (= (router-spacetime-think-receipt-active-zero-bleed-fnv64 rc1)
                            (router-spacetime-think-receipt-active-zero-bleed-fnv64 rc2)) => #t))
                (finally
                  (emmu-seq-release-all! s1)
                  (emmu-seq-release-all! s2)
                  (emmu-arena-destroy! ag))))
            ;; 5. Constructive spine-preserving sub-depth vs naive LayerSkip dominance audit!
            (let ((aud (edvm-compare-subdepth-vs-naive-layerskip!
                         m-unc akv '(3 7 11 5) 2)))
              (check (subdepth-vs-layerskip-audit-spine-dominates-layerskip? aud) => #t)
              (check (> (subdepth-vs-layerskip-audit-moe-bytes-saved aud) 0) => #t))
            (finally
              (emmu-seq-release-all! seq-unc)
              (emmu-seq-release-all! seq-ll)
              (emmu-seq-release-all! seq-cs)
              (emmu-seq-release-all! seq-clean)
              (emmu-arena-destroy! akv))))))

    (test-case "SCG-1 & SCG-4: Multi-turn monotonic L0 self-acceleration, HybridSsm->GqaMoe/MlaMoe Bucket-1 E_univ graduation, taint/tenant/E_iso firewalls & DRed instant revocation"
      (dock-blind-interconnect-port-capability!)
      (def cap (make-native-leanpoo-proof-kernel-capability))
      (with-formal-proof-kernel-capability cap
        (lambda ()
          (let* ((m-ssm (model-create-hybrid-ssm 4 16 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 96 4 20262811))
                 (m-gqa (model-create-gqa-moe 2 24 3 1 1 4 2 24 8 128 4 20262812))
                 (m-mla (model-create-mla-moe 2 32 4 8 8 4 4 2 32 8 160 4 20262813))
                 (akv-s (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m-ssm))))
                 (seq-s (emmu-seq-create akv-s 12))
                 (mf-s  (attach-edvm-manifold! seq-s (create-edvm-seq-manifold 32 4)))
                 (mf-g  (create-edvm-seq-manifold 32 2))
                 (mf-m  (create-edvm-seq-manifold 32 2))
                 (sg-g  (sgpt-plasticity-runtime-create 24 4))
                 (sg-m  (sgpt-plasticity-runtime-create 32 4))
                 (obank (oestm-bank-create 8 4))
                 (tx-f  (epistemic-federation-runtime-create #x4111 101 96 #x55aa))
                 (rx-g  (epistemic-federation-runtime-create #x4222 202 128 #x55aa sgpt-runtime: sg-g))
                 (rx-m  (epistemic-federation-runtime-create #x4333 303 160 #x55aa sgpt-runtime: sg-m))
                 (hub   (create-router-cartridge-governor-hub confirm-turns: 2 tau-cert-mnats: 105))
                 (lanes (vector 1 -1 1 -1 1 -1 1 -1)))
            (try
              ;; 1. Cross-tenant firewall blocks mismatched tenant immediately (`0` waves, `0` leaks).
              (let ((rx-ten (router-step-weave-cartridge-self-accel!
                              hub m-ssm seq-s 0 5
                              weave-tenant-id: "tenant-intruder" weave-domain-u64: 9001
                              expected-tenant-id: "tenant-alpha" expected-domain-u64: 9001
                              route-key: 'lemma-alpha fwht-lanes: lanes premise-clause: 2)))
                (check (router-cartridge-turn-receipt-admitted? rx-ten) => #f)
                (check (router-cartridge-turn-receipt-phase rx-ten) => 'cross-tenant-rejected))
              ;; 2. Tainted provenance blocks graduation (`crystallized-now? = #f`).
              (let ((rt1 (router-step-weave-cartridge-self-accel!
                           hub m-ssm seq-s 0 5
                           weave-tenant-id: "tenant-alpha" weave-domain-u64: 9001
                           route-key: 'lemma-tainted fwht-lanes: lanes premise-clause: 3
                           tainted-ancestors?: #t))
                    (rt2 (router-step-weave-cartridge-self-accel!
                           hub m-ssm seq-s 1 5
                           weave-tenant-id: "tenant-alpha" weave-domain-u64: 9001
                           route-key: 'lemma-tainted fwht-lanes: lanes premise-clause: 3
                           tainted-ancestors?: #t)))
                (check (router-cartridge-turn-receipt-taint-blocked? rt1) => #t)
                (check (router-cartridge-turn-receipt-taint-blocked? rt2) => #t)
                (check (router-cartridge-turn-receipt-crystallized-now? rt2) => #f)
                (check (router-lookup-tenant-cartridge-crystal
                         hub "tenant-alpha" 9001 'lemma-tainted) => #f))
              ;; 3. Turn 1 explore -> Turn 2 confirm & emit Bucket-1 E_univ to GqaMoe (blocking cross-arch E_iso!)
              ;;    -> Turn 3 local `0`-Wave `L0` hit -> Heterogeneous GqaMoe & MlaMoe `0`-Wave `L0` hits!
              (let* ((t1 (router-step-weave-cartridge-self-accel!
                           hub m-ssm seq-s 2 9
                           weave-tenant-id: "tenant-alpha" weave-domain-u64: 9001
                           route-key: 'lemma-alpha fwht-lanes: lanes premise-clause: 2))
                     (t2 (router-step-weave-cartridge-self-accel!
                           hub m-ssm seq-s 3 9
                           weave-tenant-id: "tenant-alpha" weave-domain-u64: 9001
                           route-key: 'lemma-alpha fwht-lanes: lanes premise-clause: 2
                           tx-fed: tx-f rx-fed: rx-g
                           consumer-model: m-gqa consumer-mf: mf-g consumer-sgpt: sg-g
                           peer-id: 'ssm-prod peer-slot: 0 slot-idx: 1))
                     (t3 (router-step-weave-cartridge-self-accel!
                           hub m-ssm seq-s 4 9
                           weave-tenant-id: "tenant-alpha" weave-domain-u64: 9001
                           route-key: 'lemma-alpha fwht-lanes: lanes premise-clause: 2)))
                (check (router-cartridge-turn-receipt-phase t1) => 'explore-neural)
                (check (router-cartridge-turn-receipt-phase t2) => 'crystallized-confirm)
                (check (router-cartridge-turn-receipt-crystallized-now? t2) => #t)
                (check (router-cartridge-turn-receipt-cross-arch-e-iso-blocked? t2) => #t)
                (check (router-cartridge-turn-receipt-heterogeneous-e-univ-mounted? t2) => #t)
                (check (router-cartridge-turn-receipt-phase t3) => 'zero-wave-l0-hit)
                (check (router-cartridge-turn-receipt-zero-wave-l0? t3) => #t)
                (check (router-cartridge-turn-receipt-neural-layers-woken t3) => 0)
                (check (> (router-cartridge-turn-receipt-physical-shannon-bytes t1)
                          (router-cartridge-turn-receipt-physical-shannon-bytes t2)) => #t)
                (check (> (router-cartridge-turn-receipt-physical-shannon-bytes t2)
                          (router-cartridge-turn-receipt-physical-shannon-bytes t3)) => #t)
                (check (> (router-cartridge-turn-receipt-turn-shannon-gain t3) 100.0) => #t)
                ;; Also graduate to MlaMoe peer and verify both GqaMoe and MlaMoe serve at 0 GPU waves!
                (let* ((cart-m (edvm-emit-neural-lemma-cartridge!
                                 m-ssm seq-s tx-f rx-m 'ssm-prod 1 2 301
                                 'lemma-alpha lanes 2 5 9))
                       (mnt-m  (edvm-graduate-cartridge-to-peer!
                                 m-mla mf-m sg-m rx-m cart-m 'ssm-prod))
                       (srv-g  (router-serve-graduated-heterogeneous-peer-l0!
                                 hub m-gqa mf-g sg-g 'lemma-alpha lanes 3 9))
                       (srv-m  (router-serve-graduated-heterogeneous-peer-l0!
                                 hub m-mla mf-m sg-m 'lemma-alpha lanes 5 9)))
                  (check (graduated-peer-mount-receipt-mounted-zero-gpu? mnt-m) => #t)
                  (check (router-cartridge-turn-receipt-zero-wave-l0? srv-g) => #t)
                  (check (router-cartridge-turn-receipt-neural-layers-woken srv-g) => 0)
                  (check (router-cartridge-turn-receipt-zero-wave-l0? srv-m) => #t)
                  (check (router-cartridge-turn-receipt-neural-layers-woken srv-m) => 0))
                ;; 4. `OESTM -> DRed` premise retraction instantaneously revokes hub crystal + GqaMoe/MlaMoe peer L0!
                (let ((new-ep (router-retract-weave-cartridge-dred!
                                hub 2 consumer-mf: mf-g consumer-sgpt: sg-g
                                oestm-bank: obank read-clauses: '(0)))
                      (_rev-m (edvm-revoke-graduated-clause-dred! mf-m sg-m obank '(0) 2)))
                  (check (> new-ep 0) => #t)
                  (check (router-lookup-tenant-cartridge-crystal
                           hub "tenant-alpha" 9001 'lemma-alpha) => #f)
                  (let ((post-g   (router-serve-graduated-heterogeneous-peer-l0!
                                    hub m-gqa mf-g sg-g 'lemma-alpha lanes 3 9))
                        (post-m   (router-serve-graduated-heterogeneous-peer-l0!
                                    hub m-mla mf-m sg-m 'lemma-alpha lanes 5 9))
                        (post-hub (router-step-weave-cartridge-self-accel!
                                    hub m-ssm seq-s 6 9
                                    weave-tenant-id: "tenant-alpha" weave-domain-u64: 9001
                                    route-key: 'lemma-alpha fwht-lanes: lanes premise-clause: 2)))
                    (check (router-cartridge-turn-receipt-zero-wave-l0? post-g) => #f)
                    (check (router-cartridge-turn-receipt-zero-wave-l0? post-m) => #f)
                    (check (router-cartridge-turn-receipt-zero-wave-l0? post-hub) => #f)
                    (check (router-cartridge-turn-receipt-stale-l0-hits post-hub) => 0))))
              (finally
                (epistemic-federation-runtime-close! tx-f)
                (epistemic-federation-runtime-close! rx-g)
                (epistemic-federation-runtime-close! rx-m)
                (emmu-seq-release-all! seq-s)
                (emmu-arena-destroy! akv-s)))))))))
