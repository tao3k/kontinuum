;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/wave-timing.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/hardware-timing
        :tao3k/kontinuum/kernel/tile-crucible/wave-boundary
        :tao3k/kontinuum/kernel/tile-crucible/wave-timing)

(include "conformance-funflow-runner.ss")

(.def (KernelTileCrucibleWaveTimingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-tile-crucible-wave-timing-safety"
  source-path:          "kernel/tile-crucible/wave-timing.ss"
  boundary-probe-id:    "kernel-tile-crucible-wave-timing-safety:bounds"
  concurrency-probe-id: "kernel-tile-crucible-wave-timing-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed O(1) preset & sync-mode validators
    (cf-assert-true!  "sealed"    (wave-timing-sealed?))
    (cf-assert-eq!    "pcnt-6"    (wave-timing-preset-count) 6)
    (for-each (lambda (m) (cf-assert-true! "mode-ok" (wave-timing-sync-mode-valid? m)))
              '(fused-in-register tile-lamport-overlap completion-drain anti-preempt-delayed))
    (cf-assert-false! "mode-bad"  (wave-timing-sync-mode-valid? 'async-bogus))
    (cf-assert-false! "mode-int"  (wave-timing-sync-mode-valid? 7))

    ;; 2. All 6 presets resolve via O(1) LUT (string, symbol, aliases) + invalid -> #f
    (for-each (lambda (id)
                (cf-assert-true! "p-str" (not (not (resolve-wave-timing-preset id))))
                (cf-assert-true! "p-sym" (not (not (resolve-wave-timing-preset (string->symbol id))))))
              +wave-timing-preset-ids+)
    (cf-assert-eq!    "p-alias"   (.@ (resolve-wave-timing-preset "gdn-cow") wave-id)
                                  'recurrent-gdn-cow-state-evolution-wave)
    (cf-assert-false! "p-unk"     (resolve-wave-timing-preset "no-such-preset"))
    (cf-assert-false! "p-num"     (resolve-wave-timing-preset 123))

    ;; 3. Invalid parameter & dimension fail-closed rejections
    (let ((act (make-deterministic-mock-tape-actuator)))
      (cf-assert-true! "rej-neg-warm"
        (cf-rejects-error? (lambda ()
          (measure-operator-wave-boundary! DefaultDecodeSubgraphWaveSpec. 'completion-drain
            actuator: act warmup-iters: -1 timed-iters: 1))))
      (cf-assert-true! "rej-zero-it"
        (cf-rejects-error? (lambda ()
          (measure-operator-wave-boundary! DefaultDecodeSubgraphWaveSpec. 'completion-drain
            actuator: act warmup-iters: 0 timed-iters: 0))))
      (cf-assert-true! "rej-zero-rot"
        (cf-rejects-error? (lambda ()
          (measure-operator-wave-boundary! DefaultDecodeSubgraphWaveSpec. 'completion-drain
            actuator: act warmup-iters: 0 timed-iters: 1 max-rot: 0))))
      (cf-assert-true! "rej-zero-dim"
        (cf-rejects-error? (lambda ()
          (measure-operator-wave-boundary! (.cc DefaultDecodeSubgraphWaveSpec. batch-m: 0)
            'completion-drain actuator: act warmup-iters: 0 timed-iters: 1))))
      (cf-assert-true! "rej-empty-modes"
        (cf-rejects-error? (lambda ()
          (compare-wave-boundary-modes! DefaultDecodeSubgraphWaveSpec.
            actuator: act modes: '() warmup-iters: 0 timed-iters: 1))))

      ;; 4. Unhealthy actuator & readback-failure rejection (`rc <= 0`)
      (let* ((unhealthy (.cc act is-healthy: (lambda () 0)))
             (bad-rb    (.cc act buf-xfer!: (lambda (bid off v len is-w)
                                              (if (fx= is-w 0)
                                                0
                                                ((.@ act buf-xfer!) bid off v len is-w)))))
             (r-unh (measure-operator-wave-boundary! DefaultDecodeSubgraphWaveSpec. 'completion-drain
                      actuator: unhealthy warmup-iters: 0 timed-iters: 1 max-rot: 1))
             (r-brb (measure-operator-wave-boundary! DefaultDecodeSubgraphWaveSpec. 'completion-drain
                      actuator: bad-rb warmup-iters: 0 timed-iters: 1 max-rot: 1)))
        (cf-assert-false! "unh-rej"   (.@ r-unh admitted?))
        (cf-assert-eq!    "unh-why"   (.@ r-unh reason) 'hardware-actuator-unavailable)
        (cf-assert-false! "brb-rej"   (.@ r-brb admitted?))
        (cf-assert-eq!    "brb-why"   (.@ r-brb reason) 'numerical-or-cow-canary-fault))

      ;; 5. Full 4-mode sweep on DefaultDecodeSubgraphWaveSpec. + anti-preempt tape check + CoW preset
      (let* ((seen-w0 0)
             (spy-act (.cc act dispatch-ns!:
                        (lambda (tape nslots niters)
                          (when (fx> (u32vector-length tape) 0)
                            (set! seen-w0 (u32vector-ref tape 0)))
                          ((.@ act dispatch-ns!) tape nslots niters))))
             (r-ap (measure-operator-wave-boundary! DefaultDecodeSubgraphWaveSpec. 'anti-preempt-delayed
                     actuator: spy-act warmup-iters: 0 timed-iters: 1 max-rot: 1))
             (rep  (compare-wave-boundary-modes! DefaultDecodeSubgraphWaveSpec.
                     actuator: act warmup-iters: 1 timed-iters: 1 max-rot: 1))
             (ov-r (compare-wave-boundary-modes! DefaultDecodeSubgraphWaveSpec.
                     actuator: act modes: '(tile-lamport-overlap) warmup-iters: 0 timed-iters: 1 max-rot: 1))
             (ov-bl (hash-ref (wave-boundary-receipt->hash (.@ ov-r priced-boundary-receipt)) "boundary_ledger"))
             (hsh  (wave-boundary-comparison->hash rep))
             (js   (wave-boundary-comparison->json rep))
             (cowr (measure-operator-wave-boundary! RecurrentGdnCowEvolutionWaveSpec. 'tile-lamport-overlap
                     actuator: act warmup-iters: 0 timed-iters: 1 max-rot: 1))
             (rh   (wave-single-mode-receipt->hash cowr)))
        (cf-assert-true! "ap-adm"      (.@ r-ap admitted?))
        (cf-assert-true! "ap-tape-nz"  (fx> seen-w0 0))
        (cf-assert-true! "ov-ntiles-8"
          (< (hash-ref ov-bl "handoff_wait_us")
             (* 0.25 (hash-ref ov-bl "producer_work_us"))))
        (cf-assert-true! "rep-healthy" (.@ rep hardware-healthy?))
        (cf-assert-eq!   "rep-modes-4" (length (.@ rep mode-receipts)) 4)
        (cf-assert-true! "rep-win-ok"  (wave-timing-sync-mode-valid? (.@ rep winner-sync-mode)))
        (cf-assert-true! "rep-spd"     (>= (.@ rep speedup-vs-drain) 1.0))
        (cf-assert-true! "rep-hash"    (hash-table? hsh))
        (cf-assert-true! "rep-json"    (and (string? js) (fx> (string-length js) 100)))
        (cf-assert-true! "cow-adm"     (.@ cowr admitted?))
        (cf-assert-true! "cow-intact"  (.@ cowr cow-parent-intact?))
        (cf-assert-eq!   "cow-ops-2"   (.@ cowr ops-per-wave) 2)
        (cf-assert-true! "cow-up-pos"  (> (.@ cowr uploaded-bytes) 0))
        (cf-assert-true! "cow-hash"    (hash-table? rh)))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((act (make-deterministic-mock-tape-actuator))
           (r   (measure-operator-wave-boundary! DefaultDecodeSubgraphWaveSpec. 'fused-in-register
                  actuator: act warmup-iters: 0 timed-iters: 1 max-rot: 1)))
      (cf-assert-true! "p8-sealed" (wave-timing-sealed?))
      (cf-assert-true! "p8-adm"    (.@ r admitted?))
      (cf-assert-true! "p8-cow"    (.@ r cow-parent-intact?))))

  check-state!:
  (lambda (st tag)
    (let ((pcnt  (cf-state-int st "presetCount"))
          (bad?  (cf-state-bool st "badIterOrReadbackAdmitted"))
          (seal? (cf-state-bool st "waveTimingSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":presets") pcnt 6)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (wave-timing-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! KernelTileCrucibleWaveTimingSafetySpec. args))
