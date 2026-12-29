;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Crystallized Operator Catalog Disk Persistence, Cold-Boot Startup &
;;; Turn-Quiescent Hot-Recovery Consistency Engine
;;; (`kernel/tile-crucible/catalog-persistence.ss`).
;;;
;;; Closes the persistence lifecycle for multi-epoch promoted crystallized
;;; Pareto operator catalogs (`crystallize.ss` + `hardware-calibration.ss`):
;;;   1. `persist-crystallized-catalog-bundle!`: crash-atomically writes per-epoch
;;;      REUSE-compliant `.ss` catalog modules, the solidified hardware calibration
;;;      snapshot, and an FNV-1a-sealed `catalog-manifest.json` bundle.
;;;   2. `try-load-persisted-catalog->machine-profile`: verifies `bundle-digest`
;;;      plus every on-disk `.ss` module digest fail-closed (zero `eval`), then
;;;      reconstructs the exact `'dynamic-ai-adapted` `MachineProfileContract`.
;;;   3. `hot-recover-quiescent-coordinator-from-bundle!` &
;;;      `run-crystallized-cold-and-hot-recovery-drill!`: proves 1-to-1 operator
;;;      `content-key`, `pso-name`, `sram-bytes`, and solver calibration bijection
;;;      across Live 4-Epoch Promotion, Cold-Boot Startup, and Mid-Turn Zero-Tear
;;;      Hot-Recovery, plus fail-closed rejection of tampered manifests and `.ss` files.
;;;
;;; Strictly ZERO C/FFI, ZERO raw vendor tokens, ZERO `Any`, ZERO `eval`, ZERO digits in filename.

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .cc object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool List element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/quiescent-catalog-capability
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects
        "./crystallize.ss"
        "./hardware-timing.ss"
        "./hardware-calibration.ss"
        "./platform-adaptation.ss"
        "./presets.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-path-expand host-storage-rename-file))

(export
  PersistedCatalogBundleContract
  CatalogRecoveryDrillReceiptContract
  persist-crystallized-catalog-bundle!
  try-load-persisted-catalog->machine-profile
  load-persisted-catalog->machine-profile
  verify-machine-catalog-parity?
  hot-recover-quiescent-coordinator-from-bundle!
  run-crystallized-cold-and-hot-recovery-drill!
  persisted-catalog-bundle->hash
  catalog-recovery-drill-receipt->hash
  catalog-recovery-drill-receipt->json tile-catalog-persistence-fault-count reset-tile-catalog-persistence-fault-count!)

(def *tile-catalog-persistence-fault-count* (make-atomic-fxbox 0))
(def (tile-catalog-persistence-fault-count) => :fixnum (atomic-fxbox-ref *tile-catalog-persistence-fault-count* (memory-order acquire)))
(def (reset-tile-catalog-persistence-fault-count!) => :void (atomic-fxbox-set! *tile-catalog-persistence-fault-count* 0 (memory-order release)) (void))
(def (%tile-catalog-persistence-record-fault! _e) (atomic-fxbox-fetch-add! *tile-catalog-persistence-fault-count* 1 (memory-order relaxed)) (void))
(def (%tile-catalog-persistence-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *tile-catalog-persistence-fault-count* 1 (memory-order relaxed)) #f)

;; ---------------------------------------------------------------------------
;; 1. Sealed Bundle & Cold/Hot Recovery Drill Contracts (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type PersistedCatalogBundleContract
  (.cc (Record bundle-dir:            [String]
               manifest-path:         [String]
               calibration-path:      [String]
               platform-id:           [Symbol]
               epoch-count:           [PositiveInt]
               module-paths:          [(List String)]
               module-digests:        [(List String)]
               promoted-op-specs:     [(List String)]
               promoted-content-keys: [(List String)]
               unique-op-count:       [PositiveInt]
               dynamic-overlay-json:  [String]
               calibration-digest:    [String]
               bundle-digest:         [String])
       identity: 'kontinuum.kernel.tile-crucible.persisted-catalog-bundle))

(define-type CatalogRecoveryDrillReceiptContract
  (.cc (Record admitted?:                    [Bool]
               bundle-digest:                [String]
               calibration-digest:           [String]
               capture-source:               [CalibrationCaptureSourceSymbol]
               persisted-module-count:       [PositiveInt]
               unique-crystallized-ops:      [PositiveInt]
               live-epoch-after-promotions:  [PositiveInt]
               cold-boot-epoch:              [PositiveInt]
               cold-boot-op-count:           [PositiveInt]
               cold-boot-parity?:            [Bool]
               hot-recovery-mid-turn-staged?: [Bool]
               hot-recovery-zero-tears?:     [Bool]
               hot-recovery-epoch:           [PositiveInt]
               hot-recovery-op-count:        [PositiveInt]
               hot-recovery-parity?:         [Bool]
               calibration-factor-parity?:   [Bool]
               tamper-manifest-rejected?:    [Bool]
               tamper-module-rejected?:      [Bool]
               weight-reloads:               [NonNegativeInt]
               torn-reads:                   [NonNegativeInt])
       identity: 'kontinuum.kernel.tile-crucible.catalog-recovery-drill-receipt))

(def +bundle-nonce-box+ (make-atomic-fxbox 0))

(def (%next-bundle-nonce!) => :fixnum
  (fx+ 1 (:- (atomic-fxbox-fetch-add! +bundle-nonce-box+ 1 (memory-order acquire-release))
             :fixnum)))

(def %bundle-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%fnv64-hex (s : :string)) => :string
  (let* ((h   (fnv64-u8vector (string->bytes s)))
         (hex (number->string h 16))
         (pad (fxmax 0 (fx- 16 (string-length hex)))))
    (string-append "fnv64:" (make-string pad #\0) hex)))

(def (%read-file-all (path : :string))
  (and (host-storage-file-exists? path)
       (host-storage-call-with-input-file path (lambda (p) (read-line p #f)))))

(def (%atomic-write-file! (path : :string) (content : :string)) => :string
  (let* ((dir (path-directory path))
         (tmp (string-append path ".tmp." (number->string (%next-bundle-nonce!)))))
    (when (and (string? dir) (> (string-length dir) 0) (not (host-storage-file-exists? dir)))
      (host-storage-create-directory* dir))
    (with-catch
      (lambda (e)
        (when (host-storage-file-exists? tmp)
          (with-catch %tile-catalog-persistence-record-fault! (lambda () (host-storage-delete-file tmp))))
        (raise e))
      (lambda ()
        (host-storage-call-with-output-file tmp
          (lambda (p)
            (display content p)
            (newline p)
            (force-output p)))
        (host-storage-rename-file tmp path)
        path))))

(def (%compute-bundle-seal
       (plat-id : :symbol)
       (epoch-count : :fixnum)
       (ov-json : :string)
       (cal-dig : :string)
       (mfiles : :list)
       (mod-digs : :list)
       (cks : :list)
       (specs : :list))
  => :string
  (%fnv64-hex
    (call-with-output-string
      (lambda (p)
        (display (symbol->string plat-id) p) (display "|" p)
        (display (number->string epoch-count) p) (display "|" p)
        (display ov-json p) (display "|" p)
        (display cal-dig p) (display "|" p)
        (for-each (lambda (f) (display f p) (display "," p)) mfiles)
        (display "|" p)
        (for-each (lambda (d) (display d p) (display "," p)) mod-digs)
        (display "|" p)
        (for-each (lambda (k) (display k p) (display "," p)) cks)
        (display "|" p)
        (for-each (lambda (s) (display s p) (display ";" p)) specs)))))

(def (%safe-bundle-relpath? s) => :boolean
  (if (and (string? s)
           (fx> (string-length s) 0)
           (not (string=? s "."))
           (not (string=? s ".."))
           (let ((n (string-length s)))
             (let lp ((i 0))
               (cond
                ((fx>= i n) #t)
                ((let ((c (string-ref s i)))
                   (or (char=? c #\/) (char=? c #\\)
                       (fx< (char->integer c) 32)))
                 #f)
                (else (lp (fx+ i 1)))))))
    #t #f))

(def (%string-list? xs) => :boolean
  (if (and (list? xs)
           (pair? xs)
           (let lp ((rs xs))
             (or (null? rs)
                 (and (string? (car rs))
                      (> (string-length (car rs)) 0)
                      (lp (cdr rs))))))
    #t
    #f))

(def (%unique-string-list? xs) => :boolean
  (if (and (%string-list? xs)
           (let ((seen (make-hash-table)))
             (let lp ((rs xs))
               (cond
                ((null? rs) #t)
                ((hash-key? seen (car rs)) #f)
                (else (hash-put! seen (car rs) #t) (lp (cdr rs)))))))
    #t #f))

;; ---------------------------------------------------------------------------
;; 2. Crash-Atomic Multi-Epoch Crystallized Catalog Bundle Persistence
;; ---------------------------------------------------------------------------

(def (persist-crystallized-catalog-bundle!
       (adaptations : :list)
       (bundle-dir : :string)
       calibration-snapshot: (cal-snap-opt #f))
  (unless (fx> (string-length bundle-dir) 0)
    (error "persist-crystallized-catalog-bundle!: bundle-dir must be non-empty"))
  (when (and cal-snap-opt (not (element? HardwareCalibrationSnapshotContract cal-snap-opt)))
    (error "persist-crystallized-catalog-bundle!: invalid calibration-snapshot contract"))
  (unless (and (pair? adaptations)
               (let lp ((as adaptations))
                 (or (null? as)
                     (and (element? PlatformAdaptationReceiptContract (car as))
                          (lp (cdr as))))))
    (error "persist-crystallized-catalog-bundle!: expected non-empty list of PlatformAdaptationReceiptContract"))
  (unless (host-storage-file-exists? bundle-dir)
    (host-storage-create-directory* bundle-dir))
  (let* ((last-adpt (car (reverse adaptations)))
         (plat-id   (.@ last-adpt platform-id))
         (cal-snap  (or cal-snap-opt
                        (capture-hardware-wave-and-tier-calibration!
                          platform-spec: plat-id
                          actuator:      (make-deterministic-mock-tape-actuator)
                          warmup-iters:  0
                          timed-iters:   1)))
         (cal-path  (host-storage-path-expand "hardware-calibration.json" bundle-dir))
         (_wcal     (write-hardware-calibration-snapshot! cal-snap cal-path))
         (ov-json   (.@ cal-snap dynamic-overlay-json))
         (cal-dig   (.@ cal-snap calibration-digest))
         (seen-ck   (make-hash-table))
         (mod-paths '())
         (mod-files '())
         (mod-digs  '())
         (specs-acc '())
         (cks-acc   '()))
    (for-each
      (lambda (adpt)
        (let* ((art    (.@ adpt crystallized-module))
               (fname  (string-append (symbol->string (.@ art module-id)) ".ss"))
               (mpath  (host-storage-path-expand fname bundle-dir))
               (_wm    (write-crystallized-pareto-module! art mpath))
               (mraw   (or (%read-file-all mpath) ""))
               (mdig   (%fnv64-hex mraw)))
          (set! mod-paths (cons mpath mod-paths))
          (set! mod-files (cons fname mod-files))
          (set! mod-digs  (cons mdig mod-digs))
          (for-each
            (lambda (ent)
              (let ((ck (.@ ent content-key)))
                (unless (hash-key? seen-ck ck)
                  (hash-put! seen-ck ck #t)
                  (set! cks-acc   (cons ck cks-acc))
                  (set! specs-acc (cons (.@ ent dsl-spec-json) specs-acc)))))
            (.@ art entries))))
      adaptations)
    (let* ((mpaths*   (reverse mod-paths))
           (mfiles*   (reverse mod-files))
           (mdigs*    (reverse mod-digs))
           (specs*    (reverse specs-acc))
           (cks*      (reverse cks-acc))
           (ep-cnt    (length adaptations)))
      (unless (pair? specs*)
        (error "persist-crystallized-catalog-bundle!: adaptations produced zero promoted ops"))
      (let* ((b-seal    (%compute-bundle-seal plat-id ep-cnt ov-json cal-dig mfiles* mdigs* cks* specs*))
             (man-path  (host-storage-path-expand "catalog-manifest.json" bundle-dir))
             (man-ht    (hash ("schema"                "dsl/crystallized-catalog-bundle")
                              ("platform_id"           (symbol->string plat-id))
                              ("epoch_count"           ep-cnt)
                              ("calibration_file"      "hardware-calibration.json")
                              ("calibration_digest"    cal-dig)
                              ("dynamic_overlay_json"  ov-json)
                              ("module_files"          mfiles*)
                              ("module_digests"        mdigs*)
                              ("promoted_content_keys" cks*)
                              ("promoted_op_specs"     specs*)
                              ("unique_op_count"       (length specs*))
                              ("bundle_digest"         b-seal))))
        (%atomic-write-file! man-path (json->string man-ht))
        (let ((bdir bundle-dir))
          (.o bundle-dir:            bdir
              manifest-path:         man-path
              calibration-path:      cal-path
              platform-id:           plat-id
              epoch-count:           ep-cnt
              module-paths:          mpaths*
              module-digests:        mdigs*
              promoted-op-specs:     specs*
              promoted-content-keys: cks*
              unique-op-count:       (length specs*)
              dynamic-overlay-json:  ov-json
              calibration-digest:    cal-dig
              bundle-digest:         b-seal))))))

;; ---------------------------------------------------------------------------
;; 3. Fail-Closed Tamper-Evident Bundle Loader & Parity Auditor (Zero `eval`)
;; ---------------------------------------------------------------------------

(def (try-load-persisted-catalog->machine-profile
       (bundle-dir : :string)
       base-platform: (base-plat-opt #f))
  (let* ((man-path (host-storage-path-expand "catalog-manifest.json" bundle-dir))
         (man-raw  (%read-file-all man-path)))
    (if (not (string? man-raw))
      (values #f 'catalog-manifest-missing #f)
      (let ((ht (with-catch %tile-catalog-persistence-record-fault-false! (lambda () (string->json man-raw %bundle-json-opts)))))
        (if (not (and (hash-table? ht)
                      (equal? (hash-get ht "schema") "dsl/crystallized-catalog-bundle")))
          (values #f 'invalid-catalog-manifest-schema #f)
          (let* ((plat-str  (hash-get ht "platform_id"))
                 (ep-cnt    (hash-get ht "epoch_count"))
                 (u-op-cnt  (hash-get ht "unique_op_count"))
                 (cal-file  (hash-get ht "calibration_file"))
                 (cal-dig   (hash-get ht "calibration_digest"))
                 (ov-json   (hash-get ht "dynamic_overlay_json"))
                 (mfiles    (hash-get ht "module_files"))
                 (mdigs     (hash-get ht "module_digests"))
                 (cks       (hash-get ht "promoted_content_keys"))
                 (specs     (hash-get ht "promoted_op_specs"))
                 (b-seal    (hash-get ht "bundle_digest")))
            (cond
             ((not (and (string? plat-str) (fx> (string-length plat-str) 0)
                        (fixnum? ep-cnt) (fx> ep-cnt 0)
                        (fixnum? u-op-cnt) (fx> u-op-cnt 0)
                        (string? cal-file) (fx> (string-length cal-file) 0)
                        (string? cal-dig) (fx> (string-length cal-dig) 0)
                        (string? ov-json)
                        (%unique-string-list? mfiles) (%string-list? mdigs)
                        (fx= (length mfiles) (length mdigs))
                        (fx= ep-cnt (length mfiles))
                        (%unique-string-list? cks) (%string-list? specs)
                        (fx= (length cks) (length specs))
                        (fx= u-op-cnt (length specs))
                        (string? b-seal) (fx> (string-length b-seal) 0)))
              (values #f 'malformed-catalog-manifest-fields #f))
             ((not (and (%safe-bundle-relpath? cal-file)
                        (let lp-p ((fs mfiles))
                          (or (null? fs)
                              (and (%safe-bundle-relpath? (car fs)) (lp-p (cdr fs)))))))
              (values #f 'unsafe-catalog-manifest-path #f))
             (else
              (let ((plat-id (string->symbol plat-str)))
                (let-values (((cal-ok? cal-or-err)
                              (try-load-hardware-calibration-snapshot
                                (host-storage-path-expand cal-file bundle-dir))))
                  (if (not (and cal-ok? (string=? (.@ cal-or-err calibration-digest) cal-dig)))
                    (values #f 'calibration-snapshot-tampered-or-missing #f)
                    ;; Verify every on-disk `.ss` module exists and matches its sealed FNV-1a digest
                    (let lp-m ((fs mfiles) (ds mdigs) (mpaths '()))
                      (if (pair? fs)
                        (let* ((mp  (host-storage-path-expand (car fs) bundle-dir))
                               (raw (%read-file-all mp)))
                          (if (not (and (string? raw) (string=? (%fnv64-hex raw) (car ds))))
                            (values #f 'crystallized-module-missing-or-corrupted #f)
                            (lp-m (cdr fs) (cdr ds) (cons mp mpaths))))
                        (let ((expected-seal (%compute-bundle-seal
                                               plat-id ep-cnt ov-json cal-dig mfiles mdigs cks specs)))
                          (if (not (string=? b-seal expected-seal))
                            (values #f 'catalog-bundle-digest-mismatch #f)
                            (let-values (((mok? mach-or-err)
                                          (try-load-machine-profile
                                            (or base-plat-opt plat-id)
                                            dynamic-overlay: ov-json
                                            ai-op-specs:     specs)))
                              (if (not mok?)
                                (values #f 'machine-profile-reconstruction-failed #f)
                                (let* ((bdir bundle-dir)
                                       (bundle (.o bundle-dir:            bdir
                                                  manifest-path:         man-path
                                                  calibration-path:      (host-storage-path-expand cal-file bundle-dir)
                                                  platform-id:           plat-id
                                                  epoch-count:           ep-cnt
                                                  module-paths:          (reverse mpaths)
                                                  module-digests:        mdigs
                                                  promoted-op-specs:     specs
                                                  promoted-content-keys: cks
                                                  unique-op-count:       u-op-cnt
                                                  dynamic-overlay-json:  ov-json
                                                  calibration-digest:    cal-dig
                                                  bundle-digest:         b-seal)))
                                  (values #t mach-or-err bundle)))))))))))))))))))

(def (load-persisted-catalog->machine-profile
       (bundle-dir : :string)
       base-platform: (base-plat-opt #f))
  (let-values (((ok? mach-or-err _bundle)
                (try-load-persisted-catalog->machine-profile
                  bundle-dir base-platform: base-plat-opt)))
    (unless ok?
      (error "load-persisted-catalog->machine-profile: verification failed" mach-or-err bundle-dir))
    mach-or-err))

(def (%cal-close? (a : :real) (b : :real)) => :boolean
  (and (finite? a)
       (finite? b)
       (<= (abs (- (exact->inexact a) (exact->inexact b))) 0.0002)))

(def (verify-machine-catalog-parity? mach-a mach-b) => :boolean
  (and (element? MachineProfileContract mach-a)
       (element? MachineProfileContract mach-b)
       (eq? (.@ mach-a platform-id) (.@ mach-b platform-id))
       (eq? (.@ mach-a adaptation-tier) (.@ mach-b adaptation-tier))
       (let* ((ops-a (.@ (.@ mach-a ops) ops))
              (ops-b (.@ (.@ mach-b ops) ops))
              (cal-a (.@ (.@ mach-a ops) calibration))
              (cal-b (.@ (.@ mach-b ops) calibration)))
         (and (fx= (length ops-a) (length ops-b))
              (equal? (map (lambda (o) (.@ o content-key)) ops-a)
                      (map (lambda (o) (.@ o content-key)) ops-b))
              (equal? (map (lambda (o) (.@ o pso-name)) ops-a)
                      (map (lambda (o) (.@ o pso-name)) ops-b))
              (equal? (map (lambda (o) (.@ o sram-bytes)) ops-a)
                      (map (lambda (o) (.@ o sram-bytes)) ops-b))
              (%cal-close? (tile-solver-calibration-coalesced-narrow-factor cal-a)
                           (tile-solver-calibration-coalesced-narrow-factor cal-b))
              (%cal-close? (tile-solver-calibration-zero-shift-factor cal-a)
                           (tile-solver-calibration-zero-shift-factor cal-b))
              (%cal-close? (tile-solver-calibration-fp32-epilogue-factor cal-a)
                           (tile-solver-calibration-fp32-epilogue-factor cal-b))))))

;; ---------------------------------------------------------------------------
;; 4. Live Turn-Quiescent Hot-Recovery & Full Cold/Hot/Tamper Drill Driver
;; ---------------------------------------------------------------------------

(def (hot-recover-quiescent-coordinator-from-bundle!
       coord
       (bundle-dir : :string)
       host-jitter-pct:     (jitter-pct 0)
       expected-base-gen:   (exp-gen-opt #f)
       producer-weights-id: (weights-id 1)
       kv-token-count:      (kv-toks 4096))
  (unless (quiescent-cap-coordinator? coord)
    (error "hot-recover-quiescent-coordinator-from-bundle!: invalid quiescent coordinator handle"
           coord))
  (unless (and (fixnum? jitter-pct) (fx>= jitter-pct 0)
               (fixnum? weights-id) (fx>= weights-id 0)
               (fixnum? kv-toks) (fx>= kv-toks 0))
    (error "hot-recover-quiescent-coordinator-from-bundle!: invalid recovery parameters"
           jitter-pct weights-id kv-toks))
  (let-values (((ok? mach-or-err bundle)
                (try-load-persisted-catalog->machine-profile
                  bundle-dir
                  base-platform: (.@ (quiescent-cap-active-machine coord) platform-id))))
    (if (not ok?)
      (let ((cur-snap (quiescent-cap-active-snapshot coord)))
        (.o admitted?:       #f
            outcome:         'rejected-unsafe
            selected-route:  'decline
            epoch-id:        (.@ cur-snap epoch-id)
            fence-gen:       (.@ cur-snap fence-gen)
            evo-epoch:       (.@ cur-snap evo-epoch)
            kv-reusable?:    #t
            weight-reloads:  0
            torn-reads:      0
            pending?:        #f
            snapshot:        cur-snap))
      (quiescent-cap-stage-or-commit!
        coord mach-or-err
        artifact-digest:     (string-append "persisted-bundle:" (.@ bundle bundle-digest))
        promoted-op-count:   (.@ bundle unique-op-count)
        verified?:           #t
        pareto-gain?:        #t
        host-jitter-pct:     jitter-pct
        expected-base-gen:   exp-gen-opt
        producer-weights-id: weights-id
        kv-token-count:      kv-toks))))

(def (run-crystallized-cold-and-hot-recovery-drill!
       (bundle-dir : :string)
       platform-spec:   (plat-spec 'macos-apple-pro)
       actuator:        (req-act MetalTapeActuator.)
       fallback-policy: (fb-policy 'pareto-model-when-unavailable)
       warmup-iters:    (warmup 0)
       timed-iters:     (iters 1))
  (let* ((base-mach  (load-machine-profile plat-spec))
         (cal-snap   (capture-hardware-wave-and-tier-calibration!
                       platform-spec:   base-mach
                       actuator:        req-act
                       fallback-policy: fb-policy
                       warmup-iters:    warmup
                       timed-iters:     iters))
         (eff-act    (if (.@ cal-snap hardware-healthy?)
                       req-act
                       (make-deterministic-mock-tape-actuator)))
         ;; Stage 1: Drive 4-Epoch Promotion (Epoch 1 -> 2 -> 3 -> 4) & Persist Bundle
         (live-coord (quiescent-cap-make-coordinator
                       initial-machine:       base-mach
                       publish-process-wide?: #f))
         (adpt-sup   (run-crucible-platform-adaptation!
                       EpistemicSuperAttentionCrucible.
                       platform-spec: (quiescent-cap-active-machine live-coord)
                       actuator: eff-act warmup-iters: warmup timed-iters: iters))
         (_swp-2     (hotswap-crucible-adaptation-at-quiescent-epoch! live-coord adpt-sup))
         (adpt-gdn   (run-crucible-platform-adaptation!
                       RecurrentGdnCowStateCrucible.
                       platform-spec: (quiescent-cap-active-machine live-coord)
                       actuator: eff-act warmup-iters: warmup timed-iters: iters))
         (_swp-3     (hotswap-crucible-adaptation-at-quiescent-epoch! live-coord adpt-gdn))
         (adpt-moe   (run-crucible-platform-adaptation!
                       FusedSparseMoeGateUpCrucible.
                       platform-spec: (quiescent-cap-active-machine live-coord)
                       actuator: eff-act warmup-iters: warmup timed-iters: iters))
         (_swp-4     (hotswap-crucible-adaptation-at-quiescent-epoch! live-coord adpt-moe))
         (live-ep4   (.@ (quiescent-cap-active-snapshot live-coord) epoch-id))
         (bundle     (persist-crystallized-catalog-bundle!
                       (list adpt-sup adpt-gdn adpt-moe)
                       bundle-dir
                       calibration-snapshot: cal-snap))
         (ref-mach   (load-machine-profile
                       plat-spec
                       dynamic-overlay: (.@ bundle dynamic-overlay-json)
                       ai-op-specs:     (.@ bundle promoted-op-specs)))
         ;; Stage 2: Cold-Boot Path (Fresh coordinator booting straight into persisted bundle)
         (cold-mach  (load-persisted-catalog->machine-profile bundle-dir base-platform: plat-spec))
         (cold-coord (quiescent-cap-make-coordinator
                       initial-machine:       cold-mach
                       publish-process-wide?: #f))
         (cold-snap  (quiescent-cap-active-snapshot cold-coord))
         (cold-ok?   (verify-machine-catalog-parity? ref-mach (.@ cold-snap machine-profile)))
         ;; Stage 3: Hot-Recovery Path (Mid-turn active `<think>` deferral + quiescent boundary commit)
         (hot-coord  (quiescent-cap-make-coordinator
                       initial-machine:       base-mach
                       publish-process-wide?: #f))
         (pinned-h   (quiescent-cap-open-turn! hot-coord))
         (_tool-h    (quiescent-cap-stage-tool! hot-coord 1))
         (hot-rcpt   (hot-recover-quiescent-coordinator-from-bundle! hot-coord bundle-dir))
         (staged-ok? (eq? (.@ hot-rcpt outcome) 'staged-for-quiescent-boundary))
         (zero-tear? (eq? (quiescent-cap-active-machine hot-coord) (.@ pinned-h machine-profile)))
         (_cth-h     (quiescent-cap-close-think! hot-coord))
         (hot-snap   (quiescent-cap-close-turn! hot-coord))
         (hot-tel    (quiescent-cap-telemetry hot-coord))
         (hot-ok?    (and (verify-machine-catalog-parity? cold-mach (.@ hot-snap machine-profile))
                          (verify-machine-catalog-parity? ref-mach (.@ hot-snap machine-profile))))
         (cal-ok?    (let ((ca (.@ (.@ cold-mach ops) calibration))
                           (cb (.@ (.@ (.@ hot-snap machine-profile) ops) calibration)))
                       (and (%cal-close? (tile-solver-calibration-coalesced-narrow-factor ca)
                                         (.@ cal-snap coalesced-narrow-factor))
                            (%cal-close? (tile-solver-calibration-zero-shift-factor cb)
                                         (.@ cal-snap zero-shift-factor))
                            (%cal-close? (tile-solver-calibration-fp32-epilogue-factor cb)
                                         (.@ cal-snap fp32-epilogue-factor)))))
         ;; Stage 4: Adversarial Disk-Tamper Probes (Manifest tamper & `.ss` source tamper)
         (t-man-dir  (host-storage-path-expand "tampered-manifest-probe" bundle-dir))
         (_pb1       (persist-crystallized-catalog-bundle!
                       (list adpt-sup) t-man-dir calibration-snapshot: cal-snap))
         (t-man-p    (host-storage-path-expand "catalog-manifest.json" t-man-dir))
         (orig-man   (or (%read-file-all t-man-p) ""))
         (man-ht     (string->json orig-man %bundle-json-opts))
         (_mut-man   (begin
                       (hash-put! man-ht "dynamic_overlay_json" "{\"ops\":{\"zero-shift-factor\":9.9999}}")
                       (%atomic-write-file! t-man-p (json->string man-ht))))
         (t-man-rej? (let-values (((ok? err _b) (try-load-persisted-catalog->machine-profile t-man-dir)))
                       (and (not ok?) (eq? err 'catalog-bundle-digest-mismatch))))
         (t-mod-dir  (host-storage-path-expand "tampered-module-probe" bundle-dir))
         (tb2        (persist-crystallized-catalog-bundle!
                       (list adpt-gdn) t-mod-dir calibration-snapshot: cal-snap))
         (m0-path    (car (.@ tb2 module-paths)))
         (_mut-mod   (%atomic-write-file! m0-path
                       (string-append (or (%read-file-all m0-path) "") "\n;; unauthorized-disk-tamper\n")))
         (t-mod-rej? (let-values (((ok? err _b) (try-load-persisted-catalog->machine-profile t-mod-dir)))
                       (and (not ok?) (eq? err 'crystallized-module-missing-or-corrupted))))
         (all-ok?    (and (fx= live-ep4 4)
                          cold-ok? staged-ok? zero-tear? hot-ok? cal-ok?
                          t-man-rej? t-mod-rej?
                          (fx= (.@ hot-tel weight-reloads) 0)
                          (fx= (.@ hot-tel torn-reads) 0))))
    (.o admitted?:                     all-ok?
        bundle-digest:                 (.@ bundle bundle-digest)
        calibration-digest:            (.@ bundle calibration-digest)
        capture-source:                (.@ cal-snap capture-source)
        persisted-module-count:        (length (.@ bundle module-paths))
        unique-crystallized-ops:       (.@ bundle unique-op-count)
        live-epoch-after-promotions:   live-ep4
        cold-boot-epoch:               (.@ cold-snap epoch-id)
        cold-boot-op-count:            (.@ cold-snap total-op-count)
        cold-boot-parity?:             cold-ok?
        hot-recovery-mid-turn-staged?: staged-ok?
        hot-recovery-zero-tears?:      zero-tear?
        hot-recovery-epoch:            (.@ hot-snap epoch-id)
        hot-recovery-op-count:         (.@ hot-snap total-op-count)
        hot-recovery-parity?:          hot-ok?
        calibration-factor-parity?:    cal-ok?
        tamper-manifest-rejected?:     t-man-rej?
        tamper-module-rejected?:       t-mod-rej?
        weight-reloads:                (.@ hot-tel weight-reloads)
        torn-reads:                    (.@ hot-tel torn-reads))))

;; ---------------------------------------------------------------------------
;; 5. Open JSON Serializers for CLI & HTTP Control Plane
;; ---------------------------------------------------------------------------

(def (persisted-catalog-bundle->hash b)
  (unless (element? PersistedCatalogBundleContract b)
    (error "persisted-catalog-bundle->hash: invalid PersistedCatalogBundleContract"))
  (hash ("schema"                "dsl/crystallized-catalog-bundle")
        ("bundle_dir"            (.@ b bundle-dir))
        ("manifest_path"         (.@ b manifest-path))
        ("calibration_path"      (.@ b calibration-path))
        ("platform_id"           (symbol->string (.@ b platform-id)))
        ("epoch_count"           (.@ b epoch-count))
        ("module_paths"          (.@ b module-paths))
        ("module_digests"        (.@ b module-digests))
        ("promoted_content_keys" (.@ b promoted-content-keys))
        ("unique_op_count"       (.@ b unique-op-count))
        ("calibration_digest"    (.@ b calibration-digest))
        ("bundle_digest"         (.@ b bundle-digest))))

(def (catalog-recovery-drill-receipt->hash r)
  (unless (element? CatalogRecoveryDrillReceiptContract r)
    (error "catalog-recovery-drill-receipt->hash: invalid CatalogRecoveryDrillReceiptContract"))
  (hash ("admitted"                     (.@ r admitted?))
        ("bundle_digest"                (.@ r bundle-digest))
        ("calibration_digest"           (.@ r calibration-digest))
        ("capture_source"               (symbol->string (.@ r capture-source)))
        ("persisted_module_count"       (.@ r persisted-module-count))
        ("unique_crystallized_ops"      (.@ r unique-crystallized-ops))
        ("live_epoch_after_promotions"  (.@ r live-epoch-after-promotions))
        ("cold_boot_epoch"              (.@ r cold-boot-epoch))
        ("cold_boot_op_count"           (.@ r cold-boot-op-count))
        ("cold_boot_parity"             (.@ r cold-boot-parity?))
        ("hot_recovery_mid_turn_staged" (.@ r hot-recovery-mid-turn-staged?))
        ("hot_recovery_zero_tears"      (.@ r hot-recovery-zero-tears?))
        ("hot_recovery_epoch"           (.@ r hot-recovery-epoch))
        ("hot_recovery_op_count"        (.@ r hot-recovery-op-count))
        ("hot_recovery_parity"          (.@ r hot-recovery-parity?))
        ("calibration_factor_parity"    (.@ r calibration-factor-parity?))
        ("tamper_manifest_rejected"     (.@ r tamper-manifest-rejected?))
        ("tamper_module_rejected"       (.@ r tamper-module-rejected?))
        ("weight_reloads"               (.@ r weight-reloads))
        ("torn_reads"                   (.@ r torn-reads))))

(def (catalog-recovery-drill-receipt->json r) => :string
  (:- (json->string (catalog-recovery-drill-receipt->hash r)) :string))

;; Eagerly materialize module-level POO contracts for race-free concurrent reads.
(for-each force-object
          (list PersistedCatalogBundleContract
                CatalogRecoveryDrillReceiptContract))
