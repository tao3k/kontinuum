;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `Profiles.platforms` Machine Configuration Bridge, Turn-Quiescent
;;; `Runtime.evolution` Hot-Swap Connector & End-to-End Combat Driver
;;; (`kernel/tile-crucible/platform-adaptation.ss`).
;;;
;;; Connects `Kernel.tile-crucible` directly into `Profiles.platforms` AND
;;; `Runtime.evolution` (`quiescent-catalog-swap.ss`):
;;;   1. `crucible-hardware-from-machine`: extracts `AcceleratorProfileContract`
;;;      from any registered or custom `MachineProfileContract`.
;;;   2. `crucible-report->platform-dynamic-overlay` / `-json`: converts fitted
;;;      `tile-solver-calibration` factors into a Tier-2 `DynamicConfig` bundle.
;;;   3. `crystallize-crucible->machine-profile` & `with-crucible-adapted-machine`:
;;;      synthesizes a contract-validated `'dynamic-ai-adapted` `MachineProfileContract`.
;;;   4. `run-crucible-platform-adaptation!`: shadow-isolated end-to-end sweep +
;;;      Metal blind-tape timing + Pareto crystallization + platform synthesis.
;;;   5. `hotswap-crucible-adaptation-at-quiescent-epoch!` &
;;;      `run-and-hotswap-crucible-platform!`: stages or commits `adapted-machine`
;;;      onto a live `Runtime.evolution` `quiescent-catalog-coordinator` so online
;;;      inference services hot-update crystallized operator catalogs strictly at
;;;      quiescent epoch boundaries (`weight-reloads == 0`, `torn-reads == 0`).

(import :std/encoding/json
        (only-in :clan/poo/object .o .@ .call .cc object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool List element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/quiescent-catalog-capability
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects
        "./formal-cas.ss"
        "./crucible.ss"
        "./crystallize.ss"
        "./llm-feedback.ss"
        "./hardware-timing.ss")

(export
  PlatformAdaptationReceiptContract
  CrucibleQuiescentHotswapReceiptContract
  platform-adaptation-receipt-valid?
  crucible-hotswap-receipt-valid?
  crucible-adaptation-artifact-digest
  crucible-hardware-from-machine
  crucible-report->platform-dynamic-overlay
  crucible-report->platform-dynamic-overlay-json
  try-crystallize-crucible->machine-profile
  crystallize-crucible->machine-profile
  with-crucible-adapted-machine
  run-crucible-platform-adaptation!
  hotswap-crucible-adaptation-at-quiescent-epoch!
  run-and-hotswap-crucible-platform!)

;; ---------------------------------------------------------------------------
;; 1. Composable `Record` Contracts for Platform Adaptation & Quiescent Hot-Swap
;; ---------------------------------------------------------------------------

(define-type PlatformAdaptationReceiptContract
  (.cc (Record admitted?:            [Bool]
               reason:               [Symbol]
               platform-id:          [Symbol]
               adaptation-tier:      [AdaptationTierSymbol]
               crucible-report:      [TileCrucibleReportContract]
               llm-feedback:         [CrucibleLlmFeedbackContract]
               crystallized-module:  [CrystallizedModuleArtifactContract]
               timer-stats:          [MetalTimerStatsContract]
               adapted-machine:      [MachineProfileContract]
               dynamic-overlay-json: [String]
               promoted-op-specs:    [(List String)])
       identity: 'kontinuum.kernel.tile-crucible.platform-adaptation-receipt))

(define-type CrucibleQuiescentHotswapReceiptContract
  (.cc (Record admitted?:           [Bool]
               outcome:             [QuiescentSwapOutcomeSymbol]
               artifact-digest:     [String]
               adaptation-receipt:  [PlatformAdaptationReceiptContract]
               swap-receipt:        [QuiescentSwapReceiptBaseContract])
       identity: 'kontinuum.kernel.tile-crucible.quiescent-hotswap-receipt))

;; ---------------------------------------------------------------------------
;; 2. Hardware Extraction & Tier-2 `DynamicConfig` Overlay Synthesis
;; ---------------------------------------------------------------------------

(def (%round-4 (v : :flonum)) => :flonum
  (unless (finite? v)
    (error "platform-bridge: non-finite calibration factor" v))
  (/ (round (* v 10000.0)) 10000.0))

(def (platform-adaptation-receipt-valid? rec) => :boolean
  (if (not (and (object? rec)
                (element? PlatformAdaptationReceiptContract rec)))
    #f
    (let ((adm? (.@ rec admitted?))
          (rep  (.@ rec crucible-report))
          (ov   (.@ rec dynamic-overlay-json)))
      (if (and (string? ov)
               (fx> (string-length (:- ov :string)) 0)
               (or (not adm?)
                   (and (.@ rep admitted?)
                        (eq? (.@ rec reason) 'admitted-and-platform-adapted))))
        #t #f))))

(def (crucible-hotswap-receipt-valid? rec) => :boolean
  (if (not (and (object? rec)
                (element? CrucibleQuiescentHotswapReceiptContract rec)))
    #f
    (let ((adm? (.@ rec admitted?))
          (outc (.@ rec outcome))
          (dig  (.@ rec artifact-digest))
          (adap (.@ rec adaptation-receipt))
          (swap (.@ rec swap-receipt)))
      (if (and (string? dig)
               (fx> (string-length (:- dig :string)) 0)
               (platform-adaptation-receipt-valid? adap)
               (quiescent-swap-receipt-valid? swap)
               (eq? adm? (.@ swap admitted?))
               (eq? outc (.@ swap outcome)))
        #t #f))))

(def (crucible-hardware-from-machine (platform-or-mach 'macos-apple-pro))
  (let ((mach (cond
                ((and (object? platform-or-mach)
                      (element? MachineProfileContract platform-or-mach))
                 platform-or-mach)
                ((resolve-machine-profile platform-or-mach) => values)
                (else (load-machine-profile platform-or-mach)))))
    (.@ mach hardware)))

(def (%unique-crystallized-spec-jsons (entries : :list)) => :list
  (let ((seen (make-hash-table))
        (out  '()))
    (for-each
      (lambda (ent)
        (let ((ck (.@ ent content-key)))
          (unless (hash-key? seen ck)
            (hash-put! seen ck #t)
            (set! out (cons (.@ ent dsl-spec-json) out)))))
      entries)
    (reverse out)))

(def (crucible-report->platform-dynamic-overlay
       report
       base-calibration: (base-cal +default-tile-solver-calibration+)
       hardware-patch:   (hw-patch #f)
       models-patch:     (mod-patch #f))
  (unless (and (object? report)
               (element? TileCrucibleReportContract report)
               (.@ report admitted?))
    (error "crucible-report->platform-dynamic-overlay: requires admitted TileCrucibleReportContract"
           report))
  (unless (tile-solver-calibration-valid? base-cal)
    (error "crucible-report->platform-dynamic-overlay: invalid base-calibration" base-cal))
  (when (and hw-patch (not (or (hash-table? hw-patch) (table? hw-patch))))
    (error "crucible-report->platform-dynamic-overlay: hardware-patch must be #f or hash-table" hw-patch))
  (when (and mod-patch (not (or (hash-table? mod-patch) (table? mod-patch))))
    (error "crucible-report->platform-dynamic-overlay: models-patch must be #f or hash-table" mod-patch))
  (let* ((cal  (calibrate-solver-from-crucible-report report base-cal))
         (ops  (hash ("coalesced-narrow-factor"
                      (%round-4 (tile-solver-calibration-coalesced-narrow-factor cal)))
                     ("zero-shift-factor"
                      (%round-4 (tile-solver-calibration-zero-shift-factor cal)))
                     ("fp32-epilogue-factor"
                      (%round-4 (tile-solver-calibration-fp32-epilogue-factor cal)))))
         (root (hash ("ops" ops))))
    (when hw-patch  (hash-put! root "hardware" hw-patch))
    (when mod-patch (hash-put! root "models" mod-patch))
    root))

(def (crucible-report->platform-dynamic-overlay-json
       report
       base-calibration: (base-cal +default-tile-solver-calibration+)
       hardware-patch:   (hw-patch #f)
       models-patch:     (mod-patch #f))
  => :string
  (:- (json->string
        (crucible-report->platform-dynamic-overlay
          report
          base-calibration: base-cal
          hardware-patch:   hw-patch
          models-patch:     mod-patch))
      :string))

;; ---------------------------------------------------------------------------
;; 3. Crystallize Crucible Pareto Frontier Directly into `MachineProfileContract`
;; ---------------------------------------------------------------------------

(def (try-crystallize-crucible->machine-profile
       spec
       report
       platform-spec:    (plat-spec 'macos-apple-pro)
       hardware:         (hw-opt #f)
       hardware-patch:   (hw-patch #f)
       models-patch:     (mod-patch #f)
       extra-mixins:     (mixins '()))
  (cond
    ((not (and (object? report) (element? TileCrucibleReportContract report)))
     (values #f 'invalid-crucible-report))
    ((not (.@ report admitted?))
     (values #f (.@ report reason)))
    (else
    (let* ((base-mach (cond
                        ((and (object? plat-spec) (element? MachineProfileContract plat-spec))
                         plat-spec)
                        ((resolve-machine-profile plat-spec) => values)
                        (else UniversalMachine.)))
           (base-cal  (.@ (.@ base-mach ops) calibration))
           (art       (crystallize-crucible-pareto-module
                        spec report base-calibration: base-cal))
           (ai-jsons  (%unique-crystallized-spec-jsons (.@ art entries)))
           (ov-json   (crucible-report->platform-dynamic-overlay-json
                        report
                        base-calibration: base-cal
                        hardware-patch:   hw-patch
                        models-patch:     mod-patch)))
      (try-load-machine-profile
        plat-spec
        hardware:        hw-opt
        mixins:          mixins
        dynamic-overlay: ov-json
        ai-op-specs:     ai-jsons)))))

(def (crystallize-crucible->machine-profile
       spec
       report
       platform-spec:    (plat-spec 'macos-apple-pro)
       hardware:         (hw-opt #f)
       hardware-patch:   (hw-patch #f)
       models-patch:     (mod-patch #f)
       extra-mixins:     (mixins '()))
  (let-values (((ok? res)
                (try-crystallize-crucible->machine-profile
                  spec report
                  platform-spec:  plat-spec
                  hardware:       hw-opt
                  hardware-patch: hw-patch
                  models-patch:   mod-patch
                  extra-mixins:   mixins)))
    (unless ok?
      (error "crystallize-crucible->machine-profile: failed to adapt MachineProfileContract"
             res))
    res))

(def (with-crucible-adapted-machine spec report thunk
                                    platform-spec: (plat-spec 'macos-apple-pro))
  (unless (procedure? thunk)
    (error "with-crucible-adapted-machine: expected procedure thunk" thunk))
  (let ((mach (crystallize-crucible->machine-profile
                spec report platform-spec: plat-spec)))
    (with-machine-profile mach
      (lambda () (thunk mach)))))

;; ---------------------------------------------------------------------------
;; 4. Shadow-Isolated Platform Adaptation & Turn-Quiescent Evolution Hot-Swap
;; ---------------------------------------------------------------------------

(def (run-crucible-platform-adaptation!
       crucible-spec
       platform-spec:    (plat-spec 'macos-apple-pro)
       actuator:         (act MetalTapeActuator.)
       warmup-iters:     (warmup 1)
       timed-iters:      (iters 3)
       fallback-policy:  (fb-policy 'pareto-model-when-unavailable)
       crystallize-path: (out-ss-path #f))
  (unless (and (fixnum? warmup) (fx>= warmup 0))
    (error "run-crucible-platform-adaptation!: warmup-iters must be non-negative fixnum" warmup))
  (unless (and (fixnum? iters) (fx> iters 0))
    (error "run-crucible-platform-adaptation!: timed-iters must be positive fixnum" iters))
  (when (and out-ss-path (not (and (string? out-ss-path) (fx> (string-length (:- out-ss-path :string)) 0))))
    (error "run-crucible-platform-adaptation!: crystallize-path must be #f or non-empty string" out-ss-path))
  (let* ((base-mach (cond
                      ((and (object? plat-spec) (element? MachineProfileContract plat-spec))
                       plat-spec)
                      ((resolve-machine-profile plat-spec) => values)
                      (else (load-machine-profile plat-spec))))
         (hw        (.@ base-mach hardware))
         (base-cal  (.@ (.@ base-mach ops) calibration)))
    (let-values (((mfn stats-fn)
                  (make-metal-crucible-measure-fn
                    actuator:        act
                    warmup-iters:    warmup
                    timed-iters:     iters
                    fallback-policy: fb-policy
                    calibration:     base-cal)))
      (let* ((bound-spec (.cc crucible-spec
                           hardware:      hw
                           calibration:   base-cal
                           measure-us-fn: mfn))
             (rep        (.call bound-spec .run!))
             (tstats     (stats-fn)))
        (unless (.@ rep admitted?)
          (error "run-crucible-platform-adaptation!: crucible sweep rejected"
                 (.@ rep crucible-id) (.@ rep reason)))
        (let* ((fb       (build-crucible-llm-feedback rep))
               (art      (crystallize-crucible-pareto-module
                           bound-spec rep base-calibration: base-cal))
               (_wr      (when (string? out-ss-path)
                           (write-crystallized-pareto-module! art out-ss-path)))
               (ai-jsons (%unique-crystallized-spec-jsons (.@ art entries)))
               (ov-json  (crucible-report->platform-dynamic-overlay-json
                           rep base-calibration: base-cal))
               (adapted  (load-machine-profile
                           base-mach
                           dynamic-overlay: ov-json
                           ai-op-specs:     ai-jsons)))
          (.o admitted?:            #t
              reason:               'admitted-and-platform-adapted
              platform-id:          (.@ adapted platform-id)
              adaptation-tier:      (.@ adapted adaptation-tier)
              crucible-report:      rep
              llm-feedback:         fb
              crystallized-module:  art
              timer-stats:          tstats
              adapted-machine:      adapted
              dynamic-overlay-json: ov-json
              promoted-op-specs:    ai-jsons))))))

(def (crucible-adaptation-artifact-digest adaptation) => :string
  (unless (and (object? adaptation)
               (element? PlatformAdaptationReceiptContract adaptation))
    (error "crucible-adaptation-artifact-digest: invalid PlatformAdaptationReceiptContract"
           adaptation))
  (let* ((rep  (.@ adaptation crucible-report))
         (art  (.@ adaptation crystallized-module))
         (wins (.@ rep pareto-winners))
         (w0   (if (pair? wins) (.@ (car wins) winner-content-key) "none")))
    (string-append "crucible:"
                   (symbol->string (.@ rep crucible-id)) ":"
                   (.@ art dag-digest) ":"
                   w0 ":u"
                   (number->string (.@ art unique-op-count)))))

(def (%adaptation-artifact-digest adaptation) => :string
  (crucible-adaptation-artifact-digest adaptation))

;; Seamless bridge from `run-crucible-platform-adaptation!` (`adapted-machine`)
;; into `Runtime.evolution`'s zero-downtime `quiescent-catalog-coordinator`:
;;   - Commits immediately via `evolution-engine-admit!` (`'quiescent-reuse-kv`)
;;     when the inference server is between turns (`'committed-quiescent`).
;;   - Stages cleanly without mid-turn tears when an inference turn or `<think>`
;;     block is active (`'staged-for-quiescent-boundary`), auto-promoting at the
;;     next quiescent turn close!
(def (hotswap-crucible-adaptation-at-quiescent-epoch!
       coord
       adaptation
       host-jitter-pct:     (jitter-pct 0)
       expected-base-gen:   (exp-gen-opt #f)
       producer-weights-id: (weights-id 1)
       kv-token-count:      (kv-toks 4096))
  (unless (quiescent-cap-coordinator? coord)
    (error "hotswap-crucible-adaptation-at-quiescent-epoch!: invalid quiescent coordinator handle"
           coord))
  (unless (and (object? adaptation)
               (element? PlatformAdaptationReceiptContract adaptation))
    (error "hotswap-crucible-adaptation-at-quiescent-epoch!: invalid PlatformAdaptationReceiptContract"
           adaptation))
  (unless (and (fixnum? jitter-pct) (fx>= jitter-pct 0) (fx<= jitter-pct 100))
    (error "hotswap-crucible-adaptation-at-quiescent-epoch!: host-jitter-pct must be in [0, 100]"
           jitter-pct))
  (when (and exp-gen-opt (not (and (fixnum? exp-gen-opt) (fx>= exp-gen-opt 0))))
    (error "hotswap-crucible-adaptation-at-quiescent-epoch!: expected-base-gen must be #f or non-negative fixnum"
           exp-gen-opt))
  (unless (and (fixnum? weights-id) (fx> weights-id 0))
    (error "hotswap-crucible-adaptation-at-quiescent-epoch!: producer-weights-id must be positive fixnum"
           weights-id))
  (unless (and (fixnum? kv-toks) (fx>= kv-toks 0))
    (error "hotswap-crucible-adaptation-at-quiescent-epoch!: kv-token-count must be non-negative fixnum"
           kv-toks))
  (let* ((rep       (.@ adaptation crucible-report))
         (art       (.@ adaptation crystallized-module))
         (mach      (.@ adaptation adapted-machine))
         (ver-ok?   (and (.@ adaptation admitted?)
                         (.@ rep admitted?)
                         (.@ rep all-invariants-ok?)))
         (gain-ok?  (pair? (.@ rep pareto-winners)))
         (dig       (%adaptation-artifact-digest adaptation))
         (swap-rcpt (quiescent-cap-stage-or-commit!
                      coord mach
                      artifact-digest:     dig
                      promoted-op-count:   (.@ art unique-op-count)
                      verified?:           ver-ok?
                      pareto-gain?:        gain-ok?
                      host-jitter-pct:     jitter-pct
                      expected-base-gen:   exp-gen-opt
                      producer-weights-id: weights-id
                      kv-token-count:      kv-toks)))
    (.o admitted?:          (.@ swap-rcpt admitted?)
        outcome:            (.@ swap-rcpt outcome)
        artifact-digest:    dig
        adaptation-receipt: adaptation
        swap-receipt:       swap-rcpt)))

;; One-call background shadow evolution + quiescent hot-swap driver:
;; Runs `run-crucible-platform-adaptation!` against the coordinator's current
;; active `MachineProfileContract` in complete shadow isolation (never mutating
;; live dispatch while sweeping or timing), then hands `adapted-machine` to
;; `hotswap-crucible-adaptation-at-quiescent-epoch!`.
(def (run-and-hotswap-crucible-platform!
       coord
       crucible-spec
       actuator:            (act MetalTapeActuator.)
       warmup-iters:        (warmup 1)
       timed-iters:         (iters 3)
       fallback-policy:     (fb-policy 'pareto-model-when-unavailable)
       crystallize-path:    (out-ss-path #f)
       host-jitter-pct:     (jitter-pct 0)
       expected-base-gen:   (exp-gen-opt #f)
       producer-weights-id: (weights-id 1)
       kv-token-count:      (kv-toks 4096))
  (unless (quiescent-cap-coordinator? coord)
    (error "run-and-hotswap-crucible-platform!: invalid quiescent coordinator handle"
           coord))
  (let* ((base-mach  (quiescent-cap-active-machine coord))
         (adaptation (run-crucible-platform-adaptation!
                       crucible-spec
                       platform-spec:    base-mach
                       actuator:         act
                       warmup-iters:     warmup
                       timed-iters:      iters
                       fallback-policy:  fb-policy
                       crystallize-path: out-ss-path)))
    (hotswap-crucible-adaptation-at-quiescent-epoch!
      coord adaptation
      host-jitter-pct:     jitter-pct
      expected-base-gen:   exp-gen-opt
      producer-weights-id: weights-id
      kv-token-count:      kv-toks)))

(for-each force-object
  (list PlatformAdaptationReceiptContract
        CrucibleQuiescentHotswapReceiptContract))
