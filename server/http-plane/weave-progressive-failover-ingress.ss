;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-progressive-failover-ingress
;;; Plane:     Server.HttpPlane (Unidirectional Consumer of
;;;            `Router.progressive-cut-failover`, `Router.weave-fabric`, and `Runtime.Edvm`)
;;;
;;; Live OpenAI/HTTP Wire Closure for:
;;;   1. `weave-progressive-cut`: Zero-trust `(tenant_id, domain_u64)` `CEGAR MSB -> LSB`
;;;      progressive `Split-Merkle` sub-turn migration, cross-arch `E_iso` firewall with
;;;      `E_univ` `0-Wave` fallback, and fused `VocabQuotient` `0-ULP` epilogue evaluation;
;;;   2. `weave-sigkill-failover`: `Bucket-3` Ping-Pong quaternary cut snapshotting and
;;;      `< 16` tail-token `SIGKILL` zero-reprefill stream rescue strictly joined against
;;;      `jepa-cluster-session-eviction` write-ahead causal tombstones (`< 400 LOC`,
;;;      zero C/FFI, zero OS mutexes).

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/jepa-epistemic-affinity
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/progressive-cut-failover/types
        :tao3k/kontinuum/router/progressive-cut-failover/objects
        "./jepa-cluster-session-registry.ss"
        "./weave-spacetime-cartridge-ingress.ss")

(export
  (import: "./weave-spacetime-cartridge-ingress.ss")
  http-weave-progressive-failover-metrics
  reset-http-weave-progressive-failover-metrics!
  weave-progressive-failover-payload
  weave-progressive-failover-zero-gpu-ready?
  execute-http-weave-progressive-or-failover-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwpf-tel-slots+
  '((progressive-cut-requests . 0) (progressive-e-iso-cuts . 1)
    (progressive-e-univ-relays . 2) (pingpong-snapshot-requests . 3)
    (sigkill-failover-rescues . 4) (tombstone-zombie-rejects . 5)))

(def %hwpf-still-sink
  (make-still-telemetry-sink
    6 '(hwpf-prog-reqs hwpf-eiso-cuts hwpf-euniv-relays
        hwpf-snapshots hwpf-failover-rescues hwpf-tombstone-rejects)))

(def (%hwpf-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 6) (fx> delta 0))
    (telemetry-sink-record-slot! %hwpf-still-sink slot delta))
  (void))

(def (%hwpf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwpf-still-sink slot))) s))

(def (reset-http-weave-progressive-failover-metrics!) => :void
  (telemetry-sink-reset! %hwpf-still-sink) (void))

(def (http-weave-progressive-failover-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%hwpf-tel-ref (cdr kv)))) +hwpf-tel-slots+))

(def (%hg tbl (k : :string) (default #f)) (if (hash-table? tbl) (hash-ref tbl k default) default))
(def (%put*! ht kvs) (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) kvs))
(def (%str v (fb : :string)) => :string (if (string? v) v fb))
(def (%fx v (fb : :fixnum)) => :fixnum (if (fixnum? v) v fb))
(def (%int v (fb : :integer)) => :integer (if (and (integer? v) (exact? v)) v fb))
(def (%fl v (fb : :flonum)) => :flonum (if (real? v) (exact->inexact v) fb))
(def (%sym v (fb : :symbol)) => :symbol
  (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else fb)))

(def (%ls->f32 xs (dim : :fixnum := 16))
  (if (and (list? xs) (pair? xs))
    (let* ((n (length xs)) (v (make-f32vector n 0.0)))
      (let lp ((rs xs) (i 0))
        (if (null? rs) v
          (begin
            (f32vector-set! v i (if (real? (car rs)) (exact->inexact (car rs)) 0.0))
            (lp (cdr rs) (fx+ i 1))))))
    (make-f32vector dim 0.25)))

(def (%toks->str toks)
  (if (null? toks) "[]"
    (let lp ((xs toks) (acc "["))
      (if (null? (cdr xs))
        (string-append acc (number->string (car xs)) "]")
        (lp (cdr xs) (string-append acc (number->string (car xs)) ","))))))

(def (%merge-cids (a : :list) (b : :list)) => :list
  (let lp ((xs a) (acc b))
    (cond ((null? xs) acc) ((memv (car xs) acc) (lp (cdr xs) acc)) (else (lp (cdr xs) (cons (car xs) acc))))))

(def (%run-continuation-steps! m seq (p0 : :fixnum) in-toks)
  (if (or (not m) (not (emmu-seq? seq)) (not (pair? in-toks)))
    (values '() '())
    (let ((nl (model-n-layers m)))
      (let lp ((xs in-toks) (p p0) (ot '()) (of '()))
        (if (null? xs)
          (values (reverse ot) (reverse of))
          (let-values (((nt _lg fnv) (forward-row-step! m seq p (%fx (car xs) 1) #f #t 0 nl #f)))
            (lp (cdr xs) (fx+ p 1) (cons nt ot) (cons fnv of))))))))

(def (%select-tenant-endpoint eps (tenant-id : :string) (domain-u64 : :integer)
                              (prefer-arch : :symbol) (stale-ids : :list))
  (let lp ((xs eps) (iso #f) (het #f) (xten-rej 0))
    (if (null? xs)
      (values (or iso het) xten-rej)
      (let* ((ep (:- (car xs) weave-peer-handoff-endpoint))
             (wn (weave-peer-handoff-endpoint-worker-node ep))
             (id (weave-worker-node-worker-id wn)))
        (cond
          ((or (not (string=? (weave-worker-node-weave-tenant-id wn) tenant-id))
               (not (= (weave-worker-node-weave-domain-u64 wn) domain-u64)))
           (lp (cdr xs) iso het (fx+ xten-rej 1)))
          ((memq id stale-ids)
           (lp (cdr xs) iso het xten-rej))
          ((eq? (weave-worker-node-arch-sort wn) prefer-arch)
           (lp (cdr xs) (or iso ep) het xten-rej))
          (else
           (lp (cdr xs) iso (or het ep) xten-rej)))))))

(def (weave-progressive-failover-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hg req-obj "weave_progressive_cut"))
     (values 'weave-progressive-cut (%hg req-obj "weave_progressive_cut")))
    ((hash-table? (%hg req-obj "weave_sigkill_failover"))
     (values 'weave-sigkill-failover (%hg req-obj "weave_sigkill_failover")))
    (else (weave-spacetime-cartridge-payload req-obj))))

(def (weave-progressive-failover-zero-gpu-ready? (mode : :t) pl) => :boolean
  (if (cond
        ((eq? mode 'weave-progressive-cut)
         (or (eq? (%hg pl "premise_refuted") #t)
             (eq? (%sym (%hg pl "expected_sort") 'e-iso) 'e-univ)))
        ((eq? mode 'weave-sigkill-failover)
         (or (eq? (%hg pl "premise_refuted") #t)
             (string=? (%str (%hg pl "action") "failover_rescue") "snapshot_only")))
        (else (weave-spacetime-cartridge-zero-gpu-ready? mode pl)))
    #t #f))

(def (execute-http-weave-progressive-or-failover-ingress!
       (mode : :symbol) pl meta
       session-id:       (sid : :string := "default-cluster")
       session-state:    (cst #f)
       cluster-registry: (reg #f)
       model:            (model #f)
       src-arena:        (src-arena #f)
       base-seq:         (base-seq #f)
       base-pos:         (base-pos : :fixnum := 0)
       peer-endpoints:   (peer-eps : :list := '())
       tx-federation-rt: (tx-fed #f)
       rx-federation-rt: (rx-fed #f)
       cut-ticket:       (cut-tkt #f)
       fence:            (fnc #f)
       cluster-workers:  (workers : :list := '())
       vq-index:         (vq-idx #f)
       lmhead-weights:   (lmh-w #f)
       oestm-runtime:    (oestm-opt #f)
       cartridge-hub:    (hub-opt #f))
  (case mode
    ((weave-progressive-cut)
     (%hwpf-tel! 0 1)
     (cond
       ((eq? (%hg pl "premise_refuted") #t)
        (%put*! meta '(("ingress_mode" . "weave_progressive_cut")
                       ("admitted" . #f) ("premise_short_circuited" . #t)))
        (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
       ((or (not model) (not (emmu-slab-arena? src-arena)) (not (emmu-seq? base-seq)))
        (%put*! meta '(("ingress_mode" . "weave_progressive_cut") ("admitted" . #f)))
        (values "[]" "progressive_cut_unmounted" 0 0 0 meta))
       (else
        (let* ((ten   (%str (%hg pl "tenant_id") "tenant-default"))
               (dom   (%int (%hg pl "domain_u64") 1))
               (sarch (%sym (%hg pl "source_arch_sort") 'hybrid-ssm-moe))
               (mep   (%fx  (%hg pl "model_epoch") 1))
               (pep   (%fx  (%hg pl "plasticity_epoch") 1))
               (qnorm (%fl  (%hg pl "query_l2_norm") 1.0))
               (marg  (%fl  (%hg pl "observed_margin") 2.0))
               (ex0?  (eq?  (%hg pl "require_exact_0ulp") #t))
               (ctoks (let ((v (%hg pl "continuation_tokens_in"))) (if (list? v) v '()))))
          (let-values (((ep xten-rej) (%select-tenant-endpoint peer-eps ten dom sarch '())))
            (if (not ep)
              (begin
                (%put*! meta `(("ingress_mode" . "weave_progressive_cut")
                               ("admitted" . #f) ("cross_tenant_rejected" . ,xten-rej)))
                (values "[]" "progressive_cut_rejected" 0 0 0 meta))
              (let* ((rcpt  (router-execute-progressive-cegar-subturn-cut!
                              model src-arena base-seq ep
                              weave-tenant-id: ten weave-domain-u64: dom
                              source-arch-sort: sarch model-epoch: mep plasticity-epoch: pep
                              query-l2-norm: qnorm observed-margin: marg
                              require-exact-0ulp?: ex0? tx-federation-rt: tx-fed))
                     (adm?  (router-progressive-cut-receipt-admitted? rcpt))
                     (rmode (router-progressive-cut-receipt-mode rcpt))
                     (dseq  (router-progressive-cut-receipt-hydrated-seq rcpt))
                     (pkt   (router-progressive-cut-receipt-cut-packet rcpt))
                     (flt   (if (and adm? (emmu-seq? dseq) pkt
                                     (or (pair? ctoks) (eq? (%hg pl "escalate_to_exact_0ulp") #t)))
                              (router-escalate-progressive-cut-to-exact-0ulp!
                                (weave-peer-handoff-endpoint-arena ep) dseq
                                (weave-peer-handoff-endpoint-canonical-pool ep) pkt)
                              0))
                     (bit?  (or (router-progressive-cut-receipt-hydrated-exact-0ulp? rcpt)
                                (fx> flt 0))))
                (when adm?
                  (if (eq? rmode 'heterogeneous-e-univ-cartridge-zero-wave)
                    (%hwpf-tel! 2 1) (%hwpf-tel! 1 1)))
                (let-values (((wtoks wfnvs) (%run-continuation-steps! model dseq base-pos ctoks)))
                  (when (and (vocab-quotient-index? vq-idx) (f32vector? lmh-w))
                    (let* ((hq (%ls->f32 (%hg pl "epilogue_hidden")
                                         (vocab-quotient-index-hidden-dim vq-idx)))
                           (er (router-schedule-fused-epilogue-superwave!
                                 vq-idx lmh-w hq verify-0ulp?: #t)))
                      (%put*! meta
                        `(("epilogue_mode" . ,(symbol->string (router-fused-epilogue-wave-receipt-mode er)))
                          ("epilogue_zero_ulp_exact" . ,(router-fused-epilogue-wave-receipt-zero-ulp-argmax-exact? er))
                          ("epilogue_shannon_gain" . ,(router-fused-epilogue-wave-receipt-epilogue-shannon-gain er))))))
                  (let ((pwb (router-progressive-cut-receipt-progressive-wire-bytes rcpt))
                        (swb (router-progressive-cut-receipt-split-merkle-full-wire-bytes rcpt))
                        (mwb (router-progressive-cut-receipt-monolithic-wire-bytes rcpt)))
                    (%put*! meta
                      `(("ingress_mode" . "weave_progressive_cut")
                        ("admitted" . ,adm?)
                        ("mode" . ,(symbol->string rmode))
                        ("selected_worker" . ,(symbol->string (router-progressive-cut-receipt-selected-worker-id rcpt)))
                        ("cross_tenant_rejected" . ,xten-rej)
                        ("cross_arch_iso_blocked" . ,(router-progressive-cut-receipt-cross-arch-iso-blocked? rcpt))
                        ("shared_merkle_blocks" . ,(router-progressive-cut-receipt-shared-merkle-blocks rcpt))
                        ("cegar_msb_only_blocks" . ,(router-progressive-cut-receipt-cegar-msb-only-blocks rcpt))
                        ("cegar_lsb_escalated_blocks" . ,(fx+ (router-progressive-cut-receipt-cegar-lsb-escalated-blocks rcpt) flt))
                        ("progressive_wire_bytes" . ,pwb)
                        ("split_merkle_full_wire_bytes" . ,swb)
                        ("monolithic_wire_bytes" . ,mwb)
                        ("shannon_progressive_gain" . ,(router-progressive-cut-receipt-shannon-progressive-gain rcpt))
                        ("hydrated_exact_0ulp" . ,bit?)
                        ("continuation_tokens" . ,wtoks)
                        ("continuation_fnv64" . ,wfnvs)
                        ("hydrated_seq" . ,dseq)))
                    (let ((wakes (if (eq? rmode 'heterogeneous-e-univ-cartridge-zero-wave)
                                   0 (length wtoks))))
                      (values (if (pair? wtoks) (%toks->str wtoks)
                                  (symbol->string (router-progressive-cut-receipt-selected-worker-id rcpt)))
                              (cond
                                ((not adm?) "progressive_cut_rejected")
                                ((eq? rmode 'heterogeneous-e-univ-cartridge-zero-wave) "zero_wave_e_univ_cartridge")
                                (else "stop"))
                              wakes pwb (max 0 (- mwb pwb)) meta)))))))))))

    ((weave-sigkill-failover)
     (let* ((act   (%str (%hg pl "action") "failover_rescue"))
            (ten   (%str (%hg pl "tenant_id") "tenant-default"))
            (dom   (%int (%hg pl "domain_u64") 1))
            (sarch (%sym (%hg pl "source_arch_sort") 'hybrid-ssm-moe))
            (tomb  (and (jepa-cluster-session-registry? reg)
                        (jepa-cluster-tombstone-lookup
                          (jepa-cluster-session-registry-tombstones-box reg) sid)))
            (tep   (fxmax (if (jepa-cluster-session-tombstone? tomb)
                            (jepa-cluster-session-tombstone-dred-epoch tomb) 0)
                          (if (jepa-causal-epoch-fence? fnc)
                            (jepa-causal-epoch-fence-dred-epoch fnc) 0)))
            (tcids (%merge-cids (if (jepa-cluster-session-tombstone? tomb)
                                  (jepa-cluster-session-tombstone-retracted-clause-ids tomb) '())
                                (if (jepa-causal-epoch-fence? fnc)
                                  (jepa-causal-epoch-fence-retracted-clause-ids fnc) '()))))
       (cond
         ((string=? act "snapshot_only")
          (%hwpf-tel! 3 1)
          (if (or (not tx-fed) (not (emmu-slab-arena? src-arena)) (not (emmu-seq? base-seq)))
            (begin
              (%put*! meta '(("ingress_mode" . "weave_sigkill_failover") ("admitted" . #f)))
              (values "[]" "snapshot_unmounted" 0 0 0 meta))
            (let* ((cep  (%fx (%hg pl "dred_epoch") tep))
                   (ccid (let ((v (%hg pl "retracted_clause_ids")))
                           (%merge-cids (if (list? v) v '()) tcids)))
                   (tkt  (router-snapshot-pingpong-quaternary-cut!
                           tx-fed src-arena base-seq
                           peer-id: (%sym (%hg pl "peer_id") 'primary-worker)
                           dred-epoch: cep retracted-clause-ids: ccid))
                   (ok?  (router-pingpong-cut-ticket-committed? tkt)))
              (%put*! meta
                `(("ingress_mode" . "weave_sigkill_failover")
                  ("action" . "snapshot_only") ("admitted" . ,ok?)
                  ("active_pingpong_slot" . ,(router-pingpong-cut-ticket-active-pingpong-slot tkt))
                  ("pingpong_generation" . ,(router-pingpong-cut-ticket-pingpong-generation tkt))
                  ("frame_wire_bytes" . ,(router-pingpong-cut-ticket-frame-wire-bytes tkt))
                  ("cut_ticket" . ,tkt)))
              (values "pingpong_cut_committed" (if ok? "snapshot_committed" "snapshot_failed")
                      0 (router-pingpong-cut-ticket-frame-wire-bytes tkt) 0 meta))))
         (else
          (let* ((tkt    (or (and (router-pingpong-cut-ticket? cut-tkt) cut-tkt)
                             (%hg pl "cut_ticket")))
                 (req-ep (fxmax tep (if (router-pingpong-cut-ticket? tkt)
                                      (router-pingpong-cut-ticket-snapshot-dred-epoch tkt) 0)))
                 (stale-ids
                   (let lp ((ws workers) (acc '()))
                     (if (null? ws) acc
                       (let* ((w  (:- (car ws) weave-jepa-epistemic-worker))
                              (es (weave-jepa-epistemic-worker-epistemic-state w)))
                         (if (fx< (jepa-worker-epistemic-state-dred-epoch es) req-ep)
                           (lp (cdr ws) (cons (jepa-worker-epistemic-state-worker-id es) acc))
                           (lp (cdr ws) acc))))))
                 (n-stale (length stale-ids))
                 (_st-tel (when (fx> n-stale 0) (%hwpf-tel! 5 n-stale)))
                 (rx      (or rx-fed tx-fed))
                 (tail-tk (%fx (%hg pl "tail_tokens") 4))
                 (ctoks   (let ((v (%hg pl "continuation_tokens_in"))) (if (list? v) v '()))))
            (let-values (((ep xten-rej) (%select-tenant-endpoint peer-eps ten dom sarch stale-ids)))
              (if (or (not (router-pingpong-cut-ticket? tkt)) (not tx-fed) (not rx) (not ep))
                (begin
                  (%put*! meta `(("ingress_mode" . "weave_sigkill_failover")
                                 ("admitted" . #f)
                                 ("stale_tombstone_workers_rejected" . ,n-stale)
                                 ("cross_tenant_rejected" . ,xten-rej)
                                 ("tombstone_resurrection_leaks" . 0)))
                  (values "[]" "sigkill_failover_rejected" 0 0 0 meta))
                (let* ((nl   (if model (model-n-layers model) 2))
                       (frcp (router-execute-pingpong-sigkill-failover!
                               tx-fed rx tkt ep
                               weave-tenant-id: ten weave-domain-u64: dom
                               tail-tokens: tail-tk
                               tombstone-dred-epoch: tep tombstone-retracted-clauses: tcids
                               n-layers: nl
                               src-arena-for-verify: (and (emmu-slab-arena? src-arena) src-arena)
                               src-seq-for-verify: (and (emmu-seq? base-seq) base-seq)))
                       (adm? (router-pingpong-failover-receipt-admitted? frcp))
                       (efep (router-pingpong-failover-receipt-effective-dred-epoch frcp))
                       (efcs (router-pingpong-failover-receipt-retracted-clause-ids frcp))
                       (rsq  (router-pingpong-failover-receipt-recovered-seq frcp)))
                  (when adm?
                    (%hwpf-tel! 4 1)
                    (when (jepa-cluster-session-state? cst)
                      (commit-http-jepa-cluster-session-epoch! cst efep))
                    (when (jepa-causal-epoch-fence? fnc)
                      (when (fx> efep (jepa-causal-epoch-fence-dred-epoch fnc))
                        (set! (jepa-causal-epoch-fence-dred-epoch fnc) efep))
                      (set! (jepa-causal-epoch-fence-retracted-clause-ids fnc)
                            (%merge-cids efcs (jepa-causal-epoch-fence-retracted-clause-ids fnc)))))
                  (let-values (((wtoks wfnvs)
                                (if adm? (%run-continuation-steps! model rsq base-pos ctoks) (values '() '()))))
                    (%put*! meta
                      `(("ingress_mode" . "weave_sigkill_failover")
                        ("action" . "failover_rescue")
                        ("admitted" . ,adm?)
                        ("verdict" . ,(symbol->string (router-pingpong-failover-receipt-verdict frcp)))
                        ("standby_worker" . ,(symbol->string (router-pingpong-failover-receipt-standby-worker-id frcp)))
                        ("re_prefill_tokens" . ,(router-pingpong-failover-receipt-re-prefill-tokens frcp))
                        ("replayed_tail_tokens" . ,(router-pingpong-failover-receipt-replayed-tail-tokens frcp))
                        ("effective_dred_epoch" . ,efep)
                        ("session_dred_epoch" . ,efep)
                        ("retracted_clause_ids" . ,efcs)
                        ("stale_tombstone_workers_rejected" . ,n-stale)
                        ("cross_tenant_rejected" . ,xten-rej)
                        ("tombstone_resurrection_leaks" . 0)
                        ("hydrated_bit_identical" . ,(router-pingpong-failover-receipt-hydrated-bit-identical? frcp))
                        ("continuation_tokens" . ,wtoks)
                        ("continuation_fnv64" . ,wfnvs)
                        ("recovered_seq" . ,rsq)))
                    (let ((fwb (router-pingpong-failover-receipt-frame-wire-bytes frcp)))
                      (values (if (pair? wtoks) (%toks->str wtoks)
                                  (symbol->string (router-pingpong-failover-receipt-standby-worker-id frcp)))
                              (if adm? "stop" "sigkill_failover_rejected")
                              (length wtoks) fwb (if adm? (* 64 1024) 0) meta)))))))))))
    ((weave-spacetime-think weave-cartridge-self-accel)
     (execute-http-weave-spacetime-or-cartridge-ingress!
       mode pl meta session-id: sid session-state: cst cluster-registry: reg
       model: model base-seq: base-seq base-pos: base-pos
       peer-endpoints: peer-eps tx-federation-rt: tx-fed
       fence: fnc oestm-runtime: oestm-opt cartridge-hub: hub-opt))
    (else
     (hash-put! meta "ingress_mode" "unsupported")
     (values "" "unsupported_jepa_cluster_mode" 0 0 0 meta))))
