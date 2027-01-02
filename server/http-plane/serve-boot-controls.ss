;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.HttpPlane
;;; Feature:   ServeBootControls
;;;
;;; Pure zero-GPU boot policy sizing, startup/ready banner formatting,
;;; per-request control-plane parameter resolution, deduplicated live
;;; `/v1/models` catalog union, and wait-free `/health` dynamic-config summary.
;;; 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO raw mutex locking.

(import :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address))

(export
  serve-boot-plan-param
  serve-boot-plan-provenance
  resolve-serve-weight-mem-mode
  resolve-serve-ssm-policy
  resolve-serve-arena-sizing
  format-serve-boot-banner
  format-serve-ready-banner
  resolve-serve-request-controls
  build-dynamic-models-payload
  build-dynamic-config-health-summary)

(def (%sbc-nonempty? s)
  (and (string? s) (fx> (string-length s) 0)))

(def (%sbc->str x)
  (cond
   ((string? x) x)
   ((symbol? x) (symbol->string x))
   ((pair? x)   (%sbc->str (car x)))
   (else "")))

(def (%sbc-parse-int s fallback)
  (let ((n (and (%sbc-nonempty? s) (string->number s))))
    (if (and (integer? n) (exact? n)) n fallback)))

(def (%sbc-domain-gens-hash rt)
  (let ((h (make-hash-table)))
    (when rt
      (for-each
        (lambda (did)
          (hash-put! h (symbol->string did) (dynamic-config-active-gen rt did)))
        (dynamic-config-domain-ids rt)))
    h))

(def (serve-boot-plan-param plan key (default #f))
  (let ((ps (and (hash-table? plan) (hash-get plan "params"))))
    (if (and (hash-table? ps) (hash-key? ps key))
      (hash-ref ps key)
      default)))

(def (serve-boot-plan-provenance plan key (default "unknown"))
  (let ((pr (and (hash-table? plan) (hash-get plan "provenance"))))
    (if (and (hash-table? pr) (hash-key? pr key))
      (hash-ref pr key)
      default)))

;; Pure zero-GPU weight-memory mode resolver (auto-enables mmap on >= 2 GiB models).
(def (resolve-serve-weight-mem-mode weight-mem-req mmap-bytes w-dtype)
  (cond
   ((string=? weight-mem-req "mmap") 1)
   ((string=? weight-mem-req "q2t") 2)
   ((or (string=? weight-mem-req "q2t-mmap") (string=? weight-mem-req "q2t_mmap")) 3)
   ((and (string=? weight-mem-req "auto")
         (> mmap-bytes 0)
         (or (fx= w-dtype 11) (>= mmap-bytes 2147483648)))
    1)
   (else 0)))

;; Pure zero-GPU decoupled Hybrid-SSM pool policy resolver (`(values ssm-decoupled ssm-state-mode)`).
(def (resolve-serve-ssm-policy is-hybrid-ssm? ssm-decoupled-req ssm-state-req
                               det-flag ssm-snapshot-bytes ssm-head-k-dim)
  (if (not is-hybrid-ssm?)
    (values 0 0)
    (let* ((dec (cond
                 ((string=? ssm-decoupled-req "1") 1)
                 ((string=? ssm-decoupled-req "0") 0)
                 ((>= ssm-snapshot-bytes 1048576) 1)
                 (else 0)))
           (mode (cond
                  ((string=? ssm-state-req "f32") 0)
                  ((string=? ssm-state-req "f16") 1)
                  ((or (string=? ssm-state-req "q8") (string=? ssm-state-req "q8_0")) 2)
                  ((fx= det-flag 1) 0)
                  ((and (fx= dec 1) (fx= ssm-head-k-dim 128)) 2)
                  ((fx= dec 1) 1)
                  (else 0))))
      (values dec mode))))

;; Pure zero-GPU KV arena & SSM pool sizing calculator (`(values arena-blocks ssm-slots min-commit-mb)`).
(def (resolve-serve-arena-sizing max-seq-len tpb max-batch max-mem-mb
                                 ssm-decoupled kv-bytes ssm-slot-bytes
                                 arena-blocks-env ssm-slots-env
                                 compute-caps-fn)
  (let* ((min-ctx-blks (fxmax 16 (fx+ (fxquotient (fx+ max-seq-len tpb -1) tpb) 8)))
         (has-ab-env?  (%sbc-nonempty? arena-blocks-env))
         (has-ss-env?  (%sbc-nonempty? ssm-slots-env))
         (ab-raw (if has-ab-env?
                   (%sbc-parse-int arena-blocks-env 1024)
                   (if (fx= ssm-decoupled 1)
                     (fxmin 1024 (fxmax min-ctx-blks (quotient (* 512 1024 1024) (fxmax 1 kv-bytes))))
                     (fxmin 1024 (fxmax 8 (quotient (* 2048 1024 1024) (fxmax 1 kv-bytes)))))))
         (ss-raw (if (fx= ssm-decoupled 1)
                   (if has-ss-env?
                     (%sbc-parse-int ssm-slots-env 12)
                     (fxmax 8 (fxmin 32 (fx* max-batch 2))))
                   0)))
    (let-values (((ca cs) (compute-caps-fn max-mem-mb ssm-decoupled kv-bytes ssm-slot-bytes
                                           ab-raw ss-raw min-ctx-blks)))
      (let* ((arena-blocks (if has-ab-env? ab-raw ca))
             (ssm-slots    (if has-ss-env? ss-raw cs))
             (min-commit-mb (if (fx= ssm-decoupled 1)
                              (quotient (+ (* (fxmin arena-blocks 8) kv-bytes) ssm-slot-bytes) (* 1024 1024))
                              (quotient (* arena-blocks kv-bytes) (* 1024 1024)))))
        (values arena-blocks ssm-slots min-commit-mb)))))

;; Pure startup loading banner formatted from the unified POO boot plan.
(def (format-serve-boot-banner boot-plan)
  (let* ((bp       (lambda (k d) (serve-boot-plan-param boot-plan k d)))
         (loop-ov  (bp "loop_overlay" #f))
         (preset   (hash-get boot-plan "preset"))
         (dig      (hash-get boot-plan "bundle_digest"))
         (dig-pfx  (if (and (string? dig) (fx>= (string-length dig) 12))
                     (substring dig 0 12)
                     "none")))
    (string-append
      "  Loading (format=" (bp "format" "auto")
      " dtype=" (bp "dtype" "q4_0")
      " backend=" (bp "backend" "auto")
      ") from " (bp "model_dir" "")
      " | max_batch=" (number->string (bp "max_batch" 16))
      " prefill_chunk=" (number->string (bp "prefill_chunk" 64))
      " max_seq=" (number->string (bp "max_seq_len" 4096))
      " tpb=" (number->string (bp "tokens_per_block" 16))
      (if (%sbc-nonempty? preset) (string-append " | preset=" preset) "")
      " | cfg_digest=" dig-pfx
      (if (%sbc-nonempty? loop-ov)
        (string-append " | loop_overlay=" loop-ov
                       " T=" (number->string (bp "loop_passes" 3))
                       " omega=" (number->string (bp "loop_omega" 0.5)))
        ""))))

;; Pure READY banner formatted from scalar runtime telemetry properties.
(def (format-serve-ready-banner info)
  (let ((g (lambda (k d) (if (hash-key? info k) (hash-ref info k) d))))
    (string-append
      "  READY on http://" (host-default-loopback-address) ":" (number->string (g "port" 8080))
      " (HostHttpServerCap. + v0.19 Typed MOP)"
      " | Model: " (g "model" "")
      " | Backend: " (g "backend" "")
      " | Device: " (g "device" "")
      " | Dtype: " (g "dtype" "")
      " | KV: " (g "kv_dtype" "")
      " | Plan: " (g "plan_id" "") " (" (number->string (g "plan_ops" 0)) " ops)"
      " | DAG: " (g "dag_hex" "0")
      (if (fx> (g "staged_promoted" 0) 0)
        (string-append " | StagedMSL: " (number->string (g "staged_promoted" 0))
                       " (pso_gen=" (number->string (g "pso_gen" 0)) ")")
        "")
      " | Footprint: " (number->string (g "rss_mb" 0)) " MB"
      " | MmapRes: " (number->string (g "mmap_res_mb" 0)) "/" (number->string (g "mmap_total_mb" 0)) " MB"
      (if (fx> (g "max_mem_mb" 0) 0)
        (string-append " | MemGov: " (number->string (g "max_mem_mb" 0)) " MB") "")
      " | FloorGuard: " (if (g "floor_admitted" #f) "active" "denied")
      (let ((ssm-str (g "decoupled_ssm" #f)))
        (if (%sbc-nonempty? ssm-str) (string-append " | DecoupledSSM: " ssm-str) ""))
      (let ((ss (g "self_spec" "off")))
        (if (and (%sbc-nonempty? ss) (not (string=? ss "off")))
          (string-append " | SelfSpec: " ss) ""))
      (let ((dh (g "decision_head" #f)))
        (if (%sbc-nonempty? dh) (string-append " | DecisionHead: " dh) ""))
      (let ((pre (g "preset" #f)))
        (if (%sbc-nonempty? pre) (string-append " | Preset: " pre) ""))
      " | Loaded in " (number->string (g "load_ms" 0)) " ms"
      (let ((ens (g "ensemble" #f)))
        (if (%sbc-nonempty? ens) (string-append " | Ensemble: " ens) "")))))

;; Pure per-request control-plane parameter resolver driven by live wait-free
;; `Runtime.config` defaults.
(def (resolve-serve-request-controls obj)
  (let* ((jget (lambda (k) (and (hash-table? obj) (hash-get obj k))))
         (mt-raw (or (jget "max_completion_tokens") (jget "max_tokens")))
         (et-raw (jget "enable_thinking"))
         (enable-thinking? (if (boolean? et-raw) et-raw (active-serve-enable-thinking? #t)))
         (tb-raw (or (jget "thinking_budget") (jget "max_thinking_tokens")))
         (thinking-budget
          (cond
           ((not enable-thinking?) 0)
           ((and (real? tb-raw) (finite? tb-raw) (> tb-raw 0))
            (fxmin 16384 (inexact->exact (floor tb-raw))))
           (else (active-serve-thinking-max-tokens 256))))
         (max-toks (if (and (real? mt-raw) (finite? mt-raw) (> mt-raw 0))
                     (fxmin 65536 (inexact->exact (floor mt-raw)))
                     (if enable-thinking?
                       (fx+ thinking-budget
                            (active-serve-answer-max-tokens 128))
                       (active-serve-default-max-tokens 32))))
         (n-raw (jget "n"))
         (n-choices (if (and (integer? n-raw) (exact? n-raw) (> n-raw 1)) n-raw 1))
         (stream? (eq? (jget "stream") #t))
         (stream-opts (jget "stream_options"))
         (include-usage? (and (hash-table? stream-opts) (eq? (hash-get stream-opts "include_usage") #t)))
         (prio-raw (jget "priority"))
         (prio-boost (cond ((and (string? prio-raw) (string=? prio-raw "high")) 1)
                           ((and (string? prio-raw) (string=? prio-raw "low")) -1)
                           ((fixnum? prio-raw) (fxmax -2 (fxmin 2 prio-raw)))
                           (else 0)))
         (ban-raw (jget "ban_substr"))
         (ban-substr (and (string? ban-raw) ban-raw))
         (sid-raw (jget "session_id"))
         (session-id (and (string? sid-raw) sid-raw))
         (ttl-raw (jget "tool_ttl_ms"))
         (tool-ttl-ms (and (real? ttl-raw) (> ttl-raw 0) (inexact->exact (floor ttl-raw))))
         (to-raw (jget "timeout_ms"))
         (timeout-ms (and (real? to-raw) (> to-raw 0) to-raw)))
    (vector enable-thinking? max-toks n-choices stream? include-usage?
            prio-boost ban-substr session-id tool-ttl-ms timeout-ms thinking-budget)))

;; Deduplicated OpenAI `/v1/models` list uniting the live loaded checkpoint ID
;; with active `Runtime.config` `ModelProfile.` catalog entries (zero duplicates).
(def (build-dynamic-models-payload loaded-model-name (rt-override #f))
  (let* ((rt   (or rt-override (active-serve-dynamic-config-runtime)))
         (cat  (and rt (memq 'models (dynamic-config-domain-ids rt))
                    (dynamic-config-active-model-catalog-hash rt)))
         (prof-entries (cond
                        ((and (hash-table? cat) (list? (hash-get cat "active_profiles")))
                         (hash-get cat "active_profiles"))
                        ((and (hash-table? cat) (list? (hash-get cat "profiles")))
                         (hash-get cat "profiles"))
                        (else '())))
         (entry-pid    (lambda (pe)
                         (and (hash-table? pe)
                              (or (hash-get pe "profile_id") (hash-get pe "id")))))
         (meta-by-id (make-hash-table))
         (seen       (make-hash-table))
         (items      '()))
    (for-each
      (lambda (pe)
        (let ((pid (entry-pid pe)))
          (when (%sbc-nonempty? pid)
            (hash-put! meta-by-id pid pe))))
      prof-entries)
    (let ((add-model!
            (lambda (mid active-loaded?)
              (when (and (%sbc-nonempty? mid) (not (hash-get seen mid)))
                (hash-put! seen mid #t)
                (let ((pe (hash-get meta-by-id mid))
                      (entry (hash ("id" mid)
                                   ("object" "model")
                                   ("owned_by" "kontinuum")
                                   ("loaded" active-loaded?))))
                  (when (hash-table? pe)
                    (hash-put! entry "profile" pe))
                  (set! items (cons entry items)))))))
      (when (%sbc-nonempty? loaded-model-name)
        (add-model! loaded-model-name #t))
      (for-each
        (lambda (pe)
          (let ((pid (entry-pid pe)))
            (when (%sbc-nonempty? pid)
              (add-model! pid #f))))
        prof-entries))
    (hash ("object" "list")
          ("data" (reverse items)))))

;; Wait-free `/health` dynamic-config summary backed by `:std/sync/atomic` reads.
(def (build-dynamic-config-health-summary (rt-override #f) (preset-override #f))
  (let ((rt     (or rt-override (active-serve-dynamic-config-runtime)))
        (preset (or preset-override (active-serve-preset-id))))
    (if (not rt)
      (hash ("mounted" #f)
            ("preset" #f)
            ("bundle_digest" #f)
            ("doctor_ok" #t)
            ("active_gens" (make-hash-table))
            ("active_model_profiles" '())
            ("default_model_id" #f))
      (let* ((doc (dynamic-config-doctor-hash rt))
             (dids (dynamic-config-domain-ids rt))
             (has-models? (memq 'models dids))
             (has-epistemic? (memq 'epistemic-annihilation dids))
             (dmid (and has-models? (dynamic-config-default-model-id rt)))
             (edesc (and has-epistemic? (dynamic-config-active-desc rt 'epistemic-annihilation))))
        (hash ("mounted" #t)
              ("preset" (or preset #f))
              ("bundle_digest" (dynamic-config-bundle-digest rt))
              ("doctor_ok" (eq? (hash-get doc "ok") #t))
              ("active_gens" (%sbc-domain-gens-hash rt))
              ("active_model_profiles"
               (if has-models?
                 (map %sbc->str (dynamic-config-active-model-profiles rt))
                 '()))
              ("default_model_id"
               (if has-models?
                 (let ((s (%sbc->str dmid)))
                   (if (%sbc-nonempty? s) s #f))
                 #f))
              ("epistemic_annihilation"
               (if (epistemic-annihilation-desc? edesc)
                 (hash ("super32_enabled" (epistemic-annihilation-desc-super32-enabled edesc))
                       ("super32_base_cutoff_milli" (epistemic-annihilation-desc-super32-base-cutoff-milli edesc))
                       ("cps_ffn_enabled" (epistemic-annihilation-desc-cps-ffn-enabled edesc))
                       ("cps_sram_budget_bytes" (epistemic-annihilation-desc-cps-sram-budget-bytes edesc))
                       ("mimo_enabled" (epistemic-annihilation-desc-mimo-enabled edesc))
                       ("mimo_max_coalesced_streams" (epistemic-annihilation-desc-mimo-max-coalesced-streams edesc))
                       ("quotient_policy" (symbol->string (epistemic-annihilation-desc-quotient-policy edesc)))
                       ("quotient_kl_limit_milli" (epistemic-annihilation-desc-quotient-kl-limit-milli edesc))
                       ("trace_jit_enabled" (epistemic-annihilation-desc-trace-jit-enabled edesc))
                       ("trace_jit_min_distinct_sessions" (epistemic-annihilation-desc-trace-jit-min-distinct-sessions edesc)))
                 #f)))))))
