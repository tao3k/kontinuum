;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/hardware-calibration.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/hardware-timing
        :tao3k/kontinuum/kernel/tile-crucible/hardware-calibration)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (HardwareCalibrationSealSpec. @ ConformanceFunflowSpec.)
  target-name:          "hardware-calibration-seal-integrity-and-profile-bind-safety"
  source-path:          "kernel/tile-crucible/hardware-calibration.ss"
  boundary-probe-id:    "hardware-calibration-seal-integrity-and-profile-bind-safety:capture-seal-overlay-reload-and-require-hw-bounds"
  concurrency-probe-id: "hardware-calibration-seal-integrity-and-profile-bind-safety:concurrent-8thread-seal-verify-and-json-reload-storm"
  attack-probe-id:      "hardware-calibration-seal-integrity-and-profile-bind-safety:attack:tampered-overlay-seal-or-offline-require-hw-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((waves (cf-jint (cf-jref st "wavesCaptured")))
           (tiers (cf-jint (cf-jref st "tiersCaptured")))
           (wu    (cf-jint (cf-jref st "warmupIters")))
           (ti    (cf-jint (cf-jref st "timedIters")))
           (seal? (cf-jbool (cf-jref st "sealIntact")))
           (ov?   (cf-jbool (cf-jref st "overlayBound")))
           (req?  (cf-jbool (cf-jref st "requireHw")))
           (hlth? (cf-jbool (cf-jref st "hwHealthy"))))
      (cf-assert-eq! "replay-waves" waves 6)
      (cf-assert-eq! "replay-tiers" tiers 3)
      (cf-assert-true! "replay-iters-valid" (and (fx>= wu 0) (fx> ti 0)))
      (cf-assert-true! "replay-seal-and-overlay" (and seal? ov?))
      (cf-assert-true! "replay-require-hw-safe" (or (not req?) hlth?))
      (let ((s (compute-hardware-calibration-seal
                 'macos-apple-pro 'deterministic-blind-tape-reference
                 1.0 1.0 1.0 1.25 1.5 1.1 393472 '(10.0 11.0 12.0 13.0 14.0 15.0)
                 "{\"ops\":{\"coalesced-narrow-factor\":1.0}}")))
        (cf-assert-true! "replay-seal-prefix" (and (string? s) (fx= (string-length s) 22))))))

  boundary-check!:
  (lambda ()
    ;; 1. Policy predicate & pure seal contract guards
    (cf-assert-true! "policy-pareto" (calibration-fallback-policy? 'pareto-model-when-unavailable))
    (cf-assert-true! "policy-require" (calibration-fallback-policy? 'require-hardware))
    (cf-assert-false! "policy-bogus" (calibration-fallback-policy? 'bogus-policy))
    (cf-assert-false! "valid-non-object" (hardware-calibration-snapshot-valid? #f))
    (cf-assert-false! "verify-non-object" (verify-hardware-calibration-seal 'not-a-snap))

    (let* ((ov1 "{\"ops\":{\"coalesced-narrow-factor\":1.0,\"zero-shift-factor\":1.0,\"fp32-epilogue-factor\":1.0}}")
           (ov2 "{\"ops\":{\"coalesced-narrow-factor\":9.0,\"zero-shift-factor\":1.0,\"fp32-epilogue-factor\":1.0}}")
           (s1  (compute-hardware-calibration-seal
                  'macos-apple-pro 'deterministic-blind-tape-reference
                  1.0 1.0 1.0 1.2 1.3 1.4 1024 '(10.0 12.0) ov1))
           (s2  (compute-hardware-calibration-seal
                  'macos-apple-pro 'deterministic-blind-tape-reference
                  1.0 1.0 1.0 1.2 1.3 1.4 1024 '(10.0 12.0) ov2)))
      (cf-assert-false! "seal-binds-overlay-json" (string=? s1 s2)))

    (cf-assert-rejects! "seal-nan-factor"
      (lambda () (compute-hardware-calibration-seal
                   'macos-apple-pro 'deterministic-blind-tape-reference
                   +nan.0 1.0 1.0 1.2 1.3 1.4 1024 '(10.0) "{}")))
    (cf-assert-rejects! "seal-inf-speedup"
      (lambda () (compute-hardware-calibration-seal
                   'macos-apple-pro 'deterministic-blind-tape-reference
                   1.0 1.0 1.0 +inf.0 1.3 1.4 1024 '(10.0) "{}")))
    (cf-assert-rejects! "seal-empty-lats"
      (lambda () (compute-hardware-calibration-seal
                   'macos-apple-pro 'deterministic-blind-tape-reference
                   1.0 1.0 1.0 1.2 1.3 1.4 1024 '() "{}")))
    (cf-assert-rejects! "seal-empty-overlay"
      (lambda () (compute-hardware-calibration-seal
                   'macos-apple-pro 'deterministic-blind-tape-reference
                   1.0 1.0 1.0 1.2 1.3 1.4 1024 '(10.0) "")))
    (cf-assert-rejects! "seal-nonpos-saved"
      (lambda () (compute-hardware-calibration-seal
                   'macos-apple-pro 'deterministic-blind-tape-reference
                   1.0 1.0 1.0 1.2 1.3 1.4 0 '(10.0) "{}")))

    ;; 2. Capture fail-closed argument guards
    (let ((mock-act (make-deterministic-mock-tape-actuator))
          (offline-act (.cc (make-deterministic-mock-tape-actuator)
                            actuator-id: 'apple-metal-blind-tape
                            is-healthy:  (lambda () 0))))
      (cf-assert-rejects! "capture-bad-policy"
        (lambda () (capture-hardware-wave-and-tier-calibration!
                     actuator: mock-act fallback-policy: 'bad warmup-iters: 0 timed-iters: 1)))
      (cf-assert-rejects! "capture-neg-warmup"
        (lambda () (capture-hardware-wave-and-tier-calibration!
                     actuator: mock-act warmup-iters: -1 timed-iters: 1)))
      (cf-assert-rejects! "capture-zero-timed"
        (lambda () (capture-hardware-wave-and-tier-calibration!
                     actuator: mock-act warmup-iters: 0 timed-iters: 0)))
      (cf-assert-rejects! "capture-neg-timed"
        (lambda () (capture-hardware-wave-and-tier-calibration!
                     actuator: mock-act warmup-iters: 0 timed-iters: -1)))
      (cf-assert-rejects! "capture-empty-outpath"
        (lambda () (capture-hardware-wave-and-tier-calibration!
                     actuator: mock-act warmup-iters: 0 timed-iters: 1 out-path: "")))
      (cf-assert-rejects! "capture-bad-actuator"
        (lambda () (capture-hardware-wave-and-tier-calibration!
                     actuator: 'not-act warmup-iters: 0 timed-iters: 1)))
      ;; Verify timed-iters: 1 passes the positive-iters guard and reaches the require-hardware guard
      (let ((req-hw-msg
              (with-catch
                (lambda (e) (if (error? e) (error-message e) ""))
                (lambda ()
                  (capture-hardware-wave-and-tier-calibration!
                    actuator: offline-act fallback-policy: 'require-hardware
                    warmup-iters: 0 timed-iters: 1)
                  ""))))
        (cf-assert-true! "capture-offline-require-hw-reaches-hw-guard"
          (string=? req-hw-msg
                    "capture-hardware-wave-and-tier-calibration!: Metal GPU hardware required but offline or Seatbelt-restricted")))

      ;; 3. Sealed snapshot persistence, reload, tamper checks, and profile apply
      ;;    (constructed without heavy MSL staging so h200000 stays sub-second)
      (let* ((tmp-path "/tmp/kontinuum-conformance-hw-cal.json")
             (ov-json  "{\"ops\":{\"coalesced-narrow-factor\":1.05,\"zero-shift-factor\":0.98,\"fp32-epilogue-factor\":1.02}}")
             (lats     '(10.1 11.2 12.3 13.4 14.5 15.6))
             (seal     (compute-hardware-calibration-seal
                         'macos-apple-pro 'deterministic-blind-tape-reference
                         1.05 0.98 1.02 1.25 1.5 1.15 393472 lats ov-json))
             (snap     (.o platform-id:               'macos-apple-pro
                           capture-source:            'deterministic-blind-tape-reference
                           actuator-id:               'deterministic-mock-tape
                           hardware-healthy?:         #f
                           coalesced-narrow-factor:   1.05
                           zero-shift-factor:         0.98
                           fp32-epilogue-factor:      1.02
                           uma-zero-copy-speedup:     1.25
                           bitplane-stream-speedup:   1.5
                           packstore-pagein-speedup:  1.15
                           wave-presets-captured:     6
                           tier-transitions-captured: 3
                           total-staging-bytes-saved: 393472
                           total-saved-migration-us:  42.5
                           total-uploaded-bytes:      65536
                           total-nan-inf-words:       0
                           all-cow-parents-intact?:   #t
                           all-tier-digests-match?:   #t
                           dynamic-overlay-json:      ov-json
                           wave-lamport-latencies-us: lats
                           calibration-digest:        seal)))
        (write-hardware-calibration-snapshot! snap tmp-path)
        (cf-assert-true! "snap-contract-valid" (element? HardwareCalibrationSnapshotContract snap))
        (cf-assert-true! "snap-seal-valid" (verify-hardware-calibration-seal snap))
        (cf-assert-eq! "snap-waves" (.@ snap wave-presets-captured) 6)
        (cf-assert-eq! "snap-tiers" (.@ snap tier-transitions-captured) 3)
        (cf-assert-eq! "snap-nan-zero" (.@ snap total-nan-inf-words) 0)
        (cf-assert-true! "snap-cow-ok" (.@ snap all-cow-parents-intact?))
        (cf-assert-true! "snap-digests-ok" (.@ snap all-tier-digests-match?))

        (let* ((reloaded (load-hardware-calibration-snapshot tmp-path))
               (json-str (hardware-calibration-snapshot->json snap))
               (adapted  (apply-calibration-snapshot->machine-profile reloaded)))
          (cf-assert-true! "reload-seal-match"
            (string=? (.@ reloaded calibration-digest) (.@ snap calibration-digest)))
          (cf-assert-true! "adapted-tier" (eq? (.@ adapted adaptation-tier) 'dynamic-ai-adapted))
          (let-values (((ok? r2) (try-load-hardware-calibration-snapshot json-str)))
            (cf-assert-true! "inline-json-reload-ok" ok?)
            (cf-assert-true! "inline-json-seal-valid" (verify-hardware-calibration-seal r2))))

        ;; Tampering factor OR dynamic_overlay_json must fail closed with 'calibration-digest-tampered
        (let ((ht1 (hardware-calibration-snapshot->hash snap)))
          (hash-put! ht1 "coalesced_narrow_factor" 7.7777)
          (let-values (((ok? err) (try-load-hardware-calibration-snapshot (json->string ht1))))
            (cf-assert-false! "tamper-factor-rejected" ok?)
            (cf-assert-eq! "tamper-factor-reason" err 'calibration-digest-tampered)))

        (let ((ht2 (hardware-calibration-snapshot->hash snap)))
          (hash-put! ht2 "dynamic_overlay_json" "{\"ops\":{\"coalesced-narrow-factor\":9.99}}")
          (let-values (((ok? err) (try-load-hardware-calibration-snapshot (json->string ht2))))
            (cf-assert-false! "tamper-overlay-rejected" ok?)
            (cf-assert-eq! "tamper-overlay-reason" err 'calibration-digest-tampered)))

        ;; Schema & parse failures + fault counter
        (let ((ht3 (hardware-calibration-snapshot->hash snap)))
          (hash-put! ht3 "wave_lamport_latencies_us" '())
          (let-values (((ok? err) (try-load-hardware-calibration-snapshot (json->string ht3))))
            (cf-assert-false! "empty-lats-schema-rejected" ok?)
            (cf-assert-eq! "empty-lats-reason" err 'invalid-calibration-schema)))

        (reset-tile-hardware-calibration-fault-count!)
        (let-values (((ok? err) (try-load-hardware-calibration-snapshot "{bad json")))
          (cf-assert-false! "bad-json-rejected" ok?)
          (cf-assert-eq! "bad-json-reason" err 'calibration-json-parse-failed)
          (cf-assert-true! "fault-count-bumped" (fx> (tile-hardware-calibration-fault-count) 0)))
        (reset-tile-hardware-calibration-fault-count!)
        (cf-assert-eq! "fault-count-reset" (tile-hardware-calibration-fault-count) 0)

        ;; Fail-closed error paths on hash/write/load/apply
        (cf-assert-rejects! "hash-bad-snap" (lambda () (hardware-calibration-snapshot->hash 'bad)))
        (cf-assert-rejects! "write-empty-path" (lambda () (write-hardware-calibration-snapshot! snap "")))
        (cf-assert-rejects! "write-bad-snap" (lambda () (write-hardware-calibration-snapshot! 'bad tmp-path)))
        (cf-assert-rejects! "load-bad-json" (lambda () (load-hardware-calibration-snapshot "{}")))
        (cf-assert-rejects! "apply-bad-snap" (lambda () (apply-calibration-snapshot->machine-profile 'bad))))))

  worker-step!:
  (lambda (_ctx _tid iter)
    (let* ((ov (if (even? iter)
                 "{\"ops\":{\"coalesced-narrow-factor\":1.0}}"
                 "{\"ops\":{\"coalesced-narrow-factor\":1.25}}"))
           (s1 (compute-hardware-calibration-seal
                 'macos-apple-pro 'deterministic-blind-tape-reference
                 1.0 1.0 1.0 1.25 1.5 1.1 393472 '(10.0 11.0 12.0 13.0 14.0 15.0) ov))
           (s2 (compute-hardware-calibration-seal
                 'macos-apple-pro 'deterministic-blind-tape-reference
                 1.0 1.0 1.0 1.25 1.5 1.1 393472 '(10.0 11.0 12.0 13.0 14.0 15.0) ov)))
      (cf-assert-true! "conc-seal-deterministic" (string=? s1 s2))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((wu    (cf-jint (cf-jref final-st "warmupIters")))
          (ti    (cf-jint (cf-jref final-st "timedIters")))
          (seal? (cf-jbool (cf-jref final-st "sealIntact")))
          (ov?   (cf-jbool (cf-jref final-st "overlayBound")))
          (req?  (cf-jbool (cf-jref final-st "requireHw")))
          (hlth? (cf-jbool (cf-jref final-st "hwHealthy"))))
      (when (or (fx< wu 0) (fx<= ti 0) (not seal?) (not ov?) (and req? (not hlth?)))
        (let ((offline-act (.cc (make-deterministic-mock-tape-actuator)
                                actuator-id: 'apple-metal-blind-tape
                                is-healthy:  (lambda () 0))))
          (cf-assert-rejects! "attack-neg-warmup"
            (lambda () (capture-hardware-wave-and-tier-calibration!
                         actuator: offline-act warmup-iters: wu timed-iters: 1)))
          (cf-assert-rejects! "attack-offline-require-hw"
            (lambda () (capture-hardware-wave-and-tier-calibration!
                         actuator: offline-act fallback-policy: 'require-hardware
                         warmup-iters: 0 timed-iters: 1))))))))

(def (main . args)
  (conformance-funflow-main! HardwareCalibrationSealSpec. args))
