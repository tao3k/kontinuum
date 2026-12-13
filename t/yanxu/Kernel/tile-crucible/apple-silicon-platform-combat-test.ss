;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Combat Verification Suite (`apple-silicon-platform-combat-test.ss`):
;;;   1. Homoiconic `stage-tile-op-metal-msl` (`c-tree-validate!` + `c-tree->string`)
;;;      for real Fused RMSNorm+SwiGLU & RoPE+Shortlist POO Tile Operators
;;;   2. 32-Word Blind Dispatch-Tape Packing with Cold-DRAM SLC Buffer Rotation
;;;      (`pack-tile-op-dispatch-words!` + `make-metal-crucible-measure-fn` +
;;;      `LiveMetalTapeActuator.` online/fallback auto-probe)
;;;   3. Mixed Lean 4 + Quint (`TileCrucibleCasCoherencyQuintUnit.`) FunFlow L2
;;;      CAS Byte-Exact Fingerprint Parity with `dev/verify-formal-funflow.ss`
;;;   4. End-to-End `run-crucible-platform-adaptation!` Combat Pipeline on
;;;      `AppleSiliconProMachine.` (`Profiles.platforms` Tier-2 `'dynamic-ai-adapted`)
;;;   5. Zero-Downtime Online Serving Integration (`run-and-hotswap-crucible-platform!`
;;;      + `Runtime.evolution` `quiescent-catalog-coordinator`): shadow crucible
;;;      sweep during an active `<think>` inference turn, zero mid-turn tears,
;;;      and automatic catalog promotion at the quiescent turn boundary!

(import :std/test
        (only-in :clan/poo/object .def .o .@ .call .cc .mix)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag
                 PureCAS.
                 ParallelFrontierStrategy.
                 funflow-dag-node
                 funflow-dag-build
                 funflow-canonical-sha256)
        (only-in :std/crypto/digest sha256)
        (only-in :std/encoding/hex hex-encode)
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/runtime/decode/graph-dispatch-spec
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/kernel/tile-crucible/objects)

(export apple-silicon-platform-combat-test)

(def (%rm-rf-tmp! (p : :string)) => :void
  (when (file-exists? p)
    (if (eq? (file-type p) 'directory)
      (begin
        (for-each (lambda (e) (%rm-rf-tmp! (string-append p "/" e)))
                  (directory-files p))
        (delete-directory p))
      (delete-file p)))
  (void))

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (fx> nn hn)
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((string=? (substring hay i (fx+ i nn)) needle) #t)
          (else (lp (fx+ i 1))))))))

(def (%sha256-file (path : :string)) => :string
  (let* ((sz  (file-size path))
         (buf (make-u8vector sz)))
    (call-with-input-file (list path: path)
      (lambda (in) (when (> sz 0) (read-subu8vector buf 0 sz in))))
    (string-append "sha256:" (hex-encode (sha256 buf)))))

(def apple-silicon-platform-combat-test
  (test-suite "Apple Silicon Metal Blind-Tape Timer, Quint CAS Parity & Quiescent Hot-Swap Combat"

    (test-case "1. Homoiconic stage-tile-op-metal-msl CST validation & 32-word cold-DRAM SLC rotation tape"
      (let* ((op-glu  (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                            NarrowVerify16Pad4Schedule. SwiGluEpilogue. TiledMmaSkeleton.))
             (op-rope (.mix Fp16HighThroughput. RopeRotatePrologue. QuantQ6_K.
                            NarrowVerify8Pad4Schedule. ClosedSetShortlistEpilogue. TiledMmaSkeleton.))
             (msl-glu  (stage-tile-op-metal-msl op-glu))
             (msl-rope (stage-tile-op-metal-msl op-rope))
             (w-bids   '#(101 102 103 104))
             (wu-bids  '#(201 202 203 204))
             (tape-u32 (pack-tile-op-dispatch-words!
                         op-glu 42 16 11008 4096 w-bids wu-bids
                         301 302 303 304 '(401 402))))
        (check (string? msl-glu) => #t)
        (check (> (string-length msl-glu) 1024) => #t)
        (check (%str-contains? msl-glu (.@ op-glu pso-name)) => #t)
        (check (%str-contains? msl-glu "inv_rms") => #t)
        (check (%str-contains? msl-rope (.@ op-rope pso-name)) => #t)
        (check (%str-contains? msl-rope "cos_tab") => #t)
        (check (u32vector-length tape-u32) => 128)
        (let lp ((r 0))
          (when (fx< r 4)
            (let ((w0 (fx* r 32)))
              (check (u32vector-ref tape-u32 w0) => 42)
              (check (u32vector-ref tape-u32 (fx+ w0 1)) => 6)
              (check (u32vector-ref tape-u32 (fx+ w0 2)) => 4)
              (check (u32vector-ref tape-u32 (fx+ w0 10)) => (vector-ref w-bids r))
              (check (u32vector-ref tape-u32 (fx+ w0 11)) => (vector-ref wu-bids r))
              (check (u32vector-ref tape-u32 (fx+ w0 12)) => 301)
              (check (u32vector-ref tape-u32 (fx+ w0 13)) => 302)
              (check (u32vector-ref tape-u32 (fx+ w0 14)) => 401)
              (check (u32vector-ref tape-u32 (fx+ w0 15)) => 402))
            (lp (fx+ r 1))))))

    (test-case "2. Quint `TileCrucibleCasCoherencyQuintUnit.` byte-for-byte FunFlow L2 CAS parity with verify-formal-funflow.ss"
      (let* ((tdir   (string-append "/tmp/kont-quint-cas-parity-"
                                    (number->string (inexact->exact (round (* (##current-time-point) 1000.0))))))
             (cas-d  (string-append tdir "/formal-cas"))
             (l1-st  ((.@ TileFormalL1CacheDomain. make-store) 32 name: 'quint-parity-l1))
             (q-exe  "/usr/local/bin/quint")
             (q-ver  "Quint 0.22.0")
             (q-unit (.cc TileCrucibleCasCoherencyQuintUnit.
                       tool-exe-ovr: q-exe
                       tool-ver-ovr: q-ver))
             (main-f "dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency.qnt")
             (adv-f  "dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency_adversarial.qnt"))
        (dynamic-wind
          (lambda ()
            (%rm-rf-tmp! tdir)
            (create-directory* tdir))
          (lambda ()
            (let* ((env-d  (funflow-canonical-sha256 (list 'quint q-ver "25" "2000")))
                   (in-d   (funflow-canonical-sha256
                             (list (cons main-f (%sha256-file main-f))
                                   (cons adv-f  (%sha256-file adv-f)))))
                   (cmds   (list (list q-exe (list "typecheck" main-f) 0)
                                 (list q-exe (list "run" "--invariant=invAll"
                                                   "--max-steps=25" "--max-samples=2000" main-f) 0)))
                   (code-d (funflow-canonical-sha256
                             (list 'quint/sim/tile-crucible-cas-coherency 'quint 'sim cmds 0)))
                   (nd     (funflow-dag-node 'quint/sim/tile-crucible-cas-coherency
                             needs: '()
                             source-cut: "kontinuum-formal.v1"
                             step-code-digest: code-d
                             env-digest: env-d
                             input-digest: in-d
                             effect-class: PureCAS.))
                   (strat  (.o (:: @ ParallelFrontierStrategy.)
                               name: 'ref-quint-probe max-concurrency: 1))
                   (dag    (funflow-dag-build (list nd) strategy: strat))
                   (ref-fp (hash-ref (.@ dag fingerprint-table) 'quint/sim/tile-crucible-cas-coherency))
                   (got-fp (compute-formal-unit-fingerprint q-unit)))
              (check got-fp => ref-fp)
              (formal-cas-write-receipt!
                cas-d ref-fp
                `((id . quint/sim/tile-crucible-cas-coherency)
                  (family . quint)
                  (role . sim)
                  (status . ok)
                  (cas-hit . #f)
                  (rc . 0)
                  (expected-rc . 0)
                  (elapsed-ms . 680)
                  (fingerprint . ,ref-fp)))
              (let ((fg (evaluate-formal-funflow-gate!
                          (list q-unit)
                          policy:   'receipt-only
                          l1-store: l1-st
                          cas-dir:  cas-d)))
                (check (.@ fg admitted?) => #t)
                (check (.@ fg l2-hits) => 1)
                (check (.@ fg skipped-count) => 1)
                (check (.@ fg executed-count) => 0))))
          (lambda ()
            (%rm-rf-tmp! tdir)))))

    (test-case "3. Full Combat Pipeline: Metal Blind-Tape Actuator + Crystallizer -> Profiles.platforms Hot-Load & Live .solve-tile"
      (let* ((tdir     (string-append "/tmp/kont-apple-combat-"
                                      (number->string (inexact->exact (round (* (##current-time-point) 1000.0))))))
             (out-ss   (string-append tdir "/apple-silicon-combat-pareto.ss"))
             (mock-act (make-deterministic-mock-tape-actuator
                         base-ns-per-dispatch: 22000)))
        (dynamic-wind
          (lambda ()
            (%rm-rf-tmp! tdir)
            (create-directory* tdir))
          (lambda ()
            (let* ((combat (run-crucible-platform-adaptation!
                             AppleSiliconCombatCrucible.
                             platform-spec:    'macos-apple-pro
                             actuator:         mock-act
                             warmup-iters:     1
                             timed-iters:      2
                             crystallize-path: out-ss))
                   (tstats (.@ combat timer-stats))
                   (mach   (.@ combat adapted-machine)))
              (check (element? PlatformAdaptationReceiptContract combat) => #t)
              (check (.@ combat admitted?) => #t)
              (check (.@ combat platform-id) => 'macos-apple-pro)
              (check (.@ combat adaptation-tier) => 'dynamic-ai-adapted)
              (check (element? MachineProfileContract mach) => #t)
              (check (file-exists? out-ss) => #t)
              (check (.@ tstats compiled-psos) => 24)
              (check (> (.@ tstats allocated-buffers) 16) => #t)
              (check (> (.@ tstats hardware-dispatches) 0) => #t)
              (check (.@ tstats fallback-dispatches) => 0)
              (check (> (.@ tstats last-msl-bytes) 1024) => #t)
              (check (>= (.@ tstats last-rotation-slots) 2) => #t)
              (with-machine-profile mach
                (lambda ()
                  (check (eq? (active-machine-profile) mach) => #t)
                  (let ((plan-glu (solve-machine-tile mach 'gated-linear-unit 'q4_0 16 11008 4096))
                        (plan-lin (solve-machine-tile mach 'linear 'q8_0 8 4096 4096)))
                    (check (not (not plan-glu)) => #t)
                    (check (not (not plan-lin)) => #t)))))

            (let* ((live-combat (run-crucible-platform-adaptation!
                                  FusedRmsNormSwiGluFfnCrucible.
                                  platform-spec:   'macos-apple-pro
                                  actuator:        LiveMetalTapeActuator.
                                  warmup-iters:    1
                                  timed-iters:     2
                                  fallback-policy: 'pareto-model-when-unavailable))
                   (lstats      (.@ live-combat timer-stats)))
              (check (element? PlatformAdaptationReceiptContract live-combat) => #t)
              (check (.@ live-combat admitted?) => #t)
              (check (element? MetalTimerStatsContract lstats) => #t)
              (check (> (+ (.@ lstats hardware-dispatches)
                           (.@ lstats fallback-dispatches))
                        0)
                     => #t)))
          (lambda ()
            (%rm-rf-tmp! tdir)))))

    (test-case "4. Zero-Downtime Online Serving Hot-Swap: Shadow Crucible Adaptation -> Mid-Turn Deferral -> Quiescent Epoch Promotion"
      (dynamic-wind
        clear-authoritative-machine-profile!
        (lambda ()
          (let* ((coord    (make-quiescent-catalog-coordinator
                             initial-machine: AppleSiliconProMachine.))
                 (mock-act (make-deterministic-mock-tape-actuator
                             base-ns-per-dispatch: 19500))
                 (base-ops (length (.@ (.@ AppleSiliconProMachine. ops) ops)))
                 (hs-box   #f))
            ;; Simulate an active online inference turn decoding tokens while
            ;; `run-and-hotswap-crucible-platform!` runs concurrently in shadow!
            (with-quiescent-serving-turn coord
              (lambda (pinned-snap)
                (let ((glu-step1 (spec-glu-plan 'q4_0 16 #t 11008 4096))
                      (qmm-step1 (spec-qmm-plan 'q8_0 8  #t 4096  4096)))
                  ;; Background crucible sweep + Metal tape timing + Pareto crystallization + hot-swap staging!
                  (set! hs-box
                    (run-and-hotswap-crucible-platform!
                      coord
                      AppleSiliconCombatCrucible.
                      actuator:        mock-act
                      warmup-iters:    1
                      timed-iters:     2
                      host-jitter-pct: 4))
                  (check (element? CrucibleQuiescentHotswapReceiptContract hs-box) => #t)
                  (check (.@ hs-box admitted?) => #t)
                  ;; Because Turn 1 is active (`<think>` open), outcome MUST be `'staged-for-quiescent-boundary`!
                  (check (.@ hs-box outcome) => 'staged-for-quiescent-boundary)
                  ;; Zero mid-turn tear: active turn continues decoding with identical Gen-1 machine & plans!
                  (check (eq? (active-machine-profile) (.@ pinned-snap machine-profile)) => #t)
                  (check (equal? (spec-glu-plan 'q4_0 16 #t 11008 4096) glu-step1) => #t)
                  (check (equal? (spec-qmm-plan 'q8_0 8  #t 4096  4096) qmm-step1) => #t))))

            ;; Turn 1 has now exited its quiescent boundary:
            ;; `adapted-machine` MUST be automatically promoted to Epoch 2 with 0 weight reloads!
            (let* ((adapted (.@ (.@ hs-box adaptation-receipt) adapted-machine))
                   (snap2   (quiescent-coord-active-snapshot coord))
                   (tel2    (quiescent-coord-telemetry coord)))
              (check (.@ snap2 epoch-id) => 2)
              (check (eq? (quiescent-coord-active-machine coord) adapted) => #t)
              (check (eq? (active-machine-profile) adapted) => #t)
              (check (.@ (active-machine-profile) adaptation-tier) => 'dynamic-ai-adapted)
              (check (> (length (.@ (.@ (active-machine-profile) ops) ops)) base-ops) => #t)
              (check (.@ tel2 staged-deferrals) => 1)
              (check (.@ tel2 boundary-commits) => 1)
              (check (.@ tel2 weight-reloads) => 0)
              (check (.@ tel2 torn-reads) => 0)
              ;; Turn 2 opens immediately on Epoch 2 and dispatches cleanly with the crystallized catalog!
              (with-quiescent-serving-turn coord
                (lambda (snap-turn2)
                  (check (.@ snap-turn2 epoch-id) => 2)
                  (check (eq? (active-machine-profile) adapted) => #t)
                  (check (pair? (spec-glu-plan 'q4_0 16 #t 11008 4096)) => #t)
                  (check (pair? (spec-qmm-plan 'q8_0 8  #t 4096  4096)) => #t))))))
        clear-authoritative-machine-profile!))))
