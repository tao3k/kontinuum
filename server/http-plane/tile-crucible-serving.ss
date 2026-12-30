;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Turn-Quiescent Tile Crucible HTTP/SSE Serving, Coupled `tile-catalog` Admin &
;;; Homogeneous-Silicon Federated Capsule Control Plane
;;; (`server/http-plane/tile-crucible-serving.ss`).
;;;
;;; Bridges `Kernel.tile-crucible`, `Runtime.config` (`tile-catalog`),
;;; `Server.scheduler-plane` (`crucible-cadence-stage`, `crucible-federated-gossip`),
;;; and `Runtime.evolution` (`quiescent-catalog-coordinator`) onto Kontinuum's
;;; HTTP/1.1 + SSE serving loop with zero raw mutexes and zero mid-turn tears.

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call .cc object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/stage
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/gossip
        :tao3k/kontinuum/server/wire/http-framing
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/route-contract
        "tile-crucible-openapi.ss")

(export
  +tile-crucible-http-presets+
  resolve-tile-crucible-preset
  current-server-quiescent-crucible-coordinator
  install-server-quiescent-crucible-coordinator!
  reset-server-quiescent-crucible-coordinator!
  with-http-quiescent-serving-turn!
  quiescent-turn-unwind-fault-count
  reset-quiescent-turn-unwind-fault-count!
  server-quiescent-crucible-telemetry-hash
  load-tile-crucible-openapi-json
  load-tile-crucible-openapi-hash
  tile-crucible-openapi-digest
  export-tile-crucible-openapi-file!
  make-quiescent-tile-catalog-admin-http-dispatch
  dispatch-tile-crucible-http-route
  (struct-out tile-crucible-http-server)
  start-tile-crucible-http-server!
  stop-tile-crucible-http-server! tile-crucible-serving-fault-count reset-tile-crucible-serving-fault-count!)
(def *tile-crucible-serving-fault-count* (make-atomic-fxbox 0)) (def (tile-crucible-serving-fault-count) => :fixnum (atomic-fxbox-ref *tile-crucible-serving-fault-count* (memory-order acquire))) (def (reset-tile-crucible-serving-fault-count!) => :void (atomic-fxbox-set! *tile-crucible-serving-fault-count* 0 (memory-order release)) (void)) (def (%tile-crucible-serving-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *tile-crucible-serving-fault-count* 1 (memory-order relaxed)) #f)

;; ---------------------------------------------------------------------------
;; 1. Declarative Preset Registry (Including MoE & Stateful CoW GDN Crucibles)
;; ---------------------------------------------------------------------------

(def +tile-crucible-http-presets+
  '(("apple-silicon-combat"      . apple-silicon-combat)
    ("fused-rmsnorm-gemm"        . fused-rmsnorm-gemm)
    ("fused-rmsnorm-swiglu-ffn"  . fused-rmsnorm-swiglu-ffn)
    ("fused-rope-shortlist"      . fused-rope-shortlist)
    ("formal-verified"           . formal-verified)
    ("fused-sparse-moe-gate-up"  . fused-sparse-moe-gate-up)
    ("fused-moe-mega-prefill"    . fused-moe-mega-prefill)
    ("recurrent-gdn-cow-state"   . recurrent-gdn-cow-state)
    ("epistemic-super-attention" . epistemic-super-attention)))

(def (resolve-tile-crucible-preset (name : :string))
  (cond
    ((string=? name "apple-silicon-combat")      AppleSiliconCombatCrucible.)
    ((string=? name "fused-rmsnorm-gemm")        FusedRmsNormGemmCrucible.)
    ((string=? name "fused-rmsnorm-swiglu-ffn")  FusedRmsNormSwiGluFfnCrucible.)
    ((string=? name "fused-rope-shortlist")      FusedRopeShortlistDecodeCrucible.)
    ((string=? name "formal-verified")           FormalVerifiedFusedRmsNormGemmCrucible.)
    ((string=? name "fused-sparse-moe-gate-up")  FusedSparseMoeGateUpCrucible.)
    ((string=? name "fused-moe-mega-prefill")    FusedMoeMegaPrefillCrucible.)
    ((string=? name "recurrent-gdn-cow-state")   RecurrentGdnCowStateCrucible.)
    ((string=? name "epistemic-super-attention") EpistemicSuperAttentionCrucible.)
    (else #f)))

;; ---------------------------------------------------------------------------
;; 2. Unwind-Safe HTTP/SSE Request Turn Quiescent Pinning Boundary
;; ---------------------------------------------------------------------------

(def %quiescent-turn-unwind-faults-box (make-atomic-fxbox 0))

(def (quiescent-turn-unwind-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %quiescent-turn-unwind-faults-box (memory-order acquire)) :fixnum))

(def (reset-quiescent-turn-unwind-fault-count!) => :void
  (atomic-fxbox-set! %quiescent-turn-unwind-faults-box 0 (memory-order release))
  (void))

(def (with-http-quiescent-serving-turn!
       (has-tools? : :boolean)
       (body-fn : :procedure)
       coordinator: (coord-opt #f))
  (let* ((coord       (if (quiescent-catalog-coordinator? coord-opt)
                        coord-opt
                        (current-server-quiescent-crucible-coordinator)))
         (pinned-snap (quiescent-coord-open-turn! coord)))
    (when has-tools?
      (quiescent-coord-stage-tool! coord 1))
    (let ((closed? #f))
      (dynamic-wind
        void
        (lambda ()
          (let ((res (body-fn pinned-snap coord)))
            (unless closed?
              (set! closed? #t)
              (quiescent-coord-close-think! coord)
              (quiescent-coord-close-turn! coord))
            res))
        (lambda ()
          (unless closed?
            (set! closed? #t)
            (with-catch
              (lambda (_e)
                (atomic-fxbox-fetch-add! %quiescent-turn-unwind-faults-box 1 (memory-order relaxed))
                (void))
              (lambda ()
                (quiescent-coord-close-think! coord)
                (quiescent-coord-close-turn! coord)))))))))

;; ---------------------------------------------------------------------------
;; 3. Observability Payload (`/health`, `/metrics`, & `/v1/tile-crucible/telemetry`)
;; ---------------------------------------------------------------------------

(def (%calibration->hash (cal : tile-solver-calibration))
  (hash ("coalesced_narrow_factor" (tile-solver-calibration-coalesced-narrow-factor cal))
        ("zero_shift_factor"       (tile-solver-calibration-zero-shift-factor cal))
        ("fp32_epilogue_factor"    (tile-solver-calibration-fp32-epilogue-factor cal))))

(def (server-quiescent-crucible-telemetry-hash (coord-opt #f))
  (let* ((coord (if (quiescent-catalog-coordinator? coord-opt)
                  coord-opt
                  (current-server-quiescent-crucible-coordinator)))
         (tel   (quiescent-coord-telemetry coord))
         (snap  (quiescent-coord-active-snapshot coord))
         (mach  (.@ snap machine-profile))
         (ops   (.@ mach ops))
         (cal   (.@ ops calibration)))
    (hash ("active_epoch_id"    (.@ tel active-epoch-id))
          ("active_fence_gen"   (.@ tel fence-live-gen))
          ("pinned_fence_gen"   (.@ tel fence-pinned-gen))
          ("active_platform_id" (symbol->string (.@ snap platform-id)))
          ("adaptation_tier"    (symbol->string (.@ mach adaptation-tier)))
          ("artifact_digest"    (.@ snap artifact-digest))
          ("active_op_count"    (length (.@ ops ops)))
          ("promoted_op_count"  (.@ snap promoted-op-count))
          ("quiescent"          (.@ tel quiescent?))
          ("has_pending_staged" (.@ tel has-pending?))
          ("turn_active"        (.@ tel turn-active?))
          ("pinned_waves"       (.@ tel pinned-waves))
          ("fence_think_open"   (.@ tel think-open?))
          ("fence_staged_tools" (.@ tel staged-tools-mask))
          ("fence_safe"         (.@ tel fence-safe?))
          ("immediate_commits"  (.@ tel immediate-commits))
          ("staged_deferrals"   (.@ tel staged-deferrals))
          ("boundary_commits"   (.@ tel boundary-commits))
          ("rollbacks"          (.@ tel rollbacks))
          ("rejected_swaps"     (.@ tel rejected-admissions))
          ("cas_conflicts"      (.@ tel cas-conflicts))
          ("weight_reloads"     (.@ tel weight-reloads))
          ("torn_reads"         (.@ tel torn-reads))
          ("turn_unwind_faults" (quiescent-turn-unwind-fault-count))
          ("openapi_digest"     (tile-crucible-openapi-digest))
          ("solver_calibration" (%calibration->hash cal))
          ("superwave_dispatch_cache" (superwave-dispatch-cache-stats))
          ("available_presets"  (map car +tile-crucible-http-presets+)))))

;; ---------------------------------------------------------------------------
;; 4. Coupled `/v1/admin/config/*` & Turn-Quiescent `tile-catalog` Synchronizer
;; ---------------------------------------------------------------------------

(def (make-quiescent-tile-catalog-admin-http-dispatch rt coordinator: (coord-opt #f))
  (let* ((coord (if (quiescent-catalog-coordinator? coord-opt)
                  coord-opt
                  (current-server-quiescent-crucible-coordinator)))
         (base-dispatch
           (make-dynamic-config-http-dispatch
             rt
             on-domain-change!:
               (lambda (live-rt domain-sym action-sym)
                 (when (eq? live-rt (active-serve-dynamic-config-runtime))
                   (refresh-serve-dynamic-config-cache! live-rt))
                 (when (or (eq? domain-sym 'tile-catalog) (eq? domain-sym 'all))
                   (if (eq? action-sym 'rollback)
                     (let ((swp (quiescent-coord-rollback! coord)))
                       (unless (.@ swp admitted?)
                         (sync-quiescent-crucible-from-config-runtime! live-rt coordinator: coord)))
                     (sync-quiescent-crucible-from-config-runtime! live-rt coordinator: coord)))))))
    (lambda (method path body-str)
      (if (and (string=? method "GET")
               (or (string=? path "/v1/admin/config/tile-catalog/status")
                   (string=? path "/v1/admin/config/operator-catalog/status")))
        (let* ((st  (hash-copy (dynamic-config-active-tile-catalog-status-hash rt)))
               (ok? (hash-get st "ok")))
          (hash-put! st "quiescent_coordinator" (server-quiescent-crucible-telemetry-hash coord))
          (values (if ok? 200 422) "application/json" (json->string st)))
        (base-dispatch method path body-str)))))

;; ---------------------------------------------------------------------------
;; 5. Fail-Closed HTTP/1.1 + SSE Control & Shannon Boundary Route Dispatcher
;; ---------------------------------------------------------------------------

(def %tc-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%tc-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code "application/json" (json->string out))))

(def (%tc-parse-json (body : :string))
  (if (fx= (string-length body) 0)
    (make-hash-table)
    (with-catch
      %tile-crucible-serving-record-fault-false!
      (lambda ()
        (let ((obj (string->json body %tc-json-read-opts)))
          (and (hash-table? obj) obj))))))

(def (%tc-path-has-smuggling? (raw-target : :string)) => :boolean
  (let ((n (string-length raw-target)))
    (or (fx= n 0)
        (not (char=? (string-ref raw-target 0) #\/))
        (let lp ((i 0))
          (if (fx>= i n)
            #f
            (let ((c (string-ref raw-target i))
                  (ci (char->integer (string-ref raw-target i))))
              (cond
                ((or (fx<= ci 32) (fx= ci 127) (char=? c #\\) (char=? c #\#) (char=? c #\%)) #t)
                ((and (char=? c #\.) (fx< (fx+ i 1) n) (char=? (string-ref raw-target (fx+ i 1)) #\.)) #t)
                (else (lp (fx+ i 1))))))))))

(def (%tc-strip-query (raw-target : :string)) => :string
  (let ((n (string-length raw-target)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) raw-target)
        ((char=? (string-ref raw-target i) #\?) (substring raw-target 0 i))
        (else (lp (fx+ i 1)))))))

(def (%tc-nonempty-str-list? xs) => :boolean
  (if (and (list? xs)
           (let lp ((rs xs))
             (or (null? rs)
                 (and (string? (car rs)) (fx> (string-length (car rs)) 0) (lp (cdr rs))))))
    #t
    #f))

(def (%swap-receipt->hash rcpt)
  (let ((snap (.@ rcpt snapshot)))
    (hash ("admitted"          (.@ rcpt admitted?))
          ("outcome"           (symbol->string (.@ rcpt outcome)))
          ("epoch_id"          (.@ rcpt epoch-id))
          ("fence_gen"         (.@ rcpt fence-gen))
          ("selected_route"    (symbol->string (.@ rcpt selected-route)))
          ("platform_id"       (symbol->string (.@ snap platform-id)))
          ("adaptation_tier"   (symbol->string (.@ snap adaptation-tier)))
          ("artifact_digest"   (.@ snap artifact-digest))
          ("promoted_op_count" (.@ snap promoted-op-count))
          ("kv_reusable"       (.@ rcpt kv-reusable?))
          ("weight_reloads"    (.@ rcpt weight-reloads))
          ("torn_reads"        (.@ rcpt torn-reads))
          ("pending"           (.@ rcpt pending?)))))

(def (%handle-crucible-verify-boundary! (body : :string))
  (if (fx= (string-length body) 0)
    (%tc-json-resp #f 400 (hash ("error" "empty_wave_boundary_body")))
    (let ((j (%tc-parse-json body)))
      (if (not (hash-table? j))
        (%tc-json-resp #f 400 (hash ("error" "invalid_json_body")))
        (let* ((rcpt     (validate-and-price-wave-boundary-spec j))
               (npu-spec (and (hash-key? j "npu_pipe_schedule") (hash-get j "npu_pipe_schedule")))
               (gantt    (and npu-spec (.call STileLang. .simulate-gantt npu-spec)))
               (par-spec (and (hash-key? j "npu_pareto_tune") (hash-get j "npu_pareto_tune")))
               (pareto   (and par-spec (.call STileLang. .auto-tune-npu par-spec)))
               (fw-spec  (and (hash-key? j "npu_shadow_firewall") (hash-get j "npu_shadow_firewall")))
               (fw-rcpt  (and fw-spec (.call STileLang. .admit-npu-shadow-candidate fw-spec)))
               (ab-spec  (and (hash-key? j "npu_abba_gate") (hash-get j "npu_abba_gate")))
               (ab-rcpt  (and ab-spec (.call STileLang. .evaluate-abba-gate ab-spec)))
               (pl-spec  (and (hash-key? j "persistent_layer_wave") (hash-get j "persistent_layer_wave")))
               (pl-dec   (and (hash-table? pl-spec)
                              (let* ((pt (rc-opt-string pl-spec "target" "ascend-910c"))
                                     (pl (rc-opt-string pl-spec "layer_arch" "hybrid-gdn-moe"))
                                     (pq (rc-opt-string pl-spec "quant_dtype" "q4_0"))
                                     (pm (rc-opt-exact-int pl-spec "m_dim" 8 1 4096))
                                     (pn (rc-opt-exact-int pl-spec "n_dim" 128 16 16384))
                                     (pk (rc-opt-exact-int pl-spec "k_dim" 256 16 16384))
                                     (nl (rc-opt-exact-int pl-spec "n_layers" 32 1 256))
                                     (sl (rc-opt-exact-int pl-spec "slice_us" 1200 100 8000)))
                                (if (rc-any-invalid? (list pt pl pq pm pn pk nl sl))
                                  (solve-vsync-persistent-layer-wave-plan "ascend-910c" 'hybrid-gdn-moe 'q4_0 0 0 0)
                                  (solve-vsync-persistent-layer-wave-plan
                                    pt (string->symbol pl) (string->symbol pq) pm pn pk
                                    n-layers: nl requested-slice-us: sl)))))
               (adm?     (and (.@ rcpt admitted?)
                              (or (not gantt) (.@ gantt admitted?))
                              (or (not pareto) (.@ pareto admitted?))
                              (or (not fw-rcpt) (.@ fw-rcpt admitted?))
                              (or (not ab-rcpt) (.@ ab-rcpt admitted?))
                              (or (not pl-dec) (vsync-persistent-layer-decision-admitted? pl-dec))))
               (out      (wave-boundary-receipt->hash rcpt)))
          (when gantt
            (hash-put! out "npu_pipe_gantt" (npu-pipe-gantt-receipt->hash gantt))
            (unless (.@ gantt admitted?)
              (hash-put! out "admitted" #f)
              (hash-put! out "reason" (symbol->string (.@ gantt reason)))))
          (when pareto
            (hash-put! out "npu_pareto_tuning" (npu-pareto-receipt->hash pareto))
            (unless (.@ pareto admitted?)
              (hash-put! out "admitted" #f)
              (hash-put! out "reason" (symbol->string (.@ pareto reason)))))
          (when fw-rcpt
            (hash-put! out "npu_shadow_firewall" (npu-shadow-firewall-receipt->hash fw-rcpt))
            (unless (.@ fw-rcpt admitted?)
              (hash-put! out "admitted" #f)
              (hash-put! out "reason" (symbol->string (.@ fw-rcpt reason)))))
          (when ab-rcpt
            (hash-put! out "npu_abba_gate" (npu-abba-receipt->hash ab-rcpt))
            (unless (.@ ab-rcpt admitted?)
              (hash-put! out "admitted" #f)
              (hash-put! out "reason" (symbol->string (.@ ab-rcpt reason)))))
          (when pl-dec
            (hash-put! out "persistent_layer_wave" (vsync-persistent-layer-decision->hash pl-dec))
            (unless (vsync-persistent-layer-decision-admitted? pl-dec)
              (hash-put! out "admitted" #f)
              (hash-put! out "reason" (symbol->string (vsync-persistent-layer-decision-reason pl-dec)))))
          (%tc-json-resp adm? (if adm? 200 422) out))))))

(def (%handle-crucible-measure-wave! (body : :string))
  (let ((j (%tc-parse-json body)))
    (if (not (hash-table? j))
      (%tc-json-resp #f 400 (hash ("error" "invalid_json_body")))
      (let* ((wpreset-nm (rc-opt-string j "wave_preset" "decode-shortlist"))
             (base-wspec (and (string? wpreset-nm) (resolve-wave-timing-preset wpreset-nm)))
             (x-tier?    (rc-opt-bool j "compare_cross_tier" #f))
             (all-tiers? (rc-opt-bool j "compare_all_tiers" #f))
             (act-mode   (rc-opt-string j "actuator_mode" "mock"))
             (fb-pol-str (rc-opt-string j "fallback_policy" "pareto-model-when-unavailable"))
             (B          (rc-opt-exact-int j "batch_m" (if base-wspec (.@ base-wspec batch-m) 8) 1 256))
             (K-in       (rc-opt-exact-int j "dim_in" (if base-wspec (.@ base-wspec dim-in) 512) 64 16384))
             (N-mid      (rc-opt-exact-int j "dim_mid" (if base-wspec (.@ base-wspec dim-mid) 512) 64 16384))
             (N-out      (rc-opt-exact-int j "dim_out" (if base-wspec (.@ base-wspec dim-out) 1024) 64 65536))
             (short-k    (rc-opt-exact-int j "shortlist_k" (if base-wspec (.@ base-wspec shortlist-k) 64) 8 4096))
             (sram-b     (rc-opt-exact-int j "combined_sram_bytes" (if base-wspec (.@ base-wspec combined-sram-bytes) 24576) 1024 131072))
             (icache-ops (rc-opt-exact-int j "combined_icache_ops" (if base-wspec (.@ base-wspec combined-icache-ops) 36) 1 256))
             (warmup     (rc-opt-exact-int j "warmup_iters" 1 0 16))
             (iters      (rc-opt-exact-int j "timed_iters" 2 1 32)))
        (cond
          ((rc-any-invalid? (list wpreset-nm x-tier? all-tiers? act-mode fb-pol-str B K-in N-mid N-out short-k sram-b icache-ops warmup iters))
           (%tc-json-resp #f 400 (hash ("error" "invalid_measure_wave_parameters"))))
          ((not base-wspec)
           (%tc-json-resp #f 404 (hash ("error" "unknown_wave_preset") ("wave_preset" wpreset-nm))))
          ((not (or (string=? act-mode "mock") (string=? act-mode "hardware")))
           (%tc-json-resp #f 400 (hash ("error" "invalid_actuator_mode"))))
          ((not (or (string=? fb-pol-str "pareto-model-when-unavailable")
                    (string=? fb-pol-str "require-hardware")))
           (%tc-json-resp #f 400 (hash ("error" "invalid_fallback_policy"))))
          ((and (string=? act-mode "hardware")
                (string=? fb-pol-str "require-hardware")
                (not (fx= ((.@ MetalTapeActuator. is-healthy)) 1)))
           (%tc-json-resp #f 422 (hash ("error" "metal_hardware_unavailable"))))
          (else
           (let* ((hw-live? (and (string=? act-mode "hardware")
                                 (fx= ((.@ MetalTapeActuator. is-healthy)) 1)))
                  (eff-act  (if hw-live? MetalTapeActuator. (make-deterministic-mock-tape-actuator)))
                  (wspec    (.cc base-wspec
                                 batch-m: B dim-in: K-in dim-mid: N-mid dim-out: N-out
                                 shortlist-k: (fxmin short-k N-out)
                                 combined-sram-bytes: sram-b combined-icache-ops: icache-ops)))
             (cond
               (all-tiers?
                (%tc-json-resp #t 200
                  (cross-tier-residency-suite->hash
                    (compare-all-cross-tier-migrations! actuator: eff-act warmup-iters: warmup timed-iters: iters))))
               (x-tier?
                (let* ((eff-w (if (eq? (.@ wspec prod-tier) (.@ wspec cons-tier)) SparseMoeGateUpDownWaveSpec. wspec))
                       (xrep  (case (.@ eff-w prod-tier)
                                ((cold-bitplane)
                                 (compare-cold-bitplane-stream-migration! eff-w actuator: eff-act warmup-iters: warmup timed-iters: iters))
                                ((packstore)
                                 (compare-packstore-async-pagein-migration! eff-w actuator: eff-act warmup-iters: warmup timed-iters: iters))
                                (else
                                 (compare-cross-tier-uma-migration! eff-w actuator: eff-act warmup-iters: warmup timed-iters: iters)))))
                  (%tc-json-resp #t 200 (cross-tier-uma-comparison->hash xrep))))
               (else
                (%tc-json-resp #t 200
                  (wave-boundary-comparison->hash
                    (compare-wave-boundary-modes! wspec actuator: eff-act warmup-iters: warmup timed-iters: iters))))))))))))

(def (%handle-crucible-adapt! (coord : quiescent-catalog-coordinator) (body : :string))
  (let ((j (%tc-parse-json body)))
    (if (not (hash-table? j))
      (%tc-json-resp #f 400 (hash ("error" "invalid_json_body")))
      (let* ((preset-name (rc-opt-string j "preset" "apple-silicon-combat"))
             (act-mode    (rc-opt-string j "actuator_mode" "mock"))
             (fb-pol-str  (rc-opt-string j "fallback_policy" "pareto-model-when-unavailable"))
             (crys-path   (rc-opt-string j "crystallize_path" ""))
             (cas-dir     (rc-opt-string j "formal_cas_dir" ""))
             (warmup      (rc-opt-exact-int j "warmup_iters" 1 0 32))
             (iters       (rc-opt-exact-int j "timed_iters" 2 1 64))
             (jitter      (rc-opt-exact-int j "host_jitter_pct" 0 0 100))
             (exp-gen     (rc-opt-exact-int j "expected_base_gen" -1 0 +rc-max-u32+))
             (weights-id  (rc-opt-exact-int j "producer_weights_id" 1 1 +rc-max-u32+))
             (kv-toks     (rc-opt-exact-int j "kv_token_count" 4096 0 +rc-max-u32+))
             (jspecs-ok?  (or (not (hash-key? j "json_specs"))
                              (%tc-nonempty-str-list? (hash-get j "json_specs"))))
             (wb-raw      (and (hash-key? j "wave_boundary_spec") (hash-get j "wave_boundary_spec")))
             (wb-rcpt     (and wb-raw (validate-and-price-wave-boundary-spec wb-raw))))
        (cond
          ((or (rc-any-invalid? (list preset-name act-mode fb-pol-str crys-path cas-dir
                                      warmup iters jitter exp-gen weights-id kv-toks))
               (not jspecs-ok?))
           (%tc-json-resp #f 400 (hash ("error" "invalid_adapt_parameters"))))
          ((not (or (string=? act-mode "mock") (string=? act-mode "hardware")))
           (%tc-json-resp #f 400 (hash ("error" "invalid_actuator_mode"))))
          ((not (or (string=? fb-pol-str "pareto-model-when-unavailable")
                    (string=? fb-pol-str "require-hardware")))
           (%tc-json-resp #f 400 (hash ("error" "invalid_fallback_policy"))))
          ((and wb-rcpt (not (.@ wb-rcpt admitted?)))
           (%tc-json-resp #f 422 (hash ("error" "wave_boundary_spec_rejected")
                                       ("wave_boundary" (wave-boundary-receipt->hash wb-rcpt)))))
          (else
           (let ((base-preset (resolve-tile-crucible-preset preset-name)))
             (if (not base-preset)
               (%tc-json-resp #f 404 (hash ("error" "unknown_crucible_preset") ("preset" preset-name)))
               (with-catch
                 (lambda (e)
                   (%tc-json-resp #f 422
                     (hash ("error" "crucible_adaptation_failed")
                           ("detail" (call-with-output-string (lambda (p) (display-exception e p)))))))
                 (lambda ()
                   (let* ((jspecs  (if (hash-key? j "json_specs") (hash-get j "json_specs") '()))
                          (spec1   (if (pair? jspecs)
                                     (.cc base-preset json-specs: (append (.@ base-preset json-specs) jspecs))
                                     base-preset))
                          (spec2   (if (fx> (string-length cas-dir) 0) (.cc spec1 formal-cas-dir: cas-dir) spec1))
                          (act     (if (string=? act-mode "hardware")
                                     MetalTapeActuator.
                                     (make-deterministic-mock-tape-actuator)))
                          (fb-pol  (if (string=? fb-pol-str "require-hardware")
                                     'require-hardware
                                     'pareto-model-when-unavailable))
                          (hs-rcpt (run-and-hotswap-crucible-platform!
                                     coord spec2
                                     actuator: act warmup-iters: warmup timed-iters: iters
                                     fallback-policy: fb-pol
                                     crystallize-path: (and (fx> (string-length crys-path) 0) crys-path)
                                     host-jitter-pct: jitter
                                     expected-base-gen: (and (fx>= exp-gen 0) exp-gen)
                                     producer-weights-id: weights-id kv-token-count: kv-toks))
                          (adpt    (.@ hs-rcpt adaptation-receipt))
                          (rep     (.@ adpt crucible-report))
                          (fb      (if wb-rcpt
                                     (build-crucible-llm-feedback rep +default-tile-solver-calibration+ wb-rcpt)
                                     (.@ adpt llm-feedback)))
                          (tstats  (.@ adpt timer-stats))
                          (swp     (.@ hs-rcpt swap-receipt))
                          (outc    (.@ hs-rcpt outcome))
                          (http-cd (cond ((.@ hs-rcpt admitted?) 200)
                                         ((eq? outc 'stale-base-gen-conflict) 409)
                                         (else 422))))
                     (%tc-json-resp
                       (.@ hs-rcpt admitted?) http-cd
                       (hash ("outcome"             (symbol->string outc))
                             ("artifact_digest"     (.@ hs-rcpt artifact-digest))
                             ("crucible_id"         (symbol->string (.@ rep crucible-id)))
                             ("candidate_count"     (.@ rep candidate-count))
                             ("trials_executed"     (.@ rep trials-executed))
                             ("pareto_winner_count" (length (.@ rep pareto-winners)))
                             ("promoted_op_count"   (length (.@ adpt promoted-op-specs)))
                             ("formal_cas_tier"     (symbol->string (.@ fb formal-cas-tier)))
                             ("hardware_dispatches" (.@ tstats hardware-dispatches))
                             ("compiled_psos"       (.@ tstats compiled-psos))
                             ("llm_feedback"        (crucible-llm-feedback->hash fb))
                             ("swap_receipt"        (%swap-receipt->hash swp))
                             ("telemetry"           (server-quiescent-crucible-telemetry-hash coord)))))))))))))))

(def (%handle-crucible-stage-machine! (coord : quiescent-catalog-coordinator) (body : :string))
  (let ((j (%tc-parse-json body)))
    (if (not (hash-table? j))
      (%tc-json-resp #f 400 (hash ("error" "invalid_json_body")))
      (let* ((dyn-ov    (rc-opt-string j "dynamic_overlay_json" ""))
             (dig       (rc-opt-string j "artifact_digest" "sha256:http-staged-catalog"))
             (verified? (rc-opt-bool j "verified" #t))
             (gain?     (rc-opt-bool j "pareto_gain" #t))
             (jitter    (rc-opt-exact-int j "host_jitter_pct" 0 0 100))
             (exp-gen   (rc-opt-exact-int j "expected_base_gen" -1 0 +rc-max-u32+))
             (specs-ok? (or (not (hash-key? j "ai_op_specs"))
                            (%tc-nonempty-str-list? (hash-get j "ai_op_specs")))))
        (if (or (rc-any-invalid? (list dyn-ov dig verified? gain? jitter exp-gen)) (not specs-ok?))
          (%tc-json-resp #f 400 (hash ("error" "invalid_stage_machine_parameters")))
          (let* ((ai-specs  (if (hash-key? j "ai_op_specs") (hash-get j "ai_op_specs") '()))
                 (base-mach (quiescent-coord-active-machine coord)))
            (let-values (((ok? mach-or-err)
                          (try-load-machine-profile
                            base-mach
                            dynamic-overlay: (and (fx> (string-length dyn-ov) 0) dyn-ov)
                            ai-op-specs:     ai-specs)))
              (if (not ok?)
                (%tc-json-resp #f 422
                  (hash ("error" "machine_profile_contract_rejected")
                        ("reason" (if (symbol? mach-or-err) (symbol->string mach-or-err) "invalid"))))
                (let* ((swp  (quiescent-coord-stage-or-commit!
                               coord mach-or-err
                               artifact-digest: dig promoted-op-count: (length ai-specs)
                               verified?: verified? pareto-gain?: gain? host-jitter-pct: jitter
                               expected-base-gen: (and (fx>= exp-gen 0) exp-gen)))
                       (outc (.@ swp outcome))
                       (code (cond ((.@ swp admitted?) 200)
                                   ((eq? outc 'stale-base-gen-conflict) 409)
                                   (else 422))))
                  (%tc-json-resp (.@ swp admitted?) code
                    (hash ("swap_receipt" (%swap-receipt->hash swp))
                          ("telemetry"    (server-quiescent-crucible-telemetry-hash coord)))))))))))))

(def (%handle-crucible-rollback! (coord : quiescent-catalog-coordinator) (body : :string))
  (let ((j (%tc-parse-json body)))
    (if (not (hash-table? j))
      (%tc-json-resp #f 400 (hash ("error" "invalid_json_body")))
      (let* ((swp  (quiescent-coord-rollback! coord))
             (code (if (.@ swp admitted?) 200 409)))
        (%tc-json-resp (.@ swp admitted?) code
          (hash ("swap_receipt" (%swap-receipt->hash swp))
                ("telemetry"    (server-quiescent-crucible-telemetry-hash coord))))))))

(def (%handle-crucible-federated-capsule!
       (coord : quiescent-catalog-coordinator) dyn-cfg-rt (body : :string))
  (if (fx= (string-length body) 0)
    (%tc-json-resp #f 400 (hash ("error" "empty_federated_capsule_body")))
    (let ((j (%tc-parse-json body)))
      (if (not (hash-table? j))
        (%tc-json-resp #f 400 (hash ("error" "invalid_json_body")))
        (let* ((cap-obj   (if (hash-table? (hash-get j "capsule")) (hash-get j "capsule") j))
               (local-did (rc-opt-string j "local_did" ""))
               (base-bps  (rc-opt-exact-int j "local_baseline_bps" 10000 1 100000))
               (jitter    (rc-opt-exact-int j "host_jitter_pct" 0 0 100))
               (peers-ok? (or (not (hash-key? j "trusted_peer_dids"))
                              (%tc-nonempty-str-list? (hash-get j "trusted_peer_dids")))))
          (if (or (rc-any-invalid? (list local-did base-bps jitter)) (not peers-ok?))
            (%tc-json-resp #f 400 (hash ("error" "invalid_federated_capsule_parameters")))
            (let* ((peers (if (hash-key? j "trusted_peer_dids") (hash-get j "trusted_peer_dids") '()))
                   (rcpt  (validate-and-admit-federated-tile-catalog-capsule!
                            cap-obj coordinator: coord dynamic-config-rt: dyn-cfg-rt
                            local-did: local-did trusted-peer-dids: peers
                            local-baseline-bps: base-bps host-jitter-pct: jitter))
                   (adm?  (.@ rcpt admitted?))
                   (code  (cond (adm? 200)
                                ((eq? (.@ rcpt outcome) 'untrusted-ensemble-peer-did) 403)
                                (else 422)))
                   (rht   (federated-capsule-admission-receipt->hash rcpt)))
              (hash-put! rht "telemetry" (server-quiescent-crucible-telemetry-hash coord))
              (%tc-json-resp adm? code rht))))))))

(def (%default-turn-echo-handler req-obj is-chat? stream? pinned-snap _coord)
  (let* ((mach     (.@ pinned-snap machine-profile))
         (ep-id    (.@ pinned-snap epoch-id))
         (f-gen    (.@ pinned-snap fence-gen))
         (op-cnt   (length (.@ (.@ mach ops) ops)))
         (model-nm (or (and (hash-table? req-obj) (string? (hash-get req-obj "model"))
                            (hash-get req-obj "model"))
                       "kontinuum-quiescent"))
         (text     (string-append "epoch=" (number->string ep-id)
                                  ";fence=" (number->string f-gen)
                                  ";ops=" (number->string op-cnt)))
         (choice   (if is-chat?
                     (hash ("index" 0)
                           ((if stream? "delta" "message") (hash ("role" "assistant") ("content" text)))
                           ("finish_reason" "stop"))
                     (hash ("index" 0) ("text" text) ("finish_reason" "stop"))))
         (payload  (hash ("id" "kont-qturn")
                         ("object" (if is-chat?
                                     (if stream? "chat.completion.chunk" "chat.completion")
                                     "text_completion"))
                         ("model" model-nm)
                         ("choices" (list choice))
                         ("kontinuum_epoch" ep-id)
                         ("kontinuum_fence_gen" f-gen)
                         ("kontinuum_op_count" op-cnt))))
    (if stream?
      (values 200 "text/event-stream"
              (string-append "data: " (json->string payload) "\n\ndata: [DONE]\n\n"))
      (values 200 "application/json" (json->string payload)))))

(def (%handle-pinned-openai-turn! (coord : quiescent-catalog-coordinator)
                                  (is-chat? : :boolean) (body : :string) turn-handler)
  (let ((j (%tc-parse-json body)))
    (if (not (hash-table? j))
      (%tc-json-resp #f 400 (hash ("error" "invalid_json_body")))
      (let ((err (validate-canonical-generate-request j)))
        (if err
          (%tc-json-resp #f 400 (hash ("error" "canonical_entrypoint_contract_violation") ("detail" err)))
          (let ((stream?    (eq? (hash-get j "stream") #t))
                (has-tools? (pair? (hash-get j "tools")))
                (eff-h      (if (procedure? turn-handler) turn-handler %default-turn-echo-handler)))
            (with-http-quiescent-serving-turn!
              has-tools?
              (lambda (pinned-snap live-coord) (eff-h j is-chat? stream? pinned-snap live-coord))
              coordinator: coord)))))))

(def (%handle-crucible-capture-calibration! (coord : quiescent-catalog-coordinator) (body : :string))
  (let ((j (%tc-parse-json body)))
    (if (not (hash-table? j))
      (%tc-json-resp #f 400 (hash ("error" "invalid_json_body")))
      (let* ((act-mode   (rc-opt-string j "actuator_mode" "hardware"))
             (fb-pol-str (rc-opt-string j "fallback_policy" "pareto-model-when-unavailable"))
             (out-path   (rc-opt-string j "out_path" ""))
             (warmup     (rc-opt-exact-int j "warmup_iters" 1 0 16))
             (iters      (rc-opt-exact-int j "timed_iters" 2 1 32)))
        (cond
          ((rc-any-invalid? (list act-mode fb-pol-str out-path warmup iters))
           (%tc-json-resp #f 400 (hash ("error" "invalid_capture_calibration_parameters"))))
          ((not (or (string=? act-mode "mock") (string=? act-mode "hardware")))
           (%tc-json-resp #f 400 (hash ("error" "invalid_actuator_mode"))))
          ((not (or (string=? fb-pol-str "pareto-model-when-unavailable")
                    (string=? fb-pol-str "require-hardware")))
           (%tc-json-resp #f 400 (hash ("error" "invalid_fallback_policy"))))
          ((and (string=? act-mode "hardware")
                (string=? fb-pol-str "require-hardware")
                (not (fx= ((.@ MetalTapeActuator. is-healthy)) 1)))
           (%tc-json-resp #f 422 (hash ("error" "metal_hardware_unavailable"))))
          (else
           (let* ((act    (if (string=? act-mode "hardware")
                            MetalTapeActuator.
                            (make-deterministic-mock-tape-actuator)))
                  (fb-pol (if (string=? fb-pol-str "require-hardware")
                            'require-hardware
                            'pareto-model-when-unavailable))
                  (snap   (capture-hardware-wave-and-tier-calibration!
                            platform-spec: (quiescent-coord-active-machine coord)
                            actuator: act fallback-policy: fb-pol
                            warmup-iters: warmup timed-iters: iters
                            out-path: (and (fx> (string-length out-path) 0) out-path))))
             (%tc-json-resp #t 200 (hardware-calibration-snapshot->hash snap)))))))))

(def (%handle-crucible-recover-catalog! (coord : quiescent-catalog-coordinator) (body : :string))
  (let ((j (%tc-parse-json body)))
    (if (not (hash-table? j))
      (%tc-json-resp #f 400 (hash ("error" "invalid_json_body")))
      (let* ((bdir     (rc-opt-string j "bundle_dir" ""))
             (drill?   (rc-opt-bool j "run_drill" #f))
             (act-mode (rc-opt-string j "actuator_mode" "hardware"))
             (jitter   (rc-opt-exact-int j "host_jitter_pct" 0 0 100))
             (exp-gen  (rc-opt-exact-int j "expected_base_gen" -1 0 +rc-max-u32+)))
        (cond
          ((or (rc-any-invalid? (list bdir drill? act-mode jitter exp-gen)) (fx= (string-length bdir) 0))
           (%tc-json-resp #f 400 (hash ("error" "invalid_recover_catalog_parameters"))))
          ((not (or (string=? act-mode "mock") (string=? act-mode "hardware")))
           (%tc-json-resp #f 400 (hash ("error" "invalid_actuator_mode"))))
          (drill?
           (let* ((act  (if (string=? act-mode "hardware")
                          MetalTapeActuator.
                          (make-deterministic-mock-tape-actuator)))
                  (rcpt (run-crystallized-cold-and-hot-recovery-drill!
                          bdir actuator: act warmup-iters: 0 timed-iters: 1))
                  (adm? (.@ rcpt admitted?)))
             (%tc-json-resp adm? (if adm? 200 422) (catalog-recovery-drill-receipt->hash rcpt))))
          (else
           (let* ((swp  (hot-recover-quiescent-coordinator-from-bundle!
                          coord bdir host-jitter-pct: jitter
                          expected-base-gen: (and (fx>= exp-gen 0) exp-gen)))
                  (outc (.@ swp outcome))
                  (code (cond ((.@ swp admitted?) 200)
                              ((eq? outc 'stale-base-gen-conflict) 409)
                              (else 422))))
             (%tc-json-resp (.@ swp admitted?) code
               (hash ("swap_receipt" (%swap-receipt->hash swp))
                     ("telemetry"    (server-quiescent-crucible-telemetry-hash coord)))))))))))

(def (%admin-config-prefix? (path : :string)) => :boolean
  (let ((pfx "/v1/admin/config"))
    (and (fx>= (string-length path) (string-length pfx))
         (string=? (substring path 0 (string-length pfx)) pfx))))

(def (dispatch-tile-crucible-http-route (method : :string)
                                        (raw-target : :string)
                                        (body : :string := "")
                                        coordinator:    (coord-opt #f)
                                        turn-handler:   (turn-handler #f)
                                        dynamic-config: (dyn-cfg-opt #f))
  (if (%tc-path-has-smuggling? raw-target)
    (%tc-json-resp #f 404 (hash ("error" "route_not_found")))
    (let ((path   (%tc-strip-query raw-target))
          (coord  (if (quiescent-catalog-coordinator? coord-opt)
                    coord-opt
                    (current-server-quiescent-crucible-coordinator)))
          (eff-rt (or dyn-cfg-opt (active-serve-dynamic-config-runtime))))
      (cond
        ((and (string=? method "GET")
              (or (string=? path "/v1/tile-crucible/openapi.json")
                  (string=? path "/v1/admin/config/tile-catalog/openapi.json")))
         (values 200 "application/json" (load-tile-crucible-openapi-json)))
        ((and eff-rt (%admin-config-prefix? path))
         ((make-quiescent-tile-catalog-admin-http-dispatch eff-rt coordinator: coord) method path body))
        ((and (string=? method "GET")
              (or (string=? path "/v1/tile-crucible/telemetry") (string=? path "/health")))
         (%tc-json-resp #t 200 (server-quiescent-crucible-telemetry-hash coord)))
        ((and (string=? method "POST") (string=? path "/v1/tile-crucible/verify-boundary"))
         (%handle-crucible-verify-boundary! body))
        ((and (string=? method "POST") (string=? path "/v1/tile-crucible/measure-wave"))
         (%handle-crucible-measure-wave! body))
        ((and (string=? method "POST") (string=? path "/v1/tile-crucible/capture-calibration"))
         (%handle-crucible-capture-calibration! coord body))
        ((and (string=? method "POST") (string=? path "/v1/tile-crucible/recover-catalog"))
         (%handle-crucible-recover-catalog! coord body))
        ((and (string=? method "POST") (string=? path "/v1/tile-crucible/federated-capsule"))
         (%handle-crucible-federated-capsule! coord eff-rt body))
        ((and (string=? method "POST") (string=? path "/v1/tile-crucible/adapt"))
         (%handle-crucible-adapt! coord body))
        ((and (string=? method "POST") (string=? path "/v1/tile-crucible/stage-machine"))
         (%handle-crucible-stage-machine! coord body))
        ((and (string=? method "POST") (string=? path "/v1/tile-crucible/rollback"))
         (%handle-crucible-rollback! coord body))
        ((and (string=? method "POST") (string=? path "/v1/chat/completions"))
         (%handle-pinned-openai-turn! coord #t body turn-handler))
        ((and (string=? method "POST") (string=? path "/v1/completions"))
         (%handle-pinned-openai-turn! coord #f body turn-handler))
        (else #f)))))

;; ---------------------------------------------------------------------------
;; 6. Byte-Framed Loopback TCP HTTP/1.1 + SSE Server Lifecycle
;; ---------------------------------------------------------------------------

(defstruct tile-crucible-http-server
  ((coordinator  : quiescent-catalog-coordinator)
   (port         : :fixnum)
   (frame-handle : :vector))
  final: #t)

(def (start-tile-crucible-http-server!
       port:             (port 0)
       coordinator:      (coord-opt #f)
       turn-handler:     (turn-handler #f)
       dynamic-config:   (dyn-cfg-opt #f)
       max-conns:        (max-conns 64)
       read-timeout-sec: (rtimeout 10.0))
  => tile-crucible-http-server
  (let* ((coord (if (quiescent-catalog-coordinator? coord-opt)
                  coord-opt
                  (current-server-quiescent-crucible-coordinator)))
         (fh    (start-byte-framed-loopback-server!
                  (lambda (m target req-body)
                    (let ((vals (call-with-values
                                  (lambda ()
                                    (dispatch-tile-crucible-http-route
                                      m target req-body
                                      coordinator: coord turn-handler: turn-handler
                                      dynamic-config: dyn-cfg-opt))
                                  list)))
                      (if (and (pair? vals) (eq? (car vals) #f) (null? (cdr vals)))
                        (%tc-json-resp #f 404 (hash ("error" "route_not_found")))
                        (apply values vals))))
                  port read-timeout-sec: rtimeout max-conns: max-conns preserve-query?: #t)))
    (make-tile-crucible-http-server coord (vector-ref fh 1) fh)))

(def (stop-tile-crucible-http-server! (srv : tile-crucible-http-server)) => :void
  (stop-byte-framed-loopback-server! (tile-crucible-http-server-frame-handle srv))
  (void))
