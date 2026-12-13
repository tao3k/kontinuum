#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Pure-Scheme POO Tile Crucible Combat Tuner, Real-Data Wave
;;; Boundary Profiler, Self-Crystallizer & Turn-Quiescent Hot-Swap CLI
;;; (`dev/tune-tile-crucible.ss`).
;;;
;;; Open protocol surface consumable externally by Weaver (Weavr) and Marlin.
;;;
;;; Usage examples:
;;;   ./dev/tune-tile-crucible.ss --list-presets
;;;   ./dev/tune-tile-crucible.ss --measure-wave --mock-tape --quiet
;;;   ./dev/tune-tile-crucible.ss --wave-boundary-json '{"schema":"dsl/wave-boundary-spec",...}' --quiet
;;;   ./dev/tune-tile-crucible.ss --preset fused-sparse-moe-gate-up --platform macos-apple-pro \
;;;     --out-module /tmp/crystallized-ops.ss --json-feedback /tmp/llm-feedback.json --hotswap-verify

(import :std/cli/getopt
        :std/encoding/json
        (only-in :clan/poo/object .@ .cc)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap)

(export main
        resolve-cli-crucible-preset
        run-tune-tile-crucible-cli!)

(def +cli-preset-table+
  '(("apple-silicon-combat"      "Dual-weight RMSNorm+GEMM/SwiGLU Apple Silicon combat suite")
    ("fused-rmsnorm-gemm"        "Multi-axis fused RMSNorm + Q4_0/Q8_0/Q4_K GEMM sweep")
    ("fused-rmsnorm-swiglu-ffn"  "Fused RMSNorm + dual-weight SwiGLU FFN sweep")
    ("fused-rope-shortlist"      "Fused RoPE rotation + closed-set shortlist / softcap decode sweep")
    ("formal-verified"           "Lean-4 + Quint FunFlow dual-CAS-gated RMSNorm+GEMM sweep")
    ("fused-sparse-moe-gate-up"  "Sparse-routed MoE idx-map (warm-uma) + dual-weight SwiGLU/Down sweep")
    ("fused-moe-mega-prefill"    "High-throughput BM=64 Paired-K Mega MoE prefill sweep")
    ("recurrent-gdn-cow-state"   "Stateful RecurrentGdnTileOp CoW 0-ULP fork/rollback sweep")
    ("epistemic-super-attention" "Super32 exact interval-pruning & GQA-folded CoW attention sweep")))

(def (resolve-cli-crucible-preset (name : :string))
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

(def %crucible-cli
  (getopt
    (flag   'list-presets       "--list-presets"
            help: "List all built-in declarative POO tile-crucible presets and exit")
    (flag   'measure-wave       "--measure-wave"
            help: "Run real-data 4-mode multi-operator wave boundary blind-tape profiler and exit")
    (option 'wave-preset        "--wave-preset"
            default: "decode-shortlist"
            help: "Wave preset: decode-shortlist | sparse-moe-gate-up-down | recurrent-gdn-cow | attention-super-prune | cold-bitplane-stream | packstore-async-mmap")
    (flag   'compare-cross-tier "--compare-cross-tier"
            help: "Run single cross-tier EMMU migration vs explicit-staged-transfer benchmark")
    (flag   'compare-all-tiers  "--compare-all-tiers"
            help: "Run all 3 EMMU cross-tier benchmarks (warm-uma->hot-gpu, cold-bitplane->hot-gpu, packstore->warm-uma)")
    (flag   'capture-calibration "--capture-calibration"
            help: "Capture 6-wave + 3-tier EMMU + anchor crucible calibration via LiveMetalTapeActuator and freeze snapshot")
    (option 'out-calibration    "--out-calibration"
            default: #f
            help: "Atomically write FNV-1a-sealed dsl/crucible-hardware-calibration JSON snapshot to path")
    (flag   'recovery-drill     "--recovery-drill"
            help: "Execute 4-epoch crystallized catalog disk persistence, cold-boot, mid-turn hot-recovery & tamper drill")
    (option 'bundle-dir         "--bundle-dir"
            default: "/tmp/kontinuum-crystallized-bundle"
            help: "Target directory for crystallized catalog bundle persistence & recovery drill")
    (option 'preset             "--preset" "-p"
            default: "apple-silicon-combat"
            help: "Built-in crucible preset name")
    (option 'platform           "--platform" "-m"
            default: "macos-apple-pro"
            help: "Target Profiles.platforms machine id (e.g. macos-apple-pro, universal)")
    (option 'warmup             "--warmup"
            default: "1"
            help: "Untimed GPU warmup iterations per (op, shape, batch)")
    (option 'iters              "--iters" "-n"
            default: "3"
            help: "Timed blind-tape iterations per (op, shape, batch)")
    (flag   'mock-tape          "--mock-tape"
            help: "Use deterministic data-aware mock blind-tape actuator (for CI / headless dry-run)")
    (flag   'require-hardware   "--require-hardware"
            help: "Fail closed if live Metal GPU blind-tape hardware is unavailable")
    (option 'formal-cas-dir     "--formal-cas-dir"
            default: ".cache/tile-crucible-formal-cas"
            help: "L2 crash-atomic formal FunFlow CAS directory")
    (flag   'no-formal-cache    "--no-formal-cache"
            help: "Force cold Stage-A formal proof gate evaluation (bypass L1/L2 CAS)")
    (option 'spec-json          "--spec-json"
            default: #f
            help: "Inline JSON string or file path containing dsl/tile-op-spec-v1 candidate")
    (option 'wave-boundary-json "--wave-boundary-json" "-w"
            default: #f
            help: "Inline JSON string or file path containing dsl/wave-boundary-spec for 3-horizon Shannon & anti-hacking verification")
    (option 'out-module         "--out-module" "-o"
            default: #f
            help: "Atomically write self-crystallized Pareto .ss module to path")
    (option 'out-overlay        "--out-overlay"
            default: #f
            help: "Atomically write calibrated Tier-2 DynamicConfig JSON overlay to path")
    (option 'json-feedback      "--json-feedback" "-j"
            default: #f
            help: "Write unified crucible/llm-feedback JSON report to path (or '-' for stdout)")
    (flag   'hotswap-verify     "--hotswap-verify"
            help: "Verify zero-downtime turn-quiescent Runtime.evolution hot-swap & mid-turn deferral")
    (flag   'quiet              "--quiet" "-q"
            help: "Suppress human-readable banner and emit compact JSON summary only")))

(def (%parse-nonneg-fixnum (raw : :string) (flag-name : :string) (min-v : :fixnum))
  (let ((n (string->number raw)))
    (unless (and (integer? n) (exact? n) (fx>= n min-v))
      (error "Invalid integer CLI option" flag-name raw))
    n))

(def (%atomic-write-text-file! (path : :string) (content : :string)) => :void
  (let* ((dir (path-directory path))
         (tmp (string-append path ".tmp.cli")))
    (when (and (string? dir) (> (string-length dir) 0) (not (file-exists? dir)))
      (create-directory* dir))
    (with-catch
      (lambda (e)
        (when (file-exists? tmp)
          (with-catch void (lambda () (delete-file tmp))))
        (raise e))
      (lambda ()
        (call-with-output-file tmp
          (lambda (p)
            (display content p)
            (newline p)
            (force-output p)))
        (rename-file tmp path)))))

(def (%load-spec-json-arg (arg : :string)) => :string
  (if (and (> (string-length arg) 0)
           (not (char=? (string-ref arg 0) #\{))
           (file-exists? arg))
    (call-with-input-file arg (lambda (p) (read-line p #f)))
    arg))

(def (%fmt-2dp (x : :real)) => :string
  (let* ((scaled (inexact->exact (round (* (exact->inexact x) 100.0))))
         (whole  (quotient scaled 100))
         (frac   (abs (remainder scaled 100))))
    (string-append (number->string whole) "."
                   (if (< frac 10) "0" "")
                   (number->string frac))))

(def (%run-quiescent-hotswap-smoke! adaptation base-plat-sym)
  (let* ((base-mach (load-machine-profile base-plat-sym))
         (coord     (make-quiescent-catalog-coordinator
                      initial-machine:       base-mach
                      publish-process-wide?: #f))
         (_pinned   (quiescent-coord-open-turn! coord))
         (_tool     (quiescent-coord-stage-tool! coord 1))
         (staged-r  (hotswap-crucible-adaptation-at-quiescent-epoch! coord adaptation))
         (mid-safe? (eq? (quiescent-coord-active-machine coord) base-mach))
         (_cthink   (quiescent-coord-close-think! coord))
         (post-snap (quiescent-coord-close-turn! coord))
         (tel       (quiescent-coord-telemetry coord)))
    (hash ("staged_mid_turn_outcome" (symbol->string (.@ staged-r outcome)))
          ("mid_turn_zero_tear"      mid-safe?)
          ("committed_epoch_id"      (.@ post-snap epoch-id))
          ("committed_fence_gen"     (.@ post-snap fence-gen))
          ("boundary_commits"        (.@ tel boundary-commits))
          ("weight_reloads"          (.@ tel weight-reloads))
          ("torn_reads"              (.@ tel torn-reads))
          ("fence_safe"              (.@ tel fence-safe?)))))

(def (%maybe-run-calibration-or-recovery! opt warmup iters mock? req-hw?)
  (let ((plat-sym (string->symbol (hash-get opt 'platform)))
        (act      (if mock? (make-deterministic-mock-tape-actuator) LiveMetalTapeActuator.))
        (fb-pol   (if req-hw? 'require-hardware 'pareto-model-when-unavailable)))
    (cond
      ((hash-get opt 'capture-calibration)
       (let ((snap (capture-hardware-wave-and-tier-calibration!
                     platform-spec:   plat-sym
                     actuator:        act
                     fallback-policy: fb-pol
                     warmup-iters:    warmup
                     timed-iters:     iters
                     out-path:        (hash-get opt 'out-calibration))))
         (displayln (hardware-calibration-snapshot->json snap))
         snap))
      ((hash-get opt 'recovery-drill)
       (let* ((bdir (or (hash-get opt 'bundle-dir) "/tmp/kontinuum-crystallized-bundle"))
              (rcpt (run-crystallized-cold-and-hot-recovery-drill!
                      bdir
                      platform-spec:   plat-sym
                      actuator:        act
                      fallback-policy: fb-pol
                      warmup-iters:    warmup
                      timed-iters:     iters)))
         (displayln (catalog-recovery-drill-receipt->json rcpt))
         rcpt))
      (else #f))))

(def (run-tune-tile-crucible-cli! opt)
  (when (hash-get opt 'list-presets)
    (for-each
      (lambda (row)
        (displayln "  " (car row) "  —  " (cadr row)))
      +cli-preset-table+)
    (exit 0))
  (let* ((warmup   (%parse-nonneg-fixnum (hash-get opt 'warmup) "--warmup" 0))
         (iters    (%parse-nonneg-fixnum (hash-get opt 'iters) "--iters" 1))
         (mock?    (and (hash-get opt 'mock-tape) #t))
         (req-hw?  (and (hash-get opt 'require-hardware) #t))
         (quiet?   (and (hash-get opt 'quiet) #t))
         (early    (%maybe-run-calibration-or-recovery! opt warmup iters mock? req-hw?)))
    (or early
        (if (or (hash-get opt 'measure-wave)
                (hash-get opt 'compare-cross-tier)
                (hash-get opt 'compare-all-tiers))
      (let* ((hw-live?   (and (not mock?) (fx= ((.@ LiveMetalTapeActuator. is-healthy)) 1)))
             (_guard     (when (and req-hw? (not hw-live?))
                           (error "--require-hardware set but live Metal GPU blind-tape actuator is offline")))
             (act        (if hw-live?
                           LiveMetalTapeActuator.
                           (make-deterministic-mock-tape-actuator)))
             (wp-name    (or (hash-get opt 'wave-preset) "decode-shortlist"))
             (wspec      (or (resolve-wave-timing-preset wp-name)
                             (error "Unknown --wave-preset" wp-name +wave-timing-preset-ids+)))
             (x-tier?    (and (hash-get opt 'compare-cross-tier) #t))
             (all-tiers? (and (hash-get opt 'compare-all-tiers) #t))
             (wrep       (and (hash-get opt 'measure-wave)
                              (compare-wave-boundary-modes!
                                wspec actuator: act warmup-iters: warmup timed-iters: iters)))
             (xrep       (and x-tier?
                              (let ((eff-w (if (eq? (.@ wspec prod-tier) (.@ wspec cons-tier))
                                             SparseMoeGateUpDownWaveSpec.
                                             wspec)))
                                (case (.@ eff-w prod-tier)
                                  ((cold-bitplane)
                                   (compare-cold-bitplane-stream-migration!
                                     eff-w actuator: act warmup-iters: warmup timed-iters: iters))
                                  ((packstore)
                                   (compare-packstore-async-pagein-migration!
                                     eff-w actuator: act warmup-iters: warmup timed-iters: iters))
                                  (else
                                   (compare-cross-tier-uma-migration!
                                     eff-w actuator: act warmup-iters: warmup timed-iters: iters))))))
             (srep       (and all-tiers?
                              (compare-all-cross-tier-migrations!
                                actuator: act warmup-iters: warmup timed-iters: iters))))
        (if quiet?
          (cond
            (srep (displayln (cross-tier-residency-suite->json srep)))
            ((and wrep xrep)
             (displayln (json->string (hash ("wave_report" (wave-boundary-comparison->hash wrep))
                                            ("cross_tier" (cross-tier-uma-comparison->hash xrep))))))
            (xrep (displayln (cross-tier-uma-comparison->json xrep)))
            (else (displayln (wave-boundary-comparison->json wrep))))
          (begin
            (when wrep
              (displayln "=== Kontinuum Real-Data 4-Mode Operator Wave Blind-Tape Report ===")
              (displayln "  wave_id        : " (.@ wrep wave-id)
                         " [B=" (.@ wrep batch-m) " K=" (.@ wrep dim-in)
                         " Mid=" (.@ wrep dim-mid) " Out=" (.@ wrep dim-out) "]")
              (displayln "  actuator       : " (.@ wrep actuator-id)
                         " -> winner=" (.@ wrep winner-sync-mode)
                         " (" (%fmt-2dp (.@ wrep winner-wave-us)) " us vs drain "
                         (%fmt-2dp (.@ wrep drain-baseline-us)) " us, "
                         (%fmt-2dp (.@ wrep speedup-vs-drain)) "x)")
              (for-each
                (lambda (mr)
                  (displayln "    [" (.@ mr sync-mode) "] admitted=" (.@ mr admitted?)
                             " reason=" (.@ mr reason)
                             " us=" (%fmt-2dp (.@ mr measured-wave-us))
                             " cbs=" (.@ mr cb-submissions-per-iter)
                             " uploaded_B=" (.@ mr uploaded-bytes)
                             " mid_B=" (.@ mr materialized-mid-bytes)
                             " cow_intact=" (.@ mr cow-parent-intact?)
                             " nan_inf=" (.@ mr nan-inf-words)))
                (.@ wrep mode-receipts)))
            (when xrep
              (displayln "=== Kontinuum Cross-Residency-Tier EMMU Benchmark ===")
              (displayln "  wave_id        : " (.@ xrep wave-id)
                         " (" (.@ xrep source-tier) " -> " (.@ xrep target-tier)
                         ", clos=" (.@ xrep clos-resolved-migration) ")")
              (displayln "  silent_blocked : " (.@ xrep silent-cross-tier-blocked?)
                         " | digest_parity=" (.@ xrep output-digest-parity?)
                         " | bytes_saved=" (.@ xrep extra-staging-bytes-saved) " B")
              (displayln "  native_emmu    : " (%fmt-2dp (.@ xrep zero-copy-uma-us)) " us vs staged "
                         (%fmt-2dp (.@ xrep explicit-staged-us)) " us ("
                         (%fmt-2dp (.@ xrep speedup-vs-staged)) "x, saved "
                         (%fmt-2dp (.@ xrep saved-migration-us)) " us)"))
            (when srep
              (displayln "=== Kontinuum 3-Transition Multi-Tier EMMU Residency Suite ===")
              (displayln "  silent_blocked : " (.@ srep all-silent-blocked?)
                         " | digest_parity=" (.@ srep all-digest-parity?)
                         " | total_saved_B=" (.@ srep total-staging-bytes-saved)
                         " | total_saved_us=" (%fmt-2dp (.@ srep total-saved-migration-us))))))
        (or srep xrep wrep))
      (let* ((wb-j-arg    (hash-get opt 'wave-boundary-json))
             (wb-rcpt     (and (string? wb-j-arg)
                               (validate-wave-boundary-json (%load-spec-json-arg wb-j-arg)))))
        (when (and wb-rcpt (not (.@ wb-rcpt admitted?)))
          (displayln (json->string (wave-boundary-receipt->hash wb-rcpt)))
          (error "Wave-boundary Shannon / anti-reward-hacking admission gate rejected candidate"
                 (.@ wb-rcpt reason)))
        (let* ((preset-str  (hash-get opt 'preset))
               (base-spec   (or (resolve-cli-crucible-preset preset-str)
                                (error "Unknown --preset (run --list-presets)" preset-str)))
               (plat-sym    (string->symbol (hash-get opt 'platform)))
               (cas-dir     (hash-get opt 'formal-cas-dir))
               (no-cache?   (and (hash-get opt 'no-formal-cache) #t))
               (spec-j-arg  (hash-get opt 'spec-json))
               (out-mod     (hash-get opt 'out-module))
               (out-ov      (hash-get opt 'out-overlay))
               (out-fb      (hash-get opt 'json-feedback))
               (hs-verify?  (and (hash-get opt 'hotswap-verify) #t))
               (spec1       (.cc base-spec
                                 formal-cas-dir: cas-dir
                                 formal-policy:  (if no-cache? 'force-cold (.@ base-spec formal-policy))))
               (spec2       (if (string? spec-j-arg)
                              (.cc spec1
                                   json-specs: (append (.@ spec1 json-specs)
                                                       (list (%load-spec-json-arg spec-j-arg))))
                              spec1))
               (act         (if mock?
                              (make-deterministic-mock-tape-actuator)
                              LiveMetalTapeActuator.))
               (fb-pol      (if req-hw? 'require-hardware 'pareto-model-when-unavailable))
               (adpt        (run-crucible-platform-adaptation!
                              spec2
                              platform-spec:    plat-sym
                              actuator:         act
                              warmup-iters:     warmup
                              timed-iters:      iters
                              fallback-policy:  fb-pol
                              crystallize-path: out-mod))
               (rep         (.@ adpt crucible-report))
               (fgate       (.@ rep formal-gate))
               (tstats      (.@ adpt timer-stats))
               (fb-obj      (if wb-rcpt
                              (build-crucible-llm-feedback
                                rep +default-tile-solver-calibration+ wb-rcpt)
                              (.@ adpt llm-feedback)))
               (fb-json     (crucible-llm-feedback->json fb-obj))
               (ov-json     (.@ adpt dynamic-overlay-json))
               (hs-summary  (and hs-verify? (%run-quiescent-hotswap-smoke! adpt plat-sym))))
          (when (string? out-ov)
            (%atomic-write-text-file! out-ov ov-json))
          (when (and (string? out-fb) (not (string=? out-fb "-")))
            (%atomic-write-text-file! out-fb fb-json))
          (if quiet?
            (let ((summary (hash ("ok"                  (.@ adpt admitted?))
                                 ("crucible_id"         (symbol->string (.@ rep crucible-id)))
                                 ("platform_id"         (symbol->string (.@ adpt platform-id)))
                                 ("adaptation_tier"     (symbol->string (.@ adpt adaptation-tier)))
                                 ("formal_cas_tier"     (symbol->string (.@ fb-obj formal-cas-tier)))
                                 ("candidate_count"     (.@ rep candidate-count))
                                 ("trials_executed"     (.@ rep trials-executed))
                                 ("pareto_winners"      (length (.@ rep pareto-winners)))
                                 ("promoted_ops"        (length (.@ adpt promoted-op-specs)))
                                 ("actuator_id"         (symbol->string (.@ tstats actuator-id)))
                                 ("hardware_healthy"    (.@ tstats hardware-healthy?))
                                 ("compiled_psos"       (.@ tstats compiled-psos))
                                 ("uploaded_bytes"      (.@ tstats uploaded-bytes))
                                 ("verified_readbacks"  (.@ tstats verified-readbacks))
                                 ("hardware_dispatches" (.@ tstats hardware-dispatches))
                                 ("fallback_dispatches" (.@ tstats fallback-dispatches)))))
              (when wb-rcpt (hash-put! summary "wave_boundary" (wave-boundary-receipt->hash wb-rcpt)))
              (when hs-summary (hash-put! summary "quiescent_hotswap" hs-summary))
              (when (string? out-mod) (hash-put! summary "crystallized_module" out-mod))
              (displayln (json->string summary)))
            (begin
              (displayln "=== Kontinuum Pure-Scheme POO Tile Crucible Combat Report ===")
              (displayln "  crucible       : " (.@ rep crucible-id) " (preset=" preset-str ")")
              (displayln "  platform       : " (.@ adpt platform-id)
                         " -> tier=" (.@ adpt adaptation-tier)
                         " (promoted_ops=" (length (.@ adpt promoted-op-specs)) ")")
              (displayln "  formal_gate    : tier=" (.@ fb-obj formal-cas-tier)
                         " dag=" (.@ fgate dag-digest))
              (displayln "  actuator       : " (.@ tstats actuator-id)
                         " healthy=" (.@ tstats hardware-healthy?)
                         " psos=" (.@ tstats compiled-psos)
                         " uploaded_B=" (.@ tstats uploaded-bytes)
                         " readbacks=" (.@ tstats verified-readbacks)
                         " hw_runs=" (.@ tstats hardware-dispatches))
              (displayln "  candidates     : " (.@ rep candidate-count)
                         " | trials=" (.@ rep trials-executed)
                         " | invariants_ok=" (.@ rep all-invariants-ok?))
              (displayln "  pareto_winners :")
              (for-each
                (lambda (w)
                  (displayln "    [B=" (.@ w batch-m) " N=" (.@ w dim-n) " K=" (.@ w dim-k) "] "
                             (.@ w winner-pso)
                             "  us=" (%fmt-2dp (.@ w measured-us))
                             "  dram_roof=" (%fmt-2dp (.@ w dram-roof-pct)) "%"
                             "  bottleneck=" (.@ w dominant-bottleneck)))
                (.@ rep pareto-winners))
              (displayln "  dynamic_overlay: " ov-json)
              (when (string? out-mod)
                (displayln "  crystallized   : " out-mod))
              (when (string? out-ov)
                (displayln "  overlay_file   : " out-ov))
              (when hs-summary
                (displayln "  quiescent_swap : mid_turn=" (hash-get hs-summary "staged_mid_turn_outcome")
                           " zero_tear=" (hash-get hs-summary "mid_turn_zero_tear")
                           " epoch=" (hash-get hs-summary "committed_epoch_id")
                           " weight_reloads=" (hash-get hs-summary "weight_reloads")
                           " torn_reads=" (hash-get hs-summary "torn_reads")))
              (when (and (string? out-fb) (string=? out-fb "-"))
                (displayln fb-json))))
          adpt))))))

(def (main . args)
  (let ((opt (getopt-parse %crucible-cli args)))
    (run-tune-tile-crucible-cli! opt)
    (void)))
