;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Four-Layer Declarative `TileCatalogConfigDomain.` (`ADR-0191`), `ServeBootConfigPlan`
;;; Coupled `doctor` Preflight, `UserCase > Evolution` Lock & Cadence Auto-Persistence
;;; Test Suite (`t/yanxu/Server/tile-catalog-config-and-cadence-persistence-test.ss`).

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@ .call .mix .o)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/profiles/config/presets
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/stage)

(export tile-catalog-config-and-cadence-persistence-test)

(def (%env-alist alist)
  (lambda (k)
    (let ((p (assoc k alist)))
      (and p (cdr p)))))

(def (%write-text! path s)
  (let ((dir (path-directory path)))
    (when (and (string? dir) (> (string-length dir) 0) (not (file-exists? dir)))
      (create-directory* dir)))
  (call-with-output-file path (lambda (p) (display s p))))

(def tile-catalog-config-and-cadence-persistence-test
  (test-suite "Four-Layer TileCatalogConfigDomain, Coupled Boot Doctor & Cadence Auto-Persistence"

    (test-case "TileCatalogConfigDomain aliases, tombstones, cold-slots & UserCase > Evolution precedence"
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        (check (and (memq 'tile-catalog (dynamic-config-domain-ids rt)) #t) => #t)
        ;; 1. Domain alias `operator-catalog -> tile-catalog` & slot alias `roofline-drift-bps -> drift-threshold-bps`
        (let-values (((ok? gen _us)
                      (dynamic-config-reload-json!
                        rt 'operator-catalog "{\"roofline-drift-bps\": 12200, \"zero-shift-factor\": 0.945}")))
          (check ok? => #t)
          (check gen => 2)
          (let ((p (dynamic-config-active-proto rt 'tile-catalog)))
            (check (.@ p drift-threshold-bps) => 12200)
            (check (< (abs (- (.@ p zero-shift-factor) 0.945)) 0.0001) => #t)))

        ;; 2. Retired domain tombstone (`static-tile-mount`) & retired slot (`static-entrypoint-cold-mount`) fail closed
        (let-values (((ok-dom _g1 _e1)
                      (dynamic-config-reload-json! rt 'static-tile-mount "{\"drift-threshold-bps\": 12000}")))
          (check ok-dom => #f))
        (let-values (((ok-slot _g2 _e2)
                      (dynamic-config-reload-json! rt 'tile-catalog "{\"static-entrypoint-cold-mount\": \"/tmp/x\"}")))
          (check ok-slot => #f))

        ;; 3. Cold-slot guard rejects live hot-swap of `target-platform-id` and `max-sram-ceiling-bytes`
        (let-values (((ok-cold1 _g3 _e3)
                      (dynamic-config-reload-json! rt 'tile-catalog "{\"target-platform-id\": \"cuda-tensor\"}")))
          (check ok-cold1 => #f))
        (let-values (((ok-cold2 _g4 _e4)
                      (dynamic-config-reload-json! rt 'tile-catalog "{\"max-sram-ceiling-bytes\": 49152}")))
          (check ok-cold2 => #f))

        ;; 4. `UserCase > Evolution` precedence: operator lock on `coalesced-narrow-factor` is never clobbered
        (dynamic-config-reload-case-json! rt 'tile-catalog "{\"coalesced-narrow-factor\": 0.9125}")
        (dynamic-config-reload-evolution-json!
          rt 'tile-catalog "{\"coalesced-narrow-factor\": 1.25, \"fp32-epilogue-factor\": 1.0315}")
        (let ((p2 (dynamic-config-active-proto rt 'tile-catalog)))
          (check (< (abs (- (.@ p2 coalesced-narrow-factor) 0.9125)) 0.0001) => #t)
          (check (< (abs (- (.@ p2 fp32-epilogue-factor) 1.0315)) 0.0001) => #t))))

    (test-case "Four-layer ServeBootConfigPlan (cli-env > config-dir > preset > base) & coupled doctor preflight"
      (let* ((bdir-env "/tmp/kont-4layer-bundle-env")
             (bdir-dir "/tmp/kont-4layer-bundle-cfgdir")
             (cfg-dir  "/tmp/kont-4layer-cfgdir")
             (mock-act (make-deterministic-mock-tape-actuator))
             (adpt     (run-crucible-platform-adaptation!
                         EpistemicSuperAttentionCrucible.
                         platform-spec: 'macos-apple-pro
                         actuator: mock-act warmup-iters: 0 timed-iters: 1)))
        (persist-crystallized-catalog-bundle! (list adpt) bdir-env)
        (persist-crystallized-catalog-bundle! (list adpt) bdir-dir)

        ;; Declarative L1 CLI flag manifest includes `--tile-catalog-dir`
        (check (assoc "--tile-catalog-dir" (proto-cli-serve-flag-env-alist))
               => '("--tile-catalog-dir" . "KONTINUUM_TILE_CATALOG_DIR"))

        ;; Layer 2 (`config-dir`) sets `tile-catalog.json`
        (%write-text! (path-expand "tile-catalog.json" cfg-dir)
                      (json->string (hash ("catalog-bundle-dir" bdir-dir)
                                          ("drift-threshold-bps" 12800))))
        (%write-text! (path-expand "interface.ss" cfg-dir)
                      "(config-interface (domain tile-catalog (json \"./tile-catalog.json\")))\n")

        (let-values (((ok-dir plan-dir _rt1)
                      (resolve-serve-boot-plan
                        env-lookup: (%env-alist '())
                        config-dir: cfg-dir
                        strict-doctor?: #t
                        dry-run?: #t)))
          (check ok-dir => #t)
          (check (serve-boot-plan-param plan-dir "tile_catalog_dir" "") => bdir-dir)
          (check (serve-boot-plan-provenance plan-dir "tile_catalog_dir") => "config-dir")
          (check (serve-boot-plan-param plan-dir "crucible_drift_bps" 0) => 12800)
          (check (serve-boot-plan-provenance plan-dir "crucible_drift_bps") => "config-dir"))

        ;; Layer 1 (`cli-env`) overrides `config-dir` cleanly
        (let-values (((ok-env plan-env _rt2)
                      (resolve-serve-boot-plan
                        env-lookup: (%env-alist (list (cons "KONTINUUM_TILE_CATALOG_DIR" bdir-env)))
                        config-dir: cfg-dir
                        strict-doctor?: #t
                        dry-run?: #t)))
          (check ok-env => #t)
          (check (serve-boot-plan-param plan-env "tile_catalog_dir" "") => bdir-env)
          (check (serve-boot-plan-provenance plan-env "tile_catalog_dir") => "cli-env"))

        ;; Missing / unsealed bundle directory fails closed in `doctor` & `--dry-run-boot`
        (let-values (((ok-bad plan-bad _rt3)
                      (resolve-serve-boot-plan
                        env-lookup: (%env-alist '(("KONTINUUM_TILE_CATALOG_DIR" . "/tmp/nonexistent-unsealed-bundle")))
                        strict-doctor?: #t
                        dry-run?: #t)))
          (check ok-bad => #f)
          (check (string? (hash-get plan-bad "error")) => #t))))

    (test-case "Cadence Roofline-drift promotion auto-persists bundle & writes back evolution layer"
      (let* ((pdir  "/tmp/kont-cadence-autopersist-bundle")
             (rt    (make-dynamic-config-runtime DefaultConfigInterface.))
             (coord (make-quiescent-catalog-coordinator
                      initial-machine:       (load-machine-profile 'macos-apple-pro)
                      publish-process-wide?: #f))
             ;; Lock `coalesced-narrow-factor` in UserCase to verify Evolution writeback respects it!
             (_lock (dynamic-config-reload-case-json!
                      rt 'tile-catalog
                      (json->string (hash ("catalog-bundle-dir" pdir)
                                          ("coalesced-narrow-factor" 0.9111)))))
             (stage (make-crucible-roofline-cadence-stage
                      coordinator:         coord
                      cadence-events:      1
                      drift-threshold-bps: 11500
                      hysteresis-windows:  2
                      cooldown-windows:    1
                      expected-wave-us-fn: (lambda (_reg _toks _ewma) 20)
                      probe-fn:            (lambda () (values 4294967296 0))
                      actuator:            (make-deterministic-mock-tape-actuator)
                      dynamic-config-rt:   rt)))
        ;; Window 1 accumulates hysteresis; Window 2 fires shadow sweep, promotes, auto-persists & writes evolution
        (check (.call stage .on-fire! (hash ("tokens_decoded" 12) ("wave_us" 30)))
               => 'hysteresis-accumulating)
        (check (.call stage .on-fire! (hash ("tokens_decoded" 12) ("wave_us" 32)))
               => 'committed-immediately)
        (let ((snap (.call stage .snapshot))
              (tp   (dynamic-config-active-proto rt 'tile-catalog)))
          (check (hash-get snap "persisted_bundles") => 1)
          (check (> (string-length (hash-get snap "last_bundle_digest")) 0) => #t)
          (check (file-exists? (path-expand "catalog-manifest.json" pdir)) => #t)
          (check (file-exists? (path-expand "hardware-calibration.json" pdir)) => #t)
          ;; Explicit UserCase lock `0.9111` remains untouched while bundle reloads cleanly!
          (check (< (abs (- (.@ tp coalesced-narrow-factor) 0.9111)) 0.0001) => #t)
          (let ((reloaded-mach (load-persisted-catalog->machine-profile pdir)))
            (check (.@ reloaded-mach adaptation-tier) => 'dynamic-ai-adapted)))))))
