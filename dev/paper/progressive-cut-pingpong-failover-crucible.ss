;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `Router.progressive-cut-failover` (`CEGAR` Progressive `BF16-MSB -> Mantissa-LSB`
;;; `Split-Merkle` Cut Transport & Fused `VocabQuotient + DFA` Persistent Epilogue, `REQ-EDVM-39`)
;;; and `Server.HttpPlane` Live `WEAVE` `Bucket-3` Ping-Pong `SIGKILL` Zero-Re-Prefill
;;; Stream Failover with Write-Ahead Causal Tombstone Monotonicity (`REQ-EDVM-40`)
;;; Paper Crucible (`< 400 LOC`).

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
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
        :tao3k/kontinuum/router/progressive-cut-failover/types
        :tao3k/kontinuum/router/progressive-cut-failover/objects
        :tao3k/kontinuum/router/progressive-cut-failover/interface
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-progressive-cut-and-pingpong-failover-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%prefill! m seq toks) => :fixnum
  (:- (let lp ((xs toks) (p 0))
        (if (null? xs) p
          (begin
            (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
            (lp (cdr xs) (fx+ p 1)))))
      :fixnum))

(def (%mk-worker wid ten dom arch mep)
  (make-weave-worker-node
    wid ten dom arch mep '() '() (vector '(0 1)) (make-u64vector 4 0) 1 4 #t))

(def (%mk-jepa-worker wid ten dom arch mep dred-ep)
  (make-weave-jepa-epistemic-worker
    (%mk-worker wid ten dom arch mep)
    (make-jepa-worker-epistemic-state wid dred-ep '(0 1) #f #t 115)))

(def (run-live-progressive-cut-and-pingpong-failover-crucible)
  (dock-blind-interconnect-port-capability!)
  (let* ((obl5     (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (exports  (.@ (.@ ProgressiveCutFailover core) exports))
         (scope?   (and (element? RouterProgressiveCutFailoverScopeType exports)
                        (eq? (.@ (validate RouterProgressiveCutFailoverScopeType exports)
                                 RouterProgressiveCutFailoverProto.)
                             RouterProgressiveCutFailoverProto.)
                        (engine-contract-admissible? RouterProgressiveCutFailoverProto. 'paper-pcf)))
         (nl 2) (hdim 32) (nexp 4) (vsz 64) (tpb 4)
         (mk-m (lambda () (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20262101)))
         (ms (mk-m)) (md (mk-m)) (mp (mk-m)) (mstandby (mk-m)) (mref (mk-m))
         (bpb  (max 1024 (model-kv-block-bytes ms)))
         (ars  (emmu-arena-create 24 bpb))
         (ard  (emmu-arena-create 24 bpb))
         (arp  (emmu-arena-create 24 bpb))
         (arst (emmu-arena-create 24 bpb))
         (arr  (emmu-arena-create 24 bpb))
         (ssmb (max 256 (* nl (max 64 (model-ssm-snapshot-bytes ms)))))
         (pcf-ok? #f) (pcf-gain 1.0)
         (wpf-ok? #f) (wpf-ep-gain 1.0))
    (for-each (lambda (ar) (emmu-arena-attach-ssm-pool! ar 8 ssmb)) (list ars ard arp arst arr))
    ;; 1. `REQ-EDVM-39`: Progressive CEGAR `BF16-MSB -> Mantissa-LSB` Split-Merkle Cut + Fused Epilogue
    (let* ((sqs   (emmu-seq-create ars 12))
           (_mfs  (attach-edvm-manifold! sqs (create-edvm-seq-manifold 48 nl)))
           (p0    (%prefill! ms sqs '(3 5 7 9 11 13 15 17 19 21 23 25 27 29 31 33)))
           (poold (emuu-canonical-pool-create))
           (_seed (router-preseed-peer-canonical-slabs! ars sqs poold '(0 2) tokens-per-block: tpb))
           (feds  (epistemic-federation-runtime-create #x5511 101 vsz #x99cc))
           (epd   (make-weave-peer-handoff-endpoint
                    (%mk-worker 'paper-iso-peer "tenant-paper" 77 'hybrid-ssm-moe 1)
                    ard poold #f #f #f #f))
           (rcpt  (router-execute-progressive-cegar-subturn-cut!
                    ms ars sqs epd weave-tenant-id: "tenant-paper" weave-domain-u64: 77
                    source-arch-sort: 'hybrid-ssm-moe query-l2-norm: 1.0 observed-margin: 2.5
                    require-exact-0ulp?: #f tx-federation-rt: feds))
           (dseq  (router-progressive-cut-receipt-hydrated-seq rcpt))
           (pkt   (router-progressive-cut-receipt-cut-packet rcpt))
           (flt   (router-escalate-progressive-cut-to-exact-0ulp! ard dseq poold pkt))
           (bit?  (emuu-seqs-bit-identical? ars sqs ard dseq))
           (V 256) (H 16) (K-hot 32) (G 16)
           (lmw (make-f32vector (fx* V H) 0.0))
           (hot (let lp ((i 0) (acc '())) (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
      (let vlp ((v 0))
        (when (fx< v V)
          (let ((ax (if (fx< v K-hot) (fxmodulo v 8) (fx+ 8 (fxmodulo v 8)))))
            (f32vector-set! lmw (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.6 1.1))
            (vlp (fx+ v 1)))))
      (f32vector-set! lmw (fx+ (fx* 195 H) 11) 2.85)
      (let* ((vq-idx (vocab-quotient-build-index lmw V H hot G (fx* H 4)))
             (qh     (let ((q (make-f32vector H 0.0))) (f32vector-set! q 2 3.5) q))
             (qc     (let ((q (make-f32vector H 0.0))) (f32vector-set! q 11 3.5) q))
             (er-hot (router-schedule-fused-epilogue-superwave! vq-idx lmw qh verify-0ulp?: #t))
             (er-cld (router-schedule-fused-epilogue-superwave! vq-idx lmw qc verify-0ulp?: #t)))
        (let-values (((ts1 _ls1 fs1) (forward-row-step! ms sqs p0 17 #f #t 0 nl #f))
                     ((td1 _ld1 fd1) (forward-row-step! md dseq p0 17 #f #t 0 nl #f))
                     ((rec-ok? rec-p rec-c) (router-recertify-progressive-failover-policy! obl5 22000 12)))
          (set! pcf-gain (router-progressive-cut-receipt-shannon-progressive-gain rcpt))
          (set! wpf-ep-gain (router-fused-epilogue-wave-receipt-epilogue-shannon-gain er-hot))
          (set! pcf-ok?
            (and scope? rec-ok? (fx= rec-p #b00001) (fx= rec-c #b11111)
                 (router-progressive-cut-receipt-admitted? rcpt)
                 (< (router-progressive-cut-receipt-progressive-wire-bytes rcpt)
                    (router-progressive-cut-receipt-split-merkle-full-wire-bytes rcpt))
                 (< (router-progressive-cut-receipt-split-merkle-full-wire-bytes rcpt)
                    (router-progressive-cut-receipt-monolithic-wire-bytes rcpt))
                 (fx= flt 2) bit? (fx= td1 ts1) (= fd1 fs1)
                 (router-fused-epilogue-wave-receipt-zero-ulp-argmax-exact? er-hot)
                 (router-fused-epilogue-wave-receipt-zero-ulp-argmax-exact? er-cld)
                 (> wpf-ep-gain 3.0)))))
      (epistemic-federation-runtime-close! feds))

    ;; 2. `REQ-EDVM-40`: Live HTTP `Bucket-3` Ping-Pong `SIGKILL` Failover & Write-Ahead Tombstone Fence
    (let* ((reg   (create-http-jepa-cluster-session-registry max-sessions: 2 idle-ttl-ms: 1000))
           (sqp   (emmu-seq-create arp 12))
           (sqr   (emmu-seq-create arr 12))
           (_mfp  (attach-edvm-manifold! sqp (create-edvm-seq-manifold 48 nl)))
           (mfr   (attach-edvm-manifold! sqr (create-edvm-seq-manifold 48 nl)))
           (toks0 '(4 6 8 10 12 14 16 18 20 22 24 26))
           (p0    (%prefill! mp sqp toks0))
           (_pr   (%prefill! mref sqr toks0))
           (fed1  (epistemic-federation-runtime-create #xCC33DD44 #x5060 64 #x7733))
           (fed2  (epistemic-federation-runtime-create #xCC33DD44 #x5060 64 #x7733))
           (req-s (hash ("session_id" "paper-failover-sess")
                        ("weave_sigkill_failover"
                         (hash ("action" "snapshot_only")
                               ("peer_id" "paper-primary")
                               ("dred_epoch" 1)
                               ("retracted_clause_ids" '(3)))))))
      (let-values (((_ts fins ws _bs _ss ms0)
                    (execute-http-jepa-cluster-ingress!
                      req-s model: mp src-arena: arp base-seq: sqp base-pos: p0
                      tx-federation-rt: fed1 cluster-registry: reg)))
        (let* ((tkt   (hash-ref ms0 "cut_ticket"))
               (req-r (hash ("session_id" "paper-failover-sess")
                            ("jepa_epoch_retract" (hash ("culprit_clause_id" 7))))))
          (execute-http-jepa-cluster-ingress! req-r cluster-registry: reg)
          (commit-http-jepa-cluster-session-epoch!
            (resolve-http-jepa-cluster-session! reg "paper-failover-sess") 4)
          (evict-http-jepa-cluster-sessions! reg now-ms: (fx+ (jepa-cluster-now-ms) 10000))
          (edvm-manifold-dred-retract-clause! mfr 3)
          (edvm-manifold-dred-retract-clause! mfr 7)
          (let* ((wz  (%mk-jepa-worker 'standby-zombie "tenant-paper" 77 'hybrid-ssm-moe 1 2))
                 (wf  (%mk-jepa-worker 'standby-fresh  "tenant-paper" 77 'hybrid-ssm-moe 1 4))
                 (epz (make-weave-peer-handoff-endpoint
                        (%mk-worker 'standby-zombie "tenant-paper" 77 'hybrid-ssm-moe 1)
                        arst (emuu-canonical-pool-create) fed2 #f #f #f))
                 (epf (make-weave-peer-handoff-endpoint
                        (%mk-worker 'standby-fresh "tenant-paper" 77 'hybrid-ssm-moe 1)
                        arst (emuu-canonical-pool-create) fed2 #f #f #f))
                 (req-f (hash ("session_id" "paper-failover-sess")
                              ("weave_sigkill_failover"
                               (hash ("action" "failover_rescue")
                                     ("tenant_id" "tenant-paper")
                                     ("domain_u64" 77)
                                     ("source_arch_sort" "hybrid-ssm-moe")
                                     ("tail_tokens" 5)
                                     ("continuation_tokens_in" '(19 23)))))))
            (let-values (((_tf finf wf-cnt _bf _sf mfo)
                          (execute-http-jepa-cluster-ingress!
                            req-f model: mstandby src-arena: arp base-seq: sqp base-pos: p0
                            tx-federation-rt: fed1 rx-federation-rt: fed2 cut-ticket: tkt
                            cluster-workers: (list wz wf) peer-endpoints: (list epz epf)
                            cluster-registry: reg))
                         ((rt1 _rl1 rf1) (forward-row-step! mref sqr p0 19 #f #t 0 nl #f)))
              (let-values (((rt2 _rl2 rf2) (forward-row-step! mref sqr (fx+ p0 1) 23 #f #t 0 nl #f)))
                (set! wpf-ok?
                  (and (string=? fins "snapshot_committed") (fx= ws 0)
                       (string=? finf "stop") (fx= wf-cnt 2)
                       (eq? (hash-ref mfo "admitted") #t)
                       (string=? (hash-ref mfo "standby_worker") "standby-fresh")
                       (fx= (hash-ref mfo "re_prefill_tokens") 0)
                       (fx= (hash-ref mfo "stale_tombstone_workers_rejected") 1)
                       (fx= (hash-ref mfo "tombstone_resurrection_leaks") 0)
                       (fx= (hash-ref mfo "effective_dred_epoch") 4)
                       (equal? (hash-ref mfo "continuation_tokens") (list rt1 rt2))
                       (equal? (hash-ref mfo "continuation_fnv64") (list rf1 rf2)))))))))
      (epistemic-federation-runtime-close! fed1)
      (epistemic-federation-runtime-close! fed2)
      (destroy-http-jepa-cluster-session-arenas! reg))
    (values pcf-ok? pcf-gain wpf-ok? wpf-ep-gain)))
