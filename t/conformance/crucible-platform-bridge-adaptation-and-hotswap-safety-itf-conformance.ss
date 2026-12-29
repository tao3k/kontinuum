;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/platform-adaptation.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .o .mix force-object)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/quiescent-catalog-capability
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/crystallize
        :tao3k/kontinuum/kernel/tile-crucible/llm-feedback
        :tao3k/kontinuum/kernel/tile-crucible/platform-adaptation)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def %cached-fixture #f)

(def (%get-bridge-fixture!)
  (unless %cached-fixture
    (let* ((op   (.mix Fp16HighThroughput. IdentityPrologue. QuantQ4_0.
                       NarrowVerify8Pad4Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.))
           (w    (.o batch-m: 4 dim-n: 128 dim-k: 128
                     winner-pso: (.@ op pso-name)
                     winner-content-key: (.@ op content-key)
                     measured-us: 12.0 dram-roof-pct: 80.0
                     dominant-bottleneck: 'memory-transfer-bound))
           (fg   (.o admitted?: #t reason: 'ok policy: 'cas-skip-unchanged
                     dag-digest: "a1b2c3d4e5f60708"
                     total-formal-nodes: 1 l1-hits: 1 l2-hits: 0
                     skipped-count: 0 executed-count: 0
                     premise-bridge-ok?: #t elapsed-ms: 1 node-fingerprints: '()))
           (rep  (.o crucible-id: 'bridge-conformance-crucible
                     admitted?: #t reason: 'ok
                     formal-gate: fg
                     candidate-count: 1 invariant-l1-hits: 1 trials-executed: 1
                     all-invariants-ok?: #t trial-receipts: '() pareto-winners: (list w)))
           (rej  (.o crucible-id: 'bridge-rejected-crucible
                     admitted?: #f reason: 'formal-gate-rejected
                     formal-gate: fg
                     candidate-count: 1 invariant-l1-hits: 0 trials-executed: 0
                     all-invariants-ok?: #f trial-receipts: '() pareto-winners: '()))
           (spec (.o crucible-id: 'bridge-conformance-crucible
                     .candidates: (lambda () (list op))))
           (art  (crystallize-crucible-pareto-module spec rep
                   module-id: 'bridge-conformance-epoch-1
                   base-calibration: +default-tile-solver-calibration+))
           (fb   (build-crucible-llm-feedback rep))
           (ts   (.o actuator-id: 'deterministic-mock-tape hardware-healthy?: #f
                     compiled-psos: 1 allocated-buffers: 2 uploaded-bytes: 1024
                     verified-readbacks: 1 hardware-dispatches: 0 fallback-dispatches: 1
                     last-msl-bytes: 256 last-rotation-slots: 1))
           (specs (map (lambda (e) (.@ e dsl-spec-json)) (.@ art entries)))
           (ov    (crucible-report->platform-dynamic-overlay-json rep))
           (mach  (load-machine-profile 'macos-apple-pro dynamic-overlay: ov ai-op-specs: specs))
           (adpt  (.o admitted?: #t reason: 'admitted-and-platform-adapted
                      platform-id: 'macos-apple-pro
                      adaptation-tier: 'dynamic-ai-adapted
                      crucible-report: rep llm-feedback: fb crystallized-module: art
                      timer-stats: ts adapted-machine: mach
                      dynamic-overlay-json: ov promoted-op-specs: specs)))
      (force-object rep)
      (force-object rej)
      (force-object spec)
      (force-object adpt)
      (set! %cached-fixture (vector spec rep rej adpt mach))))
  %cached-fixture)

(def (%make-mock-quiescent-cap _base-mach)
  (make-quiescent-catalog-capability
    'mock-bridge-quiescent-cap
    (lambda (c) (box? c))
    (lambda (m _pub?) (box m))
    (lambda (_c) (.o generation: 1))
    (lambda (c) (unbox c))
    (lambda (_c) (void))
    (lambda (_c _b) #t)
    (lambda (_c) #t)
    (lambda (_c) (void))
    (lambda (_c _m . _rest)
      (.o admitted?:      #t
          outcome:        'committed-quiescent
          selected-route: 'quiescent-reuse-kv
          epoch-id:       1
          fence-gen:      1
          evo-epoch:      1
          kv-reusable?:   #t
          weight-reloads: 0
          torn-reads:     0
          pending?:       #f
          snapshot:       (.o generation: 1)))
    (lambda (_c) '())))

(.def (CruciblePlatformBridgeSpec. @ ConformanceFunflowSpec.)
  target-name:          "crucible-platform-bridge-adaptation-and-hotswap-safety"
  source-path:          "kernel/tile-crucible/platform-adaptation.ss"
  boundary-probe-id:    "crucible-platform-bridge-adaptation-and-hotswap-safety:hw-overlay-try-crystallize-iters-and-hotswap-bounds"
  concurrency-probe-id: "crucible-platform-bridge-adaptation-and-hotswap-safety:concurrent-8thread-crucible-hw-and-receipt-storm"
  attack-probe-id:      "crucible-platform-bridge-adaptation-and-hotswap-safety:attack:invalid-report-crash-nonpos-iters-or-jitter-overflow-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((adm? (cf-jbool (cf-jref st "reportAdmitted")))
           (wu   (cf-jint (cf-jref st "warmupIters")))
           (ti   (cf-jint (cf-jref st "timedIters")))
           (jp   (cf-jint (cf-jref st "jitterPct")))
           (wid  (cf-jint (cf-jref st "weightsId")))
           (kv   (cf-jint (cf-jref st "kvToks")))
           (fx   (%get-bridge-fixture!))
           (spec (vector-ref fx 0))
           (rep  (vector-ref fx 1))
           (rej  (vector-ref fx 2))
           (adpt (vector-ref fx 3))
           (mach (vector-ref fx 4)))
      (cf-assert-true! "replay-iters-valid" (and (fx>= wu 0) (fx>= ti 1)))
      (cf-assert-true! "replay-hotswap-domain" (and (fx>= jp 0) (fx<= jp 100) (fx>= wid 1) (fx>= kv 0)))
      (if adm?
        (let ((cap (%make-mock-quiescent-cap mach)))
          (with-quiescent-catalog-capability cap
            (lambda ()
              (let* ((coord (quiescent-cap-make-coordinator initial-machine: mach))
                     (hr    (hotswap-crucible-adaptation-at-quiescent-epoch!
                              coord adpt
                              host-jitter-pct: jp
                              producer-weights-id: wid
                              kv-token-count: kv)))
                (cf-assert-true! "replay-hotswap-valid" (crucible-hotswap-receipt-valid? hr))
                (cf-assert-true! "replay-hotswap-admitted" (.@ hr admitted?))))))
        (let-values (((ok? reason) (try-crystallize-crucible->machine-profile spec rej)))
          (cf-assert-false! "replay-rej-not-ok" ok?)
          (cf-assert-eq! "replay-rej-reason" reason 'formal-gate-rejected)))))

  boundary-check!:
  (lambda ()
    (let* ((fx   (%get-bridge-fixture!))
           (spec (vector-ref fx 0))
           (rep  (vector-ref fx 1))
           (rej  (vector-ref fx 2))
           (adpt (vector-ref fx 3))
           (mach (vector-ref fx 4)))
      ;; 1. Hardware extraction & overlay synthesis
      (let ((hw1 (crucible-hardware-from-machine 'macos-apple-pro))
            (hw2 (crucible-hardware-from-machine mach))
            (ov  (crucible-report->platform-dynamic-overlay rep
                   hardware-patch: (hash ("gpu-cores" 20))
                   models-patch:   (hash ("ctx" 4096))))
            (ovj (crucible-report->platform-dynamic-overlay-json rep)))
        (cf-assert-true! "hw-from-sym" (object? hw1))
        (cf-assert-true! "hw-from-mach" (object? hw2))
        (cf-assert-true! "overlay-table" (hash-table? ov))
        (cf-assert-true! "overlay-has-hw" (hash-key? ov "hardware"))
        (cf-assert-true! "overlay-has-models" (hash-key? ov "models"))
        (cf-assert-true! "overlay-json-nonempty" (and (string? ovj) (fx> (string-length ovj) 0))))

      ;; 2. Bug-fix: non-contract report returns (values #f 'invalid-crucible-report) without crashing!
      (let-values (((ok1 r1) (try-crystallize-crucible->machine-profile spec #f)))
        (cf-assert-false! "try-cryst-false-not-ok" ok1)
        (cf-assert-eq! "try-cryst-false-reason" r1 'invalid-crucible-report))
      (let-values (((ok2 r2) (try-crystallize-crucible->machine-profile spec 'not-a-report)))
        (cf-assert-false! "try-cryst-sym-not-ok" ok2)
        (cf-assert-eq! "try-cryst-sym-reason" r2 'invalid-crucible-report))
      (let-values (((ok3 r3) (try-crystallize-crucible->machine-profile spec rej)))
        (cf-assert-false! "try-cryst-rej-not-ok" ok3)
        (cf-assert-eq! "try-cryst-rej-reason" r3 'formal-gate-rejected))

      ;; 3. Valid crystallization & with-crucible-adapted-machine
      (let ((adapted (crystallize-crucible->machine-profile spec rep)))
        (cf-assert-true! "cryst-adapted-valid" (element? MachineProfileContract adapted)))
      (let ((got (with-crucible-adapted-machine spec rep (lambda (m) (.@ m platform-id)))))
        (cf-assert-eq! "with-adapted-plat" got 'macos-apple-pro))
      (cf-assert-rejects! "with-adapted-nonproc-rej"
        (lambda () (with-crucible-adapted-machine spec rep 'not-a-thunk)))

      ;; 4. Overlay fail-closed rejections (non-admitted report, NaN cal, non-table patch)
      (cf-assert-rejects! "overlay-rej-report"
        (lambda () (crucible-report->platform-dynamic-overlay rej)))
      (cf-assert-rejects! "overlay-non-obj-report"
        (lambda () (crucible-report->platform-dynamic-overlay #f)))
      (cf-assert-rejects! "overlay-nan-cal"
        (lambda ()
          (crucible-report->platform-dynamic-overlay
            rep base-calibration: (make-tile-solver-calibration +nan.0 1.0 1.0))))
      (cf-assert-rejects! "overlay-bad-hw-patch"
        (lambda () (crucible-report->platform-dynamic-overlay rep hardware-patch: "bad")))
      (cf-assert-rejects! "overlay-bad-mod-patch"
        (lambda () (crucible-report->platform-dynamic-overlay rep models-patch: 42)))

      ;; 5. Timing & receipt validators + artifact digest
      (cf-assert-true! "adpt-receipt-valid" (platform-adaptation-receipt-valid? adpt))
      (cf-assert-false! "adpt-receipt-false-invalid" (platform-adaptation-receipt-valid? #f))
      (cf-assert-true! "digest-nonempty"
        (and (string? (crucible-adaptation-artifact-digest adpt))
             (fx> (string-length (crucible-adaptation-artifact-digest adpt)) 10)))
      (cf-assert-rejects! "digest-bad-adpt"
        (lambda () (crucible-adaptation-artifact-digest #f)))
      (cf-assert-rejects! "run-neg-warmup"
        (lambda () (run-crucible-platform-adaptation! spec warmup-iters: -1)))
      (cf-assert-rejects! "run-zero-iters"
        (lambda () (run-crucible-platform-adaptation! spec timed-iters: 0)))
      (cf-assert-rejects! "run-empty-path"
        (lambda () (run-crucible-platform-adaptation! spec crystallize-path: "")))

      ;; 6. Quiescent hotswap domain bounds & receipt validation
      (let ((cap (%make-mock-quiescent-cap mach)))
        (with-quiescent-catalog-capability cap
          (lambda ()
            (let ((coord (quiescent-cap-make-coordinator initial-machine: mach)))
              (let ((hr (hotswap-crucible-adaptation-at-quiescent-epoch! coord adpt)))
                (cf-assert-true! "hotswap-rcpt-valid" (crucible-hotswap-receipt-valid? hr))
                (cf-assert-false! "hotswap-rcpt-false-invalid" (crucible-hotswap-receipt-valid? #f)))
              (cf-assert-rejects! "hotswap-bad-coord"
                (lambda () (hotswap-crucible-adaptation-at-quiescent-epoch! 'bad coord)))
              (cf-assert-rejects! "hotswap-bad-adpt"
                (lambda () (hotswap-crucible-adaptation-at-quiescent-epoch! coord 'bad)))
              (cf-assert-rejects! "hotswap-jitter-neg"
                (lambda () (hotswap-crucible-adaptation-at-quiescent-epoch! coord adpt host-jitter-pct: -1)))
              (cf-assert-rejects! "hotswap-jitter-101"
                (lambda () (hotswap-crucible-adaptation-at-quiescent-epoch! coord adpt host-jitter-pct: 101)))
              (cf-assert-rejects! "hotswap-expgen-neg"
                (lambda () (hotswap-crucible-adaptation-at-quiescent-epoch! coord adpt expected-base-gen: -1)))
              (cf-assert-rejects! "hotswap-weights-0"
                (lambda () (hotswap-crucible-adaptation-at-quiescent-epoch! coord adpt producer-weights-id: 0)))
              (cf-assert-rejects! "hotswap-kv-neg"
                (lambda () (hotswap-crucible-adaptation-at-quiescent-epoch! coord adpt kv-token-count: -1)))
              (cf-assert-rejects! "run-and-hotswap-bad-coord"
                (lambda () (run-and-hotswap-crucible-platform! 'bad spec)))))))))

  worker-setup:
  (lambda () (%get-bridge-fixture!))

  worker-step!:
  (lambda (fx _w _i)
    (let ((spec (vector-ref fx 0))
          (rep  (vector-ref fx 1))
          (adpt (vector-ref fx 3)))
      (cf-assert-true! "conc-adpt-valid" (platform-adaptation-receipt-valid? adpt))
      (cf-assert-true! "conc-digest-str" (string? (crucible-adaptation-artifact-digest adpt)))
      (cf-assert-true! "conc-overlay-str" (string? (crucible-report->platform-dynamic-overlay-json rep)))
      (let-values (((ok? r) (try-crystallize-crucible->machine-profile spec #f)))
        (cf-assert-false! "conc-invalid-report-safe" ok?)
        (cf-assert-eq! "conc-invalid-report-tag" r 'invalid-crucible-report))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((wu  (cf-jint (cf-jref final-st "warmupIters")))
          (ti  (cf-jint (cf-jref final-st "timedIters")))
          (jp  (cf-jint (cf-jref final-st "jitterPct")))
          (wid (cf-jint (cf-jref final-st "weightsId")))
          (kv  (cf-jint (cf-jref final-st "kvToks")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved")))
          (fx  (%get-bridge-fixture!)))
      (when (or us (fx< wu 0) (fx< ti 1) (fx< jp 0) (fx> jp 100) (fx< wid 1) (fx< kv 0))
        (let ((spec (vector-ref fx 0))
              (adpt (vector-ref fx 3))
              (mach (vector-ref fx 4)))
          (let-values (((ok? reason) (try-crystallize-crucible->machine-profile spec #f)))
            (cf-assert-false! "attack-bad-report-rejected" ok?)
            (cf-assert-eq! "attack-bad-report-reason" reason 'invalid-crucible-report))
          (cf-assert-rejects! "attack-bad-iters"
            (lambda () (run-crucible-platform-adaptation! spec warmup-iters: wu timed-iters: ti)))
          (let ((cap (%make-mock-quiescent-cap mach)))
            (with-quiescent-catalog-capability cap
              (lambda ()
                (let ((coord (quiescent-cap-make-coordinator initial-machine: mach)))
                  (cf-assert-rejects! "attack-bad-hotswap-domain"
                    (lambda ()
                      (hotswap-crucible-adaptation-at-quiescent-epoch!
                        coord adpt
                        host-jitter-pct: jp
                        producer-weights-id: wid
                        kv-token-count: kv))))))))))))

(def (main . args)
  (conformance-funflow-main! CruciblePlatformBridgeSpec. args))
