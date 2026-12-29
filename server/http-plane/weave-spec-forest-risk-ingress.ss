;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-spec-forest-risk-ingress
;;; Plane:     Server.HttpPlane (Pure-Scheme Consumer of `Router.spec-forest-risk-governor`
;;;            and `Kernel.bitplane-dma` `+spec-tree-wave-lowering` via explicit `prefix-in`;
;;;            `< 400 LOC`, `0` C/FFI, `0` raw OS mutexes).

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
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects efs.)
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types wfo-t.)
        :tao3k/kontinuum/router/spec-forest-risk-governor/types
        :tao3k/kontinuum/router/spec-forest-risk-governor/objects
        "./weave-mode-dispatch-registry.ss")

(export
  (import: "./weave-mode-dispatch-registry.ss")
  http-weave-spec-forest-risk-metrics
  reset-http-weave-spec-forest-risk-metrics!
  weave-spec-forest-risk-payload
  weave-spec-forest-risk-zero-gpu-ready?
  execute-http-weave-spec-forest-risk-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwsf-tel-slots+
  '((lower-requests . 0) (lower-admitted . 1) (lower-rejected . 2)
    (govern-requests . 3) (govern-admitted . 4) (govern-rejected . 5)
    (exact-fallbacks . 6) (premise-short-circuits . 7)))

(def %hwsf-sink
  (make-still-telemetry-sink
    8 '(hwsf-l-req hwsf-l-adm hwsf-l-rej hwsf-g-req
        hwsf-g-adm hwsf-g-rej hwsf-fb hwsf-pshort)))

(def (%hwsf-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %hwsf-sink slot delta))
  (void))

(def (%hwsf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwsf-sink slot))) s))

(def (reset-http-weave-spec-forest-risk-metrics!) => :void
  (telemetry-sink-reset! %hwsf-sink) (void))

(def (http-weave-spec-forest-risk-metrics) => :list
  (map (lambda (p) (cons (car p) (%hwsf-tel-ref (cdr p)))) +hwsf-tel-slots+))

(def (%hg tbl k (d #f)) (if (hash-table? tbl) (hash-ref tbl k d) d))
(def (%fx v d) (if (fixnum? v) v (if (integer? v) (inexact->exact v) d)))
(def (%str v d) (if (string? v) v d))
(def (%sym v d) (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else d)))
(def (%put*! h kvs) (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) kvs))

(def (%with-proof-cap thunk)
  (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability) thunk))

(def (%build-http-vq)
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

(def (%build-http-pages)
  (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
        (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #t 4096)))

(def (%build-http-branches dep pl)
  (if (eq? (%hg pl "inject_topo_violation") #t)
    (list (stw-t.make-spec-tree-branch-node 2 1 1 #f dep 102 65536 4096 15)
          (stw-t.make-spec-tree-branch-node 1 -1 0 #f dep 101 65536 4096 15))
    (list
      (stw-t.make-spec-tree-branch-node 0 -1 0 #f dep 100 65536 4096 20)
      (stw-t.make-spec-tree-branch-node 1  0 1 #f dep 101 65536 4096 35)
      (stw-t.make-spec-tree-branch-node 2  0 1 #f dep 102 65536 4096 40)
      (stw-t.make-spec-tree-branch-node 3  0 1 #t dep 103 65536 4096 15)
      (stw-t.make-spec-tree-branch-node 4  3 2 #f dep 104 65536 4096 10)
      (stw-t.make-spec-tree-branch-node 5  1 2 #f dep 105 65536 4096 30))))

(def (%build-http-peers tenant min-dep pl)
  (let ((tb5-qps (%fx (%hg pl "tb5_requested_qps") 14)))
    (list
      (efs.make-fabric-peer-transfer
        "apple-m-tb5-host" 'tb5 tenant 'hybrid-ssm 'bucket1-lemma
        tb5-qps 64 32768 dred-epoch: min-dep)
      (efs.make-fabric-peer-transfer
        "linux-rocev2-host" 'rocev2 tenant 'gqa-moe 'bucket1-lemma
        0 64 32768 dred-epoch: min-dep)
      (efs.make-fabric-peer-transfer
        "ascend-hixl-host" 'hixl tenant 'mla-moe 'bucket3-failover-cut
        0 2048 131072 dred-epoch: min-dep))))

(def (weave-spec-forest-risk-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hg req-obj "weave_spec_tree_wave_lower"))
     (values 'weave-spec-tree-wave-lower (%hg req-obj "weave_spec_tree_wave_lower")))
    ((hash-table? (%hg req-obj "weave_spec_forest_risk_govern"))
     (values 'weave-spec-forest-risk-govern (%hg req-obj "weave_spec_forest_risk_govern")))
    ((equal? (%hg req-obj "mode") "weave_spec_tree_wave_lower")
     (values 'weave-spec-tree-wave-lower req-obj))
    ((equal? (%hg req-obj "mode") "weave_spec_forest_risk_govern")
     (values 'weave-spec-forest-risk-govern req-obj))
    (else (lookup-http-weave-registered-payload req-obj))))

(def (weave-spec-forest-risk-zero-gpu-ready? (mode : :t) pl) => :boolean
  (if (or (and (memq mode '(weave-spec-tree-wave-lower weave-spec-forest-risk-govern))
               (eq? (%hg pl "premise_refuted") #t))
          (probe-http-weave-registered-zero-gpu-ready? mode pl))
    #t #f))

(def (execute-http-weave-spec-forest-risk-ingress! (mode : :symbol) pl meta)
  (%with-proof-cap
    (lambda ()
      (case mode
        ((weave-spec-tree-wave-lower)
         (%hwsf-tel! 0 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwsf-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_spec_tree_wave_lower")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring    (if (command-ring? (%hg pl "command_ring"))
                             (:- (%hg pl "command_ring") command-ring)
                             (create-command-ring 64)))
                  (backend (%sym (%hg pl "backend") 'metal))
                  (wdom    (%fx (%hg pl "wave_domain") 1))
                  (dep     (%fx (%hg pl "dred_epoch") 5))
                  (sram    (%fx (%hg pl "hardware_sram_cap_bytes") 262144))
                  (spill   (%fx (%hg pl "requested_interstage_spill_bytes") 0))
                  (allow-r (eq? (%hg pl "allow_refuted_branch_emit") #t))
                  (pages   (%build-http-pages))
                  (brs     (%build-http-branches dep pl)))
             (let-values (((vq-idx w-flat hq) (%build-http-vq)))
               (let* ((sg-pk  (sg.pack-scatter-gather-descriptor! ring backend wdom dep 1 6 pages))
                      (vce-pk (vce.pack-vocab-centroid-epilogue-descriptor! ring backend wdom dep 6 vq-idx w-flat hq))
                      (wf-fr  (wfl.lower-persistent-wavefront-epilogue-frame! ring backend wdom dep 6 sg-pk vce-pk))
                      (fr     (stw.lower-spec-tree-wave-frame!
                                ring backend wdom dep sg-pk wf-fr brs
                                hardware-sram-cap-bytes: sram
                                requested-interstage-spill-bytes: spill
                                allow-refuted-branch-emit?: allow-r))
                      (vok?   (and (stw-t.spec-tree-wave-frame-admitted? fr)
                                   (stw.verify-spec-tree-wave-frame fr ring wdom dep)))
                      (shb    (stw-t.spec-tree-wave-frame-shared-wave-dram-bytes fr))
                      (unb    (stw-t.spec-tree-wave-frame-unshared-branch-dram-bytes fr)))
                 (if vok? (%hwsf-tel! 1 1) (%hwsf-tel! 2 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_spec_tree_wave_lower")
                     ("admitted" . ,vok?)
                     ("verdict_tag" . ,(symbol->string (stw-t.spec-tree-wave-frame-verdict-tag fr)))
                     ("emitted_branches" . ,(stw-t.spec-tree-wave-frame-emitted-branches fr))
                     ("pruned_refuted_branches" . ,(stw-t.spec-tree-wave-frame-pruned-refuted-branches fr))
                     ("refuted_branch_waves_emitted" . ,(stw-t.spec-tree-wave-frame-refuted-branch-waves-emitted fr))
                     ("topo_order_violations" . ,(stw-t.spec-tree-wave-frame-topo-order-violations fr))
                     ("interstage_hbm_spill_bytes" . ,(stw-t.spec-tree-wave-frame-interstage-hbm-spill-bytes fr))
                     ("shared_wave_dram_bytes" . ,shb)
                     ("unshared_branch_dram_bytes" . ,unb)
                     ("shannon_tree_gain" . ,(stw-t.spec-tree-wave-frame-shannon-tree-gain fr))))
                 (values (symbol->string (stw-t.spec-tree-wave-frame-verdict-tag fr))
                         (if vok? "stop" "spec_tree_wave_lowering_rejected")
                         1 256 (if vok? (fxmax 0 (fx- unb shb)) 0) meta))))))

        ((weave-spec-forest-risk-govern)
         (%hwsf-tel! 3 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwsf-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_spec_forest_risk_govern")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring    (if (command-ring? (%hg pl "command_ring"))
                             (:- (%hg pl "command_ring") command-ring)
                             (create-command-ring 64)))
                  (backend (%sym (%hg pl "backend") 'metal))
                  (tenant  (%str (%hg pl "tenant_id") "tenant-alpha"))
                  (wdom    (%fx (%hg pl "wave_domain") 1))
                  (min-dep (%fx (%hg pl "min_dred_epoch") 5))
                  (tau     (%fx (%hg pl "tau_cert_mnats") 105))
                  (over?   (eq? (%hg pl "allow_risk_overdraft") #t))
                  (xten?   (eq? (%hg pl "allow_cross_tenant_merge") #t))
                  (brs     (%build-http-branches min-dep pl))
                  (reqs    (list (make-spec-forest-tenant-request tenant wdom tau min-dep brs)
                                 (make-spec-forest-tenant-request "tenant-rogue" 99 tau min-dep brs)))
                  (tp      (wfo-t.make-thermal-pressure-telemetry
                             (%fx (%hg pl "node_temp_c") 68) 82
                             (%fx (%hg pl "hbm_used_pct") 60) 80 92
                             (%fx (%hg pl "inflight_waves") 0)
                             'champ-v1 'champ-v2 #f 900 620))
                  (pages   (%build-http-pages))
                  (peers   (%build-http-peers tenant min-dep pl)))
             (let-values (((vq-idx w-flat hq) (%build-http-vq)))
               (let* ((rc   (router-govern-spec-forest-risk!
                              ring backend tenant wdom min-dep tau reqs tp pages peers vq-idx w-flat hq
                              allow-risk-overdraft?: over?
                              allow-cross-tenant-merge?: xten?))
                      (adm? (spec-forest-risk-receipt-admitted? rc))
                      (wb   (spec-forest-risk-receipt-governed-wire-bytes rc))
                      (db   (spec-forest-risk-receipt-unshared-dense-bytes rc)))
                 (if adm? (%hwsf-tel! 4 1) (%hwsf-tel! 5 1))
                 (%hwsf-tel! 6 (spec-forest-risk-receipt-exact-fallback-branches rc))
                 (%put*! meta
                   `(("ingress_mode" . "weave_spec_forest_risk_govern")
                     ("admitted" . ,adm?)
                     ("verdict_tag" . ,(symbol->string (spec-forest-risk-receipt-verdict-tag rc)))
                     ("tau_cert_mnats" . ,(spec-forest-risk-receipt-tau-cert-mnats rc))
                     ("admitted_risk_mnats" . ,(spec-forest-risk-receipt-admitted-risk-mnats rc))
                     ("remaining_risk_mnats" . ,(spec-forest-risk-receipt-remaining-risk-mnats rc))
                     ("risk_ledger_conserved" . ,(spec-forest-risk-receipt-risk-ledger-conserved? rc))
                     ("exact_fallback_branches" . ,(spec-forest-risk-receipt-exact-fallback-branches rc))
                     ("cross_tenant_blocked" . ,(spec-forest-risk-receipt-cross-tenant-blocked rc))
                     ("cross_tenant_branch_leaks" . ,(spec-forest-risk-receipt-cross-tenant-branch-leaks rc))
                     ("emitted_branches" . ,(spec-forest-risk-receipt-emitted-branches rc))
                     ("pruned_refuted_branches" . ,(spec-forest-risk-receipt-pruned-refuted-branches rc))
                     ("effective_tier" . ,(symbol->string (spec-forest-risk-receipt-effective-tier rc)))
                     ("zone0_local_pin_preserved" . ,(spec-forest-risk-receipt-zone0-local-pin-preserved? rc))
                     ("tb5_active_uc_qps" . ,(spec-forest-risk-receipt-tb5-active-uc-qps rc))
                     ("tb5_deflected_qps" . ,(spec-forest-risk-receipt-tb5-deflected-qps rc))
                     ("shannon_forest_gain" . ,(spec-forest-risk-receipt-shannon-forest-gain rc))))
                 (values (symbol->string (spec-forest-risk-receipt-verdict-tag rc))
                         (if adm? "stop" "spec_forest_risk_governor_rejected")
                         1 (fxmax 256 wb) (if adm? (fxmax 0 (fx- db wb)) 0) meta))))))

        (else
         (dispatch-http-weave-registered-ingress! mode pl meta))))))

(register-http-weave-ingress-mode!
  "weave_spec_tree_wave_lower" 'weave-spec-tree-wave-lower
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-spec-forest-risk-ingress!)
(register-http-weave-ingress-mode!
  "weave_spec_forest_risk_govern" 'weave-spec-forest-risk-govern
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-spec-forest-risk-ingress!)
