;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cold Property-Based & Adversarial Verification Suite for
;;; `Server.HttpPlane/weave-progressive-failover-ingress` (`REQ-EDVM-40`, `< 400 LOC`).

(import :std/test
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/jepa-epistemic-affinity
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/weave-handoff/objects
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export weave-progressive-failover-http-pbt-test)

(def (%prefill! m seq toks)
  (let lp ((xs toks) (p 0))
    (if (null? xs) p
      (begin
        (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
        (lp (cdr xs) (fx+ p 1))))))

(def (%mk-worker wid ten dom arch mep)
  (make-weave-worker-node
    wid ten dom arch mep '() '() (vector '(0 1)) (make-u64vector 4 0) 1 4 #t))

(def (%mk-jepa-worker wid ten dom arch mep dred-ep)
  (make-weave-jepa-epistemic-worker
    (%mk-worker wid ten dom arch mep)
    (make-jepa-worker-epistemic-state wid dred-ep '(0 1) #f #t 120)))

(def weave-progressive-failover-http-pbt-test
  (test-suite "Server.HttpPlane WEAVE Progressive CEGAR Cut & Tombstone-Fenced SIGKILL Failover HTTP PBT"

    (test-case "HTTP weave_progressive_cut: 0-GPU probes, CEGAR MSB->LSB wire dominance, 0-ULP decode & fused VocabQuotient epilogue"
      (dock-blind-interconnect-port-capability!)
      (def cap (make-native-leanpoo-proof-kernel-capability))
      (with-formal-proof-kernel-capability cap
        (lambda ()
          (reset-http-weave-progressive-failover-metrics!)
          (def reg (create-http-jepa-cluster-session-registry max-sessions: 2 idle-ttl-ms: 1000))
          ;; 1. Non-mutating 0-GPU ready probes
          (def req-refuted
            (hash ("session_id" "sess-prog-1")
                  ("weave_progressive_cut" (hash ("premise_refuted" #t)))))
          (def req-euniv-probe
            (hash ("session_id" "sess-prog-1")
                  ("weave_progressive_cut" (hash ("expected_sort" "e-univ")))))
          (check (jepa-cluster-ingress-request-enabled? req-refuted) => #t)
          (check (probe-http-jepa-cluster-zero-gpu-ready? req-refuted cluster-registry: reg) => #t)
          (check (probe-http-jepa-cluster-zero-gpu-ready? req-euniv-probe cluster-registry: reg) => #t)

          (let-values (((_txt fin wakes _pr _sv meta0)
                        (execute-http-jepa-cluster-ingress! req-refuted cluster-registry: reg)))
            (check fin => "premise_refuted_short_circuit")
            (check wakes => 0)
            (check (hash-ref meta0 "premise_short_circuited") => #t))

          ;; 2. Live Isomorphic CEGAR MSB->LSB progressive cut + fused VocabQuotient epilogue + 0-ULP continuation
          (let* ((nl 2) (hdim 32) (nexp 4) (vsz 64) (tpb 4)
                 (mk-m (lambda () (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20262001)))
                 (ms (mk-m)) (mref (mk-m))
                 (bpb (max 1024 (model-kv-block-bytes ms)))
                 (ars (emmu-arena-create 24 bpb))
                 (ard (emmu-arena-create 24 bpb))
                 (arr (emmu-arena-create 24 bpb))
                 (ssmb (max 256 (* nl (max 64 (model-ssm-snapshot-bytes ms))))))
            (emmu-arena-attach-ssm-pool! ars 8 ssmb)
            (emmu-arena-attach-ssm-pool! ard 8 ssmb)
            (emmu-arena-attach-ssm-pool! arr 8 ssmb)
            (let* ((sqs   (emmu-seq-create ars 12))
                   (sqr   (emmu-seq-create arr 12))
                   (_mfs  (attach-edvm-manifold! sqs (create-edvm-seq-manifold 48 nl)))
                   (_mfr  (attach-edvm-manifold! sqr (create-edvm-seq-manifold 48 nl)))
                   (toks0 '(3 5 7 9 11 13 15 17 19 21 23 25 27 29 31 33))
                   (p0    (%prefill! ms sqs toks0))
                   (_p0r  (%prefill! mref sqr toks0))
                   (poold (emuu-canonical-pool-create))
                   (_seed (router-preseed-peer-canonical-slabs! ars sqs poold '(1 3) tokens-per-block: tpb))
                   (feds  (epistemic-federation-runtime-create #x4411 101 vsz #x88bb))
                   (ep-intruder
                     (make-weave-peer-handoff-endpoint
                       (%mk-worker 'peer-wrong-tenant "tenant-other" 55 'hybrid-ssm-moe 1)
                       ard poold #f #f #f #f))
                   (ep-iso
                     (make-weave-peer-handoff-endpoint
                       (%mk-worker 'peer-http-iso "tenant-http" 55 'hybrid-ssm-moe 1)
                       ard poold #f #f #f #f))
                   ;; Build VocabQuotient index for fused epilogue check
                   (V 256) (H 16) (K-hot 32) (G 16)
                   (lmw (make-f32vector (fx* V H) 0.0))
                   (hot (let lp ((i 0) (acc '())) (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
              (let vlp ((v 0))
                (when (fx< v V)
                  (let ((ax (if (fx< v K-hot) (fxmodulo v 8) (fx+ 8 (fxmodulo v 8)))))
                    (f32vector-set! lmw (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.6 1.1))
                    (vlp (fx+ v 1)))))
              (let* ((vq-idx (vocab-quotient-build-index lmw V H hot G (fx* H 4)))
                     (req-iso
                       (hash ("session_id" "sess-prog-1")
                             ("weave_progressive_cut"
                              (hash ("tenant_id" "tenant-http")
                                    ("domain_u64" 55)
                                    ("source_arch_sort" "hybrid-ssm-moe")
                                    ("query_l2_norm" 1.0)
                                    ("observed_margin" 2.5)
                                    ("continuation_tokens_in" '(17 21))
                                    ("epilogue_hidden" '(3.5 0.0 0.0 0.0 0.0 0.0 0.0 0.0
                                                         0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0)))))))
                (let-values (((_t1 fin1 wakes1 pwb1 saved1 m1)
                              (execute-http-jepa-cluster-ingress!
                                req-iso model: ms src-arena: ars base-seq: sqs base-pos: p0
                                peer-endpoints: (list ep-intruder ep-iso) tx-federation-rt: feds
                                vq-index: vq-idx lmhead-weights: lmw cluster-registry: reg)))
                  (check fin1 => "stop")
                  (check wakes1 => 2)
                  (check (hash-ref m1 "admitted") => #t)
                  (check (hash-ref m1 "selected_worker") => "peer-http-iso")
                  (check (hash-ref m1 "cross_tenant_rejected") => 1)
                  (check (hash-ref m1 "shared_merkle_blocks") => 2)
                  (check (hash-ref m1 "cegar_msb_only_blocks") => 2)
                  (check (< pwb1 (hash-ref m1 "split_merkle_full_wire_bytes")) => #t)
                  (check (< (hash-ref m1 "split_merkle_full_wire_bytes")
                            (hash-ref m1 "monolithic_wire_bytes")) => #t)
                  (check (> saved1 0) => #t)
                  (check (hash-ref m1 "hydrated_exact_0ulp") => #t)
                  (check (hash-ref m1 "epilogue_zero_ulp_exact") => #t)
                  (check (> (hash-ref m1 "epilogue_shannon_gain") 3.0) => #t)
                  ;; Verify 2-step 0-ULP decode parity against independent reference sequence `sqr`
                  (let-values (((rt1 _rl1 rf1) (forward-row-step! mref sqr p0 17 #f #t 0 nl #f)))
                    (let-values (((rt2 _rl2 rf2) (forward-row-step! mref sqr (fx+ p0 1) 21 #f #t 0 nl #f)))
                      (check (hash-ref m1 "continuation_tokens") => (list rt1 rt2))
                      (check (hash-ref m1 "continuation_fnv64") => (list rf1 rf2)))))

                ;; 3. Cross-architecture `E_iso` block + `E_univ` 0-GPU-wake relay over HTTP
                (let* ((mgqa (model-create-gqa-moe nl hdim 4 2 1 nexp 2 16 0 vsz tpb 20262002))
                       (arg  (emmu-arena-create 16 (max 1024 (model-kv-block-bytes mgqa))))
                       (sqg  (emmu-seq-create arg 8))
                       (mfg  (attach-edvm-manifold! sqg (create-edvm-seq-manifold 32 nl)))
                       (spg  (sgpt-plasticity-runtime-create hdim 4))
                       (fedg (epistemic-federation-runtime-create #x7799 202 vsz #x88bb sgpt-runtime: spg))
                       (epg  (make-weave-peer-handoff-endpoint
                               (%mk-worker 'peer-http-het "tenant-http" 55 'dense-gqa-moe 1)
                               arg (emuu-canonical-pool-create) fedg mgqa spg mfg))
                       (req-het
                         (hash ("session_id" "sess-prog-1")
                               ("weave_progressive_cut"
                                (hash ("tenant_id" "tenant-http")
                                      ("domain_u64" 55)
                                      ("source_arch_sort" "hybrid-ssm-moe"))))))
                  (let-values (((_th finh wakesh _ph _sh mh)
                                (execute-http-jepa-cluster-ingress!
                                  req-het model: ms src-arena: ars base-seq: sqs base-pos: p0
                                  peer-endpoints: (list epg) tx-federation-rt: feds cluster-registry: reg)))
                    (check finh => "zero_wave_e_univ_cartridge")
                    (check wakesh => 0)
                    (check (hash-ref mh "admitted") => #t)
                    (check (hash-ref mh "cross_arch_iso_blocked") => #t))
                  (epistemic-federation-runtime-close! fedg)))
              (epistemic-federation-runtime-close! feds))
            (destroy-http-jepa-cluster-session-arenas! reg)))))

    (test-case "HTTP weave_sigkill_failover: Bucket-3 snapshot, bounded session eviction write-ahead tombstone fence & 0-ULP rescue"
      (dock-blind-interconnect-port-capability!)
      (def cap (make-native-leanpoo-proof-kernel-capability))
      (with-formal-proof-kernel-capability cap
        (lambda ()
          (def reg (create-http-jepa-cluster-session-registry max-sessions: 2 idle-ttl-ms: 1000))
          (let* ((nl 2) (hdim 32) (nexp 4) (vsz 64) (tpb 4)
                 (mk-m (lambda () (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20262003)))
                 (mp (mk-m)) (ms (mk-m)) (mref (mk-m))
                 (bpb (max 1024 (model-kv-block-bytes mp)))
                 (arp (emmu-arena-create 24 bpb))
                 (ars (emmu-arena-create 24 bpb))
                 (arr (emmu-arena-create 24 bpb))
                 (ssmb (max 256 (* nl (max 64 (model-ssm-snapshot-bytes mp))))))
            (emmu-arena-attach-ssm-pool! arp 8 ssmb)
            (emmu-arena-attach-ssm-pool! ars 8 ssmb)
            (emmu-arena-attach-ssm-pool! arr 8 ssmb)
            (let* ((sqp   (emmu-seq-create arp 12))
                   (sqr   (emmu-seq-create arr 12))
                   (_mfp  (attach-edvm-manifold! sqp (create-edvm-seq-manifold 48 nl)))
                   (mfr   (attach-edvm-manifold! sqr (create-edvm-seq-manifold 48 nl)))
                   (toks0 '(4 6 8 10 12 14 16 18 20 22 24 26))
                   (p0    (%prefill! mp sqp toks0))
                   (_pr   (%prefill! mref sqr toks0))
                   (fed1  (epistemic-federation-runtime-create #xBB22CC33 #x4050 64 #x6622))
                   (fed2  (epistemic-federation-runtime-create #xBB22CC33 #x4050 64 #x6622))
                   ;; 1. HTTP Bucket-3 Ping-Pong snapshot at dred_epoch = 1, retracted = '(3)
                   (req-snap
                     (hash ("session_id" "sess-evict-failover")
                           ("weave_sigkill_failover"
                            (hash ("action" "snapshot_only")
                                  ("peer_id" "primary-node")
                                  ("dred_epoch" 1)
                                  ("retracted_clause_ids" '(3)))))))
              (check (probe-http-jepa-cluster-zero-gpu-ready? req-snap cluster-registry: reg) => #t)
              (let-values (((_ts fins wakes-s _bs _ss ms0)
                            (execute-http-jepa-cluster-ingress!
                              req-snap model: mp src-arena: arp base-seq: sqp base-pos: p0
                              tx-federation-rt: fed1 cluster-registry: reg)))
                (check fins => "snapshot_committed")
                (check wakes-s => 0)
                (def tkt (hash-ref ms0 "cut_ticket"))

                ;; 2. Advance session causal epoch via HTTP `jepa_epoch_retract` (culprit clause 7),
                ;;    then force bounded capacity eviction (`max-sessions: 0`) so ONLY write-ahead tombstone remains!
                (let ((req-ret (hash ("session_id" "sess-evict-failover")
                                     ("jepa_epoch_retract" (hash ("culprit_clause_id" 7))))))
                  (let-values (((_tr finr _wr _br _sr mr)
                                (execute-http-jepa-cluster-ingress! req-ret cluster-registry: reg)))
                    (check finr => "retracted")
                    (def ret-ep (hash-ref mr "new_dred_epoch"))
                    (check (>= ret-ep 1) => #t)
                    ;; Also bump watermark to 4 before eviction to verify strict tombstone preservation!
                    (let ((cst0 (resolve-http-jepa-cluster-session! reg "sess-evict-failover")))
                      (commit-http-jepa-cluster-session-epoch! cst0 4))
                    (evict-http-jepa-cluster-sessions! reg now-ms: (fx+ (jepa-cluster-now-ms) 10000))
                    (check (http-jepa-cluster-active-session-count reg) => 0)
                    (def tomb-snap (http-jepa-cluster-tombstone-snapshot reg "sess-evict-failover"))
                    (check (hash-table? tomb-snap) => #t)
                    (check (hash-ref tomb-snap "dred_epoch") => 4)

                    ;; Mirror clauses (3, 7) on independent reference manifold `mfr`
                    (edvm-manifold-dred-retract-clause! mfr 3)
                    (edvm-manifold-dred-retract-clause! mfr 7)

                    ;; 3. Simulate SIGKILL rescue with a stale zombie worker (epoch 2 < 4),
                    ;;    a cross-tenant endpoint, and a fresh isomorphic standby worker (epoch 4)!
                    (let* ((w-zombie (%mk-jepa-worker 'standby-zombie "tenant-ha" 88 'hybrid-ssm-moe 1 2))
                           (w-fresh  (%mk-jepa-worker 'standby-fresh  "tenant-ha" 88 'hybrid-ssm-moe 1 4))
                           (ep-zombie
                             (make-weave-peer-handoff-endpoint
                               (%mk-worker 'standby-zombie "tenant-ha" 88 'hybrid-ssm-moe 1)
                               ars (emuu-canonical-pool-create) fed2 #f #f #f))
                           (ep-xten
                             (make-weave-peer-handoff-endpoint
                               (%mk-worker 'standby-xten "tenant-rogue" 88 'hybrid-ssm-moe 1)
                               ars (emuu-canonical-pool-create) fed2 #f #f #f))
                           (ep-fresh
                             (make-weave-peer-handoff-endpoint
                               (%mk-worker 'standby-fresh "tenant-ha" 88 'hybrid-ssm-moe 1)
                               ars (emuu-canonical-pool-create) fed2 #f #f #f))
                           (req-rescue
                             (hash ("session_id" "sess-evict-failover")
                                   ("weave_sigkill_failover"
                                    (hash ("action" "failover_rescue")
                                          ("tenant_id" "tenant-ha")
                                          ("domain_u64" 88)
                                          ("source_arch_sort" "hybrid-ssm-moe")
                                          ("tail_tokens" 5)
                                          ("continuation_tokens_in" '(19 23)))))))
                      (let-values (((_tf finf wakesf _bf _sf mf-out)
                                    (execute-http-jepa-cluster-ingress!
                                      req-rescue model: ms src-arena: arp base-seq: sqp base-pos: p0
                                      tx-federation-rt: fed1 rx-federation-rt: fed2 cut-ticket: tkt
                                      cluster-workers: (list w-zombie w-fresh)
                                      peer-endpoints: (list ep-xten ep-zombie ep-fresh)
                                      cluster-registry: reg)))
                        (check finf => "stop")
                        (check wakesf => 2)
                        (check (hash-ref mf-out "admitted") => #t)
                        (check (hash-ref mf-out "standby_worker") => "standby-fresh")
                        (check (hash-ref mf-out "re_prefill_tokens") => 0)
                        (check (hash-ref mf-out "stale_tombstone_workers_rejected") => 1)
                        (check (hash-ref mf-out "cross_tenant_rejected") => 1)
                        (check (hash-ref mf-out "tombstone_resurrection_leaks") => 0)
                        (check (hash-ref mf-out "effective_dred_epoch") => 4)
                        (check (hash-ref mf-out "hydrated_bit_identical") => #t)
                        (let* ((rsq (hash-ref mf-out "recovered_seq"))
                               (rmf (seq-edvm-manifold rsq)))
                          (check (edvm-manifold-clause-retracted? rmf 3) => #t)
                          (check (edvm-manifold-clause-retracted? rmf 7) => #t))
                        ;; Re-opened session watermark in registry strictly preserved >= 4
                        (let ((ssnap (http-jepa-cluster-session-snapshot reg "sess-evict-failover")))
                          (check (hash-ref ssnap "dred_epoch_watermark") => 4))
                        ;; Exact 2-step 0-ULP decode parity against un-crashed reference `sqr`!
                        (let-values (((rt1 _rl1 rf1) (forward-row-step! mref sqr p0 19 #f #t 0 nl #f)))
                          (let-values (((rt2 _rl2 rf2) (forward-row-step! mref sqr (fx+ p0 1) 23 #f #t 0 nl #f)))
                            (check (hash-ref mf-out "continuation_tokens") => (list rt1 rt2))
                            (check (hash-ref mf-out "continuation_fnv64") => (list rf1 rf2)))))

                      ;; 4. Adversarial tail_tokens == 16 (>= 16 bound) rejected over HTTP
                      (let ((req-stale-tail
                              (hash ("session_id" "sess-evict-failover")
                                    ("weave_sigkill_failover"
                                     (hash ("action" "failover_rescue")
                                           ("tenant_id" "tenant-ha")
                                           ("domain_u64" 88)
                                           ("tail_tokens" 16))))))
                        (let-values (((_tb finb _wb _bb _sb mb)
                                      (execute-http-jepa-cluster-ingress!
                                        req-stale-tail model: ms tx-federation-rt: fed1
                                        rx-federation-rt: fed2 cut-ticket: tkt
                                        peer-endpoints: (list ep-fresh) cluster-registry: reg)))
                          (check finb => "sigkill_failover_rejected")
                          (check (hash-ref mb "admitted") => #f)))))))
              (epistemic-federation-runtime-close! fed1)
              (epistemic-federation-runtime-close! fed2))
            (destroy-http-jepa-cluster-session-arenas! reg)))))))
