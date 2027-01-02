;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Suite for `Router.federated-counter-gossip`
;;; (`Bucket-1` `64B` MAC Federated Hardware-Counter 4D Pareto Telemetry Gossip
;;; + Coupled `Kernel.bitplane-dma` `256B` Sealed `Super32` Scatter-Gather DMA, `< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .@ .call .o .mix object?)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma kbdma.)
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/router/quiescent-superwave/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/federated-counter-gossip/types
        :tao3k/kontinuum/router/federated-counter-gossip/objects
        :tao3k/kontinuum/router/federated-counter-gossip/interface)

(export router-federated-counter-gossip-pbt-test)

(def (%mk-c3-and-obl5)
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

(def router-federated-counter-gossip-pbt-test
  (test-suite "Router.federated-counter-gossip Bucket-1 64B MAC Byzantine Firewall & Coupled 256B Bitplane DMA"

    (test-case "FCG-0: RouterFederatedCounterGossipScopeType, Shannon First Law & 1/5 LeanPoo selective recert"
      (reset-router-federated-counter-gossip-metrics!)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let ((exports (.@ (.@ FederatedCounterGossip core) exports)))
              (check (object? FederatedCounterGossip) => #t)
              (check (element? RouterFederatedCounterGossipScopeType exports) => #t)
              (check (eq? (.@ (validate RouterFederatedCounterGossipScopeType exports)
                              RouterFederatedCounterGossipProto.)
                          RouterFederatedCounterGossipProto.) => #t)
              (check (shannon-source-channel-contract-valid? RouterFederatedCounterGossipProto.) => #t)
              (check (engine-contract-admissible? RouterFederatedCounterGossipProto. 'pbt) => #t))
            (let-values (((_c3 obl5) (%mk-c3-and-obl5)))
              (let ((ok-r  (router-recertify-federated-counter-gossip-policy!
                             obl5 new-min-honest-peers: 2 new-shannon-min-wait-us: 40 new-tau-cert-mnats: 90))
                    (bad-r (router-recertify-federated-counter-gossip-policy!
                             obl5 new-min-honest-peers: 2 new-shannon-min-wait-us: 40 new-tau-cert-mnats: 500)))
                (check (cdr (assq 'admitted? ok-r)) => #t)
                (check (cdr (assq 'pending-mask ok-r)) => #b00010)
                (check (cdr (assq 'recertified-mask ok-r)) => #b11111)
                (check (cdr (assq 'cached-untouched-obligations ok-r)) => 4)
                (check (cdr (assq 'admitted? bad-r)) => #f)))))))

    (test-case "FCG-1: Five-gate Bucket-1 64B MAC Byzantine firewall & worst-case tail honest aggregation"
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((hub (create-router-federated-counter-hub
                          weave-tenant-id: "tenant-alpha" weave-domain-u64: 42))
                   ;; 1. Forged MAC rejected:
                   (f-forged (encode-federated-counter-bucket1-frame
                               hub 1 850 4000000 15000 60 tamper-mac?: #t))
                   (r-forged (router-ingest-federated-counter-gossip!
                               hub 'peer-apple-m4 f-forged
                               peer-tenant-id: "tenant-alpha" peer-domain-u64: 42))
                   ;; 2. Cross-tenant packet blocked:
                   (f-xten   (encode-federated-counter-bucket1-frame
                               hub 1 850 4000000 15000 60))
                   (r-xten   (router-ingest-federated-counter-gossip!
                               hub 'peer-evil-tenant f-xten
                               peer-tenant-id: "tenant-beta" peer-domain-u64: 42))
                   ;; 3. Byzantine clock-spoofed impossible sub-Shannon floor (`wait-us = 2 < 50`) slashed & permanently banned:
                   (f-byz    (encode-federated-counter-bucket1-frame
                               hub 1 2 64 5 10))
                   (r-byz    (router-ingest-federated-counter-gossip!
                               hub 'peer-spoof-clock f-byz
                               peer-tenant-id: "tenant-alpha" peer-domain-u64: 42))
                   (f-byz2   (encode-federated-counter-bucket1-frame
                               hub 2 900 4200000 16000 64))
                   (r-byz2   (router-ingest-federated-counter-gossip!
                               hub 'peer-spoof-clock f-byz2
                               peer-tenant-id: "tenant-alpha" peer-domain-u64: 42))
                   ;; 4. Two honest heterogeneous silicon peers (`peer-apple-m4` + `peer-ascend-910c`):
                   (f-p1     (encode-federated-counter-bucket1-frame
                               hub 1 820 3800000 14200 58))
                   (r-p1     (router-ingest-federated-counter-gossip!
                               hub 'peer-apple-m4 f-p1
                               peer-tenant-id: "tenant-alpha" peer-domain-u64: 42))
                   ;; Replay of seq 1 from `peer-apple-m4` rejected:
                   (r-rep    (router-ingest-federated-counter-gossip!
                               hub 'peer-apple-m4 f-p1
                               peer-tenant-id: "tenant-alpha" peer-domain-u64: 42))
                   (f-p2     (encode-federated-counter-bucket1-frame
                               hub 1 1080 5100000 18900 71))
                   (r-p2     (router-ingest-federated-counter-gossip!
                               hub 'peer-ascend-910c f-p2
                               peer-tenant-id: "tenant-alpha" peer-domain-u64: 42)))
              (check (router-federated-gossip-ingest-receipt-wire-bytes r-p1) => 96)
              (check (router-federated-gossip-ingest-receipt-admitted? r-forged) => #f)
              (check (router-federated-gossip-ingest-receipt-admitted? r-xten) => #f)
              (check (router-federated-gossip-ingest-receipt-admitted? r-byz) => #f)
              (check (router-federated-gossip-ingest-receipt-verdict-tag r-byz) => 'slash-byzantine)
              (check (> (router-federated-gossip-ingest-receipt-slashed-bond r-byz) 0) => #t)
              ;; Slashed peer remains permanently blocked even with seemingly valid seq=2:
              (check (router-federated-gossip-ingest-receipt-admitted? r-byz2) => #f)
              (check (router-federated-gossip-ingest-receipt-verdict-tag r-byz2) => 'blocked-tenant-or-quarantined)
              (check (router-federated-gossip-ingest-receipt-admitted? r-p1) => #t)
              (check (router-federated-gossip-ingest-receipt-admitted? r-rep) => #f)
              (check (router-federated-gossip-ingest-receipt-admitted? r-p2) => #t)
              (let-values (((cvec nh) (router-aggregate-honest-federated-cost-vector hub)))
                (check nh => 2)
                ;; Worst-case tail envelope preserved (`1080`, `5100000`, `18900`, `71`), zero spoof dilution!
                (check (evolution-cost-vector-tail-wait-us cvec) => 1080)
                (check (evolution-cost-vector-dram-bytes cvec) => 5100000)
                (check (evolution-cost-vector-energy-uj cvec) => 18900)
                (check (evolution-cost-vector-risk-mnats cvec) => 71)))))))

    (test-case "FCG-2: Quiescent & active-wave zero-tear federated S-Tile-Lang promotion, circuit-breaker quarantine, and 256B Super32 DMA"
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((c3 obl5) (%mk-c3-and-obl5)))
              (let* ((coord (create-router-quiescent-superwave-coordinator
                              c3 obl5 initial-wait-us: 1900 initial-dram-bytes: 9200000
                              initial-energy-uj: 32000 initial-risk-mnats: 84))
                     (spec  (.mix (.o .emit-kernel-source:
                                      (lambda (cfg)
                                        (list (cons 'language 'ascendc-bare-cce)
                                              (cons 'entry-name "kont_rmsnorm_swiglu_cce")
                                              (cons 'source-code
                                                    (call-with-output-string
                                                      (lambda (p) (display "/* AscendC */ " p) (write cfg p))))
                                              (cons 'audit-0ulp-ok? #t)
                                              (cons 'audit-pipe-ok? #t)
                                              (cons 'audit-sram-ok? #t))))
                                  STileRmsNormSwiGluAscendSpec.))
                     (op-nm (.@ spec operator-name))
                     (bk-nm (.@ spec backend))
                     (base-r (.call spec .evaluate-candidate '((fusion-mode . unfused) (trans-mode . vexp) (double-buffer . 1))))
                     (mid-r  (.call spec .evaluate-candidate '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))))
                     (fast-r (.call spec .evaluate-candidate '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))))
                     (art1   (crystallize-s-tile-lang-champion
                               spec '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))
                               mid-r base-r constraint-rev: 1 constraint-label: "rev1"
                               proto-name: 'FedChampV1.))
                     (art2   (crystallize-s-tile-lang-champion
                               spec '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))
                               fast-r base-r constraint-rev: 2 constraint-label: "rev2"
                               proto-name: 'FedChampV2.))
                     (hub   (create-router-federated-counter-hub
                              weave-tenant-id: "tenant-fed" weave-domain-u64: 19))
                     (rec1  "stile:fed-counter:v1")
                     (dig1  (formal-proof-kernel-attest-digest rec1))
                     (rec2  "stile:fed-counter:v2")
                     (dig2  (formal-proof-kernel-attest-digest rec2)))
                (router-ingest-federated-counter-gossip!
                  hub 'peer-m4 (encode-federated-counter-bucket1-frame hub 1 1150 6100000 21000 72)
                  peer-tenant-id: "tenant-fed" peer-domain-u64: 19)
                (router-ingest-federated-counter-gossip!
                  hub 'peer-910c (encode-federated-counter-bucket1-frame hub 1 1240 6500000 22400 75)
                  peer-tenant-id: "tenant-fed" peer-domain-u64: 19)
                ;; 1. Quiescent promotion of `FedChampV1.` + coupled 256B sealed Super32 DMA pack:
                (let ((ev1 (router-step-federated-counter-pareto-and-bitplane-dma!
                             coord hub op-nm bk-nm
                             candidate-spec: spec candidate-artifact: art1
                             canonical-recipe: rec1 claimed-digest: dig1
                             dma-backend: 'ascend active-m-rows: 32)))
                  (check (router-federated-pareto-and-dma-receipt-admitted? ev1) => #t)
                  (check (router-federated-pareto-and-dma-receipt-committed-quiescent? ev1) => #t)
                  (check (router-federated-pareto-and-dma-receipt-active-champion-proto ev1) => 'FedChampV1.)
                  (check (router-federated-pareto-and-dma-receipt-dma-pack-admitted? ev1) => #t)
                  (check (router-federated-pareto-and-dma-receipt-dma-seal-verified? ev1) => #t)
                  (check (router-federated-pareto-and-dma-receipt-dma-descriptor-bytes ev1) => 256)
                  (check (router-federated-pareto-and-dma-receipt-dma-compute-wave-path ev1) => 'ping-pong-matrix-or-cube)
                  (check (router-federated-pareto-and-dma-receipt-pending-mask ev1) => #b00010)
                  (check (router-federated-pareto-and-dma-receipt-recertified-mask ev1) => #b11111))
                ;; 2. Active-wave zero-tear staging of `FedChampV2.` -> atomic swap on `end-turn`:
                (router-ingest-federated-counter-gossip!
                  hub 'peer-m4 (encode-federated-counter-bucket1-frame hub 2 920 4900000 16800 66)
                  peer-tenant-id: "tenant-fed" peer-domain-u64: 19)
                (router-ingest-federated-counter-gossip!
                  hub 'peer-910c (encode-federated-counter-bucket1-frame hub 2 980 5200000 17500 68)
                  peer-tenant-id: "tenant-fed" peer-domain-u64: 19)
                (let* ((_t1  (router-begin-vsync-persistent-superwave-turn!
                               coord bk-nm 'hybrid-gdn-moe 'q4_0 16 1024 1024 operator-spec: spec))
                       (gen1 (superwave-dispatch-cache-generation))
                       (ev2  (router-step-federated-counter-pareto-and-bitplane-dma!
                               coord hub op-nm bk-nm
                               candidate-spec: spec candidate-artifact: art2
                               canonical-recipe: rec2 claimed-digest: dig2
                               dma-backend: 'metal active-m-rows: 2)))
                  (check (router-federated-pareto-and-dma-receipt-admitted? ev2) => #t)
                  (check (router-federated-pareto-and-dma-receipt-staged-zero-tear? ev2) => #t)
                  (check (router-federated-pareto-and-dma-receipt-active-champion-proto ev2) => 'FedChampV1.)
                  (check (router-federated-pareto-and-dma-receipt-dma-compute-wave-path ev2) => 'asymmetric-vector-or-amx)
                  (let ((dres (router-end-quiescent-superwave-turn! coord)))
                    (check (cdr (assq 'quiescent-drained? dres)) => #t)
                    (check (> (cdr (assq 'superwave-cache-generation dres)) gen1) => #t)
                    (check (.@ (dispatcher-active-champion
                                 (router-quiescent-superwave-coordinator-champion-dispatcher coord)
                                 op-nm bk-nm) proto-name) => 'FedChampV2.)))
                ;; 3. Parity fault trips circuit breaker back to `FedChampV1.` and quarantines `FedChampV2.`:
                (let ((ev-cb (router-step-federated-counter-pareto-and-bitplane-dma!
                               coord hub op-nm bk-nm inject-parity-failure?: #t)))
                  (check (router-federated-pareto-and-dma-receipt-admitted? ev-cb) => #f)
                  (check (router-federated-pareto-and-dma-receipt-circuit-breaker-tripped? ev-cb) => #t)
                  (check (router-federated-pareto-and-dma-receipt-quarantined? ev-cb) => #t)
                  (check (router-federated-pareto-and-dma-receipt-active-champion-proto ev-cb) => 'FedChampV1.))
                (router-ingest-federated-counter-gossip!
                  hub 'peer-m4 (encode-federated-counter-bucket1-frame hub 3 850 4500000 15400 60)
                  peer-tenant-id: "tenant-fed" peer-domain-u64: 19)
                (router-ingest-federated-counter-gossip!
                  hub 'peer-910c (encode-federated-counter-bucket1-frame hub 3 880 4700000 15900 62)
                  peer-tenant-id: "tenant-fed" peer-domain-u64: 19)
                (let ((ev-re (router-step-federated-counter-pareto-and-bitplane-dma!
                               coord hub op-nm bk-nm
                               candidate-spec: spec candidate-artifact: art2
                               canonical-recipe: rec2 claimed-digest: dig2)))
                  (check (router-federated-pareto-and-dma-receipt-admitted? ev-re) => #f)
                  (check (router-federated-pareto-and-dma-receipt-quarantined? ev-re) => #t))))))))))
