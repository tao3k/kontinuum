;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bare-Metal Apple Silicon Metal Hardware Blind-Tape Calibration, 4-Epoch
;;; Crystallized Bundle Persistence, Four-Layer `tile-catalog` Config Injection &
;;; 3-Node `R2-2` Federated Capsule Gossip Acceptance Runner
;;; (`dev/accept-bare-metal-tile-catalog.ss`).
;;;
;;; Executes the complete bare-metal production acceptance chain in one command:
;;;   1. Captures 6-wave + 3-tier EMMU blind-tape calibration on `LiveMetalTapeActuator.`
;;;      (requiring live Apple Metal IOKit hardware when `--require-hardware` is set,
;;;      or falling back deterministically when `--allow-reference-fallback` is passed).
;;;   2. Drives 4-epoch Pareto promotion (`EpistemicSuperAttentionCrucible.`,
;;;      `RecurrentGdnCowStateCrucible.`, `FusedSparseMoeGateUpCrucible.`), persists
;;;      the FNV-1a-sealed crystallized bundle, and verifies cold-boot + mid-turn
;;;      zero-tear hot-recovery + tamper rejection.
;;;   3. Injects the sealed bundle directory & fitted 3-factor calibration into
;;;      `<config-dir>`'s `tile-catalog` domain, verifies Obligation E `doctor`,
;;;      four-layer `resolve-serve-boot-plan` (`dry-run?: #t`), and coupled
;;;      `GET /v1/admin/config/tile-catalog/status`.
;;;   4. Executes the 3-node `serve-ensemble` federated capsule gossip fixture
;;;      (`run-federated-tile-catalog-gossip-fixture!`) and emits a JSON receipt.

(import :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/config-guard
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/stage
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving
        :tao3k/kontinuum/scenarios/federated-tile-catalog-gossip/objects)

(export
  run-bare-metal-tile-catalog-acceptance!
  main)

(def %acc-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (run-bare-metal-tile-catalog-acceptance!
       config-dir:       (config-dir ".data/config")
       bundle-dir:       (bundle-dir ".cache/crystallized-catalog-bundle")
       require-hardware?: (req-hw? #f)
       out-report-path:  (out-report #f))
  (let ((hw-live? (fx= ((.@ LiveMetalTapeActuator. is-healthy)) 1)))
    (if (and req-hw? (not hw-live?))
      (let ((err-ht (hash ("ok" #f)
                          ("stage" "metal-hardware-preflight")
                          ("error" "metal_hardware_unavailable_in_current_process")
                          ("remediation" "Run directly in a non-sandboxed macOS bare-metal terminal (`just accept-bare-metal-tile-catalog`)."))))
        (when (and (string? out-report) (fx> (string-length out-report) 0))
          (config-atomic-write-string! out-report (json->string err-ht)))
        err-ht)
      (let* ((fb-pol   (if req-hw? 'require-hardware 'pareto-model-when-unavailable))
             (cal-snap (capture-hardware-wave-and-tier-calibration!
                         platform-spec:   'macos-apple-pro
                         actuator:        LiveMetalTapeActuator.
                         fallback-policy: fb-pol
                         warmup-iters:    1
                         timed-iters:     2))
             (drill    (run-crystallized-cold-and-hot-recovery-drill!
                         bundle-dir
                         platform-spec:   'macos-apple-pro
                         actuator:        LiveMetalTapeActuator.
                         fallback-policy: fb-pol
                         warmup-iters:    0
                         timed-iters:     1))
             (rt       (make-dynamic-config-runtime DefaultConfigInterface. config-dir: config-dir))
             (_sync    (dynamic-config-sync-dir! rt config-dir))
             (tc-patch (json->string
                         (hash ("catalog-bundle-dir"      bundle-dir)
                               ("coalesced-narrow-factor" (.@ cal-snap coalesced-narrow-factor))
                               ("zero-shift-factor"       (.@ cal-snap zero-shift-factor))
                               ("fp32-epilogue-factor"    (.@ cal-snap fp32-epilogue-factor))
                               ("drift-threshold-bps"     11200))))
             (_wfile   (config-atomic-write-string!
                         (path-expand "defaults/tile-catalog.json" config-dir)
                         tc-patch))
             (_loaded  (dynamic-config-load-dir! rt config-dir))
             (doc-ht   (dynamic-config-doctor-hash rt)))
        (let-values (((boot-ok? boot-plan _brt)
                      (resolve-serve-boot-plan
                        config-dir:     config-dir
                        strict-doctor?: #t
                        dry-run?:       #t)))
          (let* ((coord  (make-quiescent-catalog-coordinator
                           initial-machine:       (load-machine-profile 'macos-apple-pro)
                           publish-process-wide?: #f))
                 (_csync (sync-quiescent-crucible-from-config-runtime! rt coordinator: coord)))
            (let-values (((st-code _st-ct st-body)
                          (dispatch-tile-crucible-http-route
                            "GET" "/v1/admin/config/tile-catalog/status" ""
                            coordinator: coord dynamic-config: rt)))
              (let* ((st-ht    (string->json st-body %acc-json-opts))
                     (fed-rep  (run-federated-tile-catalog-gossip-fixture!
                                 actuator-mode:     (if hw-live? "hardware" "mock")
                                 use-loopback-tcp?: #t))
                     (all-ok?  (and (.@ drill admitted?)
                                    (eq? (hash-get doc-ht "ok") #t)
                                    boot-ok?
                                    (fx= st-code 200)
                                    (eq? (hash-get st-ht "ok") #t)
                                    (.@ fed-rep ok?)))
                     (summary  (hash ("ok"                      all-ok?)
                                     ("hardware_iokit_live"     hw-live?)
                                     ("capture_source"          (symbol->string (.@ cal-snap capture-source)))
                                     ("config_dir"              config-dir)
                                     ("bundle_dir"              bundle-dir)
                                     ("calibration_digest"      (.@ drill calibration-digest))
                                     ("bundle_digest"           (.@ drill bundle-digest))
                                     ("doctor_ok"               (hash-get doc-ht "ok"))
                                     ("boot_plan_ok"            boot-ok?)
                                     ("boot_tile_catalog_prov"  (serve-boot-plan-provenance boot-plan "tile_catalog_dir"))
                                     ("admin_status_code"       st-code)
                                     ("recovery_drill"          (catalog-recovery-drill-receipt->hash drill))
                                     ("federated_gossip_drill"  (federated-catalog-gossip-report->hash fed-rep)))))
                (when (and (string? out-report) (fx> (string-length out-report) 0))
                  (config-atomic-write-string! out-report (json->string summary)))
                summary))))))))

(def (%parse-accept-args args)
  (let lp ((xs args)
           (cdir ".data/config")
           (bdir ".cache/crystallized-catalog-bundle")
           (req-hw? #t)
           (out-rep #f))
    (cond
      ((null? xs) (values cdir bdir req-hw? out-rep))
      ((and (string=? (car xs) "--config-dir") (pair? (cdr xs)))
       (lp (cddr xs) (cadr xs) bdir req-hw? out-rep))
      ((and (string=? (car xs) "--bundle-dir") (pair? (cdr xs)))
       (lp (cddr xs) cdir (cadr xs) req-hw? out-rep))
      ((string=? (car xs) "--require-hardware")
       (lp (cdr xs) cdir bdir #t out-rep))
      ((string=? (car xs) "--allow-reference-fallback")
       (lp (cdr xs) cdir bdir #f out-rep))
      ((and (string=? (car xs) "--out-report") (pair? (cdr xs)))
       (lp (cddr xs) cdir bdir req-hw? (cadr xs)))
      (else
       (lp (cdr xs) cdir bdir req-hw? out-rep)))))

(def (main . args)
  (let-values (((cdir bdir req-hw? out-rep) (%parse-accept-args args)))
    (let ((res (run-bare-metal-tile-catalog-acceptance!
                 config-dir:        cdir
                 bundle-dir:        bdir
                 require-hardware?: req-hw?
                 out-report-path:   out-rep)))
      (displayln (json->string res))
      (exit (if (eq? (hash-get res "ok") #t) 0 2)))))
