;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live OpenAI/HTTP Wire PBT Suite for `weave-cxl-ub-chained-failover-ingress`
;;; (`t/yanxu/Server/http-plane/weave-cxl-ub-chained-failover-http-pbt-test.ss`, `< 400 LOC`).
;;;
;;; Verifies end-to-end `execute-http-jepa-cluster-ingress!` dispatch for:
;;;   1. `weave_cxl_ub_chained_dma_pack` (`0-GPU` premise short-circuit, 3-hop optical
;;;      CXL/UB chain packing & verification, `BER` local `S0/S1` fallback, remote `Zone-0`
;;;      rejection, mid-chain tamper & stale pool epoch rejection);
;;;   2. `weave_bucket3_disaggregated_failover` (`0-GPU` premise short-circuit, inactive
;;;      Ping-Pong staging with `0` torn reads, `SIGKILL` zero-re-prefill takeover,
;;;      monotonic write-ahead tombstone join with `0` resurrection leaks, and fail-closed
;;;      rejection on tampered chain or `tail >= 16`).

(import :std/test
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        :tao3k/kontinuum/server/http-plane/weave-cxl-ub-chained-failover-ingress)

(export weave-cxl-ub-chained-failover-http-pbt-test)

(def (%ht kvs)
  (let ((h (make-hash-table)))
    (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) kvs)
    h))

(def (%prefill! m seq toks)
  (let lp ((xs toks) (p 0))
    (if (null? xs) p
      (begin
        (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
        (lp (cdr xs) (fx+ p 1))))))

(def (%mk-worker wid ten dom arch mep)
  (make-weave-worker-node
    wid ten dom arch mep '() '() (vector '(0 1)) (make-u64vector 4 0) 1 4 #t))

(def weave-cxl-ub-chained-failover-http-pbt-test
  (test-suite "Server.HttpPlane WEAVE Optical CXL/UB Chained DMA & Bucket-3 Failover HTTP PBT"

    (test-case "HTTP-CXL-1: weave_cxl_ub_chained_dma_pack 0-GPU Short-Circuit, 3-Hop Packing, BER Fallback & Tamper Rejection"
      (reset-http-weave-cxl-ub-chained-failover-metrics!)
      ;; 1. Premise refuted -> 0-GPU short-circuit
      (let ((req-sc (%ht `(("weave_cxl_ub_chained_dma_pack" . ,(%ht '(("premise_refuted" . #t))))))))
        (check (probe-http-jepa-cluster-zero-gpu-ready? req-sc) => #t)
        (let-values (((_txt fin _t _b _sav meta) (execute-http-jepa-cluster-ingress! req-sc)))
          (check fin => "premise_refuted_short_circuit")
          (check (hash-ref meta "premise_short_circuited" #f) => #t)))

      ;; 2. Valid 3-hop optical CXL/UB chained DMA pack & verification
      (let ((req-ok (%ht `(("weave_cxl_ub_chained_dma_pack"
                            . ,(%ht '(("backend" . "ascend") ("wave_domain" . 5)
                                      ("dred_epoch" . 3) ("plasticity_epoch" . 2)
                                      ("active_m_rows" . 8) ("total_context_pages_per_hop" . 12)
                                      ("pool_epoch_alist" . ((100 . 3) (201 . 7) (305 . 11))))))))))
        (let-values (((_txt fin _t _b _sav meta) (execute-http-jepa-cluster-ingress! req-ok)))
          (check fin => "stop")
          (check (hash-ref meta "admitted" #f) => #t)
          (check (hash-ref meta "chain_verified" #f) => #t)
          (check (hash-ref meta "hop_count" 0) => 3)
          (check (hash-ref meta "zone0_local_pin_preserved" #f) => #t)
          (check (hash-ref meta "dred_zombies_excluded" 0) => 2)
          (check (> (hash-ref meta "chained_shannon_gain" 0.0) 5.0) => #t)
          (check (> (hash-ref meta "energy_dominance_ratio" 0.0) 5.0) => #t)))

      ;; 3. Degraded optical link BER (10^-7) -> graceful fallback to local S0/S1
      (let ((req-ber (%ht `(("weave_cxl_ub_chained_dma_pack"
                             . ,(%ht '(("wave_domain" . 5) ("hop2_ber_exp_neg" . 7))))))))
        (let-values (((_txt fin _t _b _sav meta) (execute-http-jepa-cluster-ingress! req-ber)))
          (check fin => "cxl_ub_ber_fallback_local_s0_s1")
          (check (hash-ref meta "admitted" #f) => #f)
          (check (hash-ref meta "fallback_local_s0_s1" #f) => #t)))

      ;; 4. Mid-chain single-bit tamper & stale pool epoch rejected fail-closed
      (let ((req-tmp (%ht `(("weave_cxl_ub_chained_dma_pack"
                             . ,(%ht '(("wave_domain" . 5) ("tamper_hop_index" . 1) ("tamper_word_index" . 29)))))))
            (req-stl (%ht `(("weave_cxl_ub_chained_dma_pack"
                             . ,(%ht '(("wave_domain" . 5) ("pool_epoch_alist" . ((100 . 3) (201 . 99) (305 . 11))))))))))
        (let-values (((_t1 fin1 _k1 _b1 _s1 m1) (execute-http-jepa-cluster-ingress! req-tmp))
                     ((_t2 fin2 _k2 _b2 _s2 m2) (execute-http-jepa-cluster-ingress! req-stl)))
          (check fin1 => "cxl_ub_chained_dma_rejected")
          (check (hash-ref m1 "admitted" #t) => #f)
          (check fin2 => "cxl_ub_chained_dma_rejected")
          (check (hash-ref m2 "admitted" #t) => #f))))

    (test-case "HTTP-B3F-2: weave_bucket3_disaggregated_failover Live Wire Zero-Re-Prefill Takeover & Tamper/Tail Guards"
      (dock-blind-interconnect-port-capability!)
      (let* ((nl 2) (hdim 32) (nexp 4) (vsz 64) (tpb 4)
             (mp (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20261933))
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
                       (%mk-worker 'standby-http-01 "tenant-http" 88 'hybrid-ssm-moe 1)
                       ars (emuu-canonical-pool-create) fed2 #f #f #f))
               ;; Valid live HTTP failover with monotonic write-ahead tombstone join
               (req-ok (%ht `(("weave_bucket3_disaggregated_failover"
                               . ,(%ht `(("tx_federation" . ,fed1) ("rx_federation" . ,fed2)
                                         ("src_arena" . ,arp) ("src_seq" . ,sqp)
                                         ("standby_endpoint" . ,eps)
                                         ("weave_tenant_id" . "tenant-http") ("weave_domain_u64" . 88)
                                         ("wave_domain" . 5) ("dred_epoch" . 3)
                                         ("retracted_clause_ids" . (3 5))
                                         ("tombstone_dred_epoch" . 8)
                                         ("tombstone_retracted_clauses" . (5 12))
                                         ("tail_tokens" . 6)
                                         ("pool_epoch_alist" . ((100 . 2) (201 . 5) (305 . 9)))))))))
               ;; Tampered optical chain rejected fail-closed
               (req-bad-ch (%ht `(("weave_bucket3_disaggregated_failover"
                                   . ,(%ht `(("tx_federation" . ,fed1) ("rx_federation" . ,fed2)
                                             ("src_arena" . ,arp) ("src_seq" . ,sqp)
                                             ("standby_endpoint" . ,eps)
                                             ("weave_tenant_id" . "tenant-http") ("weave_domain_u64" . 88)
                                             ("tail_tokens" . 4) ("tamper_hop_index" . 1)))))))
               ;; Tail >= 16 rejected fail-closed
               (req-bad-tl (%ht `(("weave_bucket3_disaggregated_failover"
                                   . ,(%ht `(("tx_federation" . ,fed1) ("rx_federation" . ,fed2)
                                             ("src_arena" . ,arp) ("src_seq" . ,sqp)
                                             ("standby_endpoint" . ,eps)
                                             ("weave_tenant_id" . "tenant-http") ("weave_domain_u64" . 88)
                                             ("tail_tokens" . 16))))))))
          (let-values (((_t fin _k _b _s meta) (execute-http-jepa-cluster-ingress! req-ok)))
            (check fin => "stop")
            (check (hash-ref meta "admitted" #f) => #t)
            (check (hash-ref meta "active_slot_torn_reads" -1) => 0)
            (check (hash-ref meta "inactive_staged_slot" -1) => 1)
            (check (hash-ref meta "optical_chain_verified" #f) => #t)
            (check (hash-ref meta "re_prefill_tokens" -1) => 0)
            (check (hash-ref meta "replayed_tail_tokens" -1) => 6)
            (check (hash-ref meta "effective_dred_epoch" 0) => 8)
            (check (hash-ref meta "tombstone_resurrection_leaks" -1) => 0)
            (check (hash-ref meta "dual_view_isolated" #f) => #t)
            (check (hash-ref meta "oopp_zero_bleed_ready" #f) => #t)
            (check (hash-ref meta "hydrated_bit_identical" #f) => #t))
          (let-values (((_t1 fin1 _k1 _b1 _s1 m1) (execute-http-jepa-cluster-ingress! req-bad-ch))
                       ((_t2 fin2 _k2 _b2 _s2 m2) (execute-http-jepa-cluster-ingress! req-bad-tl)))
            (check fin1 => "bucket3_disaggregated_failover_rejected")
            (check (hash-ref m1 "admitted" #t) => #f)
            (check fin2 => "bucket3_disaggregated_failover_rejected")
            (check (hash-ref m2 "admitted" #t) => #f)))))))
