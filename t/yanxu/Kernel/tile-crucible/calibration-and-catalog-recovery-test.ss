;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & HTTP integration tests for LiveMetal blind-tape calibration capture,
;;; tamper-evident calibration snapshots, 4-epoch crystallized catalog bundle
;;; persistence, cold-boot startup parity, and mid-turn zero-tear hot recovery
;;; (`t/yanxu/Kernel/tile-crucible/calibration-and-catalog-recovery-test.ss`).

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .o .@ .cc)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving)

(export calibration-and-catalog-recovery-test)

(def %test-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def calibration-and-catalog-recovery-test
  (test-suite "LiveMetal Blind-Tape Calibration Capture & Crystallized Catalog Cold/Hot Recovery"

    (test-case "6-wave + 3-tier EMMU blind-tape calibration capture, atomic disk round-trip & tamper block"
      (let* ((tmp-cal  "/tmp/kontinuum-test-hw-calibration.json")
             (mock-act (make-deterministic-mock-tape-actuator))
             (snap     (capture-hardware-wave-and-tier-calibration!
                         platform-spec:   'macos-apple-pro
                         actuator:        mock-act
                         fallback-policy: 'pareto-model-when-unavailable
                         warmup-iters:    0
                         timed-iters:     2
                         out-path:        tmp-cal)))
        (check (element? HardwareCalibrationSnapshotContract snap) => #t)
        (check (.@ snap platform-id) => 'macos-apple-pro)
        (check (.@ snap capture-source) => 'deterministic-blind-tape-reference)
        (check (.@ snap wave-presets-captured) => 6)
        (check (.@ snap tier-transitions-captured) => 3)
        (check (.@ snap total-staging-bytes-saved) => 393472)
        (check (.@ snap total-nan-inf-words) => 0)
        (check (.@ snap all-cow-parents-intact?) => #t)
        (check (.@ snap all-tier-digests-match?) => #t)
        (check (length (.@ snap wave-lamport-latencies-us)) => 6)

        ;; Reload from disk and verify exact seal & machine profile binding
        (let* ((reloaded (load-hardware-calibration-snapshot tmp-cal))
               (adapted  (apply-calibration-snapshot->machine-profile reloaded)))
          (check (string=? (.@ reloaded calibration-digest) (.@ snap calibration-digest)) => #t)
          (check (.@ adapted adaptation-tier) => 'dynamic-ai-adapted))

        ;; Mutating a factor without updating FNV-1a seal must fail closed
        (let* ((ht (hardware-calibration-snapshot->hash snap)))
          (hash-put! ht "coalesced_narrow_factor" 9.8765)
          (let-values (((ok? err) (try-load-hardware-calibration-snapshot (json->string ht))))
            (check ok? => #f)
            (check err => 'calibration-digest-tampered)))))

    (test-case "Fail-closed require-hardware guard when GPU actuator is offline"
      (let ((offline-act (.cc (make-deterministic-mock-tape-actuator)
                              actuator-id: 'apple-metal-blind-tape
                              is-healthy:  (lambda () 0))))
        (check-exception
          (capture-hardware-wave-and-tier-calibration!
            platform-spec:   'macos-apple-pro
            actuator:        offline-act
            fallback-policy: 'require-hardware
            warmup-iters:    0
            timed-iters:     1)
          true)))

    (test-case "4-epoch crystallized catalog persistence, cold-boot, mid-turn hot-recovery & tamper drill"
      (let* ((drill-dir "/tmp/kontinuum-test-recovery-drill-bundle")
             (rcpt      (run-crystallized-cold-and-hot-recovery-drill!
                          drill-dir
                          platform-spec: 'macos-apple-pro
                          actuator:      (make-deterministic-mock-tape-actuator)
                          warmup-iters:  0
                          timed-iters:   1)))
        (check (element? CatalogRecoveryDrillReceiptContract rcpt) => #t)
        (check (.@ rcpt admitted?) => #t)
        (check (.@ rcpt persisted-module-count) => 3)
        (check (> (.@ rcpt unique-crystallized-ops) 0) => #t)
        (check (.@ rcpt live-epoch-after-promotions) => 4)
        (check (.@ rcpt cold-boot-epoch) => 1)
        (check (.@ rcpt cold-boot-parity?) => #t)
        (check (.@ rcpt hot-recovery-mid-turn-staged?) => #t)
        (check (.@ rcpt hot-recovery-zero-tears?) => #t)
        (check (.@ rcpt hot-recovery-epoch) => 2)
        (check (.@ rcpt hot-recovery-parity?) => #t)
        (check (.@ rcpt calibration-factor-parity?) => #t)
        (check (.@ rcpt tamper-manifest-rejected?) => #t)
        (check (.@ rcpt tamper-module-rejected?) => #t)
        (check (.@ rcpt weight-reloads) => 0)
        (check (.@ rcpt torn-reads) => 0)))

    (test-case "HTTP control-plane POST /v1/tile-crucible/capture-calibration & /recover-catalog"
      (let* ((coord (make-quiescent-catalog-coordinator
                      initial-machine:       (load-machine-profile 'macos-apple-pro)
                      publish-process-wide?: #f))
             (bdir  "/tmp/kontinuum-http-recovery-drill-bundle"))
        (let-values (((c1 _ct1 b1)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/capture-calibration"
                        (json->string (hash ("actuator_mode" "mock")
                                            ("warmup_iters" 0)
                                            ("timed_iters" 1)))
                        coordinator: coord))
                     ((c2 _ct2 b2)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/recover-catalog"
                        (json->string (hash ("bundle_dir" bdir)
                                            ("run_drill" #t)
                                            ("actuator_mode" "mock")))
                        coordinator: coord)))
          (check c1 => 200)
          (check c2 => 200)
          (let ((h1 (string->json b1 %test-json-opts))
                (h2 (string->json b2 %test-json-opts)))
            (check (hash-get h1 "ok") => #t)
            (check (hash-get h1 "wave_presets_captured") => 6)
            (check (hash-get h1 "tier_transitions_captured") => 3)
            (check (hash-get h2 "ok") => #t)
            (check (hash-get h2 "admitted") => #t)
            (check (hash-get h2 "cold_boot_parity") => #t)
            (check (hash-get h2 "hot_recovery_parity") => #t)
            (check (hash-get h2 "tamper_manifest_rejected") => #t)
            (check (hash-get h2 "tamper_module_rejected") => #t)))))))
