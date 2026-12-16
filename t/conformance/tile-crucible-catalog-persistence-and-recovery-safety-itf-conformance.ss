;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/catalog-persistence.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .o .mix force-object)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        :tao3k/kontinuum/std/contracts/quiescent-catalog-capability
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/crystallize
        :tao3k/kontinuum/kernel/tile-crucible/llm-feedback
        :tao3k/kontinuum/kernel/tile-crucible/hardware-calibration
        :tao3k/kontinuum/kernel/tile-crucible/platform-bridge
        :tao3k/kontinuum/kernel/tile-crucible/catalog-persistence)

(include "conformance-funflow-runner.ss")

(def *cat-persist-seq* 0)

(def (%mk-temp-bundle-dir tag)
  (set! *cat-persist-seq* (fx+ *cat-persist-seq* 1))
  (let ((d (string-append "/tmp/kont-cat-persist-"
                          tag "-"
                          (number->string (##os-getpid)) "-"
                          (number->string *cat-persist-seq*))))
    (create-directory* d)
    d))

(def (%rm-tree-best-effort! dir)
  (with-catch
    (lambda (_e) (void))
    (lambda ()
      (when (file-exists? dir)
        (for-each
          (lambda (name)
            (let ((p (path-expand name dir)))
              (if (eq? (file-type p) 'directory)
                (%rm-tree-best-effort! p)
                (delete-file p))))
          (directory-files dir))
        (delete-directory dir)))))

(def (%read-all-str p)
  (call-with-input-file p (lambda (port) (read-line port #f))))

(def (%write-all-str! p s)
  (call-with-output-file p (lambda (port) (display s port))))

(def (%fnv64-hex-local (s : :string)) => :string
  (let* ((h   (fnv64-u8vector (string->bytes s)))
         (hex (number->string h 16))
         (pad (fxmax 0 (fx- 16 (string-length hex)))))
    (string-append "fnv64:" (make-string pad #\0) hex)))

(def (%mk-lightweight-cal-snap)
  (let* ((plat-id 'macos-apple-pro)
         (src-sym 'deterministic-blind-tape-reference)
         (cn-fac 1.0) (zs-fac 1.0) (fp-fac 1.0)
         (uma-spd 2.0) (bit-spd 3.0) (pck-spd 2.5)
         (saved-b 65536) (wave-lats '(12.5 14.0))
         (seal (%fnv64-hex-local
                 (call-with-output-string
                   (lambda (p)
                     (display (symbol->string plat-id) p) (display "|" p)
                     (display (symbol->string src-sym) p) (display "|" p)
                     (write cn-fac p) (display "|" p)
                     (write zs-fac p) (display "|" p)
                     (write fp-fac p) (display "|" p)
                     (write uma-spd p) (display "|" p)
                     (write bit-spd p) (display "|" p)
                     (write pck-spd p) (display "|" p)
                     (display (number->string saved-b) p) (display "|" p)
                     (for-each (lambda (x) (write x p) (display "," p)) wave-lats)))))
         (ov-json "{\"ops\":{\"coalesced-narrow-factor\":1.0,\"zero-shift-factor\":1.0,\"fp32-epilogue-factor\":1.0}}"))
    (.o platform-id: plat-id capture-source: src-sym actuator-id: 'deterministic-mock-tape
        hardware-healthy?: #f
        coalesced-narrow-factor: cn-fac zero-shift-factor: zs-fac fp32-epilogue-factor: fp-fac
        uma-zero-copy-speedup: uma-spd bitplane-stream-speedup: bit-spd packstore-pagein-speedup: pck-spd
        wave-presets-captured: 2 tier-transitions-captured: 3
        total-staging-bytes-saved: saved-b total-saved-migration-us: 25.0
        total-uploaded-bytes: 4096 total-nan-inf-words: 0
        all-cow-parents-intact?: #t all-tier-digests-match?: #t
        dynamic-overlay-json: ov-json wave-lamport-latencies-us: wave-lats
        calibration-digest: seal)))

(def (%mk-lightweight-adpt base cal)
  (let* ((op   (.mix Fp16HighThroughput. IdentityPrologue. QuantQ4_0.
                     NarrowVerify8Pad4Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.))
         (w    (.o batch-m: 4 dim-n: 128 dim-k: 128
                   winner-pso: (.@ op pso-name)
                   winner-content-key: (.@ op content-key)
                   measured-us: 12.0 dram-roof-pct: 80.0
                   dominant-bottleneck: 'memory-transfer-bound))
         (rep  (.o crucible-id: 'cat-persist-crucible
                   admitted?: #t reason: 'ok
                   formal-gate: (.o admitted?: #t reason: 'ok policy: 'cas-skip-unchanged
                                    dag-digest: "deadbeef01234567"
                                    total-formal-nodes: 1 l1-hits: 1 l2-hits: 0
                                    skipped-count: 0 executed-count: 0
                                    premise-bridge-ok?: #t elapsed-ms: 1 node-fingerprints: '())
                   candidate-count: 1 invariant-l1-hits: 1 trials-executed: 1
                   all-invariants-ok?: #t trial-receipts: '() pareto-winners: (list w)))
         (spec (.o crucible-id: 'cat-persist-crucible
                   .candidates: (lambda () (list op))))
         (art  (crystallize-crucible-pareto-module spec rep
                 module-id: 'cat-persist-epoch-one
                 base-calibration: +default-tile-solver-calibration+))
         (fb   (build-crucible-llm-feedback rep))
         (ts   (.o actuator-id: 'deterministic-mock-tape hardware-healthy?: #f
                   compiled-psos: 1 allocated-buffers: 2 uploaded-bytes: 1024
                   verified-readbacks: 1 hardware-dispatches: 0 fallback-dispatches: 1
                   last-msl-bytes: 256 last-rotation-slots: 1))
         (specs (map (lambda (e) (.@ e dsl-spec-json)) (.@ art entries)))
         (ov    (.@ cal dynamic-overlay-json))
         (mach  (load-machine-profile 'macos-apple-pro dynamic-overlay: ov ai-op-specs: specs)))
    (.o admitted?: #t reason: 'ok platform-id: 'macos-apple-pro
        adaptation-tier: 'dynamic-ai-adapted
        crucible-report: rep llm-feedback: fb crystallized-module: art
        timer-stats: ts adapted-machine: mach
        dynamic-overlay-json: ov promoted-op-specs: specs)))

(def %cached-cal-snap #f)
(def %cached-adpt #f)

(def (%get-shared-fixture!)
  (unless %cached-cal-snap
    (let* ((base (load-machine-profile 'macos-apple-pro))
           (cal  (%mk-lightweight-cal-snap))
           (ad1  (%mk-lightweight-adpt base cal)))
      (force-object cal)
      (force-object ad1)
      (set! %cached-cal-snap cal)
      (set! %cached-adpt ad1)))
  (values %cached-cal-snap %cached-adpt))

(.def (TileCrucibleCatalogPersistenceSpec. @ ConformanceFunflowSpec.)
  target-name:          "tile-crucible-catalog-persistence-and-recovery-safety"
  source-path:          "kernel/tile-crucible/catalog-persistence.ss"
  boundary-probe-id:    "tile-crucible-catalog-persistence-and-recovery-safety:seal-path-traversal-parity-and-recovery-bounds"
  concurrency-probe-id: "tile-crucible-catalog-persistence-and-recovery-safety:concurrent-8thread-tamper-verify-and-parity-storm"
  attack-probe-id:      "tile-crucible-catalog-persistence-and-recovery-safety:attack:manifest-path-traversal-epoch-spoof-or-module-tamper-bypass"
  worker-threads:       8
  worker-iters:         4

  replay-state!:
  (lambda (st)
    (let* ((ep    (cf-jint (cf-jref st "epochCount")))
           (uops  (cf-jint (cf-jref st "uniqueOps")))
           (seal? (cf-jbool (cf-jref st "bundleSealed")))
           (safe? (cf-jbool (cf-jref st "pathSafe")))
           (torn  (cf-jint (cf-jref st "tornReads"))))
      (cf-assert-true! "trace-epochs-pos" (fx> ep 0))
      (cf-assert-true! "trace-ops-pos" (fx> uops 0))
      (cf-assert-true! "trace-sealed-safe" (and seal? safe? (fx= torn 0)))))

  boundary-check!:
  (lambda ()
    (let-values (((cal ad1) (%get-shared-fixture!)))
      (let ((bdir (%mk-temp-bundle-dir "bound")))
        (unwind-protect
        (begin
          (reset-tile-catalog-persistence-fault-count!)
          ;; 1. Input validation on persist-crystallized-catalog-bundle!
          (cf-assert-true! "reject-empty-adaptations"
            (cf-rejects-error? (lambda () (persist-crystallized-catalog-bundle! '() bdir))))
          (cf-assert-true! "reject-empty-bundle-dir"
            (cf-rejects-error? (lambda () (persist-crystallized-catalog-bundle! (list ad1) ""))))
          (cf-assert-true! "reject-bad-cal-snap"
            (cf-rejects-error? (lambda () (persist-crystallized-catalog-bundle! (list ad1) bdir calibration-snapshot: 42))))
          ;; 2. Persist real bundle and verify contract, JSON hash, cold-boot load, and parity
          (let* ((bundle   (persist-crystallized-catalog-bundle! (list ad1) bdir calibration-snapshot: cal))
                 (bhash    (persisted-catalog-bundle->hash bundle))
                 (loaded-m (load-persisted-catalog->machine-profile bdir base-platform: 'macos-apple-pro)))
            (cf-assert-true! "bundle-contract-ok" (element? PersistedCatalogBundleContract bundle))
            (cf-assert-eq! "bundle-schema" (hash-get bhash "schema") "dsl/crystallized-catalog-bundle")
            (cf-assert-eq! "bundle-epochs" (.@ bundle epoch-count) 1)
            (cf-assert-true! "bundle-ops-pos" (fx> (.@ bundle unique-op-count) 0))
            (cf-assert-true! "machine-parity-self" (verify-machine-catalog-parity? loaded-m loaded-m))
            (cf-assert-false! "machine-parity-non-obj" (verify-machine-catalog-parity? loaded-m 42))
            ;; Invalid hash/serializer inputs rejected
            (cf-assert-true! "reject-bad-bundle-hash"
              (cf-rejects-error? (lambda () (persisted-catalog-bundle->hash 99))))
            (cf-assert-true! "reject-bad-receipt-hash"
              (cf-rejects-error? (lambda () (catalog-recovery-drill-receipt->hash 99))))
            ;; Missing manifest fails closed
            (let-values (((ok? err _b) (try-load-persisted-catalog->machine-profile (path-expand "missing-sub" bdir))))
              (cf-assert-false! "missing-manifest-rej" ok?)
              (cf-assert-eq! "missing-manifest-err" err 'catalog-manifest-missing))
            ;; Malformed JSON manifest fails closed and records fault
            (let ((bad-dir (path-expand "bad-json" bdir)))
              (create-directory* bad-dir)
              (%write-all-str! (path-expand "catalog-manifest.json" bad-dir) "{not-json")
              (let-values (((ok? err _b) (try-load-persisted-catalog->machine-profile bad-dir)))
                (cf-assert-false! "bad-json-rej" ok?)
                (cf-assert-eq! "bad-json-err" err 'invalid-catalog-manifest-schema)
                (cf-assert-true! "fault-count-recorded" (fx>= (tile-catalog-persistence-fault-count) 1))))
            ;; Tampered manifest: path traversal in calibration_file MUST be rejected!
            (let* ((man-p (path-expand "catalog-manifest.json" bdir))
                   (orig  (%read-all-str man-p))
                   (opts  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
                   (ht1   (string->json orig opts)))
              (hash-put! ht1 "calibration_file" "../escape.json")
              (%write-all-str! man-p (json->string ht1))
              (let-values (((ok? err _b) (try-load-persisted-catalog->machine-profile bdir)))
                (cf-assert-false! "traversal-cal-rej" ok?)
                (cf-assert-eq! "traversal-cal-err" err 'unsafe-catalog-manifest-path))
              ;; Tampered manifest: epoch_count mismatch rejected as malformed
              (let ((ht2 (string->json orig opts)))
                (hash-put! ht2 "epoch_count" 99)
                (%write-all-str! man-p (json->string ht2))
                (let-values (((ok? err _b) (try-load-persisted-catalog->machine-profile bdir)))
                  (cf-assert-false! "epoch-spoof-rej" ok?)
                  (cf-assert-eq! "epoch-spoof-err" err 'malformed-catalog-manifest-fields)))
              ;; Tampered manifest: bundle_digest mismatch rejected
              (let ((ht3 (string->json orig opts)))
                (hash-put! ht3 "bundle_digest" "fnv64:0000000000000000")
                (%write-all-str! man-p (json->string ht3))
                (let-values (((ok? err _b) (try-load-persisted-catalog->machine-profile bdir)))
                  (cf-assert-false! "digest-mismatch-rej" ok?)
                  (cf-assert-eq! "digest-mismatch-err" err 'catalog-bundle-digest-mismatch)))
              ;; Restore valid manifest and tamper module `.ss` file
              (%write-all-str! man-p orig)
              (let* ((m0 (car (.@ bundle module-paths)))
                     (m0-orig (%read-all-str m0)))
                (%write-all-str! m0 (string-append m0-orig "\n;; tamper\n"))
                (let-values (((ok? err _b) (try-load-persisted-catalog->machine-profile bdir)))
                  (cf-assert-false! "mod-tamper-rej" ok?)
                  (cf-assert-eq! "mod-tamper-err" err 'crystallized-module-missing-or-corrupted))
                (%write-all-str! m0 m0-orig))
              ;; Leading-zero FNV-64 padding check ("mod-3300" -> "fnv64:0f553fc0f3a91678")
              (let* ((pdir (path-expand "pad-probe" bdir))
                     (m0-fn "pad-mod.ss")
                     (m0-dig "fnv64:0f553fc0f3a91678")
                     (cal-dig (.@ bundle calibration-digest))
                     (ov-json (.@ bundle dynamic-overlay-json))
                     (cks (.@ bundle promoted-content-keys))
                     (specs (.@ bundle promoted-op-specs))
                     (seal (%fnv64-hex-local
                             (call-with-output-string
                               (lambda (p)
                                 (display "macos-apple-pro|1|" p)
                                 (display ov-json p) (display "|" p)
                                 (display cal-dig p) (display "|" p)
                                 (display m0-fn p) (display ",|" p)
                                 (display m0-dig p) (display ",|" p)
                                 (for-each (lambda (k) (display k p) (display "," p)) cks)
                                 (display "|" p)
                                 (for-each (lambda (s) (display s p) (display ";" p)) specs))))))
                (create-directory* pdir)
                (%write-all-str! (path-expand "hardware-calibration.json" pdir)
                                 (%read-all-str (.@ bundle calibration-path)))
                (%write-all-str! (path-expand m0-fn pdir) "mod-3300")
                (%write-all-str! (path-expand "catalog-manifest.json" pdir)
                  (json->string
                    (hash ("schema" "dsl/crystallized-catalog-bundle")
                          ("platform_id" "macos-apple-pro")
                          ("epoch_count" 1)
                          ("calibration_file" "hardware-calibration.json")
                          ("calibration_digest" cal-dig)
                          ("dynamic_overlay_json" ov-json)
                          ("module_files" (list m0-fn))
                          ("module_digests" (list m0-dig))
                          ("promoted_content_keys" cks)
                          ("promoted_op_specs" specs)
                          ("unique_op_count" (length specs))
                          ("bundle_digest" seal))))
                (let-values (((ok? _m pb) (try-load-persisted-catalog->machine-profile pdir base-platform: 'macos-apple-pro)))
                  (cf-assert-true! "pad-leading-zero-load-ok" ok?)
                  (cf-assert-eq! "pad-leading-zero-dig-len" (string-length (car (.@ pb module-digests))) 22))))
            ;; Invalid hot-recover handle rejected + scoped quiescent coordinator hot-recovery checks
            (cf-assert-true! "reject-bad-coord"
              (cf-rejects-error? (lambda () (hot-recover-quiescent-coordinator-from-bundle! 'not-a-coord bdir))))
            (let* ((mock-snap (.o epoch-id: 1 fence-gen: 1 evo-epoch: 1))
                   (mock-cap
                    (make-quiescent-catalog-capability
                      'mock-qcat
                      (lambda (c) (eq? c 'mock-coord))
                      (lambda args 'mock-coord)
                      (lambda (_c) mock-snap)
                      (lambda (_c) loaded-m)
                      (lambda (_c) mock-snap)
                      (lambda (_c _k) mock-snap)
                      (lambda (_c) mock-snap)
                      (lambda (_c) mock-snap)
                      (lambda (_c _m . _rest)
                        (.o admitted?: #t outcome: 'committed-quiescent selected-route: 'commit
                            epoch-id: 2 fence-gen: 2 evo-epoch: 2 kv-reusable?: #t
                            weight-reloads: 0 torn-reads: 0 pending?: #f snapshot: mock-snap))
                      (lambda (_c) (.o weight-reloads: 0 torn-reads: 0)))))
              (with-quiescent-catalog-capability mock-cap
                (lambda ()
                  (let ((ok-rcpt (hot-recover-quiescent-coordinator-from-bundle!
                                   'mock-coord bdir kv-token-count: 4096)))
                    (cf-assert-true! "hot-recover-valid-admitted" (.@ ok-rcpt admitted?))
                    (cf-assert-eq! "hot-recover-valid-outcome" (.@ ok-rcpt outcome) 'committed-quiescent))
                  (let ((miss-rcpt (hot-recover-quiescent-coordinator-from-bundle!
                                     'mock-coord (path-expand "no-such-dir" bdir) kv-token-count: 4096)))
                    (cf-assert-false! "hot-recover-missing-rej" (.@ miss-rcpt admitted?))
                    (cf-assert-eq! "hot-recover-missing-outcome" (.@ miss-rcpt outcome) 'rejected-unsafe))
                  (cf-assert-true! "hot-recover-neg-kv-toks-rej"
                    (cf-rejects-error?
                      (lambda () (hot-recover-quiescent-coordinator-from-bundle!
                                   'mock-coord bdir kv-token-count: -1)))))))
            ;; Valid drill receipt serializer check
            (let* ((rcpt (.o admitted?: #t
                             bundle-digest: (.@ bundle bundle-digest)
                             calibration-digest: (.@ bundle calibration-digest)
                             capture-source: (.@ cal capture-source)
                             persisted-module-count: 1
                             unique-crystallized-ops: (.@ bundle unique-op-count)
                             live-epoch-after-promotions: 2
                             cold-boot-epoch: 1
                             cold-boot-op-count: (.@ bundle unique-op-count)
                             cold-boot-parity?: #t
                             hot-recovery-mid-turn-staged?: #t
                             hot-recovery-zero-tears?: #t
                             hot-recovery-epoch: 2
                             hot-recovery-op-count: (.@ bundle unique-op-count)
                             hot-recovery-parity?: #t
                             calibration-factor-parity?: #t
                             tamper-manifest-rejected?: #t
                             tamper-module-rejected?: #t
                             weight-reloads: 0
                             torn-reads: 0))
                   (jstr (catalog-recovery-drill-receipt->json rcpt)))
              (cf-assert-true! "receipt-contract-ok" (element? CatalogRecoveryDrillReceiptContract rcpt))
              (cf-assert-true! "receipt-json-nonempty" (and (string? jstr) (fx> (string-length jstr) 20))))))
          (%rm-tree-best-effort! bdir)))))

  worker-setup:
  (lambda ()
    (let-values (((cal ad1) (%get-shared-fixture!)))
      (let* ((bdir (%mk-temp-bundle-dir "conc"))
             (bnd  (persist-crystallized-catalog-bundle! (list ad1) bdir calibration-snapshot: cal))
             (refm (load-persisted-catalog->machine-profile bdir base-platform: 'macos-apple-pro)))
        (force-object bnd)
        (force-object refm)
        (list bdir refm bnd))))

  worker-step!:
  (lambda (ctx _w _i)
    (let ((bdir (car ctx))
          (refm (cadr ctx))
          (bnd0 (caddr ctx)))
      (let-values (((ok? mach bnd)
                    (try-load-persisted-catalog->machine-profile bdir base-platform: 'macos-apple-pro)))
        (cf-assert-true! "conc-load-ok" ok?)
        (cf-assert-true! "conc-parity-ok" (verify-machine-catalog-parity? refm mach))
        (cf-assert-eq! "conc-digest-eq" (.@ bnd bundle-digest) (.@ bnd0 bundle-digest))
        (cf-assert-true! "conc-bundle-contract" (element? PersistedCatalogBundleContract bnd)))))

  worker-teardown!:
  (lambda (ctx)
    (when (and (pair? ctx) (string? (car ctx)))
      (%rm-tree-best-effort! (car ctx))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((ep    (cf-jint (cf-jref final-st "epochCount")))
          (safe? (cf-jbool (cf-jref final-st "pathSafe")))
          (torn  (cf-jint (cf-jref final-st "tornReads")))
          (us    (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx<= ep 0) (not safe?) (fx> torn 0))
        (let ((adir (%mk-temp-bundle-dir "atk")))
          (unwind-protect
            (begin
              (%write-all-str!
                (path-expand "catalog-manifest.json" adir)
                (json->string
                  (hash ("schema" "dsl/crystallized-catalog-bundle")
                        ("platform_id" "macos-apple-pro")
                        ("epoch_count" 1)
                        ("unique_op_count" 1)
                        ("calibration_file" "../../etc/passwd")
                        ("calibration_digest" "fnv64:0")
                        ("dynamic_overlay_json" "{}")
                        ("module_files" '("../evil.ss"))
                        ("module_digests" '("fnv64:0"))
                        ("promoted_content_keys" '("ck1"))
                        ("promoted_op_specs" '("{}"))
                        ("bundle_digest" "fnv64:0"))))
              (let-values (((ok? err _b) (try-load-persisted-catalog->machine-profile adir)))
                (cf-assert-false! "attack-traversal-blocked" ok?)
                (cf-assert-eq! "attack-traversal-reason" err 'unsafe-catalog-manifest-path)))
            (%rm-tree-best-effort! adir)))))))

(def (main . args)
  (conformance-funflow-main! TileCrucibleCatalogPersistenceSpec. args))
