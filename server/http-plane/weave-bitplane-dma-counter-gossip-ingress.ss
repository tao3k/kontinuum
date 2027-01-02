;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-bitplane-dma-counter-gossip-ingress
;;; Plane:     Server.HttpPlane (Pure-Scheme Consumer of `Router.federated-counter-gossip`
;;;            and down-dispatched `Kernel.bitplane-dma (+super32-scatter-gather)` via
;;;            explicit `prefix-in`; `< 400 LOC`, `0` C/FFI, `0` raw OS mutexes).
;;;
;;; Live OpenAI/HTTP Wire Closure for:
;;;   1. `weave-kernel-bitplane-dma-pack`: Synthesizes & verifies `256B` (`32 x u64`)
;;;      FNV-60-sealed `Super32` progressive `MSB/LSB` scatter-gather DMA descriptors
;;;      across `Metal` / `CUDA` / `Ascend` (`Zone-0` pin preservation, `DRed` zombie
;;;      exclusion, post-Shannon narrow/wide routing, tamper/epoch fence rejection);
;;;   2. `weave-federated-counter-pareto-gossip`: Ingests `Bucket-1` `64B` MAC-authenticated
;;;      federated hardware-counter telemetry across `WEAVE` peers (blocking forged MACs,
;;;      replayed seqs, cross-tenant domains, and slashing Byzantine clock-spoofed
;;;      sub-Shannon outliers) and drives worst-case tail 4D Pareto quiescent `S-Tile-Lang`
;;;      Super-Wave promotion coupled with `256B` sealed `Super32` DMA packing.

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma kbdma.)
        :tao3k/kontinuum/router/quiescent-superwave/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/federated-counter-gossip/types
        :tao3k/kontinuum/router/federated-counter-gossip/objects
        "./weave-mode-dispatch-registry.ss"
        "./weave-cxl-ub-chained-failover-ingress.ss")

(export
  http-weave-bitplane-dma-counter-gossip-metrics
  reset-http-weave-bitplane-dma-counter-gossip-metrics!
  weave-bitplane-dma-counter-gossip-payload
  weave-bitplane-dma-counter-gossip-zero-gpu-ready?
  execute-http-weave-bitplane-dma-or-counter-gossip-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwbd-tel-slots+
  '((bitplane-dma-pack-requests . 0) (bitplane-dma-packs-verified . 1)
    (bitplane-dma-tamper-or-epoch-rejects . 2) (federated-gossip-requests . 3)
    (federated-honest-packets-admitted . 4) (federated-byzantine-slashes . 5)
    (federated-pareto-promotions . 6) (federated-circuit-breaker-or-blocks . 7)))

(def %hwbd-still-sink
  (make-still-telemetry-sink
    8 '(hwbd-dma-reqs hwbd-dma-ok hwbd-dma-rej hwbd-gossip-reqs
        hwbd-honest-adm hwbd-byz-slash hwbd-promotions hwbd-cb-blocks)))

(def (%hwbd-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %hwbd-still-sink slot delta))
  (void))

(def (%hwbd-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwbd-still-sink slot))) s))

(def (reset-http-weave-bitplane-dma-counter-gossip-metrics!) => :void
  (telemetry-sink-reset! %hwbd-still-sink) (void))

(def (http-weave-bitplane-dma-counter-gossip-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%hwbd-tel-ref (cdr kv)))) +hwbd-tel-slots+))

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

(def (%parse-wire-dma-pages raw) => :list
  (if (not (and (list? raw) (pair? raw)))
    (list (kbdma.make-page-request 0 #t #f 512 512 #t 0)
          (kbdma.make-page-request 3 #f #t 512 512 #t 1024)
          (kbdma.make-page-request 7 #f #f 512 512 #t 2048)
          (kbdma.make-page-request 11 #f #f 512 512 #f 3072))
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

(def (%ingest-wire-gossip-packets! (hub : router-federated-counter-hub) raw-pkts)
  (if (not (list? raw-pkts))
    (values 0 0 0)
    (let lp ((xs raw-pkts) (adm 0) (slashed 0) (dropped 0))
      (if (null? xs)
        (values adm slashed dropped)
        (let* ((it     (car xs))
               (pid    (%sym (%hg it "peer_id") 'peer-alpha))
               (ten    (%str (%hg it "weave_tenant_id") (router-federated-counter-hub-weave-tenant-id hub)))
               (dom    (%int (%hg it "weave_domain_u64") (router-federated-counter-hub-weave-domain-u64 hub)))
               (quar?  (eq? (%hg it "quarantined") #t))
               (sgen   (%int (%hg it "seq_generation") 1))
               (w-us   (%fx (%hg it "wait_us") 900))
               (d-b    (%fx (%hg it "dram_bytes") 4194304))
               (e-uj   (%fx (%hg it "energy_uj") 16000))
               (r-mn   (%fx (%hg it "risk_mnats") 64))
               (pok?   (not (eq? (%hg it "parity_ok" #t) #f)))
               (nans   (%fx (%hg it "nan_inf_count") 0))
               (forged (eq? (%hg it "tamper_mac") #t))
               (asc?   (not (eq? (%hg it "ascent_ok" #t) #f)))
               (frame  (if (u8vector? (%hg it "raw_frame"))
                         (:- (%hg it "raw_frame") :u8vector)
                         (encode-federated-counter-bucket1-frame
                           hub sgen w-us d-b e-uj r-mn
                           parity-ok?: pok? nan-inf-count: nans tamper-mac?: forged)))
               (rc     (router-ingest-federated-counter-gossip!
                         hub pid frame
                         peer-tenant-id: ten peer-domain-u64: dom
                         peer-quarantined?: quar? ascent-ok?: asc?))
               (vtag   (router-federated-gossip-ingest-receipt-verdict-tag rc)))
          (cond
            ((router-federated-gossip-ingest-receipt-admitted? rc)
             (%hwbd-tel! 4 1)
             (lp (cdr xs) (fx+ adm 1) slashed dropped))
            ((eq? vtag 'slash-byzantine)
             (%hwbd-tel! 5 1)
             (lp (cdr xs) adm (fx+ slashed 1) dropped))
            (else
             (%hwbd-tel! 7 1)
             (lp (cdr xs) adm slashed (fx+ dropped 1)))))))))

(def (weave-bitplane-dma-counter-gossip-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hg req-obj "weave_kernel_bitplane_dma_pack"))
     (values 'weave-kernel-bitplane-dma-pack (%hg req-obj "weave_kernel_bitplane_dma_pack")))
    ((hash-table? (%hg req-obj "weave_federated_counter_pareto_gossip"))
     (values 'weave-federated-counter-pareto-gossip (%hg req-obj "weave_federated_counter_pareto_gossip")))
    (else (weave-cxl-ub-chained-failover-payload req-obj))))

(def (weave-bitplane-dma-counter-gossip-zero-gpu-ready? (mode : :t) pl) => :boolean
  (if (cond
        ((eq? mode 'weave-kernel-bitplane-dma-pack)
         (eq? (%hg pl "premise_refuted") #t))
        ((eq? mode 'weave-federated-counter-pareto-gossip)
         (or (eq? (%hg pl "premise_refuted") #t)
             (not (equal? (%hg pl "action") "begin_turn"))))
        (else (weave-cxl-ub-chained-failover-zero-gpu-ready? mode pl)))
    #t #f))

(def (execute-http-weave-bitplane-dma-or-counter-gossip-ingress!
       (mode : :symbol) pl meta
       session-id:       (_sid : :string := "default-cluster")
       session-state:    (_cst #f)
       cluster-registry: (_reg #f)
       src-arena:        (_src-arena #f)
       base-seq:         (_base-seq #f)
       peer-endpoints:   (_peer-eps : :list := '()))
  (%with-proof-cap
    (lambda ()
      (case mode
        ((weave-kernel-bitplane-dma-pack)
         (%hwbd-tel! 0 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%put*! meta '(("ingress_mode" . "weave_kernel_bitplane_dma_pack")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring  (if (command-ring? (%hg pl "command_ring"))
                           (:- (%hg pl "command_ring") command-ring)
                           (create-command-ring 64)))
                  (bk    (%sym (%hg pl "backend") 'metal))
                  (wdom  (%fx (%hg pl "wave_domain") 1))
                  (exp-d (%fx (%hg pl "expected_domain") wdom))
                  (dep   (%fx (%hg pl "dred_epoch") 1))
                  (min-d (%fx (%hg pl "min_dred_epoch") dep))
                  (pep   (%fx (%hg pl "plasticity_epoch") 1))
                  (mrows (%fx (%hg pl "active_m_rows") 4))
                  (tpgs  (%fx (%hg pl "total_context_pages") 16))
                  (ex0?  (eq? (%hg pl "require_exact_0ulp") #t))
                  (pages (%parse-wire-dma-pages (%hg pl "pages")))
                  (pk    (kbdma.pack-scatter-gather-descriptor!
                           ring bk wdom dep pep mrows pages
                           total-context-pages: tpgs require-exact-0ulp?: ex0?))
                  (tw    (%hg pl "tamper_word_index"))
                  (_tmp  (when (and (fixnum? tw) (fx>= tw 0) (fx< tw 32))
                           (let ((d (kbdma.super32-sealed-dma-pack-descriptor-u64 pk)))
                             (u64vector-set! d tw (bitwise-xor (u64vector-ref d tw) 1)))))
                  (_fnc  (when (eq? (%hg pl "fence_ring_after_pack") #t)
                           (ring-epoch-fence! ring)))
                  (vok?  (and (kbdma.super32-sealed-dma-pack-admitted? pk)
                              (kbdma.verify-sealed-dma-pack pk ring exp-d min-d)))
                  (sgb   (kbdma.super32-sealed-dma-pack-scatter-gather-dma-bytes pk))
                  (dnsb  (kbdma.super32-sealed-dma-pack-dense-full-dma-bytes pk)))
             (if vok? (%hwbd-tel! 1 1) (%hwbd-tel! 2 1))
             (%put*! meta
               `(("ingress_mode" . "weave_kernel_bitplane_dma_pack")
                 ("admitted" . ,vok?)
                 ("seal_verified" . ,vok?)
                 ("descriptor_bytes" . ,(kbdma.super32-sealed-dma-pack-descriptor-bytes pk))
                 ("compute_wave_path" . ,(symbol->string (kbdma.super32-sealed-dma-pack-compute-wave-path pk)))
                 ("zone0_pinned_preserved" . ,(kbdma.super32-sealed-dma-pack-zone0-pinned-preserved? pk))
                 ("dred_zombies_excluded" . ,(kbdma.super32-sealed-dma-pack-dred-zombies-excluded pk))
                 ("msb_only_segments" . ,(kbdma.super32-sealed-dma-pack-msb-only-segments pk))
                 ("lsb_escalated_segments" . ,(kbdma.super32-sealed-dma-pack-lsb-escalated-segments pk))
                 ("scatter_gather_dma_bytes" . ,sgb)
                 ("dense_full_dma_bytes" . ,dnsb)
                 ("dma_shannon_gain" . ,(kbdma.super32-sealed-dma-pack-dma-shannon-gain pk))
                 ("pingpong_zero_hbm" . ,(kbdma.super32-sealed-dma-pack-pingpong-zero-hbm? pk))
                 ("breaks_roofline_ceiling" . ,(kbdma.super32-sealed-dma-pack-breaks-roofline-ceiling? pk))))
             (values (if vok? (symbol->string (kbdma.super32-sealed-dma-pack-compute-wave-path pk)) "[]")
                     (if vok? "stop" "bitplane_dma_pack_rejected")
                     (kbdma.super32-sealed-dma-pack-live-segments pk)
                     256 (if vok? (fxmax 0 (fx- dnsb sgb)) 0) meta))))

        ((weave-federated-counter-pareto-gossip)
         (%hwbd-tel! 3 1)
         (let ((act   (%str (%hg pl "action") "evolve_and_pack_dma"))
               (coord (%hg pl "coordinator"))
               (hub   (%hg pl "hub")))
           (cond
             ((eq? (%hg pl "premise_refuted") #t)
              (%put*! meta '(("ingress_mode" . "weave_federated_counter_pareto_gossip")
                             ("admitted" . #f) ("premise_short_circuited" . #t)))
              (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
             ((or (not (router-quiescent-superwave-coordinator? coord))
                  (not (router-federated-counter-hub? hub)))
              (%put*! meta '(("ingress_mode" . "weave_federated_counter_pareto_gossip") ("admitted" . #f)))
              (values "[]" "federated_counter_gossip_unmounted" 0 0 0 meta))
             ((string=? act "begin_turn")
              (let* ((tr (router-begin-vsync-persistent-superwave-turn!
                           coord
                           (%sym (%hg pl "target") 'ascend-910c)
                           (%sym (%hg pl "layer_arch") 'hybrid-gdn-moe)
                           (%sym (%hg pl "quant_dtype") 'q4_0)
                           (%fx (%hg pl "m_eff") 16)
                           (%fx (%hg pl "n_dim") 1024)
                           (%fx (%hg pl "k_dim") 1024)
                           operator-spec: (%hg pl "operator_spec")
                           n-layers: (%fx (%hg pl "n_layers") 16)))
                     (adm? (router-vsync-superwave-turn-receipt-admitted-persistent-superwave? tr)))
                (%put*! meta
                  `(("ingress_mode" . "weave_federated_counter_pareto_gossip")
                    ("action" . "begin_turn") ("admitted" . ,adm?)
                    ("active_champion_proto" . ,(symbol->string (router-vsync-superwave-turn-receipt-active-champion-proto tr)))
                    ("superwave_cache_generation" . ,(router-vsync-superwave-turn-receipt-superwave-cache-generation tr))))
                (values (symbol->string (router-vsync-superwave-turn-receipt-active-champion-proto tr))
                        "stop" 1 (router-vsync-superwave-turn-receipt-physical-shannon-bytes tr) 32768 meta)))
             ((string=? act "end_turn")
              (let* ((dres (router-end-quiescent-superwave-turn! coord))
                     (drn? (and (cdr (assq 'quiescent-drained? dres)) #t))
                     (cgen (cdr (assq 'superwave-cache-generation dres))))
                (%put*! meta
                  `(("ingress_mode" . "weave_federated_counter_pareto_gossip")
                    ("action" . "end_turn") ("admitted" . #t)
                    ("quiescent_drained" . ,drn?) ("superwave_cache_generation" . ,cgen)))
                (values "[]" "quiescent_turn_drained" 0 64 0 meta)))
             (else
              (let-values (((adm-cnt sl-cnt dr-cnt)
                            (%ingest-wire-gossip-packets! hub (%hg pl "gossip_packets"))))
                (let* ((op-nm (%sym (%hg pl "operator_name") 'rmsnorm-swiglu))
                       (bk-nm (%sym (%hg pl "backend") 'ascend-910c))
                       (ev    (router-step-federated-counter-pareto-and-bitplane-dma!
                                coord hub op-nm bk-nm
                                candidate-spec: (%hg pl "candidate_spec")
                                candidate-artifact: (%hg pl "candidate_artifact")
                                canonical-recipe: (%str (%hg pl "canonical_recipe") "")
                                claimed-digest: (%str (%hg pl "claimed_digest") "")
                                proof-marshaled-bytes: (%fx (%hg pl "proof_marshaled_bytes") 0)
                                dma-backend: (%sym (%hg pl "dma_backend") 'metal)
                                dred-epoch: (%fx (%hg pl "dred_epoch") 1)
                                plasticity-epoch: (%fx (%hg pl "plasticity_epoch") 1)
                                active-m-rows: (%fx (%hg pl "active_m_rows") 8)
                                total-context-pages: (%fx (%hg pl "total_context_pages") 16)
                                require-exact-0ulp?: (eq? (%hg pl "require_exact_0ulp") #t)
                                page-requests: (and (%hg pl "pages") (%parse-wire-dma-pages (%hg pl "pages")))
                                inject-parity-failure?: (eq? (%hg pl "inject_parity_failure") #t)))
                       (adm?  (router-federated-pareto-and-dma-receipt-admitted? ev))
                       (trip? (router-federated-pareto-and-dma-receipt-circuit-breaker-tripped? ev))
                       (sgb   (router-federated-pareto-and-dma-receipt-dma-scatter-gather-bytes ev))
                       (dnsb  (router-federated-pareto-and-dma-receipt-dma-dense-bytes ev)))
                  (when adm? (%hwbd-tel! 6 1))
                  (when (or (not adm?) trip?) (%hwbd-tel! 7 1))
                  (%put*! meta
                    `(("ingress_mode" . "weave_federated_counter_pareto_gossip")
                      ("action" . ,(symbol->string (router-federated-pareto-and-dma-receipt-action ev)))
                      ("admitted" . ,adm?)
                      ("honest_packets_admitted" . ,adm-cnt)
                      ("byzantine_packets_slashed" . ,sl-cnt)
                      ("forged_or_blocked_packets_dropped" . ,dr-cnt)
                      ("honest_peer_count" . ,(router-federated-pareto-and-dma-receipt-honest-peer-count ev))
                      ("worst_wait_us" . ,(router-federated-pareto-and-dma-receipt-worst-wait-us ev))
                      ("worst_dram_bytes" . ,(router-federated-pareto-and-dma-receipt-worst-dram-bytes ev))
                      ("worst_energy_uj" . ,(router-federated-pareto-and-dma-receipt-worst-energy-uj ev))
                      ("worst_risk_mnats" . ,(router-federated-pareto-and-dma-receipt-worst-risk-mnats ev))
                      ("staged_zero_tear" . ,(router-federated-pareto-and-dma-receipt-staged-zero-tear? ev))
                      ("committed_quiescent" . ,(router-federated-pareto-and-dma-receipt-committed-quiescent? ev))
                      ("circuit_breaker_tripped" . ,trip?)
                      ("quarantined" . ,(router-federated-pareto-and-dma-receipt-quarantined? ev))
                      ("active_champion_proto" . ,(symbol->string (router-federated-pareto-and-dma-receipt-active-champion-proto ev)))
                      ("superwave_cache_generation" . ,(router-federated-pareto-and-dma-receipt-superwave-cache-generation ev))
                      ("dma_pack_admitted" . ,(router-federated-pareto-and-dma-receipt-dma-pack-admitted? ev))
                      ("dma_seal_verified" . ,(router-federated-pareto-and-dma-receipt-dma-seal-verified? ev))
                      ("dma_descriptor_bytes" . ,(router-federated-pareto-and-dma-receipt-dma-descriptor-bytes ev))
                      ("dma_shannon_gain" . ,(router-federated-pareto-and-dma-receipt-dma-shannon-gain ev))
                      ("dma_compute_wave_path" . ,(symbol->string (router-federated-pareto-and-dma-receipt-dma-compute-wave-path ev)))))
                  (values (symbol->string (router-federated-pareto-and-dma-receipt-active-champion-proto ev))
                          (cond (trip? "federated_circuit_breaker_quarantined")
                                (adm? "stop")
                                (else "federated_counter_pareto_rejected"))
                          0 (fx+ (fx* (fx+ adm-cnt sl-cnt dr-cnt) 96) 256)
                          (if adm? (fxmax 0 (fx- dnsb sgb)) 0) meta)))))))
        (else
         (execute-http-weave-cxl-ub-chained-or-failover-ingress!
           mode pl meta
           session-id: _sid session-state: _cst cluster-registry: _reg
           src-arena: _src-arena base-seq: _base-seq peer-endpoints: _peer-eps))))))

(register-http-weave-ingress-mode!
  "weave_kernel_bitplane_dma_pack" 'weave-kernel-bitplane-dma-pack
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-bitplane-dma-or-counter-gossip-ingress!)
(register-http-weave-ingress-mode!
  "weave_federated_counter_pareto_gossip" 'weave-federated-counter-pareto-gossip
  (lambda (_m pl)
    (or (eq? (%hg pl "premise_refuted") #t)
        (not (equal? (%hg pl "action") "begin_turn"))))
  execute-http-weave-bitplane-dma-or-counter-gossip-ingress!)
