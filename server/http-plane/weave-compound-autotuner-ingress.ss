;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-compound-autotuner-ingress
;;; Plane:     Server.HttpPlane — Declaratively `O(1)`-Registered Pure-Scheme
;;;            Consumer of `Router.compound-shannon-autotuner` and
;;;            `Kernel.bitplane-dma` (`+superblock-tape-bridge`) via `prefix-in`
;;;            (`< 400 LOC`, `0` C/FFI, `0` raw OS mutexes, `0` edits to sibling
;;;            `weave-*-ingress.ss` modules!).

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index vocab-quotient-build-index)
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering wfl.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/types stw-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/objects stw.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-bridge/types stb-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-bridge/objects stb.)
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects efs.)
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types wfo-t.)
        (prefix-in :tao3k/kontinuum/router/spec-forest-risk-governor/types sfr-t.)
        :tao3k/kontinuum/router/compound-shannon-autotuner/types
        :tao3k/kontinuum/router/compound-shannon-autotuner/objects
        "./weave-mode-dispatch-registry.ss")

(export
  http-weave-compound-autotuner-metrics
  reset-http-weave-compound-autotuner-metrics!
  execute-http-weave-compound-autotuner-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwca-tel-slots+
  '((tape-requests . 0) (tape-admitted . 1) (tape-rejected . 2)
    (autotune-requests . 3) (autotune-admitted . 4) (autotune-rejected . 5)
    (exact32-fallbacks . 6) (premise-short-circuits . 7)))

(def %hwca-sink
  (make-still-telemetry-sink
    8 '(hwca-t-req hwca-t-adm hwca-t-rej hwca-a-req
        hwca-a-adm hwca-a-rej hwca-ex32 hwca-pshort)))

(def (%hwca-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %hwca-sink slot delta))
  (void))

(def (%hwca-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwca-sink slot))) s))

(def (reset-http-weave-compound-autotuner-metrics!) => :void
  (telemetry-sink-reset! %hwca-sink) (void))

(def (http-weave-compound-autotuner-metrics) => :list
  (map (lambda (p) (cons (car p) (%hwca-tel-ref (cdr p)))) +hwca-tel-slots+))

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
    (stw-t.make-spec-tree-branch-node 4  3 2 #f dep 104 65536 4096 10)
    (stw-t.make-spec-tree-branch-node 5  1 2 #f dep 105 65536 4096 15)))

(def (%build-peers tenant dep pl)
  (let ((tb5-qps (%fx (%hg pl "tb5_requested_qps") 14)))
    (list
      (efs.make-fabric-peer-transfer "apple-m-tb5-host" 'tb5 tenant 'hybrid-ssm 'bucket1-lemma tb5-qps 64 32768 dred-epoch: dep)
      (efs.make-fabric-peer-transfer "linux-rocev2-host" 'rocev2 tenant 'gqa-moe 'bucket1-lemma 0 64 32768 dred-epoch: dep)
      (efs.make-fabric-peer-transfer "ascend-hixl-host" 'hixl tenant 'mla-moe 'bucket3-failover-cut 0 2048 131072 dred-epoch: dep))))

(def (execute-http-weave-compound-autotuner-ingress! (mode : :symbol) pl meta)
  (%with-proof-cap
    (lambda ()
      (case mode
        ((weave-superblock-tape-bridge)
         (%hwca-tel! 0 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwca-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_superblock_tape_bridge")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring    (if (command-ring? (%hg pl "command_ring"))
                             (:- (%hg pl "command_ring") command-ring)
                             (create-command-ring 64)))
                  (backend (%sym (%hg pl "backend") 'metal))
                  (wdom    (%fx (%hg pl "wave_domain") 1))
                  (dep     (%fx (%hg pl "dred_epoch") 5))
                  (cbs     (%fx (%hg pl "requested_command_buffers") 1))
                  (bars    (%fx (%hg pl "requested_sync_barriers") 0))
                  (pages   (%build-pages))
                  (brs     (%build-branches dep)))
             (let-values (((vq-idx w-flat hq) (%build-vq)))
               (let* ((sg-pk  (sg.pack-scatter-gather-descriptor! ring backend wdom dep 1 6 pages))
                      (vce-pk (vce.pack-vocab-centroid-epilogue-descriptor! ring backend wdom dep 6 vq-idx w-flat hq))
                      (wf-fr  (wfl.lower-persistent-wavefront-epilogue-frame! ring backend wdom dep 6 sg-pk vce-pk))
                      (stw-fr (stw.lower-spec-tree-wave-frame! ring backend wdom dep sg-pk wf-fr brs))
                      (plan   (stb.compile-superblock-command-tape!
                                ring backend wdom dep wf-fr stw-fr
                                requested-command-buffers: cbs
                                requested-sync-barriers: bars))
                      (vok?   (and (stb-t.superblock-command-tape-plan-admitted? plan)
                                   (stb.verify-superblock-command-tape plan ring wdom dep))))
                 (if vok? (%hwca-tel! 1 1) (%hwca-tel! 2 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_superblock_tape_bridge")
                     ("admitted" . ,vok?)
                     ("verdict_tag" . ,(symbol->string (stb-t.superblock-command-tape-plan-verdict-tag plan)))
                     ("command_buffers_emitted" . ,(stb-t.superblock-command-tape-plan-command-buffers-emitted plan))
                     ("host_sync_barriers" . ,(stb-t.superblock-command-tape-plan-host-sync-barriers plan))
                     ("interstage_hbm_spill_bytes" . ,(stb-t.superblock-command-tape-plan-interstage-hbm-spill-bytes plan))
                     ("tape_record_count" . ,(stb-t.superblock-command-tape-plan-tape-record-count plan))
                     ("tape_byte_length" . ,(stb-t.superblock-command-tape-plan-tape-byte-length plan))
                     ("shannon_tape_gain" . ,(stb-t.superblock-command-tape-plan-shannon-tape-gain plan))))
                 (values (symbol->string (stb-t.superblock-command-tape-plan-verdict-tag plan))
                         (if vok? "stop" "superblock_tape_bridge_rejected")
                         1 768 (if vok? 32768 0) meta))))))

        ((weave-compound-shannon-autotune)
         (%hwca-tel! 3 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwca-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_compound_shannon_autotune")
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
                  (obs     (make-compound-telemetry-observation
                             (%fx (%hg pl "observed_entropy_mbits") 1400)
                             (%fx (%hg pl "confidence_margin_ppm") 320000)
                             (%fx (%hg pl "per_op_cb_overhead_us") 36)
                             (%fx (%hg pl "dense_vocab_scan_bytes") 262144)
                             (not (eq? (%hg pl "zero_ulp_parity_ok" #t) #f))
                             (eq? (%hg pl "sub_shannon_spoof_claim") #t)))
                  (brs     (%build-branches dep))
                  (reqs    (list (sfr-t.make-spec-forest-tenant-request tenant wdom tau dep brs)
                                 (sfr-t.make-spec-forest-tenant-request "tenant-rogue" 99 tau dep brs)))
                  (tp      (wfo-t.make-thermal-pressure-telemetry
                             (%fx (%hg pl "node_temp_c") 68) 82
                             (%fx (%hg pl "hbm_used_pct") 60) 80 92 0
                             'champ-v1 'champ-v2 #f 900 620)))
             (let-values (((vq-idx w-flat hq) (%build-vq)))
               (let* ((rc   (router-autotune-compound-shannon-operating-point!
                              ring backend tenant wdom dep tau obs reqs tp
                              (%build-pages) (%build-peers tenant dep pl) vq-idx w-flat hq
                              allow-risk-overdraft?: (eq? (%hg pl "allow_risk_overdraft") #t)
                              requested-command-buffers: (%fx (%hg pl "requested_command_buffers") 1)
                              requested-sync-barriers: (%fx (%hg pl "requested_sync_barriers") 0)))
                      (adm? (compound-shannon-autotune-receipt-admitted? rc))
                      (eb   (compound-shannon-autotune-receipt-compound-effective-bytes rc))
                      (mb   (compound-shannon-autotune-receipt-unoptimized-multi-cb-bytes rc)))
                 (if adm? (%hwca-tel! 4 1) (%hwca-tel! 5 1))
                 (when (compound-shannon-autotune-receipt-exact-lossless-fallback? rc) (%hwca-tel! 6 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_compound_shannon_autotune")
                     ("admitted" . ,adm?)
                     ("verdict_tag" . ,(symbol->string (compound-shannon-autotune-receipt-verdict-tag rc)))
                     ("cegar_bitplane_regime" . ,(symbol->string (compound-shannon-autotune-receipt-cegar-bitplane-regime rc)))
                     ("bitplane_active_planes" . ,(compound-shannon-autotune-receipt-bitplane-active-planes rc))
                     ("exact_lossless_fallback" . ,(compound-shannon-autotune-receipt-exact-lossless-fallback? rc))
                     ("admitted_risk_mnats" . ,(compound-shannon-autotune-receipt-admitted-risk-mnats rc))
                     ("remaining_risk_mnats" . ,(compound-shannon-autotune-receipt-remaining-risk-mnats rc))
                     ("risk_ledger_conserved" . ,(compound-shannon-autotune-receipt-risk-ledger-conserved? rc))
                     ("command_buffers_emitted" . ,(compound-shannon-autotune-receipt-command-buffers-emitted rc))
                     ("host_sync_barriers" . ,(compound-shannon-autotune-receipt-host-sync-barriers rc))
                     ("compound_shannon_gain" . ,(compound-shannon-autotune-receipt-compound-shannon-gain rc))))
                 (values (symbol->string (compound-shannon-autotune-receipt-verdict-tag rc))
                         (if adm? "stop" "compound_shannon_autotuner_rejected")
                         1 (fxmax 256 eb) (if adm? (fxmax 0 (fx- mb eb)) 0) meta))))))
        (else
         (hash-put! meta "ingress_mode" "unsupported")
         (values "" "unsupported_compound_autotuner_mode" 0 0 0 meta))))))

;; Self-register into `O(1)` `weave-mode-dispatch-registry` — ZERO edits to prior `weave-*-ingress.ss`!
(register-http-weave-ingress-mode!
  "weave_superblock_tape_bridge" 'weave-superblock-tape-bridge
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-compound-autotuner-ingress!)
(register-http-weave-ingress-mode!
  "weave_compound_shannon_autotune" 'weave-compound-shannon-autotune
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-compound-autotuner-ingress!)
