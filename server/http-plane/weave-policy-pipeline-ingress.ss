;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-policy-pipeline-ingress
;;; Plane:     Server.HttpPlane (Pure-Scheme Consumer of `Router.declarative-policy-pipeline`
;;;            and `Kernel.bitplane-dma` `+multi-layer-superblock-stitcher` via explicit
;;;            `prefix-in`, self-registering into `O(1)` `weave-mode-dispatch-registry`
;;;            with ZERO edits to `jepa-cluster-ingress.ss` or prior `weave-*-ingress.ss`;
;;;            `< 240 LOC`, `0` C/FFI, `0` raw OS mutexes).

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index vocab-quotient-build-index)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering wfl.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/types stw-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/objects stw.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/objects stb.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/types mls-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/objects mls.)
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects efs.)
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types wfo-t.)
        (prefix-in :tao3k/kontinuum/router/spec-forest-risk-governor/types sfr-t.)
        (prefix-in :tao3k/kontinuum/router/compound-shannon-autotuner/types csa-t.)
        :tao3k/kontinuum/router/declarative-policy-pipeline/types
        :tao3k/kontinuum/router/declarative-policy-pipeline/objects
        "./weave-mode-dispatch-registry.ss")

(export
  http-weave-policy-pipeline-metrics
  reset-http-weave-policy-pipeline-metrics!
  execute-http-weave-policy-pipeline-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwpp-tel-slots+
  '((stitch-requests . 0) (stitch-admitted . 1) (stitch-rejected . 2)
    (pipeline-requests . 3) (pipeline-admitted . 4) (pipeline-rejected . 5)
    (residual-tightenings . 6) (premise-short-circuits . 7)))

(def %hwpp-sink
  (make-still-telemetry-sink
    8 '(hwpp-s-req hwpp-s-adm hwpp-s-rej hwpp-p-req
        hwpp-p-adm hwpp-p-rej hwpp-rtight hwpp-pshort)))

(def (%hwpp-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %hwpp-sink slot delta))
  (void))

(def (%hwpp-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwpp-sink slot))) s))

(def (reset-http-weave-policy-pipeline-metrics!) => :void
  (telemetry-sink-reset! %hwpp-sink) (void))

(def (http-weave-policy-pipeline-metrics) => :list
  (map (lambda (p) (cons (car p) (%hwpp-tel-ref (cdr p)))) +hwpp-tel-slots+))

(def (%hg tbl k (d #f)) (if (hash-table? tbl) (hash-ref tbl k d) d))
(def (%fx v d) (if (fixnum? v) v (if (integer? v) (inexact->exact v) d)))
(def (%str v d) (if (string? v) v d))
(def (%sym v d) (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else d)))
(def (%put*! h kvs) (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) kvs))

(def (%with-proof-cap thunk)
  (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability) thunk))

(def (%build-vq)
  (let* ((V 128) (H 32) (K-hot 8) (G 16)
         (w-flat (make-f32vector (fx* V H) 0.0))
         (hq     (make-f32vector H 0.0))
         (hot    '(0 1 2 3 4 5 6 7)))
    (let lp ((v 0))
      (when (fx< v V)
        (let ((ax (if (fx< v K-hot) v (fx+ 8 (fxmodulo v 16)))))
          (f32vector-set! w-flat (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.5 1.1))
          (lp (fx+ v 1)))))
    (f32vector-set! hq 0 3.2)
    (values (vocab-quotient-build-index w-flat V H hot G (fx* H 4)) w-flat hq)))

(def (%build-pages)
  (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
        (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #f 4096)
        (sg.make-super32-page-dma-request 3 #f #f 1024 3072 #f 8192)))

(def (%build-branches dep)
  (list
    (stw-t.make-spec-tree-branch-node 0 -1 0 #f dep 100 65536 4096 15)
    (stw-t.make-spec-tree-branch-node 1  0 1 #f dep 101 65536 4096 25)
    (stw-t.make-spec-tree-branch-node 2  0 1 #f dep 102 65536 4096 30)
    (stw-t.make-spec-tree-branch-node 3  0 1 #t dep 103 65536 4096 15)
    (stw-t.make-spec-tree-branch-node 4  1 2 #f dep 104 65536 4096 15)))

(def (%build-peers tenant dep pl)
  (let ((tb5-qps (%fx (%hg pl "tb5_requested_qps") 14)))
    (list
      (efs.make-fabric-peer-transfer "tb5-host" 'tb5 tenant 'hybrid-ssm 'bucket1-lemma tb5-qps 64 32768 dred-epoch: dep)
      (efs.make-fabric-peer-transfer "roce-host" 'rocev2 tenant 'gqa-moe 'bucket1-lemma 0 64 32768 dred-epoch: dep)
      (efs.make-fabric-peer-transfer "hixl-host" 'hixl tenant 'mla-moe 'bucket3-failover-cut 0 2048 131072 dred-epoch: dep))))

(def (execute-http-weave-policy-pipeline-ingress! (mode : :symbol) pl meta)
  (%with-proof-cap
    (lambda ()
      (case mode
        ((weave-multilayer-superblock-stitch)
         (%hwpp-tel! 0 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwpp-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_multilayer_superblock_stitch")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring    (if (command-ring? (%hg pl "command_ring"))
                             (:- (%hg pl "command_ring") command-ring)
                             (create-command-ring 64)))
                  (backend (%sym (%hg pl "backend") 'metal))
                  (wdom    (%fx (%hg pl "wave_domain") 1))
                  (dep     (%fx (%hg pl "dred_epoch") 5))
                  (nl      (%fx (%hg pl "layer_count") 4))
                  (cbs     (%fx (%hg pl "requested_command_buffers") 1))
                  (bounces (%fx (%hg pl "requested_interlayer_bounces") 0))
                  (sflush? (if (eq? (%hg pl "emit_slice_exit_flush" #t) #f) #f #t))
                  (pages   (%build-pages))
                  (tree    (%build-branches dep)))
             (let-values (((vq-idx w-flat hq) (%build-vq)))
               (let* ((sg-pk  (sg.pack-scatter-gather-descriptor! ring backend wdom dep 1 4 pages))
                      (vce-pk (vce.pack-vocab-centroid-epilogue-descriptor! ring backend wdom dep 4 vq-idx w-flat hq))
                      (wf-fr  (wfl.lower-persistent-wavefront-epilogue-frame! ring backend wdom dep 4 sg-pk vce-pk))
                      (stw-fr (stw.lower-spec-tree-wave-frame! ring backend wdom dep sg-pk wf-fr tree))
                      (lplans (let lp ((k 0) (acc '()))
                                (if (fx>= k nl) (reverse acc)
                                  (lp (fx+ k 1)
                                      (cons (stb.compile-superblock-command-tape! ring backend wdom dep wf-fr stw-fr)
                                            acc)))))
                      (st     (mls.stitch-multilayer-superblock-tape!
                                ring backend wdom dep lplans
                                requested-command-buffers: cbs
                                requested-interlayer-bounces: bounces
                                emit-slice-exit-flush?: sflush?))
                      (vok?   (and (mls-t.multilayer-superblock-tape-plan-admitted? st)
                                   (mls.verify-multilayer-superblock-tape st ring wdom dep))))
                 (if vok? (%hwpp-tel! 1 1) (%hwpp-tel! 2 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_multilayer_superblock_stitch")
                     ("admitted" . ,vok?)
                     ("verdict_tag" . ,(symbol->string (mls-t.multilayer-superblock-tape-plan-verdict-tag st)))
                     ("stitched_layers" . ,(mls-t.multilayer-superblock-tape-plan-stitched-layers st))
                     ("command_buffers_emitted" . ,(mls-t.multilayer-superblock-tape-plan-command-buffers-emitted st))
                     ("interlayer_host_bounces" . ,(mls-t.multilayer-superblock-tape-plan-interlayer-host-bounces st))
                     ("slice_exit_flush_emitted" . ,(mls-t.multilayer-superblock-tape-plan-slice-exit-flush-emitted? st))
                     ("tape_record_count" . ,(mls-t.multilayer-superblock-tape-plan-tape-record-count st))
                     ("tape_byte_length" . ,(mls-t.multilayer-superblock-tape-plan-tape-byte-length st))
                     ("shannon_multilayer_tape_gain" . ,(mls-t.multilayer-superblock-tape-plan-shannon-multilayer-tape-gain st))))
                 (values (symbol->string (mls-t.multilayer-superblock-tape-plan-verdict-tag st))
                         (if vok? "stop" "multilayer_superblock_stitcher_rejected")
                         1 (fxmax 256 (mls-t.multilayer-superblock-tape-plan-tape-byte-length st))
                         (if vok? 65536 0) meta))))))

        ((weave-declarative-policy-pipeline)
         (%hwpp-tel! 3 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwpp-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_declarative_policy_pipeline")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring    (if (command-ring? (%hg pl "command_ring"))
                             (:- (%hg pl "command_ring") command-ring)
                             (create-command-ring 64)))
                  (backend (%sym (%hg pl "backend") 'metal))
                  (tenant  (%str (%hg pl "tenant_id") "tenant-alpha"))
                  (wdom    (%fx (%hg pl "wave_domain") 1))
                  (dep     (%fx (%hg pl "min_dred_epoch") 5))
                  (tau     (%fx (%hg pl "tau_cert_mnats") 120))
                  (nl      (%fx (%hg pl "layer_count") 4))
                  (drift   (%fx (%hg pl "post_wave_residual_drift_ppm") 25))
                  (guard   (%fx (%hg pl "residual_guard_ppm") 200))
                  (base-ob (csa-t.make-compound-telemetry-observation
                             (%fx (%hg pl "observed_entropy_mbits") 1400)
                             (%fx (%hg pl "confidence_margin_ppm") 320000)
                             (%fx (%hg pl "per_op_cb_overhead_us") 36)
                             (%fx (%hg pl "dense_vocab_scan_bytes") 262144)
                             (if (eq? (%hg pl "zero_ulp_parity_ok" #t) #f) #f #t)
                             (eq? (%hg pl "sub_shannon_spoof_claim") #t)))
                  (rf-obs  (make-residual-feedback-observation base-ob drift guard nl))
                  (stages  (if (eq? (%hg pl "inject_nonmonotone_stages") #t)
                             (reverse (make-default-router-declarative-policy-stages))
                             (make-default-router-declarative-policy-stages)))
                  (reqs    (list (sfr-t.make-spec-forest-tenant-request tenant wdom tau dep (%build-branches dep))
                                 (sfr-t.make-spec-forest-tenant-request "tenant-rogue" 99 tau dep (%build-branches dep))))
                  (tp      (wfo-t.make-thermal-pressure-telemetry
                             (%fx (%hg pl "node_temp_c") 68) 82
                             (%fx (%hg pl "hbm_used_pct") 60) 80 92 0
                             'champ-v1 'champ-v2 #f 900 620)))
             (let-values (((vq-idx w-flat hq) (%build-vq)))
               (let* ((rc   (router-execute-declarative-policy-pipeline!
                              ring backend tenant wdom dep tau rf-obs reqs tp
                              (%build-pages) (%build-peers tenant dep pl) vq-idx w-flat hq
                              stages: stages
                              requested-interlayer-bounces: (%fx (%hg pl "requested_interlayer_bounces") 0)
                              emit-slice-exit-flush?: (if (eq? (%hg pl "emit_slice_exit_flush" #t) #f) #f #t)))
                      (adm? (declarative-policy-pipeline-receipt-admitted? rc))
                      (eb   (declarative-policy-pipeline-receipt-pipeline-effective-bytes rc))
                      (mb   (declarative-policy-pipeline-receipt-unoptimized-multilayer-bytes rc)))
                 (if adm? (%hwpp-tel! 4 1) (%hwpp-tel! 5 1))
                 (when (declarative-policy-pipeline-receipt-residual-tightened? rc) (%hwpp-tel! 6 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_declarative_policy_pipeline")
                     ("admitted" . ,adm?)
                     ("verdict_tag" . ,(symbol->string (declarative-policy-pipeline-receipt-verdict-tag rc)))
                     ("stage_order_monotone" . ,(declarative-policy-pipeline-receipt-stage-order-monotone? rc))
                     ("residual_tightened" . ,(declarative-policy-pipeline-receipt-residual-tightened? rc))
                     ("effective_bitplane_regime" . ,(symbol->string (declarative-policy-pipeline-receipt-effective-bitplane-regime rc)))
                     ("stitched_layers" . ,(declarative-policy-pipeline-receipt-stitched-layers rc))
                     ("risk_ledger_conserved" . ,(declarative-policy-pipeline-receipt-risk-ledger-conserved? rc))
                     ("command_buffers_emitted" . ,(declarative-policy-pipeline-receipt-command-buffers-emitted rc))
                     ("interlayer_host_bounces" . ,(declarative-policy-pipeline-receipt-interlayer-host-bounces rc))
                     ("slice_exit_flush_emitted" . ,(declarative-policy-pipeline-receipt-slice-exit-flush-emitted? rc))
                     ("pipeline_compound_shannon_gain" . ,(declarative-policy-pipeline-receipt-pipeline-compound-shannon-gain rc))))
                 (values (symbol->string (declarative-policy-pipeline-receipt-verdict-tag rc))
                         (if adm? "stop" "declarative_policy_pipeline_rejected")
                         1 (fxmax 256 eb) (if adm? (fxmax 0 (fx- mb eb)) 0) meta))))))
        (else
         (hash-put! meta "ingress_mode" "unsupported")
         (values "" "unsupported_policy_pipeline_mode" 0 0 0 meta))))))

;; Pure O(1) self-registration — ZERO edits to jepa-cluster-ingress.ss or prior weave-*-ingress.ss!
(register-http-weave-ingress-mode!
  "weave_multilayer_superblock_stitch" 'weave-multilayer-superblock-stitch
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-policy-pipeline-ingress!)
(register-http-weave-ingress-mode!
  "weave_declarative_policy_pipeline" 'weave-declarative-policy-pipeline
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-policy-pipeline-ingress!)
