;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Top-Level `Kernel.bitplane-dma` (`+super32-scatter-gather`) Sealed `256B`
;;; `Super32` Progressive `MSB/LSB` Scatter-Gather DMA (`REQ-EDVM-45`) Coupled with
;;; `Router.federated-counter-gossip` & `Server.HttpPlane` (`weave-bitplane-dma-counter-gossip-ingress`)
;;; `Bucket-1` `64B` MAC Five-Gate Byzantine-Resilient Cross-Node Federated Hardware-Counter
;;; 4D Pareto Telemetry Gossip, Quiescent Zero-Tear `S-Tile-Lang` Super-Wave Promotion,
;;; and Permanent Digest Quarantine (`REQ-EDVM-46`) Paper Crucible (`< 400 LOC`).

(import (only-in :clan/poo/object .@ .call .o .mix)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/kernel/bitplane-dma/types
        :tao3k/kontinuum/kernel/bitplane-dma/objects
        :tao3k/kontinuum/kernel/bitplane-dma/interface
        :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/types
        :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma
        :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/objects
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/federated-counter-gossip/types
        :tao3k/kontinuum/router/federated-counter-gossip/objects
        :tao3k/kontinuum/router/federated-counter-gossip/interface
        :tao3k/kontinuum/server/http-plane/weave-bitplane-dma-counter-gossip-ingress
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-kernel-bitplane-dma-and-federated-counter-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%ht . kvs)
  (let ((h (make-hash-table)))
    (let lp ((xs kvs))
      (if (or (null? xs) (null? (cdr xs))) h
        (begin (hash-put! h (car xs) (cadr xs)) (lp (cddr xs)))))))

(def (run-live-kernel-bitplane-dma-and-federated-counter-crucible)
  (reset-http-weave-bitplane-dma-counter-gossip-metrics!)
  (reset-bitplane-dma-metrics!)
  (reset-router-federated-counter-gossip-metrics!)
  (flush-superwave-dispatch-cache!)
  (let* ((obl5     (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (c3       (leanpoo-make-c3-graph
                     '(("RouterQuiescentSuperwaveProto."
                        "ShannonSourceChannelContractMixin."
                        "ThermodynamicContinuumMixin."
                        "EpistemicEnvelopeContractMixin.")
                       ("ShannonSourceChannelContractMixin.")
                       ("ThermodynamicContinuumMixin.")
                       ("EpistemicEnvelopeContractMixin."))))
         (kbd-exp  (.@ (.@ BitplaneDma core) exports))
         (kbd-feat (EnableSuper32ScatterGatherFeature (.o)))
         (fcg-exp  (.@ (.@ FederatedCounterGossip core) exports))
         (scope?   (and (element? BitplaneDmaScopeType kbd-exp)
                        (eq? (.@ (validate BitplaneDmaScopeType kbd-exp) KernelBitplaneDmaProto.)
                             KernelBitplaneDmaProto.)
                        (element? Super32ScatterGatherFeatureContract kbd-feat)
                        (element? RouterFederatedCounterGossipScopeType fcg-exp)
                        (eq? (.@ (validate RouterFederatedCounterGossipScopeType fcg-exp)
                                 RouterFederatedCounterGossipProto.)
                             RouterFederatedCounterGossipProto.)
                        (shannon-source-channel-contract-valid? KernelBitplaneDmaProto.)
                        (engine-contract-admissible? KernelBitplaneDmaProto. 'paper-kbdma)
                        (shannon-source-channel-contract-valid? RouterFederatedCounterGossipProto.)
                        (engine-contract-admissible? RouterFederatedCounterGossipProto. 'paper-fcg)))
         (rec-fcg  (router-recertify-federated-counter-gossip-policy!
                     obl5 new-shannon-min-wait-us: 64 new-min-honest-peers: 2))
         (rec-ok?  (let-values (((kbd-adm? kbd-pend kbd-closed kbd-cached)
                                 (recertify-bitplane-dma-policy! obl5 96)))
                     (and kbd-adm?
                          (fx= kbd-pend #b00010)
                          (fx= kbd-closed #b11111)
                          (fx= kbd-cached 4)
                          (cdr (assq 'admitted? rec-fcg))
                          (fx= (cdr (assq 'pending-mask rec-fcg)) #b00010)
                          (fx= (cdr (assq 'recertified-mask rec-fcg)) #b11111)
                          (fx= (cdr (assq 'cached-untouched-obligations rec-fcg)) 4))))
         (kbd-ok? #f) (kbd-gain 1.0)
         (fcg-ok? #f) (fcg-gain 1.0))

    ;; 1. `REQ-EDVM-45`: Live HTTP `weave_kernel_bitplane_dma_pack` across Metal/CUDA/Ascend
    (let* ((pages   (list (%ht "page_id" 0 "zone0" #t "retracted" #f "msb_bytes" 512 "lsb_bytes" 512 "margin_certified" #t)
                          (%ht "page_id" 4 "zone0" #f "retracted" #t "msb_bytes" 512 "lsb_bytes" 512 "margin_certified" #t)
                          (%ht "page_id" 7 "zone0" #f "retracted" #f "msb_bytes" 512 "lsb_bytes" 512 "margin_certified" #t)
                          (%ht "page_id" 11 "zone0" #f "retracted" #f "msb_bytes" 512 "lsb_bytes" 512 "margin_certified" #f)))
           (req-ref (%ht "weave_kernel_bitplane_dma_pack" (%ht "premise_refuted" #t)))
           (req-nar (%ht "weave_kernel_bitplane_dma_pack"
                         (%ht "backend" "metal" "wave_domain" 19 "dred_epoch" 4
                              "active_m_rows" 2 "total_context_pages" 16 "pages" pages)))
           (req-wid (%ht "weave_kernel_bitplane_dma_pack"
                         (%ht "backend" "ascend" "wave_domain" 19 "dred_epoch" 4
                              "active_m_rows" 32 "total_context_pages" 16 "pages" pages)))
           (req-tmp (%ht "weave_kernel_bitplane_dma_pack"
                         (%ht "backend" "cuda" "wave_domain" 19 "dred_epoch" 4
                              "active_m_rows" 16 "tamper_word_index" 6)))
           (req-fnc (%ht "weave_kernel_bitplane_dma_pack"
                         (%ht "backend" "ascend" "wave_domain" 19 "dred_epoch" 4
                              "active_m_rows" 32 "fence_ring_after_pack" #t))))
      (let*-values (((_t0 r0 _k0 _w0 s0 m0) (execute-http-jepa-cluster-ingress! req-ref))
                    ((t1  r1 _k1 w1  s1 m1) (execute-http-jepa-cluster-ingress! req-nar))
                    ((t2  r2 _k2 w2  _s m2) (execute-http-jepa-cluster-ingress! req-wid))
                    ((_t3 r3 _k3 _w3 _a m3) (execute-http-jepa-cluster-ingress! req-tmp))
                    ((_t4 r4 _k4 _w4 _b m4) (execute-http-jepa-cluster-ingress! req-fnc)))
        (set! kbd-gain (hash-ref m1 "dma_shannon_gain"))
        (set! kbd-ok?
          (and scope? rec-ok?
               (jepa-cluster-ingress-request-enabled? req-nar)
               (probe-http-jepa-cluster-zero-gpu-ready? req-ref)
               (string=? r0 "premise_refuted_short_circuit") (> s0 0)
               (eq? (hash-ref m0 "premise_short_circuited") #t)
               (string=? r1 "stop") (string=? t1 "asymmetric-vector-or-amx")
               (fx= w1 256) (> s1 0)
               (eq? (hash-ref m1 "admitted") #t) (eq? (hash-ref m1 "seal_verified") #t)
               (fx= (hash-ref m1 "descriptor_bytes") 256)
               (eq? (hash-ref m1 "zone0_pinned_preserved") #t)
               (fx= (hash-ref m1 "dred_zombies_excluded") 1)
               (eq? (hash-ref m1 "breaks_roofline_ceiling") #t)
               (> kbd-gain 5.0)
               (string=? r2 "stop") (string=? t2 "ping-pong-matrix-or-cube")
               (fx= w2 256) (eq? (hash-ref m2 "pingpong_zero_hbm") #t)
               (string=? r3 "bitplane_dma_pack_rejected") (eq? (hash-ref m3 "admitted") #f)
               (string=? r4 "bitplane_dma_pack_rejected") (eq? (hash-ref m4 "admitted") #f)))))

    ;; 2. `REQ-EDVM-46`: Live HTTP `weave_federated_counter_pareto_gossip` 5-gate Byzantine firewall & promotion
    (let* ((coord  (create-router-quiescent-superwave-coordinator
                     c3 obl5 initial-wait-us: 1950 initial-dram-bytes: 9400000
                     initial-energy-uj: 33000 initial-risk-mnats: 86))
           (spec   (.mix (.o .emit-kernel-source:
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
           (op-nm  (.@ spec operator-name))
           (bk-nm  (.@ spec backend))
           (base-r (.call spec .evaluate-candidate '((fusion-mode . unfused) (trans-mode . vexp) (double-buffer . 1))))
           (mid-r  (.call spec .evaluate-candidate '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))))
           (fast-r (.call spec .evaluate-candidate '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))))
           (art1   (crystallize-s-tile-lang-champion
                     spec '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))
                     mid-r base-r constraint-rev: 1 constraint-label: "paper-fed-rev1"
                     proto-name: 'PaperFedChampV1.))
           (art2   (crystallize-s-tile-lang-champion
                     spec '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))
                     fast-r base-r constraint-rev: 2 constraint-label: "paper-fed-rev2"
                     proto-name: 'PaperFedChampV2.))
           (hub    (create-router-federated-counter-hub
                     weave-tenant-id: "tenant-paper-fed" weave-domain-u64: 91))
           (rec1   "paper-fed-counter:v1")
           (dig1   (formal-proof-kernel-attest-digest rec1))
           (rec2   "paper-fed-counter:v2")
           (dig2   (formal-proof-kernel-attest-digest rec2))
           (req1   (%ht "weave_federated_counter_pareto_gossip"
                        (%ht "coordinator" coord "hub" hub
                             "operator_name" (symbol->string op-nm) "backend" (symbol->string bk-nm)
                             "dma_backend" "ascend" "active_m_rows" 32
                             "candidate_spec" spec "candidate_artifact" art1
                             "canonical_recipe" rec1 "claimed_digest" dig1
                             "gossip_packets"
                             (list (%ht "peer_id" "peer-forged" "seq_generation" 1 "wait_us" 790 "tamper_mac" #t)
                                   (%ht "peer_id" "peer-spoof" "seq_generation" 1 "wait_us" 3 "dram_bytes" 32 "energy_uj" 4)
                                   (%ht "peer_id" "peer-xten" "seq_generation" 1 "weave_tenant_id" "other-tenant")
                                   (%ht "peer_id" "peer-m4" "seq_generation" 1 "wait_us" 1120 "dram_bytes" 5900000 "energy_uj" 20500 "risk_mnats" 70)
                                   (%ht "peer_id" "peer-910c" "seq_generation" 1 "wait_us" 1260 "dram_bytes" 6300000 "energy_uj" 22100 "risk_mnats" 74)))))
           (req-bt (%ht "weave_federated_counter_pareto_gossip"
                        (%ht "action" "begin_turn" "coordinator" coord "hub" hub
                             "target" "ascend-910c" "operator_spec" spec)))
           (req2   (%ht "weave_federated_counter_pareto_gossip"
                        (%ht "coordinator" coord "hub" hub
                             "operator_name" (symbol->string op-nm) "backend" (symbol->string bk-nm)
                             "dma_backend" "metal" "active_m_rows" 2
                             "candidate_spec" spec "candidate_artifact" art2
                             "canonical_recipe" rec2 "claimed_digest" dig2
                             "gossip_packets"
                             (list (%ht "peer_id" "peer-m4" "seq_generation" 2 "wait_us" 910 "dram_bytes" 4800000 "energy_uj" 16500 "risk_mnats" 63)
                                   (%ht "peer_id" "peer-910c" "seq_generation" 2 "wait_us" 960 "dram_bytes" 5050000 "energy_uj" 17200 "risk_mnats" 66)))))
           (req-et (%ht "weave_federated_counter_pareto_gossip"
                        (%ht "action" "end_turn" "coordinator" coord "hub" hub)))
           (req-cb (%ht "weave_federated_counter_pareto_gossip"
                        (%ht "coordinator" coord "hub" hub
                             "operator_name" (symbol->string op-nm) "backend" (symbol->string bk-nm)
                             "inject_parity_failure" #t)))
           (req-re (%ht "weave_federated_counter_pareto_gossip"
                        (%ht "coordinator" coord "hub" hub
                             "operator_name" (symbol->string op-nm) "backend" (symbol->string bk-nm)
                             "candidate_spec" spec "candidate_artifact" art2
                             "canonical_recipe" rec2 "claimed_digest" dig2
                             "gossip_packets"
                             (list (%ht "peer_id" "peer-m4" "seq_generation" 3 "wait_us" 840 "dram_bytes" 4400000 "energy_uj" 15100 "risk_mnats" 59)
                                   (%ht "peer_id" "peer-910c" "seq_generation" 3 "wait_us" 870 "dram_bytes" 4600000 "energy_uj" 15700 "risk_mnats" 61))))))
      (let*-values (((t1  f1 _k1 _w1 _s1 m1) (execute-http-jepa-cluster-ingress! req1))
                    ((tb  fb _kb _wb _sb mb) (execute-http-jepa-cluster-ingress! req-bt))
                    ((t2  f2 _k2 _w2 _s2 m2) (execute-http-jepa-cluster-ingress! req2))
                    ((_te fe _ke _we _se me) (execute-http-jepa-cluster-ingress! req-et))
                    ((tc  fc _kc _wc _sc mc) (execute-http-jepa-cluster-ingress! req-cb))
                    ((_tr fr _kr _wr _sr mr) (execute-http-jepa-cluster-ingress! req-re)))
        (set! fcg-gain (/ 1950.0 960.0))
        (set! fcg-ok?
          (and (probe-http-jepa-cluster-zero-gpu-ready? req1)
               (not (probe-http-jepa-cluster-zero-gpu-ready? req-bt))
               (string=? f1 "stop") (string=? t1 "PaperFedChampV1.")
               (fx= (hash-ref m1 "honest_packets_admitted") 2)
               (fx= (hash-ref m1 "byzantine_packets_slashed") 1)
               (fx= (hash-ref m1 "forged_or_blocked_packets_dropped") 2)
               (fx= (hash-ref m1 "worst_wait_us") 1260)
               (eq? (hash-ref m1 "dma_seal_verified") #t)
               (fx= (hash-ref m1 "dma_descriptor_bytes") 256)
               (string=? fb "stop") (string=? tb "PaperFedChampV1.") (eq? (hash-ref mb "admitted") #t)
               (string=? f2 "stop") (string=? t2 "PaperFedChampV1.")
               (eq? (hash-ref m2 "staged_zero_tear") #t)
               (string=? (hash-ref m2 "dma_compute_wave_path") "asymmetric-vector-or-amx")
               (string=? fe "quiescent_turn_drained") (eq? (hash-ref me "quiescent_drained") #t)
               (string=? fc "federated_circuit_breaker_quarantined")
               (string=? tc "PaperFedChampV1.") (eq? (hash-ref mc "quarantined") #t)
               (string=? fr "federated_counter_pareto_rejected")
               (eq? (hash-ref mr "quarantined") #t)))))
    (values kbd-ok? kbd-gain fcg-ok? fcg-gain)))
