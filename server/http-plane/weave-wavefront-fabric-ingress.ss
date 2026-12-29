;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-wavefront-fabric-ingress
;;; Plane:     Server.HttpPlane (Pure-Scheme Consumer of `Router.wavefront-fabric-orchestrator`
;;;            and down-dispatched `Kernel.bitplane-dma` `+wavefront-epilogue-lowering` via
;;;            explicit `prefix-in`; `< 400 LOC`, `0` C/FFI, `0` raw OS mutexes).
;;;
;;; Live OpenAI/HTTP Wire Closure for:
;;;   1. `weave_wavefront_epilogue_lower`: Persistent tri-silicon (`Metal 3 / CUDA / Ascend`)
;;;      `256B` GF(2) `rotl60`-sealed unified wavefront epilogue lowering (`0B` inter-stage
;;;      HBM spill, SRAM budget fail-closed guard, `0-ULP` parity, `W_wf < W_unfused`);
;;;   2. `weave_wavefront_fabric_orchestrate`: Multi-host quiescent wavefront champion swap
;;;      (`0` mid-wave torn reads), thermal/memory-pressure graceful tier downgrade
;;;      (`S2 -> S1 -> S0`, `Zone-0` pin immunity), and `TB5 <= 10-QP` / `RoCEv2` / `HIXL`
;;;      coupled orchestration with `[-2*eps_hw, 2*eps_hw]` honest tie quarantine.

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index
                 vocab-quotient-build-index)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/types wfl-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering wfl.)
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects efs.)
        :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types
        :tao3k/kontinuum/router/wavefront-fabric-orchestrator/objects
        "./weave-spec-forest-risk-ingress.ss")

(export
  http-weave-wavefront-fabric-metrics
  reset-http-weave-wavefront-fabric-metrics!
  weave-wavefront-fabric-payload
  weave-wavefront-fabric-zero-gpu-ready?
  execute-http-weave-wavefront-fabric-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(def +hwwf-tel-slots+
  '((lower-requests . 0) (lower-admitted . 1) (lower-rejected . 2)
    (orch-requests . 3) (orch-admitted . 4) (orch-rejected . 5)
    (quiescent-swaps . 6) (premise-short-circuits . 7)))

(def %hwwf-sink
  (make-still-telemetry-sink
    8 '(hwwf-l-req hwwf-l-adm hwwf-l-rej hwwf-o-req
        hwwf-o-adm hwwf-o-rej hwwf-swap hwwf-pshort)))

(def (%hwwf-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %hwwf-sink slot delta))
  (void))

(def (%hwwf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwwf-sink slot))) s))

(def (reset-http-weave-wavefront-fabric-metrics!) => :void
  (telemetry-sink-reset! %hwwf-sink) (void))

(def (http-weave-wavefront-fabric-metrics) => :list
  (map (lambda (p) (cons (car p) (%hwwf-tel-ref (cdr p)))) +hwwf-tel-slots+))

(def (%hg tbl k (d #f)) (if (hash-table? tbl) (hash-ref tbl k d) d))
(def (%fx v d) (if (fixnum? v) v (if (integer? v) (inexact->exact v) d)))
(def (%str v d) (if (string? v) v d))
(def (%sym v d) (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else d)))
(def (%put*! h kvs) (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) kvs))

(def (%with-proof-cap thunk)
  (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability) thunk))

(def (%build-http-vq-fixture)
  (let* ((V 256) (H 32) (K-hot 16) (G 24)
         (w-flat (make-f32vector (fx* V H) 0.0))
         (hq     (make-f32vector H 0.0))
         (hot    (let lp ((i 0) (acc '())) (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
    (let vlp ((v 0))
      (when (fx< v V)
        (let ((ax (if (fx< v K-hot) (fxmodulo v 8) (fx+ 8 (fxmodulo v 16)))))
          (f32vector-set! w-flat (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.5 1.1))
          (vlp (fx+ v 1)))))
    (f32vector-set! hq 0 3.4)
    (values (vocab-quotient-build-index w-flat V H hot G (fx* H 4)) w-flat hq)))

(def (%build-http-sg-pages)
  (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
        (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #t 4096)
        (sg.make-super32-page-dma-request 3 #f #t 1024 3072 #f 8192)))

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
        0 2048 131072 dred-epoch: min-dep)
      (efs.make-fabric-peer-transfer
        "cross-silicon-honest-tie" 'rocev2 tenant 'jepa-world 'bucket1-lemma
        0 64 32768
        claimed-margin-milli: 1024 reference-margin-milli: 1000 eps-hw-milli: 15
        dred-epoch: min-dep))))

(def (weave-wavefront-fabric-payload req-obj)
  (cond
    ((not (hash-table? req-obj)) (values #f #f))
    ((hash-table? (%hg req-obj "weave_wavefront_epilogue_lower"))
     (values 'weave-wavefront-epilogue-lower (%hg req-obj "weave_wavefront_epilogue_lower")))
    ((hash-table? (%hg req-obj "weave_wavefront_fabric_orchestrate"))
     (values 'weave-wavefront-fabric-orchestrate (%hg req-obj "weave_wavefront_fabric_orchestrate")))
    ((equal? (%hg req-obj "mode") "weave_wavefront_epilogue_lower")
     (values 'weave-wavefront-epilogue-lower req-obj))
    ((equal? (%hg req-obj "mode") "weave_wavefront_fabric_orchestrate")
     (values 'weave-wavefront-fabric-orchestrate req-obj))
    (else (weave-spec-forest-risk-payload req-obj))))

(def (weave-wavefront-fabric-zero-gpu-ready? (mode : :t) pl) => :boolean
  (if (or (and (memq mode '(weave-wavefront-epilogue-lower weave-wavefront-fabric-orchestrate))
               (eq? (%hg pl "premise_refuted") #t))
          (weave-spec-forest-risk-zero-gpu-ready? mode pl))
    #t #f))

(def (execute-http-weave-wavefront-fabric-ingress!
       (mode : :symbol) pl meta)
  (%with-proof-cap
    (lambda ()
      (case mode
        ((weave-wavefront-epilogue-lower)
         (%hwwf-tel! 0 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwwf-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_wavefront_epilogue_lower")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring    (if (command-ring? (%hg pl "command_ring"))
                             (:- (%hg pl "command_ring") command-ring)
                             (create-command-ring 64)))
                  (backend (%sym (%hg pl "backend") 'metal))
                  (wdom    (%fx (%hg pl "wave_domain") 1))
                  (dep     (%fx (%hg pl "dred_epoch") 5))
                  (m-rows  (%fx (%hg pl "active_m_rows") 8))
                  (sram    (%fx (%hg pl "hardware_sram_cap_bytes") 262144))
                  (spill   (%fx (%hg pl "requested_interstage_spill_bytes") 0))
                  (pages   (%build-http-sg-pages)))
             (let-values (((vq-idx w-flat hq) (%build-http-vq-fixture)))
               (let* ((sg-pk  (sg.pack-scatter-gather-descriptor! ring backend wdom dep 1 m-rows pages))
                      (vce-pk (vce.pack-vocab-centroid-epilogue-descriptor! ring backend wdom dep m-rows vq-idx w-flat hq))
                      (fr     (wfl.lower-persistent-wavefront-epilogue-frame!
                                ring backend wdom dep m-rows sg-pk vce-pk
                                hardware-sram-cap-bytes: sram
                                requested-interstage-spill-bytes: spill))
                      (vok?   (and (wfl-t.wavefront-epilogue-frame-admitted? fr)
                                   (wfl.verify-wavefront-epilogue-frame fr ring wdom dep)))
                      (wfb    (wfl-t.wavefront-epilogue-frame-wavefront-dram-bytes fr))
                      (unfb   (wfl-t.wavefront-epilogue-frame-unfused-host-loop-bytes fr)))
                 (if vok? (%hwwf-tel! 1 1) (%hwwf-tel! 2 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_wavefront_epilogue_lower")
                     ("admitted" . ,vok?)
                     ("verdict_tag" . ,(symbol->string (wfl-t.wavefront-epilogue-frame-verdict-tag fr)))
                     ("backend" . ,(symbol->string (wfl-t.wavefront-epilogue-frame-backend fr)))
                     ("wave_path" . ,(symbol->string (wfl-t.wavefront-epilogue-frame-wave-path fr)))
                     ("interstage_hbm_spill_bytes" . ,(wfl-t.wavefront-epilogue-frame-interstage-hbm-spill-bytes fr))
                     ("required_sram_bytes" . ,(wfl-t.wavefront-epilogue-frame-required-sram-bytes fr))
                     ("hardware_sram_cap_bytes" . ,(wfl-t.wavefront-epilogue-frame-hardware-sram-cap-bytes fr))
                     ("sram_within_budget" . ,(wfl-t.wavefront-epilogue-frame-sram-within-budget? fr))
                     ("zero_ulp_parity_certified" . ,(wfl-t.wavefront-epilogue-frame-zero-ulp-parity-certified? fr))
                     ("wavefront_dram_bytes" . ,wfb)
                     ("unfused_host_loop_bytes" . ,unfb)
                     ("shannon_wavefront_gain" . ,(wfl-t.wavefront-epilogue-frame-shannon-wavefront-gain fr))))
                 (values (symbol->string (wfl-t.wavefront-epilogue-frame-verdict-tag fr))
                         (if vok? "stop" "wavefront_epilogue_lowering_rejected")
                         1 256 (if vok? (fxmax 0 (fx- unfb wfb)) 0) meta))))))

        ((weave-wavefront-fabric-orchestrate)
         (%hwwf-tel! 3 1)
         (if (eq? (%hg pl "premise_refuted") #t)
           (begin
             (%hwwf-tel! 7 1)
             (%put*! meta '(("ingress_mode" . "weave_wavefront_fabric_orchestrate")
                            ("admitted" . #f) ("premise_short_circuited" . #t)))
             (values "[]" "premise_refuted_short_circuit" 0 0 65536 meta))
           (let* ((ring    (if (command-ring? (%hg pl "command_ring"))
                             (:- (%hg pl "command_ring") command-ring)
                             (create-command-ring 64)))
                  (backend (%sym (%hg pl "backend") 'metal))
                  (tenant  (%str (%hg pl "tenant_id") "tenant-default"))
                  (wdom    (%fx (%hg pl "wave_domain") 1))
                  (min-dep (%fx (%hg pl "min_dred_epoch") 5))
                  (m-rows  (%fx (%hg pl "active_m_rows") 16))
                  (temp-c  (%fx (%hg pl "node_temp_c") 68))
                  (hbm-pct (%fx (%hg pl "hbm_used_pct") 60))
                  (infl    (%fx (%hg pl "inflight_waves") 0))
                  (cur-ch  (%sym (%hg pl "current_champion_id") 'champ-v1))
                  (cand-ch (%sym (%hg pl "candidate_champion_id") 'champ-v2))
                  (c-quar? (eq? (%hg pl "candidate_quarantined") #t))
                  (cur-en  (%fx (%hg pl "current_energy_uj") 900))
                  (cand-en (%fx (%hg pl "candidate_energy_uj") 620))
                  (ocert   (if (eq? (%hg pl "outward_rounding_certified" #t) #f) #f #t))
                  (z0-ev?  (eq? (%hg pl "allow_zone0_evict") #t))
                  (fmid?   (eq? (%hg pl "force_midwave_swap") #t))
                  (tp      (make-thermal-pressure-telemetry
                             temp-c 82 hbm-pct 80 92 infl cur-ch cand-ch c-quar? cur-en cand-en))
                  (pages   (%build-http-sg-pages))
                  (peers   (%build-http-peers tenant min-dep pl)))
             (let-values (((vq-idx w-flat hq) (%build-http-vq-fixture)))
               (let* ((rc   (router-orchestrate-wavefront-fabric!
                              ring backend tenant wdom min-dep m-rows tp pages peers vq-idx w-flat hq
                              outward-rounding-certified?: ocert
                              allow-zone0-evict?: z0-ev?
                              force-midwave-swap?: fmid?))
                      (adm? (wavefront-fabric-orchestration-receipt-admitted? rc))
                      (wb   (wavefront-fabric-orchestration-receipt-orchestrated-wire-bytes rc))
                      (db   (wavefront-fabric-orchestration-receipt-dense-baseline-bytes rc)))
                 (if adm? (%hwwf-tel! 4 1) (%hwwf-tel! 5 1))
                 (when (wavefront-fabric-orchestration-receipt-quiescent-swap-executed? rc)
                   (%hwwf-tel! 6 1))
                 (%put*! meta
                   `(("ingress_mode" . "weave_wavefront_fabric_orchestrate")
                     ("admitted" . ,adm?)
                     ("verdict_tag" . ,(symbol->string (wavefront-fabric-orchestration-receipt-verdict-tag rc)))
                     ("effective_tier" . ,(symbol->string (wavefront-fabric-orchestration-receipt-effective-tier rc)))
                     ("tier_downgraded" . ,(wavefront-fabric-orchestration-receipt-tier-downgraded? rc))
                     ("zone0_local_pin_preserved" . ,(wavefront-fabric-orchestration-receipt-zone0-local-pin-preserved? rc))
                     ("quiescent_swap_executed" . ,(wavefront-fabric-orchestration-receipt-quiescent-swap-executed? rc))
                     ("midwave_torn_reads" . ,(wavefront-fabric-orchestration-receipt-midwave-torn-reads rc))
                     ("active_champion_id" . ,(symbol->string (wavefront-fabric-orchestration-receipt-active-champion-id rc)))
                     ("interstage_hbm_spill_bytes" . ,(wavefront-fabric-orchestration-receipt-interstage-hbm-spill-bytes rc))
                     ("tb5_active_uc_qps" . ,(wavefront-fabric-orchestration-receipt-tb5-active-uc-qps rc))
                     ("tb5_deflected_qps" . ,(wavefront-fabric-orchestration-receipt-tb5-deflected-qps rc))
                     ("tb5_qp_cap_respected" . ,(wavefront-fabric-orchestration-receipt-tb5-qp-cap-respected? rc))
                     ("honest_false_slashes" . ,(wavefront-fabric-orchestration-receipt-honest-false-slashes rc))
                     ("orchestrated_wire_bytes" . ,wb)
                     ("dense_baseline_bytes" . ,db)
                     ("shannon_orchestrator_gain" . ,(wavefront-fabric-orchestration-receipt-shannon-orchestrator-gain rc))))
                 (values (symbol->string (wavefront-fabric-orchestration-receipt-verdict-tag rc))
                         (if adm? "stop" "wavefront_fabric_orchestrator_rejected")
                         1 (fxmax 256 wb) (if adm? (fxmax 0 (fx- db wb)) 0) meta))))))

        (else
         (execute-http-weave-spec-forest-risk-ingress! mode pl meta))))))

(register-http-weave-ingress-mode!
  "weave_wavefront_epilogue_lower" 'weave-wavefront-epilogue-lower
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-wavefront-fabric-ingress!)
(register-http-weave-ingress-mode!
  "weave_wavefront_fabric_orchestrate" 'weave-wavefront-fabric-orchestrate
  (lambda (_m pl) (eq? (%hg pl "premise_refuted") #t))
  execute-http-weave-wavefront-fabric-ingress!)
