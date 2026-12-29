;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-cxl-ub-chained-failover-ingress
;;; Plane:     Server.HttpPlane (Pure-Scheme Consumer of `Router.disaggregated-failover`
;;;            and down-dispatched `Kernel.bitplane-dma` `+cxl-ub-chained-dma` via
;;;            explicit `prefix-in`; `< 400 LOC`, `0` C/FFI, `0` raw OS mutexes).
;;;
;;; Live OpenAI/HTTP Wire Closure for:
;;;   1. `weave_cxl_ub_chained_dma_pack`: Multi-switch optical CXL/UnifiedBus
;;;      hash-chained `256B` `Super32` scatter-gather DMA packing & verification
;;;      (`Zone-0` local pin immunity, `BER` local `S0/S1` fallback, chain tamper &
;;;      stale remote pool epoch fail-closed rejection);
;;;   2. `weave_bucket3_disaggregated_failover`: `Bucket-3` inactive Ping-Pong staging
;;;      (`0` torn active reads) + `SIGKILL` zero-re-prefill takeover (`re_prefill == 0`,
;;;      `tail < 16`) coupled with optical CXL/UB chain verification and write-ahead
;;;      causal tombstone monotonicity (`tombstone_resurrection_leaks == 0`).

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma kbdma.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/chained-dma cxl.)
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/disaggregated-failover/types
        :tao3k/kontinuum/router/disaggregated-failover/objects
        "./weave-mode-dispatch-registry.ss"
        "./weave-epistemic-fabric-epilogue-ingress.ss")

(export
  http-weave-cxl-ub-chained-failover-metrics
  reset-http-weave-cxl-ub-chained-failover-metrics!
  weave-cxl-ub-chained-failover-payload
  weave-cxl-ub-chained-failover-zero-gpu-ready?
  execute-http-weave-cxl-ub-chained-or-failover-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwcf-tel-slots+
  '((cxl-chained-dma-requests . 0) (cxl-chained-dma-verified . 1)
    (cxl-ber-fallbacks . 2) (cxl-tamper-or-pool-rejects . 3)
    (bucket3-failover-requests . 4) (bucket3-takeovers-admitted . 5)
    (bucket3-failover-rejects . 6) (premise-short-circuits . 7)))

(def %hwcf-still-sink
  (make-still-telemetry-sink
    8 '(hwcf-cxl-reqs hwcf-cxl-ok hwcf-ber-fb hwcf-cxl-rej
        hwcf-b3-reqs hwcf-b3-ok hwcf-b3-rej hwcf-prem-sc)))

(def (%hwcf-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %hwcf-still-sink slot delta))
  (void))

(def (%hwcf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwcf-still-sink slot))) s))

(def (reset-http-weave-cxl-ub-chained-failover-metrics!) => :void
  (telemetry-sink-reset! %hwcf-still-sink) (void))

(def (http-weave-cxl-ub-chained-failover-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%hwcf-tel-ref (cdr kv)))) +hwcf-tel-slots+))

(def (%hg tbl (k : :string) (default #f)) (if (hash-table? tbl) (hash-ref tbl k default) default))
(def (%put*! ht kvs) (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) kvs))
(def (%str v (fb : :string)) => :string (if (string? v) v fb))
(def (%fx v (fb : :fixnum)) => :fixnum (if (fixnum? v) v fb))
(def (%int v (fb : :integer)) => :integer (if (and (integer? v) (exact? v)) v fb))
(def (%sym v (fb : :symbol)) => :symbol
  (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else fb)))

(def (%with-proof-cap thunk)
  (if (active-formal-proof-kernel-capability)
    (thunk)
    (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability) thunk)))

(def (%parse-wire-pages raw) => :list
  (if (not (and (list? raw) (pair? raw)))
    (list (kbdma.make-page-request 1 #f #f 512 512 #t 0))
    (map (lambda (it)
           (if (kbdma.super32-page-dma-request? it)
             it
             (kbdma.make-page-request
               (%fx (%hg it "page_id") 0)
               (eq? (%hg it "zone0") #t)
               (eq? (%hg it "retracted") #t)
               (%fx (%hg it "msb_bytes") 512)
               (%fx (%hg it "lsb_bytes") 512)
               (not (eq? (%hg it "margin_certified" #t) #f))
               (%fx (%hg it "slab_offset") 0))))
         raw)))

(def (%parse-wire-hops raw (ber-hop2 : :fixnum := 15) (remote-z0? : :boolean := #f)) => :list
  (if (not (and (list? raw) (pair? raw)))
    (list
      (cxl.make-optical-hop-spec 0 0 100 3 15 4
        (list (kbdma.make-page-request 0 #t #f 512 512 #t 0)
              (kbdma.make-page-request 1 #f #f 512 512 #t 1024)))
      (cxl.make-optical-hop-spec 1 1 201 7 14 5
        (list (kbdma.make-page-request 10 #f #t 512 512 #t 2048)
              (kbdma.make-page-request 11 #f #f 512 512 #t 3072)
              (kbdma.make-page-request 12 #f #f 512 512 #f 4096)))
      (cxl.make-optical-hop-spec 2 2 305 11 ber-hop2 6
        (list (kbdma.make-page-request 20 #f remote-z0? 512 512 #t 5120)
              (kbdma.make-page-request 21 #f #t 512 512 #t 6144)
              (kbdma.make-page-request 22 #f #f 512 512 #t 7168))))
    (map (lambda (it)
           (if (cxl.optical-cxl-hop-spec? it)
             it
             (cxl.make-optical-hop-spec
               (%fx (%hg it "hop_index") 0)
               (%fx (%hg it "switch_fabric_id") 0)
               (%fx (%hg it "remote_pool_id") 100)
               (%fx (%hg it "remote_pool_epoch") 1)
               (%fx (%hg it "link_ber_exp_neg") 15)
               (%fx (%hg it "hop_pj_per_bit") 5)
               (%parse-wire-pages (%hg it "pages")))))
         raw)))

(def (%parse-pool-epoch-alist raw) => :list
  (cond
    ((not (list? raw)) '())
    ((and (pair? raw) (pair? (car raw)) (fixnum? (caar raw))) raw)
    (else
     (map (lambda (it)
            (cons (%fx (%hg it "pool_id") 0) (%fx (%hg it "min_epoch") 0)))
          raw))))

(def (weave-cxl-ub-chained-failover-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hg req-obj "weave_cxl_ub_chained_dma_pack"))
     (values 'weave-cxl-ub-chained-dma-pack (%hg req-obj "weave_cxl_ub_chained_dma_pack")))
    ((hash-table? (%hg req-obj "weave_bucket3_disaggregated_failover"))
     (values 'weave-bucket3-disaggregated-failover (%hg req-obj "weave_bucket3_disaggregated_failover")))
    (else (weave-epistemic-fabric-epilogue-payload req-obj))))

(def (weave-cxl-ub-chained-failover-zero-gpu-ready? (mode : :t) pl) => :boolean
  (if (or (and (memq mode '(weave-cxl-ub-chained-dma-pack weave-bucket3-disaggregated-failover))
               (eq? (%hg pl "premise_refuted") #t))
          (weave-epistemic-fabric-epilogue-zero-gpu-ready? mode pl))
    #t #f))

(def (execute-http-weave-cxl-ub-chained-or-failover-ingress!
       (mode : :symbol) pl meta
       session-id:       (_sid : :string := "default-cluster")
       session-state:    (_cst #f)
       cluster-registry: (_reg #f)
       src-arena:        (src-arena-arg #f)
       base-seq:         (base-seq-arg #f)
       peer-endpoints:   (peer-eps : :list := '()))
  (%with-proof-cap
    (lambda ()
      (case mode
        ((weave-cxl-ub-chained-dma-pack)
         (%hwcf-tel! 0 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwcf-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_cxl_ub_chained_dma_pack")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring  (if (command-ring? (%hg pl "command_ring"))
                           (:- (%hg pl "command_ring") command-ring)
                           (create-command-ring 64)))
                  (bk    (%sym (%hg pl "backend") 'ascend))
                  (wdom  (%fx (%hg pl "wave_domain") 1))
                  (exp-d (%fx (%hg pl "expected_domain") wdom))
                  (dep   (%fx (%hg pl "dred_epoch") 1))
                  (min-d (%fx (%hg pl "min_dred_epoch") dep))
                  (pep   (%fx (%hg pl "plasticity_epoch") 1))
                  (mrows (%fx (%hg pl "active_m_rows") 8))
                  (tpgs  (%fx (%hg pl "total_context_pages_per_hop") 12))
                  (ber2  (%fx (%hg pl "hop2_ber_exp_neg") 15))
                  (rz0?  (eq? (%hg pl "inject_remote_zone0") #t))
                  (hops  (%parse-wire-hops (%hg pl "hops") ber2 rz0?))
                  (pk    (cxl.pack-chained-cxl-ub-descriptors!
                           ring bk wdom dep pep mrows hops
                           total-context-pages-per-hop: tpgs))
                  (thop  (%hg pl "tamper_hop_index"))
                  (twrd  (%fx (%hg pl "tamper_word_index") 29))
                  (_tmp  (when (and (cxl.cxl-ub-chained-dma-pack-admitted? pk)
                                    (fixnum? thop) (fx>= thop 0)
                                    (fx< thop (cxl.cxl-ub-chained-dma-pack-hop-count pk)))
                           (let* ((ent (list-ref (cxl.cxl-ub-chained-dma-pack-hop-entries pk) thop))
                                  (d   (cxl.cxl-ub-chained-hop-entry-chained-descriptor-u64 ent)))
                             (u64vector-set! d twrd (bitwise-xor (u64vector-ref d twrd) 1)))))
                  (_fnc  (when (eq? (%hg pl "fence_ring_after_pack") #t)
                           (ring-epoch-fence! ring)))
                  (pal   (%parse-pool-epoch-alist (%hg pl "pool_epoch_alist")))
                  (fb?   (cxl.cxl-ub-chained-dma-pack-fallback-local-s0-s1? pk))
                  (vok?  (and (cxl.cxl-ub-chained-dma-pack-admitted? pk)
                              (cxl.verify-chained-cxl-ub-pack pk ring exp-d min-d pal)))
                  (sgb   (cxl.cxl-ub-chained-dma-pack-chained-sg-bytes pk))
                  (dnsb  (cxl.cxl-ub-chained-dma-pack-dense-remote-bytes pk)))
             (cond (vok? (%hwcf-tel! 1 1))
                   (fb?  (%hwcf-tel! 2 1))
                   (else (%hwcf-tel! 3 1)))
             (%put*! meta
               `(("ingress_mode" . "weave_cxl_ub_chained_dma_pack")
                 ("admitted" . ,vok?)
                 ("chain_verified" . ,vok?)
                 ("fallback_local_s0_s1" . ,fb?)
                 ("verdict_tag" . ,(symbol->string (cxl.cxl-ub-chained-dma-pack-verdict-tag pk)))
                 ("hop_count" . ,(cxl.cxl-ub-chained-dma-pack-hop-count pk))
                 ("zone0_local_pin_preserved" . ,(cxl.cxl-ub-chained-dma-pack-zone0-local-pin-preserved? pk))
                 ("dred_zombies_excluded" . ,(cxl.cxl-ub-chained-dma-pack-dred-zombies-excluded pk))
                 ("chained_sg_bytes" . ,sgb)
                 ("dense_remote_bytes" . ,dnsb)
                 ("optical_chained_energy_pj" . ,(cxl.cxl-ub-chained-dma-pack-optical-chained-energy-pj pk))
                 ("dense_remote_energy_pj" . ,(cxl.cxl-ub-chained-dma-pack-dense-remote-energy-pj pk))
                 ("chained_shannon_gain" . ,(cxl.cxl-ub-chained-dma-pack-chained-shannon-gain pk))
                 ("energy_dominance_ratio" . ,(cxl.cxl-ub-chained-dma-pack-energy-dominance-ratio pk))))
             (values (symbol->string (cxl.cxl-ub-chained-dma-pack-verdict-tag pk))
                     (cond (vok? "stop")
                           (fb?  "cxl_ub_ber_fallback_local_s0_s1")
                           (else "cxl_ub_chained_dma_rejected"))
                     (cxl.cxl-ub-chained-dma-pack-hop-count pk)
                     (fx* 256 (fxmax 1 (cxl.cxl-ub-chained-dma-pack-hop-count pk)))
                     (if vok? (fxmax 0 (fx- dnsb sgb)) 0) meta))))

        ((weave-bucket3-disaggregated-failover)
         (%hwcf-tel! 4 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwcf-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_bucket3_disaggregated_failover")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((tx-fed  (%hg pl "tx_federation"))
                  (rx-fed  (%hg pl "rx_federation" tx-fed))
                  (s-arena (or (%hg pl "src_arena") src-arena-arg))
                  (s-seq   (or (%hg pl "src_seq") base-seq-arg))
                  (st-ep   (or (%hg pl "standby_endpoint")
                               (and (pair? peer-eps) (car peer-eps))))
                  (ring    (if (command-ring? (%hg pl "command_ring"))
                             (:- (%hg pl "command_ring") command-ring)
                             (create-command-ring 64))))
             (if (or (not (epistemic-federation-runtime? tx-fed))
                     (not (epistemic-federation-runtime? rx-fed))
                     (not (emmu-slab-arena? s-arena))
                     (not (emmu-seq? s-seq))
                     (not (weave-peer-handoff-endpoint? st-ep)))
               (begin
                 (%hwcf-tel! 6 1)
                 (%put*! meta '(("ingress_mode" . "weave_bucket3_disaggregated_failover") ("admitted" . #f)))
                 (values "[]" "bucket3_disaggregated_failover_unmounted" 0 0 0 meta))
               (let* ((bk      (%sym (%hg pl "backend") 'ascend))
                      (wdom    (%fx (%hg pl "wave_domain") 1))
                      (dep     (%fx (%hg pl "dred_epoch") 1))
                      (pep     (%fx (%hg pl "plasticity_epoch") 1))
                      (aslot   (%fx (%hg pl "active_pingpong_slot") 0))
                      (rcids   (if (list? (%hg pl "retracted_clause_ids")) (%hg pl "retracted_clause_ids") '()))
                      (tcids   (if (list? (%hg pl "tombstone_retracted_clauses")) (%hg pl "tombstone_retracted_clauses") '()))
                      (tep     (%fx (%hg pl "tombstone_dred_epoch") dep))
                      (ttoks   (%fx (%hg pl "tail_tokens") 4))
                      (ten     (%str (%hg pl "weave_tenant_id") "tenant-default"))
                      (dom64   (%int (%hg pl "weave_domain_u64") 1))
                      (ber2    (%fx (%hg pl "hop2_ber_exp_neg") 15))
                      (hops    (and (%hg pl "hops") (%parse-wire-hops (%hg pl "hops") ber2 #f)))
                      (tk      (router-stage-bucket3-pingpong-disaggregated-cut!
                                 tx-fed s-arena s-seq ring
                                 backend: bk active-pingpong-slot: aslot
                                 wave-domain: wdom dred-epoch: dep plasticity-epoch: pep
                                 retracted-clause-ids: rcids
                                 hop-specs: (or hops (and (fx< ber2 12) (%parse-wire-hops #f ber2 #f)))))
                      (_tmp    (let ((thop (%hg pl "tamper_hop_index"))
                                     (cpk  (router-disaggregated-bucket3-ticket-optical-chain-pack tk)))
                                 (when (and (fixnum? thop) (cxl.cxl-ub-chained-dma-pack? cpk)
                                            (cxl.cxl-ub-chained-dma-pack-admitted? cpk)
                                            (fx>= thop 0) (fx< thop (cxl.cxl-ub-chained-dma-pack-hop-count cpk)))
                                   (let* ((ent (list-ref (cxl.cxl-ub-chained-dma-pack-hop-entries cpk) thop))
                                          (d   (cxl.cxl-ub-chained-hop-entry-chained-descriptor-u64 ent)))
                                     (u64vector-set! d 29 (bitwise-xor (u64vector-ref d 29) 1))))))
                      (pal     (%parse-pool-epoch-alist (%hg pl "pool_epoch_alist")))
                      (rc      (router-execute-bucket3-disaggregated-sigkill-failover!
                                 tx-fed rx-fed tk st-ep ring
                                 weave-tenant-id: ten weave-domain-u64: dom64
                                 tail-tokens: ttoks
                                 tombstone-dred-epoch: tep tombstone-retracted-clauses: tcids
                                 pool-epoch-alist: pal
                                 src-arena-for-verify: s-arena src-seq-for-verify: s-seq))
                      (adm?    (router-disaggregated-failover-receipt-admitted? rc))
                      (sgb     (router-disaggregated-failover-receipt-chained-sg-bytes rc))
                      (dnsb    (router-disaggregated-failover-receipt-dense-remote-bytes rc)))
                 (if adm? (%hwcf-tel! 5 1) (%hwcf-tel! 6 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_bucket3_disaggregated_failover")
                     ("admitted" . ,adm?)
                     ("verdict_tag" . ,(symbol->string (router-disaggregated-failover-receipt-verdict-tag rc)))
                     ("active_slot_torn_reads" . ,(router-disaggregated-bucket3-ticket-active-slot-torn-reads tk))
                     ("inactive_staged_slot" . ,(router-disaggregated-bucket3-ticket-inactive-staged-slot tk))
                     ("optical_chain_verified" . ,(router-disaggregated-failover-receipt-optical-chain-verified? rc))
                     ("fallback_local_s0_s1" . ,(router-disaggregated-failover-receipt-fallback-local-s0-s1? rc))
                     ("re_prefill_tokens" . ,(router-disaggregated-failover-receipt-re-prefill-tokens rc))
                     ("replayed_tail_tokens" . ,(router-disaggregated-failover-receipt-replayed-tail-tokens rc))
                     ("effective_dred_epoch" . ,(router-disaggregated-failover-receipt-effective-dred-epoch rc))
                     ("tombstone_resurrection_leaks" . ,(router-disaggregated-failover-receipt-tombstone-resurrection-leaks rc))
                     ("dual_view_isolated" . ,(router-disaggregated-failover-receipt-dual-view-isolated? rc))
                     ("oopp_zero_bleed_ready" . ,(router-disaggregated-failover-receipt-oopp-zero-bleed-ready? rc))
                     ("hydrated_bit_identical" . ,(router-disaggregated-failover-receipt-hydrated-bit-identical? rc))
                     ("chained_sg_bytes" . ,sgb) ("dense_remote_bytes" . ,dnsb)
                     ("chained_shannon_gain" . ,(router-disaggregated-failover-receipt-chained-shannon-gain rc))))
                 (values (symbol->string (router-disaggregated-failover-receipt-verdict-tag rc))
                         (if adm? "stop" "bucket3_disaggregated_failover_rejected")
                         (router-disaggregated-failover-receipt-replayed-tail-tokens rc)
                         (fxmax 256 sgb) (if adm? (fxmax 0 (fx- dnsb sgb)) 0) meta))))))

        (else
         (execute-http-weave-epistemic-fabric-epilogue-ingress! mode pl meta))))))

(register-http-weave-ingress-mode!
  "weave_cxl_ub_chained_dma_pack" 'weave-cxl-ub-chained-dma-pack
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-cxl-ub-chained-or-failover-ingress!)
