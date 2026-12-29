;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `Router.disaggregated-failover`
;;; (`t/yanxu/Router/router-disaggregated-failover-pbt-test.ss`, `< 400 LOC`).
;;;
;;; Verifies:
;;;   1. Yuanxu `RouterDisaggregatedFailoverScopeType` & `ShannonSourceChannelContractMixin.`;
;;;   2. `Bucket-3` inactive Ping-Pong staging (`active_slot_torn_reads == 0`) coupled with
;;;      multi-switch optical CXL/UnifiedBus hash-chained `256B` `Super32` descriptors;
;;;   3. `SIGKILL` zero-re-prefill takeover (`re_prefill_tokens == 0`, `tail < 16`) with
;;;      write-ahead causal tombstone monotonic join (`tombstone_resurrection_leaks == 0`),
;;;      `EMUU-KV` dual-view isolation, `OOPP` zero-bleed attention readiness, and live
;;;      `0-ULP` post-failover neural decode parity;
;;;   4. Fail-closed rejection on: tampered optical chain word, stale remote pool epoch,
;;;      tail replay `>= 16`, cross-tenant isolation, plus graceful optical `BER` degradation
;;;      fallback to local `S0/S1` and `1/5` `LeanPoo` selective policy recertification.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma kbdma.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/chained-dma cxl.)
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/disaggregated-failover/types
        :tao3k/kontinuum/router/disaggregated-failover/objects
        :tao3k/kontinuum/router/disaggregated-failover/interface)

(export router-disaggregated-failover-pbt-test)

(def (%prefill! m seq toks)
  (let lp ((xs toks) (p 0))
    (if (null? xs) p
      (begin
        (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
        (lp (cdr xs) (fx+ p 1))))))

(def (%mk-worker wid ten dom arch mep)
  (make-weave-worker-node
    wid ten dom arch mep '() '() (vector '(0 1)) (make-u64vector 4 0) 1 4 #t))

(def router-disaggregated-failover-pbt-test
  (test-suite "Router.disaggregated-failover Bucket-3 Ping-Pong CXL/UB Chained SIGKILL Takeover PBT"

    (test-case "B3F-1: Yuanxu ScopeContract, Inactive Ping-Pong Staging, CXL/UB Chained SIGKILL Takeover & 0-ULP Decode Parity"
      (dock-blind-interconnect-port-capability!)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (reset-router-disaggregated-failover-metrics!)
            (let ((exports (.@ (.@ DisaggregatedFailover core) exports)))
              (check (element? RouterDisaggregatedFailoverScopeType exports) => #t)
              (check (eq? (.@ (validate RouterDisaggregatedFailoverScopeType exports)
                              RouterDisaggregatedFailoverProto.)
                          RouterDisaggregatedFailoverProto.) => #t)
              (check (engine-contract-admissible? RouterDisaggregatedFailoverProto. 'router-df) => #t))

            (let* ((nl 2) (hdim 32) (nexp 4) (vsz 64) (tpb 4)
                   (mk-m (lambda () (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20261931)))
                   (mp (mk-m)) (ms (mk-m))
                   (bpb (max 1024 (model-kv-block-bytes mp)))
                   (arp (emmu-arena-create 24 bpb))
                   (ars (emmu-arena-create 24 bpb))
                   (ssmb (max 256 (* nl (max 64 (model-ssm-snapshot-bytes mp))))))
              (emmu-arena-attach-ssm-pool! arp 8 ssmb)
              (emmu-arena-attach-ssm-pool! ars 8 ssmb)
              (let* ((sqp  (emmu-seq-create arp 12))
                     (_mfp (attach-edvm-manifold! sqp (create-edvm-seq-manifold 48 nl)))
                     (p0   (%prefill! mp sqp '(4 6 8 10 12 14 16 18 20 22 24 26)))
                     (fed1 (epistemic-federation-runtime-create #xAA11BB22 #x3040 64 #x9911))
                     (fed2 (epistemic-federation-runtime-create #xAA11BB22 #x3040 64 #x9911))
                     (eps  (make-weave-peer-handoff-endpoint
                             (%mk-worker 'standby-cxl-01 "tenant-cxl" 77 'hybrid-ssm-moe 1)
                             ars (emuu-canonical-pool-create) fed2 #f #f #f))
                     (ring (create-command-ring 64))
                     (tk   (router-stage-bucket3-pingpong-disaggregated-cut!
                             fed1 arp sqp ring
                             backend: 'ascend peer-id: 'primary-cxl-01
                             active-pingpong-slot: 0 wave-domain: 7
                             dred-epoch: 3 plasticity-epoch: 2
                             retracted-clause-ids: '(3 5))))
                (check (router-disaggregated-bucket3-ticket-staged? tk) => #t)
                (check (router-disaggregated-bucket3-ticket-fallback-local-s0-s1? tk) => #f)
                (check (router-disaggregated-bucket3-ticket-active-slot-before tk) => 0)
                (check (router-disaggregated-bucket3-ticket-inactive-staged-slot tk) => 1)
                (check (router-disaggregated-bucket3-ticket-active-slot-torn-reads tk) => 0)
                (check (router-disaggregated-bucket3-ticket-dred-zombies-excluded tk) => 2)
                (check (> (router-disaggregated-bucket3-ticket-chained-shannon-gain tk) 4.0) => #t)

                ;; Valid SIGKILL hot-takeover with write-ahead tombstone monotonic join (epoch 9 > cut epoch 3, clause 11 added)
                (let* ((pal '((100 . 2) (201 . 5) (305 . 9)))
                       (rc  (router-execute-bucket3-disaggregated-sigkill-failover!
                              fed1 fed2 tk eps ring
                              weave-tenant-id: "tenant-cxl" weave-domain-u64: 77
                              tail-tokens: 5 tombstone-dred-epoch: 9
                              tombstone-retracted-clauses: '(5 11)
                              pool-epoch-alist: pal n-layers: nl
                              src-arena-for-verify: arp src-seq-for-verify: sqp))
                       (rsq (router-disaggregated-failover-receipt-recovered-seq rc))
                       (rmf (seq-edvm-manifold rsq)))
                  (check (router-disaggregated-failover-receipt-admitted? rc) => #t)
                  (check (router-disaggregated-failover-receipt-verdict-tag rc)
                         => 'mounted-bucket3-optical-cxl-ub-zero-reprefill)
                  (check (router-disaggregated-failover-receipt-optical-chain-verified? rc) => #t)
                  (check (router-disaggregated-failover-receipt-re-prefill-tokens rc) => 0)
                  (check (router-disaggregated-failover-receipt-replayed-tail-tokens rc) => 5)
                  (check (router-disaggregated-failover-receipt-effective-dred-epoch rc) => 9)
                  (check (router-disaggregated-failover-receipt-tombstone-resurrection-leaks rc) => 0)
                  (check (router-disaggregated-failover-receipt-dual-view-isolated? rc) => #t)
                  (check (router-disaggregated-failover-receipt-oopp-zero-bleed-ready? rc) => #t)
                  (check (router-disaggregated-failover-receipt-hydrated-bit-identical? rc) => #t)
                  (check (edvm-manifold-clause-retracted? rmf 3) => #t)
                  (check (edvm-manifold-clause-retracted? rmf 5) => #t)
                  (check (edvm-manifold-clause-retracted? rmf 11) => #t)
                  ;; Live 0-ULP post-failover neural decode parity
                  (let-values (((tp1 _lp1 _fp1) (forward-row-step! mp sqp p0 19 #f #t 0 nl #f))
                               ((tr1 _lr1 _fr1) (forward-row-step! ms rsq p0 19 #f #t 0 nl #f)))
                    (check tr1 => tp1)))))))))

    (test-case "B3F-2: Fail-Closed Tampered Chain, Stale Remote Pool Epoch, Tail>=16, Cross-Tenant & BER Local S0/S1 Fallback"
      (dock-blind-interconnect-port-capability!)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((nl 2) (hdim 32) (nexp 4) (vsz 64) (tpb 4)
                   (mk-m (lambda () (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20261932)))
                   (mp (mk-m))
                   (bpb (max 1024 (model-kv-block-bytes mp)))
                   (arp (emmu-arena-create 24 bpb))
                   (ars (emmu-arena-create 24 bpb))
                   (ssmb (max 256 (* nl (max 64 (model-ssm-snapshot-bytes mp))))))
              (emmu-arena-attach-ssm-pool! arp 8 ssmb)
              (emmu-arena-attach-ssm-pool! ars 8 ssmb)
              (let* ((sqp  (emmu-seq-create arp 12))
                     (_mfp (attach-edvm-manifold! sqp (create-edvm-seq-manifold 48 nl)))
                     (_p0  (%prefill! mp sqp '(4 6 8 10 12 14 16 18)))
                     (fed1 (epistemic-federation-runtime-create #xAA11BB22 #x3040 64 #x9911))
                     (fed2 (epistemic-federation-runtime-create #xAA11BB22 #x3040 64 #x9911))
                     (eps  (make-weave-peer-handoff-endpoint
                             (%mk-worker 'standby-cxl-02 "tenant-cxl" 77 'hybrid-ssm-moe 1)
                             ars (emuu-canonical-pool-create) fed2 #f #f #f))
                     (ring (create-command-ring 64))
                     (tk   (router-stage-bucket3-pingpong-disaggregated-cut!
                             fed1 arp sqp ring wave-domain: 7 dred-epoch: 3 retracted-clause-ids: '(3))))
                ;; 1. Tail replay == 16 rejected fail-closed
                (let ((r1 (router-execute-bucket3-disaggregated-sigkill-failover!
                            fed1 fed2 tk eps ring weave-tenant-id: "tenant-cxl" weave-domain-u64: 77 tail-tokens: 16)))
                  (check (router-disaggregated-failover-receipt-admitted? r1) => #f)
                  (check (router-disaggregated-failover-receipt-verdict-tag r1) => 'rejected-tail-replay-bound-exceeded))
                ;; 2. Stale remote pool epoch rejected fail-closed
                (let ((r2 (router-execute-bucket3-disaggregated-sigkill-failover!
                            fed1 fed2 tk eps ring weave-tenant-id: "tenant-cxl" weave-domain-u64: 77
                            tail-tokens: 4 pool-epoch-alist: '((100 . 2) (201 . 99) (305 . 9)))))
                  (check (router-disaggregated-failover-receipt-admitted? r2) => #f)
                  (check (router-disaggregated-failover-receipt-verdict-tag r2) => 'rejected-optical-chain-tamper-or-stale-pool))
                ;; 3. Cross-tenant rejected fail-closed
                (let ((r3 (router-execute-bucket3-disaggregated-sigkill-failover!
                            fed1 fed2 tk eps ring weave-tenant-id: "tenant-evil" weave-domain-u64: 77 tail-tokens: 4)))
                  (check (router-disaggregated-failover-receipt-admitted? r3) => #f))
                ;; 4. Tamper hop-1 prev-chain-seal -> rejected fail-closed
                (let* ((cpk (router-disaggregated-bucket3-ticket-optical-chain-pack tk))
                       (d1  (cxl.cxl-ub-chained-hop-entry-chained-descriptor-u64
                              (cadr (cxl.cxl-ub-chained-dma-pack-hop-entries cpk)))))
                  (u64vector-set! d1 29 (bitwise-xor (u64vector-ref d1 29) 1))
                  (let ((r4 (router-execute-bucket3-disaggregated-sigkill-failover!
                              fed1 fed2 tk eps ring weave-tenant-id: "tenant-cxl" weave-domain-u64: 77 tail-tokens: 4)))
                    (check (router-disaggregated-failover-receipt-admitted? r4) => #f)
                    (check (router-disaggregated-failover-receipt-verdict-tag r4) => 'rejected-optical-chain-tamper-or-stale-pool)))
                ;; 5. Degraded optical BER (10^-7) gracefully stages & recovers via local S0/S1 fallback
                (let* ((bad-hops
                         (list (cxl.make-optical-hop-spec 0 0 100 2 15 4
                                 (list (kbdma.make-page-request 0 #t #f 512 512 #t 0)))
                               (cxl.make-optical-hop-spec 1 1 201 5 7 5
                                 (list (kbdma.make-page-request 10 #f #f 512 512 #t 1024)))))
                       (tk-fb (router-stage-bucket3-pingpong-disaggregated-cut!
                                fed1 arp sqp ring wave-domain: 7 dred-epoch: 3
                                retracted-clause-ids: '(3) hop-specs: bad-hops))
                       (r-fb  (router-execute-bucket3-disaggregated-sigkill-failover!
                                fed1 fed2 tk-fb eps ring weave-tenant-id: "tenant-cxl"
                                weave-domain-u64: 77 tail-tokens: 4 tombstone-dred-epoch: 6
                                tombstone-retracted-clauses: '(3 8))))
                  (check (router-disaggregated-bucket3-ticket-staged? tk-fb) => #t)
                  (check (router-disaggregated-bucket3-ticket-fallback-local-s0-s1? tk-fb) => #t)
                  (check (router-disaggregated-failover-receipt-admitted? r-fb) => #t)
                  (check (router-disaggregated-failover-receipt-verdict-tag r-fb)
                         => 'mounted-bucket3-local-s0-s1-zero-reprefill)
                  (check (router-disaggregated-failover-receipt-tombstone-resurrection-leaks r-fb) => 0))))))))

    (test-case "B3F-3: Selective 1/5 LeanPoo Policy Recertification (#b00010 -> #b11111)"
      (let ((cap  (make-native-leanpoo-proof-kernel-capability))
            (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((ok? pend closed cached)
                          (router-recertify-disaggregated-failover-policy! obl5 12)))
              (check ok? => #t)
              (check pend => #b00010)
              (check closed => #b11111)
              (check cached => 4))
            (let-values (((ok2? _p2 cl2 _c2)
                          (router-recertify-disaggregated-failover-policy! obl5 24)))
              (check ok2? => #f)
              (check cl2 => 0))))))))
