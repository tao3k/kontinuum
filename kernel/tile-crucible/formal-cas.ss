;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Asymmetric FunFlow Formal Verification Gate with Dual L1 (`Std.Cache`) &
;;; L2 (Crash-Atomic Disk CAS) Skip Support (`kernel/tile-crucible/formal-cas.ss`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw vendor tokens, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .o .@ .call .cc .ref object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool Or Exactly List element?)
        (only-in :std/encoding/hex hex-encode)
        :std/sync/atomic
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag
                 PureCAS.
                 ParallelFrontierStrategy.
                 funflow-dag-node
                 funflow-dag-build
                 funflow-resume-plan
                 funflow-canonical-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get host-process-resolve-executable host-process-run-capture)
        (only-in :tao3k/kontinuum/std/contracts/types
                 PositiveInt
                 NonNegativeInt
                 DiagnosticEntryType)
        (only-in :tao3k/kontinuum/std/cache/domains
                 define-cache-domain
                 make-cache-telemetry-collector)
        (only-in :tao3k/kontinuum/std/cache/policies
                 LruEvictionPolicy.)
        (only-in :tao3k/kontinuum/std/cache/store
                 bounded-cache-store?
                 cache-store-lookup!
                 cache-store-insert!
                 cache-store-invalidate-epoch!
                 cache-store-reset-stats!
                 cache-store-stats-alist)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-call-with-input-file host-storage-call-with-output-file host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-file-size host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-cache-subpath host-port-read-subu8vector!))

(export
  FormalGatePolicySymbol
  FormalProofFamilySymbol
  FormalProofUnitContract
  FormalGateReceiptContract
  TileFormalL1CacheDomain.
  default-tile-formal-l1-store
  make-tile-formal-l1-telemetry
  invalidate-tile-formal-l1-epoch!
  reset-tile-formal-l1-cache!
  tile-formal-l1-stats
  FormalProofUnitBase.
  TileGeometryFormalUnit.
  FusedBlueprintDpsFormalUnit.
  ZeroShiftNarrowMmaFormalUnit.
  ShannonBoundaryFormalUnit.
  TileCrucibleCasCoherencyQuintUnit.
  ShannonBoundaryOpenTuningQuintUnit.
  STileLangNpuPipeFormalUnit.
  STileLangNpuThreeStageRingFormalUnit.
  STileLangPooAlgebraFormalUnit.
  STileLangParadigmFourFormalUnit.
  STileLangNpuBulkPipeQuintUnit.
  formal-cas-node-path
  formal-cas-disk-hit?
  formal-cas-write-receipt!
  compute-formal-unit-fingerprint
  evaluate-formal-funflow-gate! tile-formal-cas-fault-count reset-tile-formal-cas-fault-count!)

(def *tile-formal-cas-fault-count* (make-atomic-fxbox 0))
(def (tile-formal-cas-fault-count) => :fixnum (atomic-fxbox-ref *tile-formal-cas-fault-count* (memory-order acquire)))
(def (reset-tile-formal-cas-fault-count!) => :void (atomic-fxbox-set! *tile-formal-cas-fault-count* 0 (memory-order release)) (void))
(def (%tile-formal-cas-record-fault! _e) (atomic-fxbox-fetch-add! *tile-formal-cas-fault-count* 1 (memory-order relaxed)) (void))
(def (%tile-formal-cas-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *tile-formal-cas-fault-count* 1 (memory-order relaxed)) #f)

;; ---------------------------------------------------------------------------
;; 1. Canonical Symbolic Types & Composable `Record` Contracts (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type FormalGatePolicySymbol
  (Or (Exactly 'cas-skip-unchanged)
      (Exactly 'receipt-only)
      (Exactly 'force-cold)))

(define-type FormalProofFamilySymbol
  (Or (Exactly 'lean)
      (Exactly 'quint)))

(define-type FormalProofUnitContract
  (.cc (Record unit-id:     [Symbol]
               node-id:     [Symbol]
               family:      [FormalProofFamilySymbol]
               role:        [Symbol]
               proof-files: [(List String)]
               flags:       [(List String)]
               expected-rc: [NonNegativeInt])
       identity: 'kontinuum.kernel.tile-crucible.formal-proof-unit))

(define-type FormalGateReceiptContract
  (.cc (Record admitted?:           [Bool]
               reason:              [Symbol]
               policy:              [FormalGatePolicySymbol]
               dag-digest:          [String]
               total-formal-nodes:  [NonNegativeInt]
               l1-hits:             [NonNegativeInt]
               l2-hits:             [NonNegativeInt]
               skipped-count:       [NonNegativeInt]
               executed-count:      [NonNegativeInt]
               premise-bridge-ok?:  [Bool]
               elapsed-ms:          [NonNegativeInt]
               node-fingerprints:   [(List DiagnosticEntryType)])
       identity: 'kontinuum.kernel.tile-crucible.formal-gate-receipt))

;; ---------------------------------------------------------------------------
;; 2. L1 In-Memory Causal-Epoch Cache Domain (`Std.Cache`)
;; ---------------------------------------------------------------------------

(define-cache-domain TileFormalL1CacheDomain. ()
  (feature: 'tile-crucible-formal-l1-cas)
  (implementation: 'bounded-causal-epoch-formal-receipt-cache)
  (capacity: 256)
  (ttl-ms: 0)
  (policy: LruEvictionPolicy.))

(def +default-formal-l1-store-box+ (make-atomic-box #f))
(def +formal-write-nonce-box+ (make-atomic-fxbox 0))
(def %formal-l1-make-store (.@ TileFormalL1CacheDomain. make-store))

(def (%now-ms) => :integer
  (:- (inexact->exact (round (* (:- (host-clock-now-s) :flonum) 1000.0))) :integer))

(def (%next-nonce!) => :fixnum
  (fx+ 1 (:- (atomic-fxbox-fetch-add! +formal-write-nonce-box+ 1 (memory-order acquire-release))
             :fixnum)))

(def (default-tile-formal-l1-store)
  (let ((cur (atomic-box-ref +default-formal-l1-store-box+ (memory-order acquire))))
    (if (and cur (bounded-cache-store? cur))
      cur
      (let* ((fresh (%formal-l1-make-store 256 name: 'tile-formal-l1-cas))
             (prev  (atomic-box-compare-and-swap!
                      +default-formal-l1-store-box+ #f fresh (memory-order acquire-release))))
        (if (and prev (bounded-cache-store? prev)) prev fresh)))))

(def (make-tile-formal-l1-telemetry (store #f))
  (make-cache-telemetry-collector
    (or store (default-tile-formal-l1-store))
    "tile_formal_l1"))

(def (invalidate-tile-formal-l1-epoch! (min-epoch : :fixnum)) => :fixnum
  (cache-store-invalidate-epoch! (default-tile-formal-l1-store) min-epoch))

(def (reset-tile-formal-l1-cache! (store #f)) => :void
  (let ((s (or store (default-tile-formal-l1-store))))
    (cache-store-invalidate-epoch!
      s (fx+ 1 (cdr (assq 'current-epoch (cache-store-stats-alist s)))))
    (cache-store-reset-stats! s)))

(def (tile-formal-l1-stats (store #f)) => :list
  (cache-store-stats-alist (or store (default-tile-formal-l1-store))))

;; ---------------------------------------------------------------------------
;; 3. Declarative POO Formal Proof Unit Prototypes
;; ---------------------------------------------------------------------------

(.def (FormalProofUnitBase. self [])
  unit-id:      'unspecified-formal-unit
  node-id:      'lean/Unspecified
  family:       'lean
  role:         'suite
  proof-files:  '()
  flags:        '("-DwarningAsError=true")
  invariant:    "invAll"
  expected-rc:  0
  tool-exe-ovr: #f
  tool-ver-ovr: #f
  runner-fn:    #f)

(.def (TileGeometryFormalUnit. self [FormalProofUnitBase.])
  unit-id:     'tile-geometry-algebra-safety
  node-id:     'lean/TileGeometryAlgebraSafety
  family:      'lean
  role:        'suite
  proof-files: '("dev/proofs/lean/TileGeometryAlgebraSafety.lean"))

(.def (FusedBlueprintDpsFormalUnit. self [FormalProofUnitBase.])
  unit-id:     'fused-tile-op-blueprint-linear-dps-safety
  node-id:     'lean/FusedTileOpBlueprintAndLinearDpsSafety
  family:      'lean
  role:        'suite
  proof-files: '("dev/proofs/lean/FusedTileOpBlueprintAndLinearDpsSafety.lean"))

(.def (ZeroShiftNarrowMmaFormalUnit. self [FormalProofUnitBase.])
  unit-id:     'zero-shift-hoisted-coalesced-narrow-mma-safety
  node-id:     'lean/ZeroShiftHoistedAndCoalescedNarrowMmaSafety
  family:      'lean
  role:        'suite
  proof-files: '("dev/proofs/lean/ZeroShiftHoistedAndCoalescedNarrowMmaSafety.lean"))

(.def (ShannonBoundaryFormalUnit. self [FormalProofUnitBase.])
  unit-id:     'shannon-boundary-capacity-safety
  node-id:     'lean/ShannonBoundaryCapacityAndAntiHackingSafety
  family:      'lean
  role:        'suite
  proof-files: '("dev/proofs/lean/ShannonBoundaryCapacityAndAntiHackingSafety.lean"))

(.def (TileCrucibleCasCoherencyQuintUnit. self [FormalProofUnitBase.])
  unit-id:     'tile-crucible-cas-coherency
  node-id:     'quint/sim/tile-crucible-cas-coherency
  family:      'quint
  role:        'sim
  flags:       '("--max-steps=25" "--max-samples=2000")
  invariant:   "invAll"
  proof-files: '("dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency.qnt"
                 "dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency_adversarial.qnt"))

(.def (ShannonBoundaryOpenTuningQuintUnit. self [FormalProofUnitBase.])
  unit-id:     'shannon-boundary-open-tuning
  node-id:     'quint/sim/shannon-boundary-open-tuning
  family:      'quint
  role:        'sim
  flags:       '("--max-steps=25" "--max-samples=2000")
  invariant:   "invAll"
  proof-files: '("dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning.qnt"
                 "dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning_adversarial.qnt"))

(.def (STileLangNpuPipeFormalUnit. self [FormalProofUnitBase.])
  unit-id:     's-tile-lang-npu-pipe-safety
  node-id:     'lean/STileLangNpuPipeSafety
  family:      'lean
  role:        'suite
  proof-files: '("dev/proofs/lean/STileLangNpuPipeSafety.lean"))

(.def (STileLangNpuThreeStageRingFormalUnit. self [FormalProofUnitBase.])
  unit-id:     's-tile-lang-npu-three-stage-ring-law
  node-id:     'lean/STileLangNpuThreeStageRingLaw
  family:      'lean
  role:        'suite
  proof-files: '("dev/proofs/lean/STileLangNpuThreeStageRingLaw.lean"))

(.def (STileLangPooAlgebraFormalUnit. self [FormalProofUnitBase.])
  unit-id:     's-tile-lang-poo-algebra-law
  node-id:     'lean/STileLangPooAlgebraLaw
  family:      'lean
  role:        'suite
  proof-files: '("dev/proofs/lean/STileLangPooAlgebraLaw.lean"))

(.def (STileLangParadigmFourFormalUnit. self [FormalProofUnitBase.])
  unit-id:     's-tile-lang-paradigm-four-laws
  node-id:     'lean/STileLangParadigmFourLaws
  family:      'lean
  role:        'suite
  proof-files: '("dev/proofs/lean/STileLangParadigmFourLaws.lean"))

(.def (STileLangNpuBulkPipeQuintUnit. self [FormalProofUnitBase.])
  unit-id:     's-tile-lang-npu-bulk-pipe-safety
  node-id:     'quint/sim/s-tile-lang-npu-bulk-pipe-safety
  family:      'quint
  role:        'sim
  flags:       '("--max-steps=25" "--max-samples=2000")
  invariant:   "invAll"
  proof-files: '("dev/proofs/quint/s_tile_lang_npu_bulk_pipe_safety_spec.qnt"))

;; ---------------------------------------------------------------------------
;; 4. L2 Crash-Atomic Disk CAS Helpers (Byte-Compatible with `verify-formal-funflow.ss`)
;; ---------------------------------------------------------------------------

(def (%safe-fp-hex-char? (c : :char)) => :boolean
  (or (and (char>=? c #\0) (char<=? c #\9))
      (and (char>=? c #\a) (char<=? c #\z))
      (and (char>=? c #\A) (char<=? c #\Z))
      (char=? c #\-)
      (char=? c #\_)))

(def (%valid-cas-fp-hex? (hex : :string)) => :boolean
  (let ((n (string-length hex)))
    (if (and (fx> n 0)
             (fx<= n 128)
             (let lp ((i 0))
               (cond
                 ((fx= i n) #t)
                 ((%safe-fp-hex-char? (string-ref hex i)) (lp (fx+ i 1)))
                 (else #f))))
      #t
      #f)))

(def (%alist-pairs? xs) => :boolean
  (if (and (list? xs)
           (let lp ((rem xs))
             (cond
               ((null? rem) #t)
               ((pair? (car rem)) (lp (cdr rem)))
               (else #f))))
    #t
    #f))

(def (%fp->hex (fp : :string)) => :string
  (if (and (>= (string-length fp) 7)
           (string=? (substring fp 0 7) "sha256:"))
    (substring fp 7 (string-length fp))
    fp))

(def (formal-cas-node-path (cas-dir : :string) (fp : :string)) => :string
  (let ((hex (%fp->hex fp)))
    (when (or (fx= (string-length cas-dir) 0)
              (not (%valid-cas-fp-hex? hex)))
      (error "formal-cas-node-path: invalid cas-dir or unsafe fingerprint" cas-dir fp))
    (string-append cas-dir "/nodes/" hex ".ss")))

(def (%ensure-cas-nodes-dir! (cas-dir : :string)) => :void
  (let ((ndir (string-append cas-dir "/nodes")))
    (unless (host-storage-file-exists? ndir)
      (host-storage-create-directory* ndir)))
  (void))

(def (formal-cas-disk-hit? (cas-dir : :string) (id : :symbol) (fp : :string)) => :boolean
  (let ((hex (%fp->hex fp)))
    (if (or (fx= (string-length cas-dir) 0)
            (not (%valid-cas-fp-hex? hex)))
      #f
      (let ((p (string-append cas-dir "/nodes/" hex ".ss")))
        (and (host-storage-file-exists? p)
             (with-catch
               %tile-formal-cas-record-fault-false!
               (lambda ()
                 (let ((rec (host-storage-call-with-input-file p read)))
                   (and (%alist-pairs? rec)
                        (equal? (assq 'id rec) (cons 'id id))
                        (equal? (assq 'fingerprint rec) (cons 'fingerprint fp))
                        (equal? (assq 'status rec) '(status . ok)))))))))))

(def (formal-cas-write-receipt! (cas-dir : :string) (fp : :string) rec) => :string
  (%ensure-cas-nodes-dir! cas-dir)
  (let* ((dst (formal-cas-node-path cas-dir fp))
         (tmp (string-append dst ".tmp." (number->string (%next-nonce!)))))
    (with-catch
      (lambda (exn)
        (when (host-storage-file-exists? tmp)
          (with-catch %tile-formal-cas-record-fault! (lambda () (host-storage-delete-file tmp))))
        (raise exn))
      (lambda ()
        (host-storage-call-with-output-file tmp
          (lambda (port)
            (write rec port)
            (newline port)
            (force-output port)))
        (host-storage-rename-file tmp dst)
        dst))))

;; ---------------------------------------------------------------------------
;; 5. Self-Contained String / Sorting Helpers & Deterministic SHA-256 Hashing
;; ---------------------------------------------------------------------------

(def (%str-split-char (s : :string) (ch : :char)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
        ((fx= i n) (reverse (cons (substring s start n) acc)))
        ((char=? (string-ref s i) ch)
         (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
        (else (lp (fx+ i 1) start acc))))))

(def (%insert-sorted-str (x : :string) (xs : :list)) => :list
  (cond
    ((null? xs) (list x))
    ((string<? x (car xs)) (cons x xs))
    (else (cons (car xs) (%insert-sorted-str x (cdr xs))))))

(def (%sort-strings (xs : :list)) => :list
  (let lp ((rem xs) (acc '()))
    (if (null? rem) acc (lp (cdr rem) (%insert-sorted-str (car rem) acc)))))

(def (%filter-list pred (xs : :list)) => :list
  (let lp ((rem xs) (acc '()))
    (cond
      ((null? rem) (reverse acc))
      ((pred (car rem)) (lp (cdr rem) (cons (car rem) acc)))
      (else (lp (cdr rem) acc)))))

(def (%file-sha256 (path : :string)) => :string
  (if (not (host-storage-file-exists? path))
    (string-append "missing:" path)
    (let* ((sz  (host-storage-file-size path))
           (buf (make-u8vector sz)))
      (host-storage-call-with-input-file (list path: path)
        (lambda (in)
          (when (> sz 0)
            (host-port-read-subu8vector! buf 0 sz in))))
      (string-append "sha256:" (hex-encode (host-crypto-sha256 buf))))))

(def (%find-exe (name : :string))
  (host-process-resolve-executable name))

(def (%probe-tool-version exe) => :string
  (if (not exe)
    "unprobed"
    (:- (with-catch
          (lambda (_) (%tile-formal-cas-record-fault! #f) "unknown")
          (lambda ()
            (let-values (((_rc out _to?)
                          (host-process-run-capture exe '("--version") stderr-to-stdout?: #t)))
              (if (and (string? out) (fx> (string-length out) 0))
                (let ((nl (string-index out #\newline)))
                  (if nl (substring out 0 nl) out))
                "unknown"))))
        :string)))

(def (%unit-command-descriptor unit)
  (let* ((fam   (.@ unit family))
         (files (.@ unit proof-files))
         (f0    (if (pair? files) (car files) ""))
         (flags (.@ unit flags))
         (exe   (or (.@ unit tool-exe-ovr)
                    (%find-exe (if (eq? fam 'lean) "lean" "quint"))
                    (symbol->string fam))))
    (if (eq? fam 'lean)
      (list (list exe (append flags (list f0)) (.@ unit expected-rc)))
      (list (list exe (list "typecheck" f0) 0)
            (list exe (append (list "run" (string-append "--invariant=" (.@ unit invariant)))
                              flags
                              (list f0))
                  (.@ unit expected-rc))))))

(def (%quint-flag->env-val (fl : :string)) => :string
  (cond
    ((and (>= (string-length fl) 12) (string=? (substring fl 0 12) "--max-steps="))
     (substring fl 12 (string-length fl)))
    ((and (>= (string-length fl) 14) (string=? (substring fl 0 14) "--max-samples="))
     (substring fl 14 (string-length fl)))
    (else fl)))

(def (%build-formal-funflow-node unit)
  (let* ((id     (.@ unit node-id))
         (fam    (.@ unit family))
         (role   (.@ unit role))
         (files  (%sort-strings (.@ unit proof-files)))
         (cmds   (%unit-command-descriptor unit))
         (exp-rc (.@ unit expected-rc))
         (exe    (caar cmds))
         (tver   (or (.@ unit tool-ver-ovr)
                     (if (procedure? (.@ unit runner-fn)) "custom-runner-v1" (%probe-tool-version exe))))
         (env-d  (if (eq? fam 'lean)
                   (funflow-canonical-sha256 (list 'lean tver "-DwarningAsError=true"))
                   (funflow-canonical-sha256
                     (cons 'quint (cons tver (map %quint-flag->env-val (.@ unit flags)))))))
         (in-d   (funflow-canonical-sha256
                   (map (lambda (f) (cons f (%file-sha256 f))) files)))
         (code-d (funflow-canonical-sha256 (list id fam role cmds exp-rc))))
    (values (funflow-dag-node id
                              needs: '()
                              source-cut: "kontinuum-formal.v1"
                              step-code-digest: code-d
                              env-digest: env-d
                              input-digest: in-d
                              effect-class: PureCAS.)
            cmds)))

(def (compute-formal-unit-fingerprint unit) => :string
  (let-values (((nd _cmds) (%build-formal-funflow-node unit)))
    (let* ((strat (.o (:: @ ParallelFrontierStrategy.)
                      name: 'tile-crucible-fp-probe
                      max-concurrency: 1))
           (dag   (funflow-dag-build (list nd) strategy: strat)))
      (:- (hash-ref (.ref dag 'fingerprint-table) (.@ unit node-id)) :string))))

(def (%run-unit-verification! unit cmds)
  (let ((rfn (.@ unit runner-fn))
        (t0  (%now-ms)))
    (cond
      ((procedure? rfn)
       (let ((ok? (with-catch
                    (lambda (e)
                      (%tile-formal-cas-record-fault! e)
                      (display "[formal-cas] verification runner failed: " (host-console-error-port))
                      (display-exception e (host-console-error-port))
                      #f)
                    (lambda () (and (rfn unit) #t)))))
         (values (if ok? 'ok 'failed)
                 (if ok? (.@ unit expected-rc) 1)
                 (max 0 (- (%now-ms) t0)))))
      (else
       (let lp ((rest cmds))
         (if (null? rest)
           (values 'ok (.@ unit expected-rc) (max 0 (- (%now-ms) t0)))
           (let* ((c      (car rest))
                  (exe    (car c))
                  (args   (cadr c))
                  (exp-rc (caddr c)))
             (if (not (and (string? exe) (host-storage-file-exists? exe)))
               (values 'prover-binary-missing -1 (max 0 (- (%now-ms) t0)))
               (let-values (((rc _out to?)
                             (host-process-run-capture exe args stderr-to-stdout?: #t)))
                 (cond
                   (to? (values 'prover-timed-out rc (max 0 (- (%now-ms) t0))))
                   ((= rc exp-rc) (lp (cdr rest)))
                   (else (values 'failed rc (max 0 (- (%now-ms) t0))))))))))))))

(def (%run-premise-bridge premise-fn) => :boolean
  (if (procedure? premise-fn)
    (if (with-catch
          (lambda (e)
            (%tile-formal-cas-record-fault! e)
            (display "[formal-cas] premise bridge failed: " (host-console-error-port))
            (display-exception e (host-console-error-port))
            #f)
          (lambda () (and (premise-fn) #t)))
      #t
      #f)
    #t))

(def (%units-have-duplicate-node-id? (units : :list)) => :boolean
  (let ((seen (make-hash-table-eq)))
    (if (let lp ((rem units))
          (cond
            ((null? rem) #f)
            ((hash-key? seen (.@ (car rem) node-id)) #t)
            (else
             (hash-put! seen (.@ (car rem) node-id) #t)
             (lp (cdr rem)))))
      #t
      #f)))

(def (%units-have-empty-proof-files? (units : :list)) => :boolean
  (if (let lp ((rem units))
        (cond
          ((null? rem) #f)
          ((null? (.@ (car rem) proof-files)) #t)
          (else (lp (cdr rem)))))
    #t
    #f))

;; ---------------------------------------------------------------------------
;; 6. Asymmetric FunFlow DAG Gate (Stage-A Formal CAS + Stage-B Premise Bridge)
;; ---------------------------------------------------------------------------

(.def (FormalGateReceiptBase. self [])
  admitted?:          #f
  reason:             'uninitialized
  policy:             'cas-skip-unchanged
  dag-digest:         ""
  total-formal-nodes: 0
  l1-hits:            0
  l2-hits:            0
  skipped-count:      0
  executed-count:     0
  premise-bridge-ok?: #f
  elapsed-ms:         0
  node-fingerprints:  '()
  node-receipts:      '())

(def (evaluate-formal-funflow-gate!
       units
       policy:         (gate-policy 'cas-skip-unchanged)
       l1-store:       (l1-opt #f)
       cas-dir:        (cas-dir-opt #f)
       premise-bridge: (premise-fn #f))
  (let* ((t0      (%now-ms))
         (l1      (or l1-opt (default-tile-formal-l1-store)))
         (cas-dir (or cas-dir-opt (host-env-get "KONTINUUM_FORMAL_CAS_DIR" (host-cache-subpath "formal-cas")))))
    (cond
      ((not (element? FormalGatePolicySymbol gate-policy))
       (.cc FormalGateReceiptBase.
         admitted?: #f reason: 'invalid-formal-policy elapsed-ms: 0))
      ((not (and (list? units)
                 (andmap (lambda (u) (element? FormalProofUnitContract u)) units)))
       (.cc FormalGateReceiptBase.
         admitted?: #f reason: 'invalid-formal-proof-unit policy: gate-policy elapsed-ms: 0))
      ((null? units)
       (let ((b-ok? (%run-premise-bridge premise-fn)))
         (.cc FormalGateReceiptBase.
           admitted?:          b-ok?
           reason:             (if b-ok? 'admitted-empty-formal-gate 'premise-bridge-violated)
           policy:             gate-policy
           dag-digest:         "sha256:empty"
           premise-bridge-ok?: b-ok?
           elapsed-ms:         (max 0 (- (%now-ms) t0)))))
      ((%units-have-duplicate-node-id? units)
       (.cc FormalGateReceiptBase.
         admitted?: #f
         reason: 'duplicate-formal-node-id
         policy: gate-policy
         elapsed-ms: (max 0 (- (%now-ms) t0))))
      ((%units-have-empty-proof-files? units)
       (.cc FormalGateReceiptBase.
         admitted?: #f
         reason: 'empty-formal-proof-files
         policy: gate-policy
         elapsed-ms: (max 0 (- (%now-ms) t0))))
      (else
       (let ((missing-file?
               (let lp-u ((us units))
                 (if (null? us)
                   #f
                   (let lp-f ((fs (.@ (car us) proof-files)))
                     (cond
                       ((null? fs) (lp-u (cdr us)))
                       ((not (host-storage-file-exists? (car fs))) (car fs))
                       (else (lp-f (cdr fs)))))))))
         (if missing-file?
           (.cc FormalGateReceiptBase.
             admitted?: #f
             reason: 'missing-formal-proof-file
             policy: gate-policy
             elapsed-ms: (max 0 (- (%now-ms) t0)))
           (let* ((unit-map   (make-hash-table-eq))
                  (cmd-map    (make-hash-table-eq))
                  (f-nodes    (map (lambda (u)
                                     (let-values (((nd cmds) (%build-formal-funflow-node u)))
                                       (hash-put! unit-map (.@ u node-id) u)
                                       (hash-put! cmd-map  (.@ u node-id) cmds)
                                       nd))
                                   units))
                  (f-ids      (map (lambda (u) (.@ u node-id)) units))
                  (bridge-nd  (funflow-dag-node
                                'bridge/tile-algebraic-premises
                                needs: f-ids
                                source-cut: "kontinuum-formal.v1"
                                step-code-digest: (funflow-canonical-sha256 '(tile-premise-bridge-v1))
                                env-digest: "pure-scheme-v1"
                                input-digest: (funflow-canonical-sha256 f-ids)
                                effect-class: PureCAS.))
                  (strat      (.o (:: @ ParallelFrontierStrategy.)
                                  name: 'tile-crucible-formal-gate
                                  max-concurrency: (max 1 (length f-nodes))))
                  (dag        (funflow-dag-build (append f-nodes (list bridge-nd)) strategy: strat)))
             (if (not (.ref dag 'valid?))
               (.cc FormalGateReceiptBase.
                 admitted?: #f reason: 'invalid-funflow-dag policy: gate-policy)
               (let* ((fp-tbl        (.ref dag 'fingerprint-table))
                      (completed-cas (make-hash-table-eq))
                      (l1-cnt        0)
                      (l2-cnt        0)
                      (now           (%now-ms)))
                 (unless (eq? gate-policy 'force-cold)
                   (for-each
                     (lambda (nid)
                       (let* ((fp     (hash-ref fp-tbl nid))
                              (l1-hit (and l1 (cache-store-lookup! l1 fp now))))
                         (cond
                           (l1-hit
                            (set! l1-cnt (fx+ l1-cnt 1))
                            (hash-put! completed-cas nid fp))
                           ((and cas-dir (formal-cas-disk-hit? cas-dir nid fp))
                            (set! l2-cnt (fx+ l2-cnt 1))
                            (when l1
                              (cache-store-insert! l1 fp "formal-cas"
                                                   `((id . ,nid) (fingerprint . ,fp) (status . ok))
                                                   now))
                            (hash-put! completed-cas nid fp)))))
                     f-ids))
                 (let* ((resume      (funflow-resume-plan dag
                                       completed-cas-table: completed-cas
                                       strategy: strat))
                        (skipped-raw (.ref resume 'skipped-nodes))
                        (skipped-f   (%filter-list (lambda (id) (hash-key? unit-map id)) skipped-raw))
                        (dirty-f     (%filter-list (lambda (id) (not (memq id skipped-f))) f-ids))
                        (fp-pairs    (map (lambda (id) (cons id (hash-ref fp-tbl id))) f-ids)))
                   (cond
                     ((and (eq? gate-policy 'receipt-only) (pair? dirty-f))
                      (.cc FormalGateReceiptBase.
                        admitted?:          #f
                        reason:             'missing-formal-cas-receipt
                        policy:             gate-policy
                        dag-digest:         (.ref dag 'dag-digest)
                        total-formal-nodes: (length f-ids)
                        l1-hits:            l1-cnt
                        l2-hits:            l2-cnt
                        skipped-count:      (length skipped-f)
                        executed-count:     0
                        premise-bridge-ok?: #f
                        elapsed-ms:         (max 0 (- (%now-ms) t0))
                        node-fingerprints:  fp-pairs))
                     (else
                      (let lp-run ((todo dirty-f) (exec-cnt 0) (recs '()) (fail-reason #f))
                        (cond
                          (fail-reason
                           (.cc FormalGateReceiptBase.
                             admitted?:          #f
                             reason:             fail-reason
                             policy:             gate-policy
                             dag-digest:         (.ref dag 'dag-digest)
                             total-formal-nodes: (length f-ids)
                             l1-hits:            l1-cnt
                             l2-hits:            l2-cnt
                             skipped-count:      (length skipped-f)
                             executed-count:     exec-cnt
                             premise-bridge-ok?: #f
                             elapsed-ms:         (max 0 (- (%now-ms) t0))
                             node-fingerprints:  fp-pairs
                             node-receipts:      (reverse recs)))
                          ((pair? todo)
                           (let* ((nid  (car todo))
                                  (u    (hash-ref unit-map nid))
                                  (cmds (hash-ref cmd-map nid))
                                  (fp   (hash-ref fp-tbl nid)))
                             (let-values (((st rc ms) (%run-unit-verification! u cmds)))
                               (let ((rec `((id . ,nid)
                                            (family . ,(.@ u family))
                                            (role . ,(.@ u role))
                                            (status . ,st)
                                            (cas-hit . #f)
                                            (rc . ,rc)
                                            (expected-rc . ,(.@ u expected-rc))
                                            (elapsed-ms . ,ms)
                                            (fingerprint . ,fp))))
                                 (if (eq? st 'ok)
                                   (begin
                                     (when cas-dir
                                       (formal-cas-write-receipt! cas-dir fp rec))
                                     (when l1
                                       (cache-store-insert! l1 fp "formal-cas" rec (%now-ms)))
                                     (lp-run (cdr todo) (fx+ exec-cnt 1) (cons rec recs) #f))
                                   (lp-run '() (fx+ exec-cnt 1) (cons rec recs)
                                           (cond
                                             ((eq? st 'prover-binary-missing) 'prover-binary-missing)
                                             ((eq? st 'prover-timed-out) 'prover-timed-out)
                                             (else 'formal-proof-failed))))))))
                          (else
                           (let ((b-ok? (%run-premise-bridge premise-fn)))
                             (.cc FormalGateReceiptBase.
                               admitted?:          b-ok?
                               reason:             (if b-ok? 'admitted 'premise-bridge-violated)
                               policy:             gate-policy
                               dag-digest:         (.ref dag 'dag-digest)
                               total-formal-nodes: (length f-ids)
                               l1-hits:            l1-cnt
                               l2-hits:            l2-cnt
                               skipped-count:      (length skipped-f)
                               executed-count:     exec-cnt
                               premise-bridge-ok?: b-ok?
                               elapsed-ms:         (max 0 (- (%now-ms) t0))
                               node-fingerprints:  fp-pairs
                               node-receipts:      (reverse recs))))))))))))))))))

(for-each force-object
  (list TileFormalL1CacheDomain.
        FormalProofUnitBase.
        TileGeometryFormalUnit.
        FusedBlueprintDpsFormalUnit.
        ZeroShiftNarrowMmaFormalUnit.
        ShannonBoundaryFormalUnit.
        TileCrucibleCasCoherencyQuintUnit.
        ShannonBoundaryOpenTuningQuintUnit.
        FormalGateReceiptBase.))
