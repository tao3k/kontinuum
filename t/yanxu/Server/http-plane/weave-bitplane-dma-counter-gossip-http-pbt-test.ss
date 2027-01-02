;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `Server.HttpPlane` Wire Integration & Adversarial PBT Suite for
;;; `weave_kernel_bitplane_dma_pack` and `weave_federated_counter_pareto_gossip`
;;; routed through `execute-http-jepa-cluster-ingress!` (`< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .@ .call .o .mix)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/federated-counter-gossip/objects
        :tao3k/kontinuum/server/http-plane/weave-bitplane-dma-counter-gossip-ingress
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export weave-bitplane-dma-counter-gossip-http-pbt-test)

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

(def (%ht . kvs)
  (let ((h (make-hash-table)))
    (let lp ((xs kvs))
      (if (or (null? xs) (null? (cdr xs))) h
        (begin (hash-put! h (car xs) (cadr xs)) (lp (cddr xs)))))))

(def weave-bitplane-dma-counter-gossip-http-pbt-test
  (test-suite "Server.HttpPlane Live WEAVE Kernel 256B Bitplane DMA & Bucket-1 Federated Counter Gossip"

    (test-case "HTTP-KBD-1: Live weave_kernel_bitplane_dma_pack 256B sealing, 0-GPU premise short-circuit, and tamper/epoch fence rejection"
      (reset-http-weave-bitplane-dma-counter-gossip-metrics!)
      (let* ((req-refuted (%ht "weave_kernel_bitplane_dma_pack" (%ht "premise_refuted" #t)))
             (req-narrow  (%ht "weave_kernel_bitplane_dma_pack"
                               (%ht "backend" "metal" "wave_domain" 11 "dred_epoch" 3
                                    "active_m_rows" 2 "total_context_pages" 16
                                    "pages" (list (%ht "page_id" 0 "zone0" #t "retracted" #f "msb_bytes" 512 "lsb_bytes" 512 "margin_certified" #t)
                                                  (%ht "page_id" 4 "zone0" #f "retracted" #t "msb_bytes" 512 "lsb_bytes" 512 "margin_certified" #t)
                                                  (%ht "page_id" 8 "zone0" #f "retracted" #f "msb_bytes" 512 "lsb_bytes" 512 "margin_certified" #f)))))
             (req-tamper  (%ht "weave_kernel_bitplane_dma_pack"
                               (%ht "backend" "cuda" "wave_domain" 11 "dred_epoch" 3
                                    "active_m_rows" 16 "tamper_word_index" 6)))
             (req-fenced  (%ht "weave_kernel_bitplane_dma_pack"
                               (%ht "backend" "ascend" "wave_domain" 11 "dred_epoch" 3
                                    "active_m_rows" 32 "fence_ring_after_pack" #t))))
        (check (jepa-cluster-ingress-request-enabled? req-narrow) => #t)
        (check (probe-http-jepa-cluster-zero-gpu-ready? req-refuted) => #t)
        (let*-values (((_t0 rsn0 _k0 _w0 sav0 m0) (execute-http-jepa-cluster-ingress! req-refuted))
                      ((t1  rsn1 _k1 w1  sav1 m1) (execute-http-jepa-cluster-ingress! req-narrow))
                      ((_t2 rsn2 _k2 _w2 _s2  m2) (execute-http-jepa-cluster-ingress! req-tamper))
                      ((_t3 rsn3 _k3 _w3 _s3  m3) (execute-http-jepa-cluster-ingress! req-fenced)))
          (check rsn0 => "premise_refuted_short_circuit")
          (check (> sav0 0) => #t)
          (check (hash-ref m0 "premise_short_circuited") => #t)

          (check rsn1 => "stop")
          (check t1 => "asymmetric-vector-or-amx")
          (check w1 => 256)
          (check (> sav1 0) => #t)
          (check (hash-ref m1 "admitted") => #t)
          (check (hash-ref m1 "seal_verified") => #t)
          (check (hash-ref m1 "descriptor_bytes") => 256)
          (check (hash-ref m1 "zone0_pinned_preserved") => #t)
          (check (hash-ref m1 "dred_zombies_excluded") => 1)
          (check (hash-ref m1 "breaks_roofline_ceiling") => #t)

          (check rsn2 => "bitplane_dma_pack_rejected")
          (check (hash-ref m2 "admitted") => #f)
          (check rsn3 => "bitplane_dma_pack_rejected")
          (check (hash-ref m3 "admitted") => #f))))

    (test-case "HTTP-FCG-1: Live weave_federated_counter_pareto_gossip Byzantine slashing, zero-tear quiescent promotion, and circuit breaker"
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((c3 obl5) (%mk-c3-and-obl5)))
              (let* ((coord (create-router-quiescent-superwave-coordinator
                              c3 obl5 initial-wait-us: 1950 initial-dram-bytes: 9400000
                              initial-energy-uj: 33000 initial-risk-mnats: 86))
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
                               proto-name: 'HttpFedChampV1.))
                     (art2   (crystallize-s-tile-lang-champion
                               spec '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))
                               fast-r base-r constraint-rev: 2 constraint-label: "rev2"
                               proto-name: 'HttpFedChampV2.))
                     (hub   (create-router-federated-counter-hub
                              weave-tenant-id: "tenant-http-fed" weave-domain-u64: 77))
                     (rec1  "stile:http-fed:v1")
                     (dig1  (formal-proof-kernel-attest-digest rec1))
                     (rec2  "stile:http-fed:v2")
                     (dig2  (formal-proof-kernel-attest-digest rec2))
                     (req1  (%ht "weave_federated_counter_pareto_gossip"
                                 (%ht "coordinator" coord "hub" hub
                                      "operator_name" (symbol->string op-nm) "backend" (symbol->string bk-nm)
                                      "dma_backend" "ascend" "active_m_rows" 32
                                      "candidate_spec" spec "candidate_artifact" art1
                                      "canonical_recipe" rec1 "claimed_digest" dig1
                                      "gossip_packets"
                                      (list (%ht "peer_id" "peer-forged" "seq_generation" 1 "wait_us" 800 "tamper_mac" #t)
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
                (check (probe-http-jepa-cluster-zero-gpu-ready? req1) => #t)
                (check (probe-http-jepa-cluster-zero-gpu-ready? req-bt) => #f)
                (let*-values (((t1  rsn1 _k1 _w1 _s1 m1) (execute-http-jepa-cluster-ingress! req1))
                              ((tb  rsnb _kb _wb _sb mb) (execute-http-jepa-cluster-ingress! req-bt))
                              ((t2  rsn2 _k2 _w2 _s2 m2) (execute-http-jepa-cluster-ingress! req2))
                              ((_te rsne _ke _we _se me) (execute-http-jepa-cluster-ingress! req-et))
                              ((tcb rsnc _kc _wc _sc mc) (execute-http-jepa-cluster-ingress! req-cb))
                              ((_tr rsnr _kr _wr _sr mr) (execute-http-jepa-cluster-ingress! req-re)))
                  (check rsn1 => "stop")
                  (check t1 => "HttpFedChampV1.")
                  (check (hash-ref m1 "honest_packets_admitted") => 2)
                  (check (hash-ref m1 "byzantine_packets_slashed") => 1)
                  (check (hash-ref m1 "forged_or_blocked_packets_dropped") => 2)
                  (check (hash-ref m1 "worst_wait_us") => 1260)
                  (check (hash-ref m1 "dma_seal_verified") => #t)
                  (check (hash-ref m1 "dma_descriptor_bytes") => 256)

                  (check rsnb => "stop")
                  (check tb => "HttpFedChampV1.")
                  (check (hash-ref mb "admitted") => #t)

                  ;; Zero-tear mid-turn staging: active read stays `HttpFedChampV1.`
                  (check rsn2 => "stop")
                  (check t2 => "HttpFedChampV1.")
                  (check (hash-ref m2 "staged_zero_tear") => #t)
                  (check (hash-ref m2 "dma_compute_wave_path") => "asymmetric-vector-or-amx")

                  (check rsne => "quiescent_turn_drained")
                  (check (hash-ref me "quiescent_drained") => #t)

                  ;; Circuit breaker rolls back to `HttpFedChampV1.` and permanently blocks `HttpFedChampV2.`:
                  (check rsnc => "federated_circuit_breaker_quarantined")
                  (check tcb => "HttpFedChampV1.")
                  (check (hash-ref mc "quarantined") => #t)

                  (check rsnr => "federated_counter_pareto_rejected")
                  (check (hash-ref mr "quarantined") => #t))))))))))
