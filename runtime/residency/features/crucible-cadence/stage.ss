;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Autonomous Pareto-Drift Cadence Stage, Declarative `tile-catalog`
;;; Config-Domain Sync & Auto-Persistence Bridge
;;; (`runtime/residency/features/crucible-cadence/stage.ss`).
;;;
;;; Links `CadenceOrchestratorProto.` + `self-evolution` and
;;; `Runtime.config` (`tile-catalog` domain) directly to
;;; `Kernel.tile-crucible` and `Runtime.evolution` (`quiescent-catalog-coordinator`):
;;;   1. `sync-quiescent-crucible-from-config-runtime!`: synchronizes a resolved
;;;      `Runtime.config` `'tile-catalog` domain (or four-layer boot plan override)
;;;      into `quiescent-catalog-coordinator` without bespoke entrypoint cold-mounts.
;;;   2. Classifies live decode/prefill waves into 3 operator regimes:
;;;        - `'recurrent-register-stream` (`B <= 4` -> `RecurrentGdnCowStateCrucible.`)
;;;        - `'sparse-moe-verify`         (`5 <= B <= 32` -> `FusedSparseMoeGateUpCrucible.`)
;;;        - `'mega-moe-prefill`          (`B >= 33` -> `FusedMoeMegaPrefillCrucible.`)
;;;   3. Tracks per-regime EWMA wave latency vs expected Pareto baseline in
;;;      frequency/power-envelope-normalized basis points (`10000` = `1.00x`),
;;;      enforcing hysteresis streak, cooldown windows, and `host_pressure_level == 0`.
;;;   4. Auto-persists newly promoted crystallized operator bundles to disk via
;;;      `persist-crystallized-catalog-bundle!` and writes fitted calibration
;;;      coefficients back to the `evolution` layer of `tile-catalog` (strictly
;;;      respecting `UserCase > Evolution` precedence).
;;;
;;; Strictly ZERO raw mutexes / SpinLocks (`:std/sync/atomic` + CLH FIFO gate), ZERO `Any`.

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call .mix .slot? object?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get)
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  current-server-quiescent-crucible-coordinator
  install-server-quiescent-crucible-coordinator!
  reset-server-quiescent-crucible-coordinator!
  sync-quiescent-crucible-from-config-runtime!
  classify-wave-crucible-regime
  default-regime-crucible-preset
  make-crucible-pareto-cadence-stage
  bind-evolution-rollback-to-crucible!)

;; ---------------------------------------------------------------------------
;; 1. Shared Wait-Free Server Quiescent Coordinator Singleton & Config Sync
;; ---------------------------------------------------------------------------

(def %shared-crucible-coord-box (make-atomic-box #f))

(def (install-server-quiescent-crucible-coordinator!
       initial-machine:       (init-mach #f)
       evo-engine:            (evo-eng #f)
       publish-process-wide?: (pub-global? #t)
       phys-gdn-slots:        (gdn-slots 8))
  => quiescent-catalog-coordinator
  (let ((coord (make-quiescent-catalog-coordinator
                 initial-machine:       (or init-mach (active-machine-profile))
                 evo-engine:            evo-eng
                 publish-process-wide?: pub-global?
                 phys-gdn-slots:        gdn-slots)))
    (atomic-box-set! %shared-crucible-coord-box coord (memory-order release))
    (:- coord quiescent-catalog-coordinator)))

(def (current-server-quiescent-crucible-coordinator)
  => quiescent-catalog-coordinator
  (:- (or (atomic-box-ref %shared-crucible-coord-box (memory-order acquire))
          (let ((cand (make-quiescent-catalog-coordinator
                        initial-machine:       (active-machine-profile)
                        publish-process-wide?: #t)))
            (let ((prev (atomic-box-compare-and-swap! %shared-crucible-coord-box #f cand (memory-order acquire-release))))
              (if (eq? prev #f) cand prev))))
      quiescent-catalog-coordinator))

(def (reset-server-quiescent-crucible-coordinator!
       initial-machine:       (init-mach AppleSiliconProMachine.)
       publish-process-wide?: (pub-global? #t))
  => quiescent-catalog-coordinator
  (install-server-quiescent-crucible-coordinator!
    initial-machine:       init-mach
    publish-process-wide?: pub-global?))

(def (%round-4dp (v : :real)) => :flonum
  (/ (round (* (exact->inexact v) 10000.0)) 10000.0))

;; Synchronizes the resolved `tile-catalog` domain (from `Runtime.config` and/or
;; four-layer `serve-boot-config` `tile_catalog_dir` override) onto `coord` via
;; turn-quiescent staging/commit — zero ad-hoc cold-mount in `kontinuum-serve.ss`.
(def (sync-quiescent-crucible-from-config-runtime!
       rt
       coordinator:       (coord-opt #f)
       override-dir:      (ov-dir-opt #f)
       host-jitter-pct:   (jitter-pct 0)
       expected-base-gen: (exp-gen-opt #f))
  (let* ((coord   (if (quiescent-catalog-coordinator? coord-opt)
                    coord-opt
                    (current-server-quiescent-crucible-coordinator)))
         (t-proto (and rt (memq 'tile-catalog (dynamic-config-domain-ids rt))
                       (dynamic-config-active-proto rt 'tile-catalog)))
         (eff-dir (cond
                    ((and (string? ov-dir-opt) (fx> (string-length ov-dir-opt) 0))
                     ov-dir-opt)
                    ((and (object? t-proto) (.slot? t-proto 'catalog-bundle-dir)
                          (fx> (string-length (.@ t-proto catalog-bundle-dir)) 0))
                     (.@ t-proto catalog-bundle-dir))
                    (else ""))))
    (cond
      ((fx> (string-length eff-dir) 0)
       (hot-recover-quiescent-coordinator-from-bundle!
         coord eff-dir
         host-jitter-pct:   jitter-pct
         expected-base-gen: exp-gen-opt))
      ((object? t-proto)
       (let* ((plat-id (.@ t-proto target-platform-id))
              (cn-fac  (%round-4dp (.@ t-proto coalesced-narrow-factor)))
              (zs-fac  (%round-4dp (.@ t-proto zero-shift-factor)))
              (fp-fac  (%round-4dp (.@ t-proto fp32-epilogue-factor)))
              (ov-json (json->string
                         (hash ("ops"
                                (hash ("coalesced-narrow-factor" cn-fac)
                                      ("zero-shift-factor"       zs-fac)
                                      ("fp32-epilogue-factor"    fp-fac))))))
              (mach    (load-machine-profile plat-id dynamic-overlay: ov-json)))
         (quiescent-coord-stage-or-commit!
           coord mach
           artifact-digest:   (string-append "tile-catalog-domain:"
                                             (symbol->string plat-id))
           promoted-op-count: 0
           verified?:         #t
           pareto-gain?:      #t
           host-jitter-pct:   jitter-pct
           expected-base-gen: exp-gen-opt)))
      (else #f))))

;; ---------------------------------------------------------------------------
;; 2. Batch-Regime Classification & Default Crucible Preset Routing
;; ---------------------------------------------------------------------------

(def (classify-wave-crucible-regime (tokens-decoded : :fixnum)) => :symbol
  (cond
    ((fx<= tokens-decoded 4)  'recurrent-register-stream)
    ((fx<= tokens-decoded 32) 'sparse-moe-verify)
    (else                     'mega-moe-prefill)))

(def (default-regime-crucible-preset (regime : :symbol) (_tokens : :fixnum))
  (case regime
    ((recurrent-register-stream) RecurrentGdnCowStateCrucible.)
    ((sparse-moe-verify)         FusedSparseMoeGateUpCrucible.)
    ((mega-moe-prefill)          FusedMoeMegaPrefillCrucible.)
    (else                        AppleSiliconCombatCrucible.)))

(def (%trim-recent-adapts (xs : :list) (cap : :fixnum)) => :list
  (let ((n (length xs)))
    (if (fx<= n cap)
      xs
      (let lp ((cur xs) (drop-n (fx- n cap)))
        (if (fx<= drop-n 0) cur (lp (cdr cur) (fx- drop-n 1)))))))

;; ---------------------------------------------------------------------------
;; 3. Composable `CadenceStageProto.` Factory (`make-crucible-pareto-cadence-stage`)
;; ---------------------------------------------------------------------------

(def (make-crucible-pareto-cadence-stage
       coordinator:            (coord-opt #f)
       stage-name:             (stage-name 'crucible-pareto-calibration)
       cadence-events:         (cadence-events 4)
       drift-threshold-bps:    (drift-bps 11500)
       hysteresis-windows:     (hyst-req 2)
       cooldown-windows:       (cool-wins 4)
       ewma-alpha-pct:         (alpha-pct 40)
       expected-wave-us-fn:    (expected-us-fn #f)
       probe-fn:               (probe-fn #f)
       regime-preset-selector: (preset-sel default-regime-crucible-preset)
       actuator:               (act-opt #f)
       persist-bundle-dir:     (persist-dir-opt #f)
       dynamic-config-rt:      (dyn-cfg-rt #f)
       warmup-iters:           (warmup 0)
       timed-iters:            (iters 1))
  (let ((lock              (make-completion-fifo-gate))
        (coord             (if (quiescent-catalog-coordinator? coord-opt)
                             coord-opt
                             (current-server-quiescent-crucible-coordinator)))
        (eff-act           (or act-opt (make-deterministic-mock-tape-actuator)))
        (eff-cad           (if (fx> cadence-events 1) cadence-events 1))
        (base-drift        (fxmax 10100 drift-bps))
        (eff-hyst          (fxmax 1 hyst-req))
        (eff-cool          (fxmax 0 cool-wins))
        (eff-alpha         (fxmax 10 (fxmin 100 alpha-pct)))
        (ewma-tbl          (make-hash-table-eq))
        (base-tbl          (make-hash-table-eq))
        (windows-b         (make-atomic-fxbox 0))
        (adaptations-b     (make-atomic-fxbox 0))
        (imm-promos-b      (make-atomic-fxbox 0))
        (deferrals-b       (make-atomic-fxbox 0))
        (persisted-b       (make-atomic-fxbox 0))
        (press-supp-b      (make-atomic-fxbox 0))
        (rollbacks-b       (make-atomic-fxbox 0))
        (pending-rb-b      (make-atomic-fxbox 0))
        (promoted-adapts   '())
        (active-regime     'recurrent-register-stream)
        (cand-regime       'recurrent-register-stream)
        (drift-streak      0)
        (cooldown-rem      0)
        (last-drift-bps    10000)
        (last-crucible-id  'none)
        (last-digest       "")
        (last-bundle-dig   "")
        (last-persist-dir  "")
        (last-outcome      'idle)
        (unconfirmed-adapt #f))

    (def (live-tile-catalog-proto)
      (and dyn-cfg-rt
           (memq 'tile-catalog (dynamic-config-domain-ids dyn-cfg-rt))
           (dynamic-config-active-proto dyn-cfg-rt 'tile-catalog)))

    (def (resolve-live-drift-bps) => :fixnum
      (let ((tp (live-tile-catalog-proto)))
        (if (and (object? tp) (.slot? tp 'drift-threshold-bps)
                 (not (fx= base-drift drift-bps)))
          base-drift
          (if (and (object? tp) (.slot? tp 'drift-threshold-bps)
                   (fx= drift-bps 11500))
            (fxmax 10100 (.@ tp drift-threshold-bps))
            base-drift))))

    (def (resolve-persist-dir)
      (let ((tp (live-tile-catalog-proto)))
        (if (and (object? tp)
                 (.slot? tp 'auto-persist-cadence-promotions)
                 (not (.@ tp auto-persist-cadence-promotions)))
          #f
          (cond
            ((and (string? persist-dir-opt) (fx> (string-length persist-dir-opt) 0))
             persist-dir-opt)
            ((and (object? tp) (.slot? tp 'catalog-bundle-dir)
                  (fx> (string-length (.@ tp catalog-bundle-dir)) 0))
             (.@ tp catalog-bundle-dir))
            (else
             (let ((e (host-env-get "KONTINUUM_TILE_CATALOG_DIR" #f)))
               (and (string? e) (fx> (string-length e) 0) e)))))))

    (def (maybe-persist-and-writeback-evolution! adpt) => :void
      (let* ((hist (call-with-completion-fifo-gate lock
                     (lambda ()
                       (set! promoted-adapts
                             (%trim-recent-adapts (append promoted-adapts (list adpt)) 8))
                       promoted-adapts)))
             (pdir (resolve-persist-dir))
             (cal  (.@ (.@ (.@ adpt adapted-machine) ops) calibration))
             (cn   (%round-4dp (tile-solver-calibration-coalesced-narrow-factor cal)))
             (zs   (%round-4dp (tile-solver-calibration-zero-shift-factor cal)))
             (fp   (%round-4dp (tile-solver-calibration-fp32-epilogue-factor cal))))
        (when (string? pdir)
          (with-catch
            (lambda (e) (display-exception e (host-console-error-port)) (void))
            (lambda ()
              (let ((bundle (persist-crystallized-catalog-bundle! hist pdir)))
                (atomic-fxbox-fetch-add! persisted-b 1 (memory-order relaxed))
                (call-with-completion-fifo-gate lock
                  (lambda ()
                    (set! last-bundle-dig (.@ bundle bundle-digest))
                    (set! last-persist-dir pdir)))))))
        ;; Write evolved calibration (& bundle dir if persisted) to `Runtime.config` `evolution` layer
        ;; (`UserCase > Evolution` ensures explicit operator locks are never clobbered!)
        (when (live-tile-catalog-proto)
          (with-catch
            (lambda (e) (display-exception e (host-console-error-port)) (void))
            (lambda ()
              (let ((evo-ht (hash ("coalesced-narrow-factor" cn)
                                  ("zero-shift-factor"       zs)
                                  ("fp32-epilogue-factor"    fp))))
                (when (string? pdir)
                  (hash-put! evo-ht "catalog-bundle-dir" pdir))
                (dynamic-config-reload-evolution-json!
                  dyn-cfg-rt 'tile-catalog (json->string evo-ht))))))))

    (def (probe-pressure-level) => :fixnum
      (if (procedure? probe-fn)
        (let-values (((_avail press) (probe-fn)))
          (:- press :fixnum))
        (:- (host-hw-vm-pressure-level) :fixnum)))

    (def (try-flush-deferred-rollback!) => :void
      (when (and (fx> (atomic-fxbox-ref pending-rb-b (memory-order acquire)) 0)
                 (quiescent-coord-quiescent? coord))
        (when (fx= (atomic-fxbox-compare-and-swap! pending-rb-b 1 0 (memory-order acquire-release)) 1)
          (let ((swp (quiescent-coord-rollback! coord)))
            (when (.@ swp admitted?)
              (atomic-fxbox-fetch-add! rollbacks-b 1 (memory-order relaxed))
              (call-with-completion-fifo-gate lock
                (lambda ()
                  (set! unconfirmed-adapt #f)
                  (set! last-outcome 'rolled-back))))))))

    (.mix
      (.o name: stage-name
          trigger-every: eff-cad
          coordinator: coord
          .on-evolution-rollback!:
            (lambda (_failed-strat _regime-str)
              (let ((should-rb?
                      (call-with-completion-fifo-gate lock (lambda () unconfirmed-adapt))))
                (if (not should-rb?)
                  #f
                  (if (quiescent-coord-quiescent? coord)
                    (let ((swp (quiescent-coord-rollback! coord)))
                      (when (.@ swp admitted?)
                        (atomic-fxbox-fetch-add! rollbacks-b 1 (memory-order relaxed))
                        (call-with-completion-fifo-gate lock
                          (lambda ()
                            (set! unconfirmed-adapt #f)
                            (set! last-outcome 'rolled-back))))
                      (.@ swp admitted?))
                    (begin
                      (atomic-fxbox-set! pending-rb-b 1 (memory-order release))
                      (call-with-completion-fifo-gate lock
                        (lambda () (set! last-outcome 'rollback-deferred-until-quiescent)))
                      #t)))))
          .confirm-active-adaptation!:
            (lambda ()
              (call-with-completion-fifo-gate lock
                (lambda () (set! unconfirmed-adapt #f)))
              (void))
          .on-fire!:
            (lambda (ctx)
              (try-flush-deferred-rollback!)
              (let* ((toks (let ((v (and (hash-table? ctx) (hash-get ctx "tokens_decoded"))))
                             (if (and (fixnum? v) (fx> v 0)) v 1)))
                     (w-us (let ((v (and (hash-table? ctx) (hash-get ctx "wave_us"))))
                             (if (and (fixnum? v) (fx> v 0)) v 0)))
                     (clk-bps (let ((v (and (hash-table? ctx) (hash-get ctx "clock_ratio_bps"))))
                                (if (and (fixnum? v) (fx> v 0)) v 10000)))
                     (pwr-bps (let ((v (and (hash-table? ctx) (hash-get ctx "power_cap_ratio_bps"))))
                                (if (and (fixnum? v) (fx> v 0)) v 10000)))
                     (rank-inv? (and (hash-table? ctx)
                                     (hash-get ctx "candidate_rank_inverted")
                                     #t)))
                (if (fx<= w-us 0)
                  'skipped-zero-wave
                  (begin
                    (atomic-fxbox-fetch-add! windows-b 1 (memory-order relaxed))
                    (let* ((reg       (classify-wave-crucible-regime toks))
                           (press     (probe-pressure-level))
                           (eff-drift (resolve-live-drift-bps))
                           (decision
                             (call-with-completion-fifo-gate lock
                               (lambda ()
                                 (set! active-regime reg)
                                 (let* ((prev-ewma (hash-get ewma-tbl reg))
                                        (ewma-us   (if prev-ewma
                                                     (fxmax 1
                                                       (fxquotient
                                                         (fx+ (fx* prev-ewma (fx- 100 eff-alpha))
                                                              (fx* w-us eff-alpha))
                                                         100))
                                                     w-us))
                                        (_put-e    (hash-put! ewma-tbl reg ewma-us))
                                        (exp-us    (cond
                                                     ((procedure? expected-us-fn)
                                                      (fxmax 1 (expected-us-fn reg toks ewma-us)))
                                                     ((hash-get base-tbl reg) => (lambda (b) b))
                                                     (else
                                                      (hash-put! base-tbl reg ewma-us)
                                                      ewma-us)))
                                        (norm-bps  (compute-normalized-pareto-drift-bps
                                                     ewma-us exp-us
                                                     clock-ratio-bps: clk-bps
                                                     power-cap-ratio-bps: pwr-bps))
                                        (dbps      (if rank-inv?
                                                     (fxmax norm-bps eff-drift)
                                                     norm-bps)))
                                   (set! last-drift-bps dbps)
                                   (when (fx> cooldown-rem 0)
                                     (set! cooldown-rem (fx- cooldown-rem 1)))
                                   (cond
                                     ((fx> press 0)
                                      (set! drift-streak 0)
                                      (atomic-fxbox-fetch-add! press-supp-b 1 (memory-order relaxed))
                                      (set! last-outcome 'suppressed-by-memory-pressure)
                                      #f)
                                     ((fx< dbps eff-drift)
                                      (set! drift-streak 0)
                                      (set! unconfirmed-adapt #f)
                                      (set! last-outcome 'within-pareto-envelope)
                                      #f)
                                     ((fx> cooldown-rem 0)
                                      (set! last-outcome 'cooldown-active)
                                      #f)
                                     (else
                                      (if (eq? reg cand-regime)
                                        (set! drift-streak (fx+ drift-streak 1))
                                        (begin
                                          (set! cand-regime reg)
                                          (set! drift-streak 1)))
                                      (if (fx< drift-streak eff-hyst)
                                        (begin
                                          (set! last-outcome 'hysteresis-accumulating)
                                          #f)
                                        (begin
                                          (set! drift-streak 0)
                                          (set! cooldown-rem eff-cool)
                                          (cons reg ewma-us))))))))))
                      (if (not decision)
                        (call-with-completion-fifo-gate lock (lambda () last-outcome))
                        (let* ((sel-reg  (car decision))
                               (obs-us   (cdr decision))
                               (spec     (preset-sel sel-reg toks))
                               (hs-rcpt  (run-and-hotswap-crucible-platform!
                                           coord spec
                                           actuator:        eff-act
                                           warmup-iters:    warmup
                                           timed-iters:     iters
                                           fallback-policy: 'pareto-model-when-unavailable))
                               (raw-outc (.@ hs-rcpt outcome))
                               (outc     (case raw-outc
                                           ((committed-quiescent)           'committed-immediately)
                                           ((staged-for-quiescent-boundary) 'staged-awaiting-quiescence)
                                           (else                            raw-outc)))
                               (adpt     (.@ hs-rcpt adaptation-receipt))
                               (rep      (.@ adpt crucible-report)))
                          (atomic-fxbox-fetch-add! adaptations-b 1 (memory-order relaxed))
                          (cond
                            ((eq? outc 'committed-immediately)
                             (atomic-fxbox-fetch-add! imm-promos-b 1 (memory-order relaxed)))
                            ((eq? outc 'staged-awaiting-quiescence)
                             (atomic-fxbox-fetch-add! deferrals-b 1 (memory-order relaxed))))
                          (when (.@ hs-rcpt admitted?)
                            (maybe-persist-and-writeback-evolution! adpt))
                          (call-with-completion-fifo-gate lock
                            (lambda ()
                              (when (.@ hs-rcpt admitted?)
                                (hash-put! base-tbl sel-reg obs-us)
                                (set! unconfirmed-adapt #t))
                              (set! last-crucible-id (.@ rep crucible-id))
                              (set! last-digest (.@ hs-rcpt artifact-digest))
                              (set! last-outcome outc)))
                          outc)))))))
          .snapshot:
            (lambda ()
              (let ((tel       (quiescent-coord-telemetry coord))
                    (eff-drift (resolve-live-drift-bps)))
                (call-with-completion-fifo-gate lock
                  (lambda ()
                    (hash ("stage"                  (symbol->string stage-name))
                          ("windows_observed"       (atomic-fxbox-ref windows-b (memory-order acquire)))
                          ("active_regime"          (symbol->string active-regime))
                          ("drift_threshold_bps"    eff-drift)
                          ("last_drift_bps"         last-drift-bps)
                          ("drift_streak"           drift-streak)
                          ("cooldown_remaining"     cooldown-rem)
                          ("pressure_suppressed"    (atomic-fxbox-ref press-supp-b (memory-order acquire)))
                          ("adaptations_triggered"  (atomic-fxbox-ref adaptations-b (memory-order acquire)))
                          ("immediate_promotions"   (atomic-fxbox-ref imm-promos-b (memory-order acquire)))
                          ("quiescent_deferrals"    (atomic-fxbox-ref deferrals-b (memory-order acquire)))
                          ("persisted_bundles"      (atomic-fxbox-ref persisted-b (memory-order acquire)))
                          ("last_bundle_digest"     last-bundle-dig)
                          ("persist_bundle_dir"     last-persist-dir)
                          ("coordinated_rollbacks"  (atomic-fxbox-ref rollbacks-b (memory-order acquire)))
                          ("pending_rollback"       (fx> (atomic-fxbox-ref pending-rb-b (memory-order acquire)) 0))
                          ("last_crucible_id"       (symbol->string last-crucible-id))
                          ("last_artifact_digest"   last-digest)
                          ("last_outcome"           (symbol->string last-outcome))
                          ("active_epoch_id"        (.@ tel active-epoch-id))
                          ("quiescent"              (.@ tel quiescent?))
                          ("weight_reloads"         (.@ tel weight-reloads))
                          ("torn_reads"             (.@ tel torn-reads)))))))
          .shutdown!:
            (lambda () (void)))
      CadenceStageProto.)))

;; Wire bidirectional rollback coupling so any `self-evolution` regression
;; rollback also reverts an unconfirmed crucible catalog swap cleanly.
(def (bind-evolution-rollback-to-crucible! evo-stage crucible-stage
                                           (downstream-on-rollback! #f))
  => :void
  (.call evo-stage .set-on-rollback!
    (lambda (failed-strat regime-tag)
      (.call crucible-stage .on-evolution-rollback! failed-strat regime-tag)
      (when (procedure? downstream-on-rollback!)
        (downstream-on-rollback! failed-strat regime-tag))))
  (void))
