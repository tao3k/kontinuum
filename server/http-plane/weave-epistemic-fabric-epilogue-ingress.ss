;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-epistemic-fabric-epilogue-ingress
;;; Plane:     Server.HttpPlane (Pure-Scheme Consumer of `Router.epistemic-fabric-scheduler`
;;;            and down-dispatched `Kernel.bitplane-dma` `+vocab-centroid-epilogue` via
;;;            explicit `prefix-in`; `< 400 LOC`, `0` C/FFI, `0` raw OS mutexes).
;;;
;;; Live OpenAI/HTTP Wire Closure for:
;;;   1. `weave_vocab_centroid_epilogue`: Outward-rounded Cauchy-Schwarz persistent
;;;      `256B` `LM-Head` centroid-bound tile epilogue (`0-ULP` hot-hit pruning, rare
;;;      cold-cluster escape, `DFA` multi-token `0-LMHead` span coalescing, and fail-closed
;;;      uncertified outward rounding / tamper / ring-epoch rejection);
;;;   2. `weave_tri_fabric_scheduler`: Multi-host Apple `TB5` (`<= 10` UC QP idempotent
;;;      overflow deflection), Linux `RoCEv2`, and Ascend `HIXL` dual-track (`Bucket-1`
;;;      `E_univ` zero-wave lemma + `Bucket-3` failover cut) epistemic scheduler with `2M`
;;;      linear scaling, honest `[-2*eps_hw, 2*eps_hw]` tie quarantine (`0` false slashes),
;;;      Byzantine slashing, tenant/DRed fencing, and paired `vocab-centroid-epilogue`.

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index
                 vocab-quotient-build-index)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/types vce-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        :tao3k/kontinuum/router/epistemic-fabric-scheduler/types
        :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects
        :tao3k/kontinuum/server/http-plane/weave-mode-dispatch-registry
        :tao3k/kontinuum/server/http-plane/weave-wavefront-fabric-ingress)

(export
  http-weave-epistemic-fabric-epilogue-metrics
  reset-http-weave-epistemic-fabric-epilogue-metrics!
  weave-epistemic-fabric-epilogue-payload
  weave-epistemic-fabric-epilogue-zero-gpu-ready?
  execute-http-weave-epistemic-fabric-epilogue-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwef-tel-slots+
  '((vce-requests . 0) (vce-admitted . 1) (vce-rejected . 2)
    (tri-fabric-requests . 3) (tri-fabric-admitted . 4)
    (tri-fabric-rejected . 5) (tb5-overflow-deflected . 6)
    (premise-short-circuits . 7)))

(def %hwef-still-sink
  (make-still-telemetry-sink
    8 '(hwef-vce-req hwef-vce-ok hwef-vce-rej hwef-tf-req
        hwef-tf-ok hwef-tf-rej hwef-tb5-def hwef-prem-sc)))

(def (%hwef-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %hwef-still-sink slot delta))
  (void))

(def (%hwef-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwef-still-sink slot))) s))

(def (reset-http-weave-epistemic-fabric-epilogue-metrics!) => :void
  (telemetry-sink-reset! %hwef-still-sink) (void))

(def (http-weave-epistemic-fabric-epilogue-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%hwef-tel-ref (cdr kv)))) +hwef-tel-slots+))

(def (%hg h k (default #f)) (if (hash-table? h) (hash-ref h k default) default))
(def (%fx v (fb : :fixnum := 0)) => :fixnum (cond ((fixnum? v) v) ((integer? v) (inexact->exact v)) (else fb)))
(def (%str v (fb : :string := "")) => :string (cond ((string? v) v) ((symbol? v) (symbol->string v)) (else fb)))
(def (%sym v (fb : :symbol := 'metal)) => :symbol
  (cond ((symbol? v) v) ((and (string? v) (fx> (string-length v) 0)) (string->symbol v)) (else fb)))
(def (%put*! ht kvs) (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) kvs) ht)

(def (%with-proof-cap thunk)
  (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability) thunk))

(def (%build-http-vq-fixture (query-mode : :string))
  (let* ((vsz 256) (hdim 16) (k-hot 16) (g-cold 12)
         (w-flat (make-f32vector (fx* vsz hdim) 0.0))
         (hot-ids (let lp ((i 0) (acc '()))
                    (if (fx>= i k-hot) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
         (h-vec (make-f32vector hdim 0.0)))
    (let vlp ((v 0))
      (when (fx< v vsz)
        (let ((base (fx* v hdim)))
          (cond
            ((fx< v k-hot)
             (f32vector-set! w-flat (fx+ base (fxmodulo v 4)) (if (fx= v 0) 3.0 2.1)))
            ((fx= v (fx+ k-hot 7))
             (f32vector-set! w-flat (fx+ base 0) 2.5)
             (f32vector-set! w-flat (fx+ base 15) 4.0))
            (else
             (f32vector-set! w-flat (fx+ base (fx+ 4 (fxmodulo v 11))) 0.9)))
          (vlp (fx+ v 1)))))
    (if (string=? query-mode "rare_cold_escape")
      (begin (f32vector-set! h-vec 0 1.0) (f32vector-set! h-vec 15 2.0))
      (f32vector-set! h-vec 0 3.0))
    (values (vocab-quotient-build-index w-flat vsz hdim hot-ids g-cold (fx* hdim 2))
            w-flat h-vec)))

(def (%build-http-tri-fabric-peers (tenant : :string) (min-dep : :fixnum) (pl : :t))
  (let* ((tb5-qps  (fxmax 2 (%fx (%hg pl "tb5_burst_qps") 14)))
         (q1       (fxmin 6 tb5-qps))
         (q2       (fxmax 1 (fx- tb5-qps q1)))
         (base     (list
                     (make-fabric-peer-transfer
                       "apple-tb5-a" 'tb5 tenant 'hybrid-ssm 'bucket1-lemma
                       q1 64 32768 claimed-margin-milli: 1000 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: min-dep)
                     (make-fabric-peer-transfer
                       "apple-tb5-b" 'tb5 tenant 'gqa-moe 'bucket3-failover-cut
                       q2 512 65536 claimed-margin-milli: 1000 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: min-dep)
                     (make-fabric-peer-transfer
                       "linux-rocev2-1" 'rocev2 tenant 'mla-moe 'bucket1-lemma
                       4 64 32768 claimed-margin-milli: 1000 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: min-dep)
                     (make-fabric-peer-transfer
                       "ascend-hixl-1" 'hixl tenant 'jepa-world 'bucket3-failover-cut
                       4 512 65536 claimed-margin-milli: 1000 reference-margin-milli: 1000
                       eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: min-dep)))
         (with-tie (if (eq? (%hg pl "include_honest_tie") #t)
                     (append base
                             (list (make-fabric-peer-transfer
                                     "honest-cross-silicon" 'rocev2 tenant 'gqa-moe 'bucket1-lemma
                                     2 64 32768 claimed-margin-milli: 1024 reference-margin-milli: 1000
                                     eps-hw-milli: 15 mac-valid?: #t equivocating?: #f dred-epoch: min-dep)))
                     base))
         (with-byz (if (eq? (%hg pl "include_byzantine_peer") #t)
                     (append with-tie
                             (list (make-fabric-peer-transfer
                                     "byzantine-forger" 'rocev2 tenant 'gqa-moe 'bucket1-lemma
                                     2 64 32768 mac-valid?: #f dred-epoch: min-dep)))
                     with-tie)))
    (if (eq? (%hg pl "include_cross_tenant") #t)
      (append with-byz
              (list (make-fabric-peer-transfer
                      "cross-tenant-intruder" 'tb5 "tenant-evil" 'hybrid-ssm 'bucket1-lemma
                      2 64 32768 dred-epoch: min-dep)))
      with-byz)))

(def (weave-epistemic-fabric-epilogue-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hg req-obj "weave_vocab_centroid_epilogue"))
     (values 'weave-vocab-centroid-epilogue (%hg req-obj "weave_vocab_centroid_epilogue")))
    ((hash-table? (%hg req-obj "weave_tri_fabric_scheduler"))
     (values 'weave-tri-fabric-scheduler (%hg req-obj "weave_tri_fabric_scheduler")))
    ((equal? (%hg req-obj "mode") "weave_vocab_centroid_epilogue")
     (values 'weave-vocab-centroid-epilogue req-obj))
    ((equal? (%hg req-obj "mode") "weave_tri_fabric_scheduler")
     (values 'weave-tri-fabric-scheduler req-obj))
    (else (weave-wavefront-fabric-payload req-obj))))

(def (weave-epistemic-fabric-epilogue-zero-gpu-ready? (mode : :t) pl) => :boolean
  (if (or (and (memq mode '(weave-vocab-centroid-epilogue weave-tri-fabric-scheduler))
               (eq? (%hg pl "premise_refuted") #t))
          (weave-wavefront-fabric-zero-gpu-ready? mode pl))
    #t #f))

(def (execute-http-weave-epistemic-fabric-epilogue-ingress!
       (mode : :symbol) pl meta)
  (%with-proof-cap
    (lambda ()
      (case mode
        ((weave-vocab-centroid-epilogue)
         (%hwef-tel! 0 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwef-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_vocab_centroid_epilogue")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring  (if (command-ring? (%hg pl "command_ring"))
                           (:- (%hg pl "command_ring") command-ring)
                           (create-command-ring 64)))
                  (bk    (%sym (%hg pl "backend") 'metal))
                  (wdom  (%fx (%hg pl "wave_domain") 1))
                  (dep   (%fx (%hg pl "dred_epoch") 1))
                  (mrows (%fx (%hg pl "active_m_rows") 1))
                  (qmode (%str (%hg pl "query_mode") "hot_hit"))
                  (ocert (if (eq? (%hg pl "outward_rounding_certified" #t) #f) #f #t))
                  (oppm  (%fx (%hg pl "outward_guard_ppm") 100))
                  (dfas  (%fx (%hg pl "dfa_forced_span_tokens") 0)))
             (let-values (((vq-idx w-flat h-vec) (%build-http-vq-fixture qmode)))
               (let* ((pk (vce.pack-vocab-centroid-epilogue-descriptor!
                            ring bk wdom dep mrows vq-idx w-flat h-vec
                            outward-rounding-certified?: ocert
                            outward-guard-ppm: oppm
                            dfa-forced-span-tokens: dfas
                            verify-0ulp-exact?: #t))
                      (_tmp (when (and (eq? (%hg pl "tamper_winner_bit") #t)
                                       (vce-t.vocab-epilogue-descriptor-pack-admitted? pk))
                              (let ((d (vce-t.vocab-epilogue-descriptor-pack-descriptor-u64 pk)))
                                (u64vector-set! d 11 (bitwise-xor (u64vector-ref d 11) 1)))))
                      (vok? (vce.verify-vocab-centroid-epilogue-pack pk ring wdom dep))
                      (epb  (vce-t.vocab-epilogue-descriptor-pack-epilogue-dram-bytes pk))
                      (dnb  (vce-t.vocab-epilogue-descriptor-pack-dense-lmhead-bytes pk)))
                 (if vok? (%hwef-tel! 1 1) (%hwef-tel! 2 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_vocab_centroid_epilogue")
                     ("admitted" . ,vok?)
                     ("verdict_tag" . ,(symbol->string (vce-t.vocab-epilogue-descriptor-pack-verdict-tag pk)))
                     ("epilogue_mode" . ,(symbol->string (vce-t.vocab-epilogue-descriptor-pack-mode pk)))
                     ("wave_path" . ,(symbol->string (vce-t.vocab-epilogue-descriptor-pack-wave-path pk)))
                     ("winner_id" . ,(vce-t.vocab-epilogue-descriptor-pack-winner-id pk))
                     ("zero_ulp_argmax_verified" . ,(and vok? (vce-t.vocab-epilogue-descriptor-pack-zero-ulp-argmax-verified? pk)))
                     ("rows_evaluated" . ,(vce-t.vocab-epilogue-descriptor-pack-rows-evaluated pk))
                     ("cold_clusters_pruned" . ,(vce-t.vocab-epilogue-descriptor-pack-cold-clusters-pruned pk))
                     ("cold_clusters_scanned" . ,(vce-t.vocab-epilogue-descriptor-pack-cold-clusters-scanned pk))
                     ("epilogue_dram_bytes" . ,epb)
                     ("dense_lmhead_bytes" . ,dnb)
                     ("shannon_epilogue_gain" . ,(vce-t.vocab-epilogue-descriptor-pack-shannon-epilogue-gain pk))))
                 (values (symbol->string (vce-t.vocab-epilogue-descriptor-pack-mode pk))
                         (if vok? "stop" "vocab_centroid_epilogue_rejected")
                         (fxmax 1 (vce-t.vocab-epilogue-descriptor-pack-dfa-span-tokens pk))
                         256 (if vok? (fxmax 0 (fx- dnb epb)) 0) meta))))))

        ((weave-tri-fabric-scheduler)
         (%hwef-tel! 3 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwef-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_tri_fabric_scheduler")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring    (if (command-ring? (%hg pl "command_ring"))
                             (:- (%hg pl "command_ring") command-ring)
                             (create-command-ring 64)))
                  (tenant  (%str (%hg pl "tenant_id") "tenant-default"))
                  (wdom    (%fx (%hg pl "wave_domain") 1))
                  (min-dep (%fx (%hg pl "min_dred_epoch") 1))
                  (ocert   (if (eq? (%hg pl "outward_rounding_certified" #t) #f) #f #t))
                  (peers   (%build-http-tri-fabric-peers tenant min-dep pl)))
             (let-values (((vq-idx w-flat h-vec) (%build-http-vq-fixture "hot_hit")))
               (let* ((rc   (router-schedule-tri-fabric-with-vocab-epilogue!
                              ring tenant wdom min-dep peers vq-idx w-flat h-vec
                              outward-rounding-certified?: ocert))
                      (adm? (router-tri-fabric-schedule-receipt-admitted? rc))
                      (wb   (router-tri-fabric-schedule-receipt-total-fabric-wire-bytes rc))
                      (db   (router-tri-fabric-schedule-receipt-total-dense-baseline-bytes rc)))
                 (if adm? (%hwef-tel! 4 1) (%hwef-tel! 5 1))
                 (when (fx> (router-tri-fabric-schedule-receipt-tb5-deflected-qps rc) 0) (%hwef-tel! 6 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_tri_fabric_scheduler")
                     ("admitted" . ,adm?)
                     ("verdict_tag" . ,(symbol->string (router-tri-fabric-schedule-receipt-verdict-tag rc)))
                     ("model_families_count" . ,(router-tri-fabric-schedule-receipt-model-families-count rc))
                     ("two_sort_codecs" . ,(router-tri-fabric-schedule-receipt-two-sort-codecs rc))
                     ("pairwise_adapter_cost" . ,(router-tri-fabric-schedule-receipt-pairwise-adapter-cost rc))
                     ("two_sort_strictly_dominant" . ,(router-tri-fabric-schedule-receipt-two-sort-strictly-dominant? rc))
                     ("tb5_active_uc_qps" . ,(router-tri-fabric-schedule-receipt-tb5-active-uc-qps rc))
                     ("tb5_deflected_qps" . ,(router-tri-fabric-schedule-receipt-tb5-deflected-qps rc))
                     ("tb5_qp_cap_respected" . ,(router-tri-fabric-schedule-receipt-tb5-qp-cap-respected? rc))
                     ("honest_tie_quarantined_count" . ,(router-tri-fabric-schedule-receipt-honest-tie-quarantined-count rc))
                     ("honest_false_slashes" . ,(router-tri-fabric-schedule-receipt-honest-false-slashes rc))
                     ("byzantine_slashed_count" . ,(router-tri-fabric-schedule-receipt-byzantine-slashed-count rc))
                     ("tenant_or_epoch_blocked_count" . ,(router-tri-fabric-schedule-receipt-tenant-or-epoch-blocked-count rc))
                     ("vocab_epilogue_verified" . ,(router-tri-fabric-schedule-receipt-vocab-epilogue-verified? rc))
                     ("total_fabric_wire_bytes" . ,wb)
                     ("total_dense_baseline_bytes" . ,db)
                     ("shannon_fabric_gain" . ,(router-tri-fabric-schedule-receipt-shannon-fabric-gain rc))))
                 (values (symbol->string (router-tri-fabric-schedule-receipt-verdict-tag rc))
                         (if adm? "stop" "tri_fabric_scheduler_rejected")
                         (fx+ (router-tri-fabric-schedule-receipt-bucket1-lemma-zero-wave-count rc)
                              (router-tri-fabric-schedule-receipt-bucket3-failover-cut-count rc))
                         (fxmax 256 wb) (if adm? (fxmax 0 (fx- db wb)) 0) meta))))))

        (else
         (execute-http-weave-wavefront-fabric-ingress! mode pl meta))))))

(register-http-weave-ingress-mode!
  "weave_vocab_centroid_epilogue" 'weave-vocab-centroid-epilogue
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-epistemic-fabric-epilogue-ingress!)
(register-http-weave-ingress-mode!
  "weave_tri_fabric_scheduler" 'weave-tri-fabric-scheduler
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-epistemic-fabric-epilogue-ingress!)
