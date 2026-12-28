;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.HttpPlane
;;; Feature:   ServeBootConfigPlan
;;;
;;; Unified POO production server boot configuration planner, fail-closed
;;; cross-domain `doctor` preflight, zero-GPU `--dry-run-boot` runner,
;;; deduplicated live `/v1/models` catalog union, and wait-free atomic
;;; `/health` dynamic-config summary.
;;; 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO raw mutex locking.

(import :std/cli/getopt
        :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .def .@ .ref .slot? force-object)
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/profiles/config/presets
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-file-exists? host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get host-env-set!)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-output-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address host-model-dir-for-id))

(export
  ServeBootConfigBase.
  kontinuum-usage-string
  apply-serve-cli-flags!
  parse-kontinuum-cli-command
  resolve-serve-boot-plan
  install-active-serve-boot-runtime!
  run-serve-dry-run-boot!
  serve-boot-plan-param
  serve-boot-plan-provenance
  serve-boot-truthy-string?
  resolve-serve-weight-mem-mode
  resolve-serve-ssm-policy
  resolve-serve-arena-sizing
  format-serve-boot-banner
  format-serve-ready-banner
  resolve-serve-request-controls
  build-dynamic-models-payload
  build-dynamic-config-health-summary)

;; Pure unified CLI usage formatter & serve-flag parser driven by L1 `json-proto`
;; (`runtime/residency/manifests/cli-serve-flags.json`), decoupled from heavy GPU/mesh binaries.
(def (kontinuum-usage-string)
  (string-append
    "Kontinuum Unified Actor-Fanout Binary\n\n"
    "Usage:\n"
    (proto-format-cli-serve-usage) "\n"
    "  kontinuum gateway [http-port]\n"
    "  kontinuum worker [worker-port]\n"
    (proto-format-cli-mesh-usage) "\n"
    (proto-format-cli-router-usage) "\n"
    "  kontinuum repl [worker-port]\n"
    "  kontinuum config <sync|show|check|domains|doctor|export|presets|plan-preset|schema|explain|history|plan> --config-dir <DIR>\n"
    "  kontinuum help | --help | -h\n"
    "  kontinuum version | --version | -V\n"))

;; Declarative `:std/cli/getopt` subcommand tree for the unified `bin: "kontinuum"` binary.
(def %kontinuum-root-flags
  (getopt (flag 'help "-h" "--help") (flag 'version "-V" "--version")))

(def %kontinuum-root-cli
  (getopt
    (command 'help           help: "Print usage"                  (rest-arguments 'rest))
    (command 'version        help: "Print version"                (rest-arguments 'rest))
    (command 'serve          help: "Start inference HTTP server"  (rest-arguments 'rest))
    (command 'config         help: "Manage dynamic configuration" (rest-arguments 'rest))
    (command 'gateway        help: "Start SSE control gateway"    (rest-arguments 'rest))
    (command 'worker         help: "Start GPU worker process"     (rest-arguments 'rest))
    (command 'mesh           help: "Start IDWR mesh daemon"       (rest-arguments 'rest))
    (command 'mesh-serve     help: "Alias for mesh"               (rest-arguments 'rest))
    (command 'router         help: "Start EMMU cluster router"    (rest-arguments 'rest))
    (command 'cluster-router help: "Alias for router"             (rest-arguments 'rest))
    (command 'repl           help: "Interactive DAG CLI"          (rest-arguments 'rest))
    (command 'cli            help: "Alias for repl"               (rest-arguments 'rest))))

(def (%normalize-serve-cli-args args)
  (let lp ((xs args) (acc '()))
    (cond
      ((null? xs) (reverse acc))
      ((string=? (car xs) "--dry-run-boot")
       (if (and (pair? (cdr xs))
                (not (and (fx> (string-length (cadr xs)) 0)
                          (char=? (string-ref (cadr xs) 0) #\-))))
         (lp (cddr xs) (cons (cadr xs) (cons "--dry-run-boot" acc)))
         (lp (cdr xs) (cons "1" (cons "--dry-run-boot" acc)))))
      (else (lp (cdr xs) (cons (car xs) acc))))))

;; Declarative `:std/cli/getopt` parser for `kontinuum serve` from L1 `cli-serve-flags.json`.
(def (apply-serve-cli-flags! args)
  (let* ((flag->env (proto-cli-serve-flag-env-alist))
         (spec      (apply getopt
                      (cons (flag 'help "-h" "--help")
                            (map (lambda (p) (option (string->symbol (car p)) (car p) default: #f))
                                 flag->env))))
         (norm      (%normalize-serve-cli-args args)))
    (with-catch
      (lambda (e)
        (values #f (call-with-output-string (lambda (p) (display-exception e p)))))
      (lambda ()
        (let ((opt (getopt-parse spec norm)))
          (if (hash-get opt 'help)
            (values 'help #f)
            (begin
              (for-each (lambda (p)
                          (let ((v (hash-get opt (string->symbol (car p)))))
                            (when (string? v) (host-env-set! (cdr p) v))))
                        flag->env)
              (values #t #f))))))))

(def (parse-kontinuum-cli-command args (has-model-env? #f))
  (cond
    ((null? args)
     (if has-model-env? (values 'serve '()) (values 'repl '())))
    ((string->number (car args))
     (values 'repl args))
    ((and (fx> (string-length (car args)) 0) (char=? (string-ref (car args) 0) #\-))
     (with-catch
       (lambda (_e) (values 'unknown args))
       (lambda ()
         (let ((opt (getopt-parse %kontinuum-root-flags (list (car args)))))
           (cond ((hash-get opt 'help)    (values 'help '()))
                 ((hash-get opt 'version) (values 'version '()))
                 (else                    (values 'unknown args)))))))
    (else
     (with-catch
       (lambda (_e) (values 'unknown args))
       (lambda ()
         (let-values (((cmd opt) (getopt-parse %kontinuum-root-cli (cons (car args) (cons "--" (cdr args))))))
           (let ((rest (or (hash-get opt 'rest) '())))
             (case cmd
               ((help version)          (values cmd '()))
               ((mesh mesh-serve)       (values 'mesh rest))
               ((router cluster-router) (values 'router rest))
               ((repl cli)              (values 'repl rest))
               ((serve config gateway worker) (values cmd rest))
               (else                    (values 'unknown args))))))))))

;; Canonical POO base prototype for production server boot parameters.
(.def (ServeBootConfigBase. @ [])
  port:                 8080
  model-dir:            (host-model-dir-for-id (model-catalog-default-checkpoint-dir ModelCatalogProfile.))
  backend:              "auto"
  linear-mode:          "audit"
  format:               "auto"
  dtype:                "q4_0"
  kv-dtype:             "auto"
  weight-mem:           "auto"
  ssm-decoupled:        "auto"
  ssm-state:            "auto"
  max-seq-len:          4096
  max-batch:            16
  tokens-per-block:     16
  max-mem-mb:           0
  loop-core-start:      24
  loop-core-end:        40
  loop-max-passes:      3
  loop-passes:          3
  loop-coda-layers:     12
  loop-lora-alpha:      32.0
  loop-omega:           0.5
  self-spec:            "off"
  dynamic-depth-margin: 1.5
  dynamic-depth-prob:   0.70
  prefill-chunk:        64
  prefill-chunk-mode:   "adaptive"
  prefill-chunk-max:    256
  spec-verify-rows:     384
  tile-catalog-dir:     ""
  crucible-drift-bps:   11500)
(force-object ServeBootConfigBase.)

(def (%sbc-nonempty? s)
  (and (string? s) (fx> (string-length s) 0)))

(def (%sbc->str x)
  (cond
   ((string? x) x)
   ((symbol? x) (symbol->string x))
   ((pair? x)   (%sbc->str (car x)))
   (else "")))

(def (serve-boot-truthy-string? s)
  (and (%sbc-nonempty? s)
       (or (string=? s "1")
           (string=? s "true")
           (string=? s "TRUE")
           (string=? s "yes")
           (string=? s "on"))))

(def (%sbc-parse-int s fallback)
  (let ((n (and (%sbc-nonempty? s) (string->number s))))
    (if (and (integer? n) (exact? n)) n fallback)))

(def (%sbc-parse-real s fallback)
  (let ((n (and (%sbc-nonempty? s) (string->number s))))
    (if (and (real? n) (finite? n)) (exact->inexact n) fallback)))

(def (%sbc-err-str e)
  (call-with-output-string (lambda (p) (display-exception e p))))

(def (%sbc-resolve-param! params prov key env-val dir-val preset-val base-val)
  (cond
   ((not (eq? env-val 'absent))
    (hash-put! params key env-val)
    (hash-put! prov key "cli-env")
    env-val)
   ((not (eq? dir-val 'absent))
    (hash-put! params key dir-val)
    (hash-put! prov key "config-dir")
    dir-val)
   ((not (eq? preset-val 'absent))
    (hash-put! params key preset-val)
    (hash-put! prov key "workload-preset")
    preset-val)
   (else
    (hash-put! params key base-val)
    (hash-put! prov key "base-defaults")
    base-val)))

(def (%sbc-serving-slot-val rt slot-sym)
  (let ((p (and rt (memq 'serving (dynamic-config-domain-ids rt))
                (dynamic-config-active-proto rt 'serving))))
    (if (and p (.slot? p slot-sym))
      (.ref p slot-sym)
      'absent)))

(def (%sbc-tile-catalog-slot-val rt slot-sym)
  (let ((p (and rt (memq 'tile-catalog (dynamic-config-domain-ids rt))
                (dynamic-config-active-proto rt 'tile-catalog))))
    (if (and p (.slot? p slot-sym))
      (.ref p slot-sym)
      'absent)))

;; Derive model checkpoint directory strictly from Dynamic Config (`ModelCatalog` + POO `ModelProfile`).
(def (%sbc-default-model-dir-for-id mid)
  (host-model-dir-for-id (model-catalog-checkpoint-dir-for-id mid)))

(def (%sbc-domain-layer-present? rt domain-id)
  (and rt (memq domain-id (dynamic-config-domain-ids rt))
       (fx> (dynamic-config-active-gen rt domain-id) 1)))

(def (%sbc-domain-gens-hash rt)
  (let ((h (make-hash-table)))
    (when rt
      (for-each
        (lambda (did)
          (hash-put! h (symbol->string did) (dynamic-config-active-gen rt did)))
        (dynamic-config-domain-ids rt)))
    h))

(def (%sbc-apply-optional-preset! rt preset-id)
  (if (%sbc-nonempty? preset-id)
    (let-values (((ok? res) (dynamic-config-apply-preset! rt preset-id)))
      (if ok?
        (values #t #f)
        (values #f (or (hash-get res "error") "preset-apply-failed"))))
    (values #t #f)))

(def (%sbc-apply-optional-dir! rt config-dir)
  (if (%sbc-nonempty? config-dir)
    (with-catch
      (lambda (e) (values #f (%sbc-err-str e) 0))
      (lambda ()
        (dynamic-config-sync-dir! rt config-dir)
        (let ((loaded (dynamic-config-load-dir! rt config-dir)))
          (values #t #f loaded))))
    (values #t #f 0)))

;; Four-layer POO server boot planner (`cli-env > config-dir > workload-preset > base-defaults`).
;; Returns `(values ok? plan-hash rt-or-f)`.
;; When `dry-run?` is `#t`, NEVER mutates any global live serving runtime or atomic caches.
(def (resolve-serve-boot-plan
       env-lookup: (env-fn (lambda (k) (host-env-get k #f)))
       config-dir: (config-dir-opt #f)
       preset: (preset-opt #f)
       strict-doctor?: (strict-doctor? #t)
       dry-run?: (dry-run? #f)
       iface: (iface DefaultConfigInterface.)
       base-proto: (base-proto ServeBootConfigBase.))
  (let* ((env-str (lambda (k) (let ((v (env-fn k))) (and (%sbc-nonempty? v) v))))
         (cfg-dir (or (and (%sbc-nonempty? config-dir-opt) config-dir-opt)
                      (env-str "KONTINUUM_CONFIG_DIR")))
         (preset  (or (and (%sbc-nonempty? preset-opt) preset-opt)
                      (env-str "KONTINUUM_PRESET")))
         (rt      (make-dynamic-config-runtime iface config-dir: cfg-dir)))
    (let-values (((pre-ok? pre-err) (%sbc-apply-optional-preset! rt preset)))
      (if (not pre-ok?)
        (values #f
                (hash ("ok" #f)
                      ("dry_run" (and dry-run? #t))
                      ("strict_doctor" (and strict-doctor? #t))
                      ("preset" (or preset #f))
                      ("config_dir" (or cfg-dir #f))
                      ("stage" "workload-preset")
                      ("error" pre-err))
                #f)
        (let* ((preset-max-batch (if (%sbc-nonempty? preset)
                                  (%sbc-serving-slot-val rt 'max-concurrent-seqs)
                                  'absent))
              (preset-tc-dir    (if (and (%sbc-nonempty? preset)
                                         (%sbc-domain-layer-present? rt 'tile-catalog))
                                  (%sbc-tile-catalog-slot-val rt 'catalog-bundle-dir)
                                  'absent))
              (preset-drift-bps (if (and (%sbc-nonempty? preset)
                                         (%sbc-domain-layer-present? rt 'tile-catalog))
                                  (%sbc-tile-catalog-slot-val rt 'drift-threshold-bps)
                                  'absent))
              (preset-def-mid   (if (and (%sbc-nonempty? preset)
                                         (%sbc-domain-layer-present? rt 'models))
                                  (%sbc->str (dynamic-config-default-model-id rt))
                                  'absent))
              (preset-model-dir (if (and (string? preset-def-mid) (%sbc-nonempty? preset-def-mid))
                                  (%sbc-default-model-dir-for-id preset-def-mid)
                                  'absent)))
          (let-values (((dir-ok? dir-err loaded-leaves) (%sbc-apply-optional-dir! rt cfg-dir)))
            (if (not dir-ok?)
              (values #f
                      (hash ("ok" #f)
                            ("dry_run" (and dry-run? #t))
                            ("strict_doctor" (and strict-doctor? #t))
                            ("preset" (or preset #f))
                            ("config_dir" (or cfg-dir #f))
                            ("stage" "config-dir")
                            ("error" dir-err))
                      #f)
              (let* ((doctor      (dynamic-config-doctor-hash rt))
                     (doctor-ok?  (eq? (hash-get doctor "ok") #t))
                     (digest      (dynamic-config-bundle-digest rt))
                     (dir-max-b   (if (and (%sbc-nonempty? cfg-dir)
                                           (%sbc-domain-layer-present? rt 'serving)
                                           (not (equal? (%sbc-serving-slot-val rt 'max-concurrent-seqs)
                                                        preset-max-batch)))
                                    (%sbc-serving-slot-val rt 'max-concurrent-seqs)
                                    'absent))
                     (dir-tc-dir  (if (and (%sbc-nonempty? cfg-dir)
                                           (%sbc-domain-layer-present? rt 'tile-catalog)
                                           (not (equal? (%sbc-tile-catalog-slot-val rt 'catalog-bundle-dir)
                                                        preset-tc-dir)))
                                    (%sbc-tile-catalog-slot-val rt 'catalog-bundle-dir)
                                    'absent))
                     (dir-drift-b (if (and (%sbc-nonempty? cfg-dir)
                                           (%sbc-domain-layer-present? rt 'tile-catalog)
                                           (not (equal? (%sbc-tile-catalog-slot-val rt 'drift-threshold-bps)
                                                        preset-drift-bps)))
                                    (%sbc-tile-catalog-slot-val rt 'drift-threshold-bps)
                                    'absent))
                     (cur-def-mid (if (memq 'models (dynamic-config-domain-ids rt))
                                    (%sbc->str (dynamic-config-default-model-id rt))
                                    ""))
                     (dir-model-dir (if (and (%sbc-nonempty? cfg-dir)
                                             (%sbc-domain-layer-present? rt 'models)
                                             (%sbc-nonempty? cur-def-mid)
                                             (not (equal? cur-def-mid preset-def-mid)))
                                      (%sbc-default-model-dir-for-id cur-def-mid)
                                      'absent))
                     (params      (make-hash-table))
                     (prov        (make-hash-table))
                     (env-int-opt (lambda (k)
                                    (let ((s (env-str k)))
                                      (if s (%sbc-parse-int s 'absent) 'absent))))
                     (env-real-opt (lambda (k)
                                     (let ((s (env-str k)))
                                       (if s (%sbc-parse-real s 'absent) 'absent))))
                     (env-str-opt (lambda (k)
                                    (let ((s (env-str k)))
                                      (if s s 'absent))))
                     (port        (%sbc-resolve-param! params prov "port"
                                    (env-int-opt "KONTINUUM_PORT") 'absent 'absent (.@ base-proto port)))
                     (model-dir   (%sbc-resolve-param! params prov "model_dir"
                                    (env-str-opt "KONTINUUM_MODEL_DIR") dir-model-dir preset-model-dir (.@ base-proto model-dir)))
                     (backend     (%sbc-resolve-param! params prov "backend"
                                    (env-str-opt "KONTINUUM_BACKEND") 'absent 'absent (.@ base-proto backend)))
                     (linear-mode (%sbc-resolve-param! params prov "linear_mode"
                                    (env-str-opt "KONTINUUM_LINEAR_MODE") 'absent 'absent (.@ base-proto linear-mode)))
                     (fmt         (%sbc-resolve-param! params prov "format"
                                    (env-str-opt "KONTINUUM_FORMAT") 'absent 'absent (.@ base-proto format)))
                     (dtype       (%sbc-resolve-param! params prov "dtype"
                                    (env-str-opt "KONTINUUM_DTYPE") 'absent 'absent (.@ base-proto dtype)))
                     (kv-dtype    (%sbc-resolve-param! params prov "kv_dtype"
                                    (env-str-opt "KONTINUUM_KV_DTYPE") 'absent 'absent (.@ base-proto kv-dtype)))
                     (weight-mem  (%sbc-resolve-param! params prov "weight_mem"
                                    (env-str-opt "KONTINUUM_WEIGHT_MEM") 'absent 'absent (.@ base-proto weight-mem)))
                     (ssm-dec     (%sbc-resolve-param! params prov "ssm_decoupled"
                                    (env-str-opt "KONTINUUM_SSM_DECOUPLED") 'absent 'absent (.@ base-proto ssm-decoupled)))
                     (ssm-state   (%sbc-resolve-param! params prov "ssm_state"
                                    (env-str-opt "KONTINUUM_SSM_STATE") 'absent 'absent (.@ base-proto ssm-state)))
                     (ssm-slots   (%sbc-resolve-param! params prov "ssm_slots_env"
                                    (env-str-opt "KONTINUUM_SSM_SLOTS") 'absent 'absent #f))
                     (max-seq     (%sbc-resolve-param! params prov "max_seq_len"
                                    (env-int-opt "KONTINUUM_MAX_SEQ_LEN") 'absent 'absent (.@ base-proto max-seq-len)))
                     (max-batch   (%sbc-resolve-param! params prov "max_batch"
                                    (env-int-opt "KONTINUUM_MAX_BATCH") dir-max-b preset-max-batch
                                    (.@ base-proto max-batch)))
                     (tpb-base    (if (or (string=? dtype "ptq1_0") (string=? dtype "bonsai"))
                                    64
                                    (.@ base-proto tokens-per-block)))
                     (tpb         (%sbc-resolve-param! params prov "tokens_per_block"
                                    (env-int-opt "KONTINUUM_TOKENS_PER_BLOCK") 'absent 'absent tpb-base))
                     (arena-env   (%sbc-resolve-param! params prov "arena_blocks_env"
                                    (env-str-opt "KONTINUUM_ARENA_BLOCKS") 'absent 'absent #f))
                     (max-mem     (%sbc-resolve-param! params prov "max_mem_mb"
                                    (env-int-opt "KONTINUUM_MAX_MEM_MB") 'absent 'absent (.@ base-proto max-mem-mb)))
                     (loop-ov     (%sbc-resolve-param! params prov "loop_overlay"
                                    (env-str-opt "KONTINUUM_LOOP_OVERLAY") 'absent 'absent #f))
                     (_lcs        (%sbc-resolve-param! params prov "loop_core_start"
                                    (env-int-opt "KONTINUUM_LOOP_CORE_START") 'absent 'absent (.@ base-proto loop-core-start)))
                     (_lce        (%sbc-resolve-param! params prov "loop_core_end"
                                    (env-int-opt "KONTINUUM_LOOP_CORE_END") 'absent 'absent (.@ base-proto loop-core-end)))
                     (_lmp        (%sbc-resolve-param! params prov "loop_max_passes"
                                    (env-int-opt "KONTINUUM_LOOP_MAX_PASSES") 'absent 'absent (.@ base-proto loop-max-passes)))
                     (_lp         (%sbc-resolve-param! params prov "loop_passes"
                                    (env-int-opt "KONTINUUM_LOOP_PASSES") 'absent 'absent (.@ base-proto loop-passes)))
                     (_lcl        (%sbc-resolve-param! params prov "loop_coda_layers"
                                    (env-int-opt "KONTINUUM_LOOP_CODA_LAYERS") 'absent 'absent (.@ base-proto loop-coda-layers)))
                     (_lla        (%sbc-resolve-param! params prov "loop_lora_alpha"
                                    (env-real-opt "KONTINUUM_LOOP_LORA_ALPHA") 'absent 'absent (.@ base-proto loop-lora-alpha)))
                     (_lom        (%sbc-resolve-param! params prov "loop_omega"
                                    (env-real-opt "KONTINUUM_LOOP_OMEGA") 'absent 'absent (.@ base-proto loop-omega)))
                     (ss-env      (env-str "KONTINUUM_SELF_SPEC"))
                     (self-spec   (%sbc-resolve-param! params prov "self_spec"
                                    (if (and ss-env (not (string=? ss-env "auto"))) ss-env 'absent)
                                    'absent 'absent (.@ base-proto self-spec)))
                     (_ddm        (%sbc-resolve-param! params prov "dynamic_depth_margin"
                                    (env-real-opt "KONTINUUM_DYNAMIC_DEPTH_MARGIN") 'absent 'absent (.@ base-proto dynamic-depth-margin)))
                     (_ddp        (%sbc-resolve-param! params prov "dynamic_depth_prob"
                                    (env-real-opt "KONTINUUM_DYNAMIC_DEPTH_PROB") 'absent 'absent (.@ base-proto dynamic-depth-prob)))
                     (ss-win-base (if (or (string=? self-spec "looped") (string=? self-spec "tree")) 4 1))
                     (_ssw        (%sbc-resolve-param! params prov "self_spec_window"
                                    (env-int-opt "KONTINUUM_SELF_SPEC_WINDOW") 'absent 'absent ss-win-base))
                     (pf-chunk    (%sbc-resolve-param! params prov "prefill_chunk"
                                    (env-int-opt "KONTINUUM_PREFILL_CHUNK") 'absent 'absent (.@ base-proto prefill-chunk)))
                     (pf-mode     (%sbc-resolve-param! params prov "prefill_chunk_mode"
                                    (env-str-opt "KONTINUUM_PREFILL_CHUNK_MODE") 'absent 'absent (.@ base-proto prefill-chunk-mode)))
                     (pf-max-raw  (%sbc-resolve-param! params prov "prefill_chunk_max"
                                    (let ((v (env-int-opt "KONTINUUM_PREFILL_CHUNK_MAX")))
                                      (if (eq? v 'absent) 'absent (fxmax pf-chunk v)))
                                    'absent 'absent
                                    (if (string=? pf-mode "fixed") pf-chunk (fxmax pf-chunk (.@ base-proto prefill-chunk-max)))))
                     (pf-max      (if (string=? pf-mode "fixed") pf-chunk (fxmax pf-chunk pf-max-raw)))
                     (gpu-batch   (fxmax max-batch pf-max))
                     (_tok-env    (%sbc-resolve-param! params prov "tokenizer_path_env"
                                    (env-str-opt "KONTINUUM_TOKENIZER_PATH") 'absent 'absent #f))
                     (_svr        (%sbc-resolve-param! params prov "spec_verify_rows"
                                    (env-int-opt "KONTINUUM_SPEC_VERIFY_ROWS") 'absent 'absent (.@ base-proto spec-verify-rows)))
                     (tc-dir      (%sbc-resolve-param! params prov "tile_catalog_dir"
                                    (env-str-opt "KONTINUUM_TILE_CATALOG_DIR") dir-tc-dir preset-tc-dir (.@ base-proto tile-catalog-dir)))
                     (_tc-drift   (%sbc-resolve-param! params prov "crucible_drift_bps"
                                    (env-int-opt "KONTINUUM_CRUCIBLE_DRIFT_BPS") dir-drift-b preset-drift-bps (.@ base-proto crucible-drift-bps)))
                     (bounds-err  (cond
                                   ((or (not (fixnum? port)) (fx< port 1) (fx> port 65535))
                                    "port must be in [1, 65535]")
                                   ((or (not (fixnum? max-seq)) (fx< max-seq 64))
                                    "max_seq_len must be >= 64")
                                   ((or (not (fixnum? max-batch)) (fx< max-batch 1))
                                    "max_batch must be >= 1")
                                   ((or (not (fixnum? tpb)) (fx< tpb 1))
                                    "tokens_per_block must be >= 1")
                                   ((not (%sbc-nonempty? model-dir))
                                    "model_dir must be non-empty")
                                   ((and (%sbc-nonempty? tc-dir)
                                         (not (and (host-storage-file-exists? (host-storage-path-expand "catalog-manifest.json" tc-dir))
                                                   (host-storage-file-exists? (host-storage-path-expand "hardware-calibration.json" tc-dir)))))
                                    "tile_catalog_dir must contain sealed catalog-manifest.json and hardware-calibration.json")
                                   ((and strict-doctor? (not doctor-ok?))
                                    "cross-domain coupled doctor preflight failed")
                                   (else #f)))
                     (admitted?   (not bounds-err)))
                (hash-put! params "prefill_chunk_max" pf-max)
                (hash-put! params "gpu_batch" gpu-batch)
                (hash-put! params "has_loop_overlay" (%sbc-nonempty? loop-ov))
                (hash-put! params "active_model_profiles"
                           (if (memq 'models (dynamic-config-domain-ids rt))
                             (map %sbc->str (dynamic-config-active-model-profiles rt))
                             '()))
                (hash-put! params "default_model_id"
                           (if (memq 'models (dynamic-config-domain-ids rt))
                             (%sbc->str (dynamic-config-default-model-id rt))
                             ""))
                (let ((plan (hash ("ok" admitted?)
                                  ("dry_run" (and dry-run? #t))
                                  ("strict_doctor" (and strict-doctor? #t))
                                  ("preset" (or preset #f))
                                  ("config_dir" (or cfg-dir #f))
                                  ("loaded_leaves" loaded-leaves)
                                  ("bundle_digest" digest)
                                  ("active_gens" (%sbc-domain-gens-hash rt))
                                  ("doctor_ok" doctor-ok?)
                                  ("doctor" doctor)
                                  ("params" params)
                                  ("provenance" prov)
                                  ("error" (or bounds-err #f)))))
                  (values admitted? plan (and admitted? (not dry-run?) rt)))))))))))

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

;; Atomically install a validated boot runtime into `cli-bridge` wait-free caches.
(def (install-active-serve-boot-runtime! rt (preset-id #f))
  (when rt
    (let ((cdir (dynamic-config-dir rt)))
      (when (%sbc-nonempty? cdir)
        (dynamic-config-watch-dir! rt cdir)))
    (set-active-serve-preset-id! preset-id)
    (install-active-serve-dynamic-config! rt))
  #t)

;; Zero-GPU scientific `--dry-run-boot` runner: prints deterministic JSON boot plan
;; and returns exit code `0` (admitted) or `2` (rejected).
(def (run-serve-dry-run-boot!
       env-lookup: (env-fn (lambda (k) (host-env-get k #f)))
       config-dir: (config-dir-opt #f)
       preset: (preset-opt #f)
       strict-doctor?: (strict-doctor? #t)
       out-port: (out-port (host-console-output-port)))
  (let-values (((ok? plan _rt)
                (resolve-serve-boot-plan
                  env-lookup: env-fn
                  config-dir: config-dir-opt
                  preset: preset-opt
                  strict-doctor?: strict-doctor?
                  dry-run?: #t)))
    (display (json->string plan) out-port)
    (newline out-port)
    (force-output out-port)
    (if ok? 0 2)))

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
;; `Runtime.config` defaults (`enable-thinking`, `thinking-max-tokens`,
;; `answer-max-tokens`, `default-max-tokens`). Returns an 10-slot vector:
;; `#(enable-thinking? max-toks n-choices stream? include-usage? prio-boost ban-substr session-id tool-ttl-ms timeout-ms thinking-budget)`.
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
