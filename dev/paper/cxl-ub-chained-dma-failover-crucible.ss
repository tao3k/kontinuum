;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Switch Disaggregated Optical CXL/UnifiedBus Hash-Chained `256B`
;;; `Super32` Scatter-Gather DMA (`Kernel.bitplane-dma +cxl-ub-chained-dma`,
;;; `REQ-EDVM-47`) Coupled with `Router.disaggregated-failover` & `Server.HttpPlane`
;;; (`weave-cxl-ub-chained-failover-ingress`) `Bucket-3` Ping-Pong Zero-Tear
;;; `SIGKILL` Zero-Re-Prefill Takeover & Write-Ahead Tombstone Monotonicity
;;; (`REQ-EDVM-48`) Paper Crucible (`< 400 LOC`).

(import (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/kernel/bitplane-dma/types
        :tao3k/kontinuum/kernel/bitplane-dma/interface
        :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/types
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/chained-dma cxl.)
        :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/objects
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/disaggregated-failover/types
        :tao3k/kontinuum/router/disaggregated-failover/objects
        :tao3k/kontinuum/router/disaggregated-failover/interface
        :tao3k/kontinuum/server/http-plane/weave-cxl-ub-chained-failover-ingress
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-cxl-ub-chained-dma-and-bucket3-failover-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%ht . kvs)
  (let ((h (make-hash-table)))
    (let lp ((xs kvs))
      (if (or (null? xs) (null? (cdr xs))) h
        (begin (hash-put! h (car xs) (cadr xs)) (lp (cddr xs)))))))

(def (%prefill! m seq toks)
  (let lp ((xs toks) (p 0))
    (if (null? xs) p
      (begin
        (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
        (lp (cdr xs) (fx+ p 1))))))

(def (%mk-worker wid ten dom arch mep)
  (make-weave-worker-node
    wid ten dom arch mep '() '() (vector '(0 1)) (make-u64vector 4 0) 1 4 #t))

(def (run-live-cxl-ub-chained-dma-and-bucket3-failover-crucible)
  (dock-blind-interconnect-port-capability!)
  (reset-http-weave-cxl-ub-chained-failover-metrics!)
  (cxl.reset-cxl-ub-chained-dma-metrics!)
  (reset-router-disaggregated-failover-metrics!)
  (let* ((obl5     (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (cxl-feat (EnableCxlUbChainedDmaFeature (.o)))
         (df-exp   (.@ (.@ DisaggregatedFailover core) exports))
         (scope?   (and (element? CxlUbChainedDmaFeatureContract cxl-feat)
                        (element? RouterDisaggregatedFailoverScopeType df-exp)
                        (eq? (.@ (validate RouterDisaggregatedFailoverScopeType df-exp)
                                 RouterDisaggregatedFailoverProto.)
                             RouterDisaggregatedFailoverProto.)
                        (shannon-source-channel-contract-valid? cxl.CxlUbChainedDmaProto.)
                        (engine-contract-admissible? cxl.CxlUbChainedDmaProto. 'paper-cxl)
                        (shannon-source-channel-contract-valid? RouterDisaggregatedFailoverProto.)
                        (engine-contract-admissible? RouterDisaggregatedFailoverProto. 'paper-b3f)))
         (rec-ok?  (let-values (((c-ok? c-p c-cl c-ca) (cxl.recertify-cxl-ub-chained-dma-policy! obl5 14))
                                ((r-ok? r-p r-cl r-ca) (router-recertify-disaggregated-failover-policy! obl5 12)))
                     (and c-ok? (fx= c-p #b00010) (fx= c-cl #b11111) (fx= c-ca 4)
                          r-ok? (fx= r-p #b00010) (fx= r-cl #b11111) (fx= r-ca 4))))
         (cxl-ok? #f) (cxl-gain 1.0)
         (b3f-ok? #f) (b3f-gain 1.0))

    ;; 1. `REQ-EDVM-47`: Live HTTP `weave_cxl_ub_chained_dma_pack`
    (let* ((req-sc  (%ht "weave_cxl_ub_chained_dma_pack" (%ht "premise_refuted" #t)))
           (req-ok  (%ht "weave_cxl_ub_chained_dma_pack"
                         (%ht "backend" "ascend" "wave_domain" 17 "dred_epoch" 4
                              "plasticity_epoch" 2 "active_m_rows" 8
                              "total_context_pages_per_hop" 12
                              "pool_epoch_alist" '((100 . 3) (201 . 7) (305 . 11)))))
           (req-ber (%ht "weave_cxl_ub_chained_dma_pack"
                         (%ht "wave_domain" 17 "hop2_ber_exp_neg" 7)))
           (req-tmp (%ht "weave_cxl_ub_chained_dma_pack"
                         (%ht "wave_domain" 17 "tamper_hop_index" 1 "tamper_word_index" 29)))
           (req-stl (%ht "weave_cxl_ub_chained_dma_pack"
                         (%ht "wave_domain" 17 "pool_epoch_alist" '((100 . 3) (201 . 99) (305 . 11))))))
      (let*-values (((_t0 f0 _k0 _w0 s0 m0) (execute-http-jepa-cluster-ingress! req-sc))
                    ((_t1 f1 _k1 _w1 s1 m1) (execute-http-jepa-cluster-ingress! req-ok))
                    ((_t2 f2 _k2 _w2 _s m2) (execute-http-jepa-cluster-ingress! req-ber))
                    ((_t3 f3 _k3 _w3 _a m3) (execute-http-jepa-cluster-ingress! req-tmp))
                    ((_t4 f4 _k4 _w4 _b m4) (execute-http-jepa-cluster-ingress! req-stl)))
        (set! cxl-gain (hash-ref m1 "chained_shannon_gain" 1.0))
        (set! cxl-ok?
          (and scope? rec-ok?
               (probe-http-jepa-cluster-zero-gpu-ready? req-sc)
               (string=? f0 "premise_refuted_short_circuit") (> s0 0)
               (string=? f1 "stop") (> s1 0)
               (eq? (hash-ref m1 "admitted" #f) #t)
               (eq? (hash-ref m1 "chain_verified" #f) #t)
               (fx= (hash-ref m1 "hop_count" 0) 3)
               (eq? (hash-ref m1 "zone0_local_pin_preserved" #f) #t)
               (fx= (hash-ref m1 "dred_zombies_excluded" 0) 2)
               (> cxl-gain 5.0)
               (> (hash-ref m1 "energy_dominance_ratio" 0.0) 5.0)
               (string=? f2 "cxl_ub_ber_fallback_local_s0_s1")
               (eq? (hash-ref m2 "fallback_local_s0_s1" #f) #t)
               (string=? f3 "cxl_ub_chained_dma_rejected")
               (string=? f4 "cxl_ub_chained_dma_rejected")))))

    ;; 2. `REQ-EDVM-48`: Live HTTP `weave_bucket3_disaggregated_failover`
    (let* ((nl 2) (hdim 32) (nexp 4) (vsz 64) (tpb 4)
           (mp (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20261941))
           (bpb (max 1024 (model-kv-block-bytes mp)))
           (arp (emmu-arena-create 24 bpb))
           (ars (emmu-arena-create 24 bpb))
           (ssmb (max 256 (* nl (max 64 (model-ssm-snapshot-bytes mp))))))
      (emmu-arena-attach-ssm-pool! arp 8 ssmb)
      (emmu-arena-attach-ssm-pool! ars 8 ssmb)
      (let* ((sqp  (emmu-seq-create arp 12))
             (_mfp (attach-edvm-manifold! sqp (create-edvm-seq-manifold 48 nl)))
             (_p0  (%prefill! mp sqp '(4 6 8 10 12 14 16 18 20 22)))
             (fed1 (epistemic-federation-runtime-create #xAA11BB22 #x3040 64 #x9911))
             (fed2 (epistemic-federation-runtime-create #xAA11BB22 #x3040 64 #x9911))
             (eps  (make-weave-peer-handoff-endpoint
                     (%mk-worker 'standby-paper-cxl "tenant-paper-cxl" 95 'hybrid-ssm-moe 1)
                     ars (emuu-canonical-pool-create) fed2 #f #f #f))
             (req-ok (%ht "weave_bucket3_disaggregated_failover"
                          (%ht "tx_federation" fed1 "rx_federation" fed2
                               "src_arena" arp "src_seq" sqp "standby_endpoint" eps
                               "weave_tenant_id" "tenant-paper-cxl" "weave_domain_u64" 95
                               "wave_domain" 7 "dred_epoch" 3
                               "retracted_clause_ids" '(3 5)
                               "tombstone_dred_epoch" 9
                               "tombstone_retracted_clauses" '(5 11)
                               "tail_tokens" 5
                               "pool_epoch_alist" '((100 . 2) (201 . 5) (305 . 9)))))
             (req-tm (%ht "weave_bucket3_disaggregated_failover"
                          (%ht "tx_federation" fed1 "rx_federation" fed2
                               "src_arena" arp "src_seq" sqp "standby_endpoint" eps
                               "weave_tenant_id" "tenant-paper-cxl" "weave_domain_u64" 95
                               "tail_tokens" 4 "tamper_hop_index" 1)))
             (req-tl (%ht "weave_bucket3_disaggregated_failover"
                          (%ht "tx_federation" fed1 "rx_federation" fed2
                               "src_arena" arp "src_seq" sqp "standby_endpoint" eps
                               "weave_tenant_id" "tenant-paper-cxl" "weave_domain_u64" 95
                               "tail_tokens" 16))))
        (let*-values (((_t1 f1 _k1 _w1 _s1 m1) (execute-http-jepa-cluster-ingress! req-ok))
                      ((_t2 f2 _k2 _w2 _s2 m2) (execute-http-jepa-cluster-ingress! req-tm))
                      ((_t3 f3 _k3 _w3 _s3 m3) (execute-http-jepa-cluster-ingress! req-tl)))
          (set! b3f-gain (hash-ref m1 "chained_shannon_gain" 1.0))
          (set! b3f-ok?
            (and (string=? f1 "stop")
                 (eq? (hash-ref m1 "admitted" #f) #t)
                 (fx= (hash-ref m1 "active_slot_torn_reads" -1) 0)
                 (fx= (hash-ref m1 "inactive_staged_slot" -1) 1)
                 (eq? (hash-ref m1 "optical_chain_verified" #f) #t)
                 (fx= (hash-ref m1 "re_prefill_tokens" -1) 0)
                 (fx= (hash-ref m1 "replayed_tail_tokens" -1) 5)
                 (fx= (hash-ref m1 "effective_dred_epoch" 0) 9)
                 (fx= (hash-ref m1 "tombstone_resurrection_leaks" -1) 0)
                 (eq? (hash-ref m1 "dual_view_isolated" #f) #t)
                 (eq? (hash-ref m1 "oopp_zero_bleed_ready" #f) #t)
                 (eq? (hash-ref m1 "hydrated_bit_identical" #f) #t)
                 (> b3f-gain 4.0)
                 (string=? f2 "bucket3_disaggregated_failover_rejected")
                 (eq? (hash-ref m2 "admitted" #t) #f)
                 (string=? f3 "bucket3_disaggregated_failover_rejected")
                 (eq? (hash-ref m3 "admitted" #t) #f))))))
    (values cxl-ok? cxl-gain b3f-ok? b3f-gain)))
