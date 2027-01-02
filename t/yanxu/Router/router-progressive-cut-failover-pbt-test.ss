;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cold Property-Based & Adversarial Verification Suite for
;;; `Router.progressive-cut-failover` (`REQ-EDVM-39`, `< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 interconnect-ep-write-slice!)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/byte-dfa
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/weave-handoff/objects
        :tao3k/kontinuum/router/progressive-cut-failover/types
        :tao3k/kontinuum/router/progressive-cut-failover/objects
        :tao3k/kontinuum/router/progressive-cut-failover/interface)

(export router-progressive-cut-failover-pbt-test)

(def (%prefill! m seq toks)
  (let lp ((xs toks) (p 0))
    (if (null? xs) p
      (begin
        (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
        (lp (cdr xs) (fx+ p 1))))))

(def (%pack-f32-le! (buf : :u8vector) (off : :fixnum) (b0 : :fixnum) (b1 : :fixnum) (b2 : :fixnum) (b3 : :fixnum))
  (u8vector-set! buf off b0)
  (u8vector-set! buf (fx+ off 1) b1)
  (u8vector-set! buf (fx+ off 2) b2)
  (u8vector-set! buf (fx+ off 3) b3))

(def (%mk-worker wid ten dom arch mep)
  (make-weave-worker-node
    wid ten dom arch mep '() '() (vector '(0 1)) (make-u64vector 4 0) 1 4 #t))

(def router-progressive-cut-failover-pbt-test
  (test-suite "Router.progressive-cut-failover Progressive CEGAR Cut, Fused Epilogue & Bucket-3 Failover PBT"

    (test-case "Yuanxu ScopeContract, ShannonSourceChannelContract, and CEGAR MSB->LSB narrow-margin 0-flip & 0-ULP parity"
      (dock-blind-interconnect-port-capability!)
      (def cap (make-native-leanpoo-proof-kernel-capability))
      (with-formal-proof-kernel-capability cap
        (lambda ()
          (reset-router-progressive-cut-failover-metrics!)
          (def exports (.@ (.@ ProgressiveCutFailover core) exports))
          (check (element? RouterProgressiveCutFailoverScopeType exports) => #t)
          (check (eq? (.@ (validate RouterProgressiveCutFailoverScopeType exports)
                          RouterProgressiveCutFailoverProto.)
                      RouterProgressiveCutFailoverProto.) => #t)
          (check (engine-contract-admissible? RouterProgressiveCutFailoverProto. 'router-pcf) => #t)

          ;; 1. Adversarial narrow-margin tie: static BF16-MSB truncation flips winner, CEGAR escalates!
          ;; Candidate A = 1.0 + 16 * 2^-23 (`#x3F800010`), Candidate B = 1.0 + 4 * 2^-23 (`#x3F800004`).
          ;; Under static BF16 truncation both collapse to 1.0 (`#x3F800000`), losing strict dominance!
          (let ((slab-narrow (make-u8vector 64 0)))
            (%pack-f32-le! slab-narrow 0 #x10 #x00 #x80 #x3F)
            (%pack-f32-le! slab-narrow 4 #x04 #x00 #x80 #x3F)
            (let-values (((msb lsb rbound) (router-split-slab-cegar-bitplanes slab-narrow)))
              (check (> rbound 0.0) => #t)
              ;; Margin 1e-7 < 2 * 1.0 * rbound -> NOT MSB-certified, forces LSB escalation!
              (check (router-cegar-msb-certified-no-flip? 1.0e-7 1.0 rbound) => #f)
              ;; Wide margin 0.25 > 2 * 1.0 * rbound -> MSB-certified with 0 winner flips!
              (check (router-cegar-msb-certified-no-flip? 0.25 1.0 rbound) => #t)
              (check (equal? (router-reconstruct-slab-from-bitplanes 64 msb lsb) slab-narrow) => #t)))

          ;; 2. Live Hybrid SSM+GQA+MoE AND MLA-MoE progressive Split-Merkle cut + on-demand 0-ULP escalation
          (let* ((nl 2) (hdim 32) (nexp 4) (vsz 64) (tpb 4)
                 (mk-hyb (lambda () (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20261901)))
                 (ms (mk-hyb)) (md (mk-hyb))
                 (bpb (max 1024 (model-kv-block-bytes ms)))
                 (ars (emmu-arena-create 24 bpb))
                 (ard (emmu-arena-create 24 bpb))
                 (ssmb (max 256 (* nl (max 64 (model-ssm-snapshot-bytes ms))))))
            (emmu-arena-attach-ssm-pool! ars 8 ssmb)
            (emmu-arena-attach-ssm-pool! ard 8 ssmb)
            (let* ((sqs   (emmu-seq-create ars 12))
                   (_mfs  (attach-edvm-manifold! sqs (create-edvm-seq-manifold 48 nl)))
                   (p0    (%prefill! ms sqs '(3 5 7 9 11 13 15 17 19 21 23 25 27 29 31 33)))
                   (poold (emuu-canonical-pool-create))
                   (_seed (router-preseed-peer-canonical-slabs! ars sqs poold '(0 2) tokens-per-block: tpb))
                   (feds  (epistemic-federation-runtime-create #x3311 101 vsz #x77aa))
                   (epd   (make-weave-peer-handoff-endpoint
                            (%mk-worker 'peer-iso "tenant-alpha" 42 'hybrid-ssm-moe 1)
                            ard poold #f #f #f #f))
                   ;; Wide-margin progressive MSB cut: B_prog < B_split < B_full!
                   (rcpt  (router-execute-progressive-cegar-subturn-cut!
                            ms ars sqs epd weave-tenant-id: "tenant-alpha" weave-domain-u64: 42
                            source-arch-sort: 'hybrid-ssm-moe query-l2-norm: 1.0 observed-margin: 2.5
                            require-exact-0ulp?: #f tx-federation-rt: feds)))
              (check (router-progressive-cut-receipt-admitted? rcpt) => #t)
              (check (router-progressive-cut-receipt-shared-merkle-blocks rcpt) => 2)
              (check (router-progressive-cut-receipt-cegar-msb-only-blocks rcpt) => 2)
              (check (< (router-progressive-cut-receipt-progressive-wire-bytes rcpt)
                        (router-progressive-cut-receipt-split-merkle-full-wire-bytes rcpt)) => #t)
              (check (< (router-progressive-cut-receipt-split-merkle-full-wire-bytes rcpt)
                        (router-progressive-cut-receipt-monolithic-wire-bytes rcpt)) => #t)
              (check (> (router-progressive-cut-receipt-shannon-progressive-gain rcpt) 2.2) => #t)
              ;; Demand-fault deferred LSB slices -> exact 0-ULP bit-identity & multi-step decode parity!
              (let* ((dseq (router-progressive-cut-receipt-hydrated-seq rcpt))
                     (pkt  (router-progressive-cut-receipt-cut-packet rcpt))
                     (flt  (router-escalate-progressive-cut-to-exact-0ulp! ard dseq poold pkt)))
                (check flt => 2)
                (check (emuu-seqs-bit-identical? ars sqs ard dseq) => #t)
                (let-values (((ts1 _ls1 fs1) (forward-row-step! ms sqs p0 17 #f #t 0 nl #f))
                             ((td1 _ld1 fd1) (forward-row-step! md dseq p0 17 #f #t 0 nl #f)))
                  (check td1 => ts1)
                  (check fd1 => fs1)
                  (let-values (((ts2 _ls2 fs2) (forward-row-step! ms sqs (fx+ p0 1) ts1 #f #t 0 nl #f))
                               ((td2 _ld2 fd2) (forward-row-step! md dseq (fx+ p0 1) td1 #f #t 0 nl #f)))
                    (check td2 => ts2)
                    (check fd2 => fs2))))
              ;; Cross-tenant fail-closed check
              (let ((bad-ten (router-execute-progressive-cegar-subturn-cut!
                               ms ars sqs epd weave-tenant-id: "tenant-intruder" weave-domain-u64: 42)))
                (check (router-progressive-cut-receipt-admitted? bad-ten) => #f))
              ;; Cross-architecture `E_iso` block + `E_univ` 0-Wave fallback
              (let* ((mgqa (model-create-gqa-moe nl hdim 4 2 1 nexp 2 16 0 vsz tpb 20261902))
                     (arg  (emmu-arena-create 16 (max 1024 (model-kv-block-bytes mgqa))))
                     (sqg  (emmu-seq-create arg 8))
                     (mfg  (attach-edvm-manifold! sqg (create-edvm-seq-manifold 32 nl)))
                     (spg  (sgpt-plasticity-runtime-create hdim 4))
                     (fedg (epistemic-federation-runtime-create #x9988 202 vsz #x77aa sgpt-runtime: spg))
                     (epg  (make-weave-peer-handoff-endpoint
                             (%mk-worker 'peer-het "tenant-alpha" 42 'dense-gqa-moe 1)
                             arg (emuu-canonical-pool-create) fedg mgqa spg mfg))
                     (hrc  (router-execute-progressive-cegar-subturn-cut!
                             ms ars sqs epg weave-tenant-id: "tenant-alpha" weave-domain-u64: 42
                             source-arch-sort: 'hybrid-ssm-moe tx-federation-rt: feds)))
                (check (router-progressive-cut-receipt-admitted? hrc) => #t)
                (check (router-progressive-cut-receipt-cross-arch-iso-blocked? hrc) => #t)
                (check (router-progressive-cut-receipt-mode hrc) => 'heterogeneous-e-univ-cartridge-zero-wave)
                (epistemic-federation-runtime-close! fedg))
              (epistemic-federation-runtime-close! feds)))

          ;; 3. MLA (`+state-mla-latent+`) progressive cut 0-ULP parity
          (let* ((mmla (model-create-mla-moe 2 32 4 8 8 4 4 2 16 4 64 4 20261903))
                 (am1  (emmu-arena-create 16 (max 1024 (model-kv-block-bytes mmla))))
                 (am2  (emmu-arena-create 16 (max 1024 (model-kv-block-bytes mmla))))
                 (sm1  (emmu-seq-create am1 8))
                 (pm   (%prefill! mmla sm1 '(2 4 6 8 10 12 14 16)))
                 (plm  (emuu-canonical-pool-create))
                 (_sd  (router-preseed-peer-canonical-slabs! am1 sm1 plm '(0) tokens-per-block: 4))
                 (epm  (make-weave-peer-handoff-endpoint
                         (%mk-worker 'peer-mla "tenant-mla" 7 'mla-latent-moe 1)
                         am2 plm #f #f #f #f))
                 (rmla (router-execute-progressive-cegar-subturn-cut!
                         mmla am1 sm1 epm weave-tenant-id: "tenant-mla" weave-domain-u64: 7
                         source-arch-sort: 'mla-latent-moe observed-margin: 0.0001 require-exact-0ulp?: #t)))
            (check (router-progressive-cut-receipt-admitted? rmla) => #t)
            (check (router-progressive-cut-receipt-hydrated-exact-0ulp? rmla) => #t)
            (let ((sm2 (router-progressive-cut-receipt-hydrated-seq rmla)))
              (let-values (((ta _la fa) (forward-row-step! mmla sm1 pm 9 #f #t 0 2 #f))
                           ((tb _lb fb) (forward-row-step! mmla sm2 pm 9 #f #t 0 2 #f)))
                (check tb => ta)
                (check fb => fa)))))))

    (test-case "Fused VocabQuotient + DFA epilogue superwave: 0-byte DFA span coalescing & 40-trial 0-ULP argmax parity"
      (def cap (make-native-leanpoo-proof-kernel-capability))
      (with-formal-proof-kernel-capability cap
        (lambda ()
          ;; Build deterministic 4-token tokenizer + linear DFA accepting `"->ok"` (`3` forced tokens!)
          (let* ((pieces '#(#u8(45 62) #u8(111) #u8(107) #u8(10)))
                 (ops    (make-dfa-tok-ops
                           (lambda (_t) 4)
                           (lambda (_t) 3)
                           (lambda (_t id buf)
                             (if (and (fx>= id 0) (fx< id 4))
                               (let* ((p (vector-ref pieces id)) (n (u8vector-length p)))
                                 (subu8vector-move! p 0 n buf 0) n)
                               0))
                           (lambda (_t _out _mx) 0)))
                 (dfa    (byte-dfa-create 6 0)))
            (byte-dfa-set-trans! dfa 0 45 1)
            (byte-dfa-set-trans! dfa 1 62 2)
            (byte-dfa-set-trans! dfa 2 111 3)
            (byte-dfa-set-trans! dfa 3 107 4)
            (byte-dfa-set-accept! dfa 4 1)
            (let* ((V 256) (H 16) (K-hot 32) (G 16)
                   (w (make-f32vector (fx* V H) 0.0))
                   (hq (make-f32vector H 0.25))
                   (hot-ids (let lp ((i 0) (acc '())) (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
              (let vlp ((v 0))
                (when (fx< v V)
                  (let ((ax (if (fx< v K-hot) (fxmodulo v 8) (fx+ 8 (fxmodulo v 8)))))
                    (f32vector-set! w (fx+ (fx* v H) ax)
                                    (if (fx< v K-hot) 2.6 (fl+ 1.1 (fl* 0.02 (exact->inexact (fxmodulo v 11))))))
                    (vlp (fx+ v 1)))))
              (let* ((vq-idx (vocab-quotient-build-index w V H hot-ids G (fx* H 4)))
                     (drcpt  (router-schedule-fused-epilogue-superwave!
                               vq-idx w hq dfa-ops: ops dfa: dfa tokenizer: 'synthetic-dfa-tok
                               dfa-state: 0 max-dfa-span: 6)))
                (check (router-fused-epilogue-wave-receipt-mode drcpt) => 'coalesced-zero-lmhead-dfa)
                (check (router-fused-epilogue-wave-receipt-emitted-tokens drcpt) => '(0 1 2 3))
                (check (router-fused-epilogue-wave-receipt-lmhead-rows-evaluated drcpt) => 0)
                (check (> (router-fused-epilogue-wave-receipt-epilogue-shannon-gain drcpt) 20.0) => #t)
                (byte-dfa-destroy! dfa)
                ;; 40 randomized hidden queries including cold-cluster escapes: 100% 0-ULP argmax exact!
                (f32vector-set! w (fx+ (fx* 195 H) 11) 2.85) ;; rare cold winner on axis 11!
                (let ((vq-idx2 (vocab-quotient-build-index w V H hot-ids G (fx* H 4))))
                  (let qlp ((trial 0) (hot-seen 0) (cold-seen 0))
                    (if (fx>= trial 40)
                      (begin
                        (check (fx> hot-seen 0) => #t)
                        (check (fx> cold-seen 0) => #t))
                      (let ((q (make-f32vector H 0.0)))
                        (if (fx= (fxmodulo trial 5) 0)
                          (f32vector-set! q 11 3.5) ;; triggers cold winner 195 on axis 11!
                          (f32vector-set! q (fxmodulo trial 8) 3.5))
                        (let ((er (router-schedule-fused-epilogue-superwave! vq-idx2 w q verify-0ulp?: #t)))
                          (check (router-fused-epilogue-wave-receipt-zero-ulp-argmax-exact? er) => #t)
                          (let ((md (router-fused-epilogue-wave-receipt-mode er)))
                            (when (eq? md 'maxwell-demon-hot-hit)
                              (check (> (router-fused-epilogue-wave-receipt-epilogue-shannon-gain er) 3.0) => #t))
                            (qlp (fx+ trial 1)
                                 (if (eq? md 'maxwell-demon-hot-hit) (fx+ hot-seen 1) hot-seen)
                                 (if (eq? md 'cold-cluster-escape) (fx+ cold-seen 1) cold-seen))))))))))))))

    (test-case "Bucket-3 Ping-Pong SIGKILL zero-reprefill failover, causal tombstone monotonicity & 4 adversarial rejections"
      (dock-blind-interconnect-port-capability!)
      (def cap (make-native-leanpoo-proof-kernel-capability))
      (with-formal-proof-kernel-capability cap
        (lambda ()
          (let* ((nl 2) (hdim 32) (nexp 4) (vsz 64) (tpb 4)
                 (mk-m (lambda () (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20261904)))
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
                   (fedx (epistemic-federation-runtime-create #xDDDDFFFF #x7788 64 #x9911))
                   (eps  (make-weave-peer-handoff-endpoint
                           (%mk-worker 'standby-iso "tenant-failover" 99 'hybrid-ssm-moe 1)
                           ars (emuu-canonical-pool-create) fed2 #f #f #f))
                   ;; Two Ping-Pong snapshots verify inactive-slot alternation (slot 1 -> slot 0, gen 1 -> 2)
                   (tk1  (router-snapshot-pingpong-quaternary-cut!
                           fed1 arp sqp peer-id: 'crashed-primary dred-epoch: 2 retracted-clause-ids: '(3)))
                   (tk2  (router-snapshot-pingpong-quaternary-cut!
                           fed1 arp sqp peer-id: 'crashed-primary dred-epoch: 3 retracted-clause-ids: '(3 5))))
              (check (router-pingpong-cut-ticket-committed? tk1) => #t)
              (check (router-pingpong-cut-ticket-committed? tk2) => #t)
              (check (not (fx= (router-pingpong-cut-ticket-active-pingpong-slot tk1)
                               (router-pingpong-cut-ticket-active-pingpong-slot tk2))) => #t)
              (check (> (router-pingpong-cut-ticket-pingpong-generation tk2)
                        (router-pingpong-cut-ticket-pingpong-generation tk1)) => #t)

              ;; Adversarial 1: tail-tokens == 16 (>= 16 bound) rejected fail-closed
              (let ((r-stale (router-execute-pingpong-sigkill-failover!
                               fed1 fed2 tk2 eps weave-tenant-id: "tenant-failover"
                               weave-domain-u64: 99 tail-tokens: 16)))
                (check (router-pingpong-failover-receipt-admitted? r-stale) => #f))

              ;; Adversarial 2: cross-architecture standby peer rejected fail-closed
              (let ((r-xarch (router-execute-pingpong-sigkill-failover!
                               fed1 fedx tk2 eps weave-tenant-id: "tenant-failover"
                               weave-domain-u64: 99 tail-tokens: 5)))
                (check (router-pingpong-failover-receipt-admitted? r-xarch) => #f))

              ;; Adversarial 3: cross-tenant standby request rejected fail-closed
              (let ((r-xten (router-execute-pingpong-sigkill-failover!
                              fed1 fed2 tk2 eps weave-tenant-id: "tenant-other"
                              weave-domain-u64: 99 tail-tokens: 5)))
                (check (router-pingpong-failover-receipt-admitted? r-xten) => #f))

              ;; Valid SIGKILL hot-takeover with write-ahead tombstone monotonic join (epoch 7 > cut epoch 3)
              (let* ((rok (router-execute-pingpong-sigkill-failover!
                            fed1 fed2 tk2 eps weave-tenant-id: "tenant-failover"
                            weave-domain-u64: 99 tail-tokens: 5
                            tombstone-dred-epoch: 7 tombstone-retracted-clauses: '(5 9)
                            n-layers: nl src-arena-for-verify: arp src-seq-for-verify: sqp))
                     (rsq (router-pingpong-failover-receipt-recovered-seq rok))
                     (rmf (seq-edvm-manifold rsq)))
                (check (router-pingpong-failover-receipt-admitted? rok) => #t)
                (check (router-pingpong-failover-receipt-re-prefill-tokens rok) => 0)
                (check (router-pingpong-failover-receipt-hydrated-bit-identical? rok) => #t)
                (check (router-pingpong-failover-receipt-effective-dred-epoch rok) => 7)
                (check (edvm-manifold-clause-retracted? rmf 3) => #t)
                (check (edvm-manifold-clause-retracted? rmf 5) => #t)
                (check (edvm-manifold-clause-retracted? rmf 9) => #t)
                ;; Exact 2-step post-failover neural decode 0-ULP parity!
                (let-values (((tp1 _lp1 fp1) (forward-row-step! mp sqp p0 19 #f #t 0 nl #f))
                             ((tr1 _lr1 fr1) (forward-row-step! ms rsq p0 19 #f #t 0 nl #f)))
                  (check tr1 => tp1)
                  (check fr1 => fp1)
                  (let-values (((tp2 _lp2 fp2) (forward-row-step! mp sqp (fx+ p0 1) tp1 #f #t 0 nl #f))
                               ((tr2 _lr2 fr2) (forward-row-step! ms rsq (fx+ p0 1) tr1 #f #t 0 nl #f)))
                    (check tr2 => tp2)
                    (check fr2 => fp2))))

              ;; Adversarial 4: Tampered Bucket-3 payload in standby ring rejected by 64B MAC!
              (let ((fed-tamper (epistemic-federation-runtime-create #xAA11BB22 #x3040 64 #x9911))
                    (corrupt    (make-u8vector 4 #xFF)))
                (let ((r-bad (begin
                               ;; Copy frame then corrupt payload byte at offset + 80
                               (router-execute-pingpong-sigkill-failover!
                                 fed1 fed-tamper tk1 eps weave-tenant-id: "tenant-failover"
                                 weave-domain-u64: 99 tail-tokens: 16)
                               (interconnect-ep-write-slice!
                                 (epistemic-federation-runtime-primary-ep fed-tamper)
                                 (fx+ (router-pingpong-cut-ticket-arena-offset tk1) 80) corrupt 0 4)
                               ;; Call direct takeover on corrupted ring frame -> MAC failure!
                               (let-values (((ok? _ns _ng _vd _rw)
                                             (epistemic-federation-sigkill-hot-takeover!
                                               fed-tamper 'crashed-primary
                                               (router-pingpong-cut-ticket-active-pingpong-slot tk1)
                                               (router-pingpong-cut-ticket-pingpong-generation tk1)
                                               (router-pingpong-cut-ticket-frame-wire-bytes tk1) 4 200)))
                                 ok?))))
                  (check r-bad => #f))
                (epistemic-federation-runtime-close! fed-tamper))

              ;; Selective 1/5 LeanPoo.FFI policy recertification
              (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
                (let-values (((ok? pend cert)
                              (router-recertify-progressive-failover-policy! obl5 22000 12)))
                  (check ok? => #t)
                  (check pend => #b00001)
                  (check cert => #b11111))
                (let-values (((bad? _p2 _c2)
                              (router-recertify-progressive-failover-policy! obl5 22000 20)))
                  (check bad? => #f)))

              (epistemic-federation-runtime-close! fed1)
              (epistemic-federation-runtime-close! fed2)
              (epistemic-federation-runtime-close! fedx))))))))
