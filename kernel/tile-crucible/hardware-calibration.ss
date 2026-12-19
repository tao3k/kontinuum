;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal Blind-Tape Wave/Tier Capture & Tamper-Evident
;;; Solver Calibration Solidification (`kernel/tile-crucible/hardware-calibration.ss`).
;;;
;;; Executes all 6 multi-operator wave presets + all 3 EMMU cross-residency-tier
;;; migrations + anchor crucible sweeps through `MetalTapeActuator.` (with
;;; fail-closed `require-hardware` bare-metal enforcement and explicit provenance
;;; tagging when macOS Seatbelt restricts IOKit), fits composite solver
;;; calibration coefficients, and atomically persists/reloads FNV-1a-sealed
;;; calibration snapshots into `MachineProfileContract`.
;;;
;;; Strictly ZERO C/FFI, ZERO raw vendor tokens, ZERO `Any`, ZERO digits in filename.

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .cc .call .has? object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool List Or Exactly element?)
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects
        "./crucible.ss"
        "./hardware-timing.ss"
        "./wave-timing.ss"
        "./residency-tier-timing.ss"
        "./presets.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-rename-file))

(export
  CalibrationCaptureSourceSymbol
  HardwareCalibrationSnapshotContract
  calibration-fallback-policy?
  hardware-calibration-snapshot-valid?
  compute-hardware-calibration-seal
  verify-hardware-calibration-seal
  capture-hardware-wave-and-tier-calibration!
  hardware-calibration-snapshot->hash
  hardware-calibration-snapshot->json
  write-hardware-calibration-snapshot!
  try-load-hardware-calibration-snapshot
  load-hardware-calibration-snapshot
  apply-calibration-snapshot->machine-profile tile-hardware-calibration-fault-count reset-tile-hardware-calibration-fault-count!)

(def *tile-hardware-calibration-fault-count* (make-atomic-fxbox 0))
(def (tile-hardware-calibration-fault-count) => :fixnum (atomic-fxbox-ref *tile-hardware-calibration-fault-count* (memory-order acquire)))
(def (reset-tile-hardware-calibration-fault-count!) => :void (atomic-fxbox-set! *tile-hardware-calibration-fault-count* 0 (memory-order release)) (void))
(def (%tile-hardware-calibration-record-fault! _e) (atomic-fxbox-fetch-add! *tile-hardware-calibration-fault-count* 1 (memory-order relaxed)) (void))
(def (%tile-hardware-calibration-record-fault-mv-cal-json! _e) (atomic-fxbox-fetch-add! *tile-hardware-calibration-fault-count* 1 (memory-order relaxed)) (values #f 'calibration-json-parse-failed))

;; ---------------------------------------------------------------------------
;; 1. Canonical Provenance Symbols & Sealed Snapshot Contract (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type CalibrationCaptureSourceSymbol
  (Or (Exactly 'live-apple-metal-hardware)
      (Exactly 'deterministic-blind-tape-reference)))

(define-type HardwareCalibrationSnapshotContract
  (.cc (Record platform-id:               [Symbol]
               capture-source:            [CalibrationCaptureSourceSymbol]
               actuator-id:               [Symbol]
               hardware-healthy?:         [Bool]
               coalesced-narrow-factor:   [PositiveReal]
               zero-shift-factor:         [PositiveReal]
               fp32-epilogue-factor:      [PositiveReal]
               uma-zero-copy-speedup:     [PositiveReal]
               bitplane-stream-speedup:   [PositiveReal]
               packstore-pagein-speedup:  [PositiveReal]
               wave-presets-captured:     [PositiveInt]
               tier-transitions-captured: [PositiveInt]
               total-staging-bytes-saved: [PositiveInt]
               total-saved-migration-us:  [PositiveReal]
               total-uploaded-bytes:      [PositiveInt]
               total-nan-inf-words:       [NonNegativeInt]
               all-cow-parents-intact?:   [Bool]
               all-tier-digests-match?:   [Bool]
               dynamic-overlay-json:      [String]
               wave-lamport-latencies-us: [(List PositiveReal)]
               calibration-digest:        [String])
       identity: 'kontinuum.kernel.tile-crucible.hardware-calibration-snapshot))

(def +cal-write-nonce-box+ (make-atomic-fxbox 0))

(def (%next-cal-nonce!) => :fixnum
  (fx+ 1 (:- (atomic-fxbox-fetch-add! +cal-write-nonce-box+ 1 (memory-order acquire-release))
             :fixnum)))

(def %cal-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%round-4dp (v : :real)) => :flonum
  (unless (finite? v)
    (error "hardware-calibration: non-finite real rejected" v))
  (/ (round (* (exact->inexact v) 10000.0)) 10000.0))

(def (%round-3dp (v : :real)) => :flonum
  (unless (finite? v)
    (error "hardware-calibration: non-finite real rejected" v))
  (/ (round (* (exact->inexact v) 1000.0)) 1000.0))

(def (calibration-fallback-policy? x) => :boolean
  (if (memq x '(pareto-model-when-unavailable require-hardware)) #t #f))

(def (%non-empty-string? x) => :boolean
  (and (string? x) (fx> (string-length x) 0)))

(def (%positive-finite-real? x) => :boolean
  (and (real? x) (finite? x) (> x 0.0)))

(def (%all-positive-finite-reals? xs) => :boolean
  (if (and (pair? xs)
           (let lp ((rem xs))
             (cond ((null? rem) #t)
                   ((%positive-finite-real? (car rem)) (lp (cdr rem)))
                   (else #f))))
    #t #f))

(def (%fnv64-hex-string (s : :string)) => :string
  (let* ((h   (fnv64-u8vector (string->bytes s)))
         (hex (number->string h 16))
         (pad (fxmax 0 (fx- 16 (string-length hex)))))
    (string-append "fnv64:" (make-string pad #\0) hex)))

(def (%compute-calibration-seal
       (plat-id : :symbol)
       (src-sym : :symbol)
       (cn-fac : :flonum)
       (zs-fac : :flonum)
       (fp-fac : :flonum)
       (uma-spd : :flonum)
       (bit-spd : :flonum)
       (pck-spd : :flonum)
       (saved-b : :integer)
       (wave-lats : :list)
       (ov-json : :string))
  => :string
  (unless (%all-positive-finite-reals? wave-lats)
    (error "hardware-calibration: wave latencies must be non-empty positive finite reals" wave-lats))
  (unless (%non-empty-string? ov-json)
    (error "hardware-calibration: dynamic overlay JSON must be non-empty string" ov-json))
  (%fnv64-hex-string
    (call-with-output-string
      (lambda (p)
        (display (symbol->string plat-id) p) (display "|" p)
        (display (symbol->string src-sym) p) (display "|" p)
        (write (%round-4dp cn-fac) p) (display "|" p)
        (write (%round-4dp zs-fac) p) (display "|" p)
        (write (%round-4dp fp-fac) p) (display "|" p)
        (write (%round-3dp uma-spd) p) (display "|" p)
        (write (%round-3dp bit-spd) p) (display "|" p)
        (write (%round-3dp pck-spd) p) (display "|" p)
        (display (number->string saved-b) p) (display "|" p)
        (for-each (lambda (x) (write (%round-3dp x) p) (display "," p)) wave-lats)
        (display "|" p)
        (display ov-json p)))))

(def (compute-hardware-calibration-seal
       plat-id src-sym cn-fac zs-fac fp-fac uma-spd bit-spd pck-spd saved-b wave-lats ov-json)
  => :string
  (unless (and (symbol? plat-id)
               (element? CalibrationCaptureSourceSymbol src-sym)
               (%positive-finite-real? cn-fac)
               (%positive-finite-real? zs-fac)
               (%positive-finite-real? fp-fac)
               (%positive-finite-real? uma-spd)
               (%positive-finite-real? bit-spd)
               (%positive-finite-real? pck-spd)
               (exact-integer? saved-b) (> saved-b 0)
               (%all-positive-finite-reals? wave-lats)
               (%non-empty-string? ov-json))
    (error "compute-hardware-calibration-seal: invalid calibration seal inputs"
           plat-id src-sym saved-b))
  (%compute-calibration-seal
    plat-id src-sym
    (%round-4dp cn-fac) (%round-4dp zs-fac) (%round-4dp fp-fac)
    (%round-3dp uma-spd) (%round-3dp bit-spd) (%round-3dp pck-spd)
    saved-b wave-lats ov-json))

(def (verify-hardware-calibration-seal snap) => :boolean
  (if (not (and (object? snap)
                (element? HardwareCalibrationSnapshotContract snap)))
    #f
    (let ((lats (.@ snap wave-lamport-latencies-us))
          (ov   (.@ snap dynamic-overlay-json))
          (dig  (.@ snap calibration-digest)))
      (and (%all-positive-finite-reals? lats)
           (%non-empty-string? ov)
           (%non-empty-string? dig)
           (string=? dig
             (%compute-calibration-seal
               (.@ snap platform-id)
               (.@ snap capture-source)
               (%round-4dp (.@ snap coalesced-narrow-factor))
               (%round-4dp (.@ snap zero-shift-factor))
               (%round-4dp (.@ snap fp32-epilogue-factor))
               (%round-3dp (.@ snap uma-zero-copy-speedup))
               (%round-3dp (.@ snap bitplane-stream-speedup))
               (%round-3dp (.@ snap packstore-pagein-speedup))
               (.@ snap total-staging-bytes-saved)
               lats
               ov))))))

(def (hardware-calibration-snapshot-valid? snap) => :boolean
  (verify-hardware-calibration-seal snap))

(def (%extract-lamport-receipt wrep)
  (let lp ((rs (.@ wrep mode-receipts)))
    (cond
      ((null? rs) (error "capture-hardware-wave-and-tier-calibration!: missing tile-lamport-overlap receipt"
                         (.@ wrep wave-id)))
      ((eq? (.@ (car rs) sync-mode) 'tile-lamport-overlap) (car rs))
      (else (lp (cdr rs))))))

(def (%accumulate-wave-health (wreps : :list))
  (let outer ((ws wreps) (up 0) (bad 0) (cow-ok? #t) (lats '()))
    (if (null? ws)
      (values up bad cow-ok? (reverse lats))
      (let* ((w    (car ws))
             (lamp (%extract-lamport-receipt w)))
        (let inner ((rs (.@ w mode-receipts)) (u up) (b bad) (c cow-ok?))
          (if (null? rs)
            (outer (cdr ws) u b c (cons (%round-3dp (.@ lamp measured-wave-us)) lats))
            (let ((r (car rs)))
              (inner (cdr rs)
                     (+ u (.@ r uploaded-bytes))
                     (+ b (.@ r nan-inf-words))
                     (and c (.@ r cow-parent-intact?))))))))))

(def (%build-calibration-overlay-json (cal : tile-solver-calibration)) => :string
  (:- (json->string
        (hash ("ops"
               (hash ("coalesced-narrow-factor"
                      (%round-4dp (tile-solver-calibration-coalesced-narrow-factor cal)))
                     ("zero-shift-factor"
                      (%round-4dp (tile-solver-calibration-zero-shift-factor cal)))
                     ("fp32-epilogue-factor"
                      (%round-4dp (tile-solver-calibration-fp32-epilogue-factor cal)))))))
      :string))

;; ---------------------------------------------------------------------------
;; 2. Full 6-Wave + 3-Tier EMMU + 3-Anchor-Crucible Blind-Tape Capture Driver
;; ---------------------------------------------------------------------------

(def +canonical-capture-waves+
  (list DefaultDecodeSubgraphWaveSpec.
        SparseMoeGateUpDownWaveSpec.
        RecurrentGdnCowEvolutionWaveSpec.
        AttentionSuperIntervalPruneWaveSpec.
        ColdBitplaneStreamWaveSpec.
        PackstoreAsyncPageInWaveSpec.))

(def +canonical-anchor-crucibles+
  (list AppleSiliconCombatCrucible.
        RecurrentGdnCowStateCrucible.
        EpistemicSuperAttentionCrucible.))

(def (capture-hardware-wave-and-tier-calibration!
       platform-spec:   (plat-spec 'macos-apple-pro)
       actuator:        (req-act MetalTapeActuator.)
       fallback-policy: (fb-policy 'pareto-model-when-unavailable)
       warmup-iters:    (warmup 1)
       timed-iters:     (iters 2)
       out-path:        (out-path #f))
  (unless (calibration-fallback-policy? fb-policy)
    (error "capture-hardware-wave-and-tier-calibration!: invalid fallback-policy" fb-policy))
  (unless (and (fixnum? warmup) (fx>= warmup 0))
    (error "capture-hardware-wave-and-tier-calibration!: warmup-iters must be non-negative fixnum" warmup))
  (unless (and (fixnum? iters) (fx> iters 0))
    (error "capture-hardware-wave-and-tier-calibration!: timed-iters must be positive fixnum" iters))
  (unless (or (not out-path) (%non-empty-string? out-path))
    (error "capture-hardware-wave-and-tier-calibration!: out-path must be #f or non-empty string" out-path))
  (unless (and (object? req-act) (.has? req-act actuator-id) (.has? req-act is-healthy)
               (procedure? (.@ req-act is-healthy)))
    (error "capture-hardware-wave-and-tier-calibration!: invalid actuator capability" req-act))
  (let* ((base-mach  (cond
                       ((and (object? plat-spec) (element? MachineProfileContract plat-spec))
                        plat-spec)
                       ((resolve-machine-profile plat-spec) => values)
                       (else (load-machine-profile plat-spec))))
         (plat-id    (.@ base-mach platform-id))
         (hw         (.@ base-mach hardware))
         (base-cal   (.@ (.@ base-mach ops) calibration))
         (req-live?  (eq? (.@ req-act actuator-id) 'apple-metal-blind-tape))
         (hw-live?   (and req-live? (fx= ((.@ req-act is-healthy)) 1))))
    (when (and (eq? fb-policy 'require-hardware) (not hw-live?))
      (error "capture-hardware-wave-and-tier-calibration!: Metal GPU hardware required but offline or Seatbelt-restricted"
             'metal-hardware-unavailable plat-id))
    (let* ((eff-act    (if hw-live?
                         req-act
                         (if req-live?
                           (make-deterministic-mock-tape-actuator)
                           req-act)))
           (src-sym    (if hw-live?
                         'live-apple-metal-hardware
                         'deterministic-blind-tape-reference))
           (wave-reps  (map (lambda (ws)
                              (compare-wave-boundary-modes!
                                ws actuator: eff-act warmup-iters: warmup timed-iters: iters))
                            +canonical-capture-waves+))
           (tier-suite (compare-all-cross-tier-migrations!
                         actuator: eff-act warmup-iters: warmup timed-iters: iters)))
      (let-values (((tot-up tot-bad cow-ok? wave-lats)
                    (%accumulate-wave-health wave-reps))
                   ((mfn _stats-fn)
                    (make-metal-crucible-measure-fn
                      actuator:        eff-act
                      warmup-iters:    warmup
                      timed-iters:     iters
                      fallback-policy: fb-policy
                      calibration:     base-cal)))
        (let* ((fitted-cal
                 (let lp ((cs +canonical-anchor-crucibles+) (cur-cal base-cal))
                   (if (null? cs)
                     cur-cal
                     (let* ((bound (.cc (car cs)
                                        hardware:      hw
                                        calibration:   cur-cal
                                        measure-us-fn: mfn))
                            (rep   (.call bound .run!)))
                       (lp (cdr cs)
                           (calibrate-solver-from-crucible-report rep cur-cal))))))
               (cn-fac   (%round-4dp (tile-solver-calibration-coalesced-narrow-factor fitted-cal)))
               (zs-fac   (%round-4dp (tile-solver-calibration-zero-shift-factor fitted-cal)))
               (fp-fac   (%round-4dp (tile-solver-calibration-fp32-epilogue-factor fitted-cal)))
               (uma-spd  (%round-3dp (.@ (.@ tier-suite warm-uma-to-hot-gpu) speedup-vs-staged)))
               (bit-spd  (%round-3dp (.@ (.@ tier-suite cold-bitplane-to-hot-gpu) speedup-vs-staged)))
               (pck-spd  (%round-3dp (.@ (.@ tier-suite packstore-to-warm-uma) speedup-vs-staged)))
               (saved-b  (.@ tier-suite total-staging-bytes-saved))
               (saved-us (%round-3dp (.@ tier-suite total-saved-migration-us)))
               (ov-json  (%build-calibration-overlay-json fitted-cal))
               (seal     (%compute-calibration-seal
                           plat-id src-sym cn-fac zs-fac fp-fac
                           uma-spd bit-spd pck-spd saved-b wave-lats ov-json))
               (snap     (force-object
                           (.o platform-id:               plat-id
                               capture-source:            src-sym
                               actuator-id:               (.@ eff-act actuator-id)
                               hardware-healthy?:         hw-live?
                               coalesced-narrow-factor:   cn-fac
                               zero-shift-factor:         zs-fac
                               fp32-epilogue-factor:      fp-fac
                               uma-zero-copy-speedup:     uma-spd
                               bitplane-stream-speedup:   bit-spd
                               packstore-pagein-speedup:  pck-spd
                               wave-presets-captured:     (length wave-reps)
                               tier-transitions-captured: (.@ tier-suite transition-count)
                               total-staging-bytes-saved: saved-b
                               total-saved-migration-us:  saved-us
                               total-uploaded-bytes:      tot-up
                               total-nan-inf-words:       tot-bad
                               all-cow-parents-intact?:   cow-ok?
                               all-tier-digests-match?:   (.@ tier-suite all-digest-parity?)
                               dynamic-overlay-json:      ov-json
                               wave-lamport-latencies-us: wave-lats
                               calibration-digest:        seal))))
          (when (string? out-path)
            (write-hardware-calibration-snapshot! snap out-path))
          snap)))))

;; ---------------------------------------------------------------------------
;; 3. Atomic Persistence, Tamper-Evident Reload & `MachineProfileContract` Bind
;; ---------------------------------------------------------------------------

(def (hardware-calibration-snapshot->hash snap)
  (unless (hardware-calibration-snapshot-valid? snap)
    (error "hardware-calibration-snapshot->hash: invalid or unsealed HardwareCalibrationSnapshotContract" snap))
  (hash ("schema"                    "dsl/crucible-hardware-calibration")
        ("platform_id"               (symbol->string (.@ snap platform-id)))
        ("capture_source"            (symbol->string (.@ snap capture-source)))
        ("actuator_id"               (symbol->string (.@ snap actuator-id)))
        ("hardware_healthy"          (.@ snap hardware-healthy?))
        ("coalesced_narrow_factor"   (.@ snap coalesced-narrow-factor))
        ("zero_shift_factor"         (.@ snap zero-shift-factor))
        ("fp32_epilogue_factor"      (.@ snap fp32-epilogue-factor))
        ("uma_zero_copy_speedup"     (.@ snap uma-zero-copy-speedup))
        ("bitplane_stream_speedup"   (.@ snap bitplane-stream-speedup))
        ("packstore_pagein_speedup"  (.@ snap packstore-pagein-speedup))
        ("wave_presets_captured"     (.@ snap wave-presets-captured))
        ("tier_transitions_captured" (.@ snap tier-transitions-captured))
        ("total_staging_bytes_saved" (.@ snap total-staging-bytes-saved))
        ("total_saved_migration_us"  (.@ snap total-saved-migration-us))
        ("total_uploaded_bytes"      (.@ snap total-uploaded-bytes))
        ("total_nan_inf_words"       (.@ snap total-nan-inf-words))
        ("all_cow_parents_intact"    (.@ snap all-cow-parents-intact?))
        ("all_tier_digests_match"    (.@ snap all-tier-digests-match?))
        ("dynamic_overlay_json"      (.@ snap dynamic-overlay-json))
        ("wave_lamport_latencies_us" (.@ snap wave-lamport-latencies-us))
        ("calibration_digest"        (.@ snap calibration-digest))))

(def (hardware-calibration-snapshot->json snap) => :string
  (:- (json->string (hardware-calibration-snapshot->hash snap)) :string))

(def (write-hardware-calibration-snapshot! snap (target-path : :string)) => :string
  (unless (hardware-calibration-snapshot-valid? snap)
    (error "write-hardware-calibration-snapshot!: invalid HardwareCalibrationSnapshotContract" snap))
  (unless (%non-empty-string? target-path)
    (error "write-hardware-calibration-snapshot!: target-path must be non-empty string" target-path))
  (let* ((dir (path-directory target-path))
         (tmp (string-append target-path ".tmp." (number->string (%next-cal-nonce!)))))
    (when (and (string? dir) (> (string-length dir) 0) (not (host-storage-file-exists? dir)))
      (host-storage-create-directory* dir))
    (with-catch
      (lambda (e)
        (when (host-storage-file-exists? tmp)
          (with-catch %tile-hardware-calibration-record-fault! (lambda () (host-storage-delete-file tmp))))
        (raise e))
      (lambda ()
        (host-storage-call-with-output-file tmp
          (lambda (p)
            (display (hardware-calibration-snapshot->json snap) p)
            (newline p)
            (force-output p)))
        (host-storage-rename-file tmp target-path)
        target-path))))

(def (try-load-hardware-calibration-snapshot (path-or-json : :string))
  (with-catch
    %tile-hardware-calibration-record-fault-mv-cal-json!
    (lambda ()
      (let* ((raw (if (and (> (string-length path-or-json) 0)
                           (char=? (string-ref path-or-json 0) #\{))
                    path-or-json
                    (and (host-storage-file-exists? path-or-json)
                         (host-storage-call-with-input-file path-or-json (lambda (p) (read-line p #f))))))
             (ht  (and (string? raw) (string->json raw %cal-json-opts))))
        (if (not (and (hash-table? ht)
                      (equal? (hash-get ht "schema") "dsl/crucible-hardware-calibration")
                      (%non-empty-string? (hash-get ht "platform_id"))
                      (%non-empty-string? (hash-get ht "capture_source"))
                      (%non-empty-string? (hash-get ht "actuator_id"))
                      (%positive-finite-real? (hash-get ht "coalesced_narrow_factor"))
                      (%positive-finite-real? (hash-get ht "zero_shift_factor"))
                      (%positive-finite-real? (hash-get ht "fp32_epilogue_factor"))
                      (%positive-finite-real? (hash-get ht "uma_zero_copy_speedup"))
                      (%positive-finite-real? (hash-get ht "bitplane_stream_speedup"))
                      (%positive-finite-real? (hash-get ht "packstore_pagein_speedup"))
                      (exact-integer? (hash-get ht "total_staging_bytes_saved"))
                      (> (hash-get ht "total_staging_bytes_saved") 0)
                      (%positive-finite-real? (hash-get ht "total_saved_migration_us"))
                      (%non-empty-string? (hash-get ht "dynamic_overlay_json"))
                      (%all-positive-finite-reals? (hash-get ht "wave_lamport_latencies_us"))))
          (values #f 'invalid-calibration-schema)
          (let* ((plat-id   (string->symbol (hash-get ht "platform_id")))
                 (src-sym   (string->symbol (hash-get ht "capture_source")))
                 (act-id    (string->symbol (hash-get ht "actuator_id")))
                 (hw-ok?    (and (hash-get ht "hardware_healthy") #t))
                 (cn-fac    (%round-4dp (hash-get ht "coalesced_narrow_factor")))
                 (zs-fac    (%round-4dp (hash-get ht "zero_shift_factor")))
                 (fp-fac    (%round-4dp (hash-get ht "fp32_epilogue_factor")))
                 (uma-spd   (%round-3dp (hash-get ht "uma_zero_copy_speedup")))
                 (bit-spd   (%round-3dp (hash-get ht "bitplane_stream_speedup")))
                 (pck-spd   (%round-3dp (hash-get ht "packstore_pagein_speedup")))
                 (saved-b   (hash-get ht "total_staging_bytes_saved"))
                 (saved-us  (%round-3dp (hash-get ht "total_saved_migration_us")))
                 (ov-json   (hash-get ht "dynamic_overlay_json"))
                 (lats      (map %round-3dp (hash-get ht "wave_lamport_latencies_us")))
                 (claimed   (hash-get ht "calibration_digest"))
                 (expected  (%compute-calibration-seal
                              plat-id src-sym cn-fac zs-fac fp-fac
                              uma-spd bit-spd pck-spd saved-b lats ov-json)))
            (if (not (and (string? claimed) (string=? claimed expected)))
              (values #f 'calibration-digest-tampered)
              (let ((snap (force-object
                            (.o platform-id:               plat-id
                                capture-source:            src-sym
                                actuator-id:               act-id
                                hardware-healthy?:         hw-ok?
                                coalesced-narrow-factor:   cn-fac
                                zero-shift-factor:         zs-fac
                                fp32-epilogue-factor:      fp-fac
                                uma-zero-copy-speedup:     uma-spd
                                bitplane-stream-speedup:   bit-spd
                                packstore-pagein-speedup:  pck-spd
                                wave-presets-captured:     (hash-get ht "wave_presets_captured")
                                tier-transitions-captured: (hash-get ht "tier_transitions_captured")
                                total-staging-bytes-saved: saved-b
                                total-saved-migration-us:  saved-us
                                total-uploaded-bytes:      (hash-get ht "total_uploaded_bytes")
                                total-nan-inf-words:       (hash-get ht "total_nan_inf_words")
                                all-cow-parents-intact?:   (and (hash-get ht "all_cow_parents_intact") #t)
                                all-tier-digests-match?:   (and (hash-get ht "all_tier_digests_match") #t)
                                dynamic-overlay-json:      ov-json
                                wave-lamport-latencies-us: lats
                                calibration-digest:        claimed))))
                (if (element? HardwareCalibrationSnapshotContract snap)
                  (values #t snap)
                  (values #f 'calibration-contract-rejected))))))))))

(def (load-hardware-calibration-snapshot (path-or-json : :string))
  (let-values (((ok? res) (try-load-hardware-calibration-snapshot path-or-json)))
    (unless ok?
      (error "load-hardware-calibration-snapshot: failed to load verified calibration" res path-or-json))
    res))

(def (apply-calibration-snapshot->machine-profile
       snap
       platform-spec: (plat-spec #f)
       ai-op-specs:   (ai-specs '()))
  (unless (hardware-calibration-snapshot-valid? snap)
    (error "apply-calibration-snapshot->machine-profile: invalid or tampered HardwareCalibrationSnapshotContract" snap))
  (load-machine-profile
    (or plat-spec (.@ snap platform-id))
    dynamic-overlay: (.@ snap dynamic-overlay-json)
    ai-op-specs:     ai-specs))

;; Eagerly materialize module-level POO contracts for thread-safe multicore readers.
(force-object CalibrationCaptureSourceSymbol)
(force-object HardwareCalibrationSnapshotContract)
