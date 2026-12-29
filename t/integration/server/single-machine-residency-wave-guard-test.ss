;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Machine Residency Wave Guard, Desktop Anti-Stutter Throttling,
;;; RAII `'primary-gen` Borrow Pinning, Zero-GPU Critical-Pressure Immunity,
;;; and 12-Core Actor-Fanout Pressure-Storm / Track-Switch Integration & Spec Suite.

(export single-machine-residency-wave-guard-test
        single-machine-residency-wave-guard-spec-test)

(import :std/test
        :std/io
        :std/interface
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/lease/host-os-probe
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/residency-guard/dual-track-residency-plan
        :tao3k/kontinuum/runtime/residency/features/residency-guard/single-active-track-switcher
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/store
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/runtime/epistemic-collapse/features/kbp-bilinear-decoder/decoder
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/substrate-wave-actuator
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
        :tao3k/kontinuum/server/actor-protocol/serving-convergence-actor
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/http-plane/epistemic-cascade-router
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler)

;; ============================================================================
;; Helpers: In-Memory SSE Sink & Controlled Single-Machine Floor Fixture
;; ============================================================================

(defstruct rwg-mem-sink
  ((chunks-rev : :list))
  final: #t)

(def (%rwg-sink-write (s : rwg-mem-sink) (u8 : :u8vector) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let* ((n (fxmax 0 (fx- hi lo))) (c (make-u8vector n 0)))
    (when (fx> n 0)
      (subu8vector-move! u8 lo hi c 0)
      (set! (rwg-mem-sink-chunks-rev s) (cons c (rwg-mem-sink-chunks-rev s))))
    n))

(def (%rwg-sink-close (_s : rwg-mem-sink)) => :void (void))

(implement Writer rwg-mem-sink
  (write %rwg-sink-write)
  (close %rwg-sink-close))

(def (make-rwg-mem-bw)
  (let* ((raw (make-rwg-mem-sink '()))
         (bw  (open-buffered-writer (Writer raw) 4096)))
    (values bw raw)))

(def (rwg-mem-sink->string (raw : rwg-mem-sink)) => :string
  (let* ((cs (reverse (rwg-mem-sink-chunks-rev raw)))
         (tot (let lp ((xs cs) (acc 0))
                (if (null? xs) acc (lp (cdr xs) (fx+ acc (u8vector-length (:- (car xs) :u8vector)))))))
         (out (make-u8vector tot 0)))
    (let lp ((xs cs) (off 0))
      (when (pair? xs)
        (let* ((c (:- (car xs) :u8vector)) (n (u8vector-length c)))
          (subu8vector-move! c 0 n out off)
          (lp (cdr xs) (fx+ off n)))))
    (utf8->string out)))

(def (make-test-single-machine-floor (total-mib : :fixnum := 32768)
                                     (avail-mib : :fixnum := 22000))
  (let* ((fg (make-memory-floor-governor
               total-mib SingleMachineFiveGigFloorPolicy. live-avail-mib: avail-mib))
         (spec (derive-streaming-model-floor-spec 'primary-gen 2048 256 32 4
                                                  (memory-floor-gov-effective-floor-mib fg)))
         (ver  (floor-governor-admit-model! fg spec))
         (sw   (make-single-active-track-switcher fg)))
    (unless (floor-admission-verdict-admitted? ver)
      (error "test floor failed to admit primary-gen" (floor-admission-verdict-reason ver)))
    (track-switcher-register-track! sw 'primary-gen 'primary (lambda () #t) (lambda () #t) #f #t)
    (values fg sw)))

;; ============================================================================
;; Std.Testing O(1) Complexity & Antitone Property Spec
;; ============================================================================

(define-algorithm-spec SingleMachineResidencyWaveGuardSpec. [AlgorithmVerificationSpec.]
  (engine: SubstrateEngine.)
  (feature: 'live-substrate-convergence-kernel)

  (properties
    (property "pressure-budget-is-antitone-and-fail-closed-below-os-reserve" (spec)
      (trials: 32)
      (seed: 20261215)
      ((bh (gen-fixnum-range 1 16))
       (bg (gen-fixnum-range 1 16))
       (bv (gen-fixnum-range 4000 20000)))
      (let ((bn (residency-wave-guard-compute-budget 'nominal  20000 8192 'active bh bg bv))
            (bw (residency-wave-guard-compute-budget 'warn     12000 8192 'active bh bg bv))
            (bc (residency-wave-guard-compute-budget 'critical 20000 8192 'active bh bg bv))
            (bl (residency-wave-guard-compute-budget 'nominal   4096 8192 'active bh bg bv))
            (bhb (residency-wave-guard-compute-budget 'nominal 20000 8192 'hibernated bh bg bv)))
        (and (residency-wave-budget-admit-gpu-wave? bn)
             (residency-wave-budget-admit-gpu-wave? bw)
             (fx<= (residency-wave-budget-max-holes bw) (fxmin bh 2))
             (fx<= (residency-wave-budget-max-gamma bw) (fxmin bg 2))
             (fx<= (residency-wave-budget-vsync-cap-us bw) (fxmin bv 8000))
             (not (residency-wave-budget-allow-lane-b? bw))
             (residency-wave-budget-yield-on-exceed? bw)
             (not (residency-wave-budget-admit-gpu-wave? bc))
             (not (residency-wave-budget-admit-gpu-wave? bl))
             (not (residency-wave-budget-admit-gpu-wave? bhb))))))

  (complexity
    (law "residency-budget-computation-is-O-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) 1)
      (op: (_st _n)
        (let lp ((i 0) (acc 0))
          (if (##fx>= i 128)
            acc
            (let ((b (residency-wave-guard-compute-budget 'warn 12000 8192 'active 8 8 12000)))
              (lp (##fx+ i 1) (##fx+ acc (residency-wave-budget-max-holes b))))))))))

(define-algorithm-test-suite single-machine-residency-wave-guard-spec-test
  "SingleMachineResidencyWaveGuardSpec Antitone & O(1) Law"
  SingleMachineResidencyWaveGuardSpec.)

;; ============================================================================
;; Main Adversarial Residency & Anti-Stutter Integration Test Suite
;; ============================================================================

(def single-machine-residency-wave-guard-test
  (test-suite "Single-Machine Real-Weight Residency Wave Guard & Anti-Stutter Protection"

    (test-case "1. RAII 'primary-gen borrow blocks concurrent hibernation & releases exact-once on exception"
      (reset-memory-governor!)
      (reset-residency-wave-guard-metrics!)
      (let-values (((fg sw) (make-test-single-machine-floor 32768 22000)))
        (with-cleanup-fast
          (begin
            (residency-wave-guard-attach-floor-governor! #f)
            (memory-governor-attach-floor-governor! #f)
            (track-switcher-close! sw)
            (floor-governor-close! fg))
          (residency-wave-guard-attach-floor-governor! fg 'primary-gen sw)
          (memory-governor-attach-floor-governor! fg)
          ;; Inside active GPU wave: borrow == 1 AND track hibernation MUST be blocked!
          (let ((inner-borrows 0)
                (hib-ok? #t)
                (hib-rsn 'none))
            (check
              (residency-wave-guard-execute!
                (lambda ()
                  (set! inner-borrows (floor-governor-model-borrows fg 'primary-gen))
                  (let-values (((ok? rsn) (track-switcher-hibernate-active! sw)))
                    (set! hib-ok? ok?)
                    (set! hib-rsn rsn))
                  'wave-ok)
                (lambda (r) (list 'denied r)))
              => 'wave-ok)
            (check inner-borrows => 1)
            (check hib-ok? => #f)
            (check hib-rsn => 'outgoing-track-borrowed)
            (check (floor-governor-model-borrows fg 'primary-gen) => 0))
          ;; Exception mid-wave MUST still release borrow exact-once (`with-cleanup-fast`)!
          (let ((caught #f))
            (with-catch
              (lambda (e) (set! caught e))
              (lambda ()
                (residency-wave-guard-execute!
                  (lambda () (raise 'metal-cmdbuf-err))
                  (lambda (_r) 'denied))))
            (check caught => 'metal-cmdbuf-err)
            (check (floor-governor-model-borrows fg 'primary-gen) => 0))
          ;; Now that borrows == 0, hibernation succeeds AND subsequent GPU wave fails closed!
          (let-values (((ok? rsn) (track-switcher-hibernate-active! sw)))
            (check ok? => #t)
            (check rsn => 'hibernated))
          (let ((ran? #f))
            (let ((out (residency-wave-guard-execute!
                         (lambda () (set! ran? #t) 'bad)
                         (lambda (r) (list 'denied r)))))
              (check ran? => #f)
              (check (car out) => 'denied))))))

    (test-case "2. Critical host RAM spike blocks Tier 2-4 & guarded real-weight actuators while Tier 0/1 stay alive"
      (reset-memory-governor!)
      (reset-residency-wave-guard-metrics!)
      (reset-http-epistemic-cascade-telemetry!)
      (let-values (((fg sw) (make-test-single-machine-floor 32768 22000)))
        (let* ((conv-sup (start-serving-convergence-supervisor!))
               (br       (serving-convergence-supervisor-bridge conv-sup))
               (wf-sup   (serving-convergence-supervisor-bitplane-fw-sup conv-sup))
               (gpu-calls (make-atomic-fxbox 0))
               (raw-wave-act
                (make-closure-wave-actuator-iface
                  (lambda (_s _sn _d _dn _m)
                    (atomic-fxbox-fetch-add! gpu-calls 1 (memory-order relaxed))
                    (vector 0 -1 0 #f 2048))))
               (raw-batch-act
                (make-closure-batched-wave-actuator-iface
                  (lambda (_h _s _sl _d _dl _cm bn _mf)
                    (atomic-fxbox-fetch-add! gpu-calls 1 (memory-order relaxed))
                    (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 1024))))
               (g-wave-act  (wrap-residency-guarded-wave-actuator raw-wave-act fg 'primary-gen))
               (g-batch-act (wrap-residency-guarded-batched-actuator raw-batch-act fg 'primary-gen))
               (w-msb (f32vector 4.0 0.0 0.0 0.0  0.0 0.5 0.0 0.0  0.0 0.0 0.2 0.0  0.0 0.0 0.0 0.1))
               (w-lsb (make-f32vector 16 0.0))
               (x-vec (f32vector 1.0 1.0 1.0 1.0))
               (vocab (vector "alpha" "beta" "gamma" "delta")))
          (let-values (((raw-dec _r) (make-bilinear-kbp-progressive-decoder-iface
                                       w-msb w-lsb x-vec 4 4 vocab 2560 2048 cache-cap: 8)))
            (let ((g-dec (wrap-residency-guarded-kbp-decoder raw-dec fg 'primary-gen)))
              (with-cleanup-fast
                (begin
                  (stop-serving-convergence-supervisor! conv-sup)
                  (residency-wave-guard-attach-floor-governor! #f)
                  (memory-governor-attach-floor-governor! #f)
                  (track-switcher-close! sw)
                  (floor-governor-close! fg))
                (residency-wave-guard-attach-floor-governor! fg 'primary-gen)
                (memory-governor-attach-floor-governor! fg)
                ;; Seed Tier-1 complete symbolic fast-weight before pressure spike
                (let* ((p1 "zero-gpu-critical-rescue-prompt")
                       (r1 (make-symbolic-fast-weight-rule
                             "rwg-t1-rule" 'coding-edit (list p1) '() "def safe(): return 1"
                             2 1 2 1 1 0 (make-atomic-fxbox 0))))
                  (bitplane-fw-supervisor-distill-rule! wf-sup r1 1 2 #t)
                  ;; Trigger CRITICAL macOS host memory drop (2 GiB avail < 8+ GiB OS reserve!)
                  (floor-governor-update-telemetry! fg 2048 'critical)
                  (check (memory-governor-admit-allowed?) => #f)
                  ;; Guarded WaveActuator & BatchedWaveActuator MUST NOT touch inner GPU!
                  (let ((v1 (using (a g-wave-act :- WaveActuatorIface)
                              (a.exec-coalesced-wave! (make-s32vector 1 0) 0 (make-s32vector 1 0) 0 #f)))
                        (v2 (using (b g-batch-act :- BatchedWaveActuatorIface)
                              (b.exec-batched-mcone-wave! (make-s32vector 1 0) (vector (make-s32vector 1 0))
                                (make-s32vector 1 0) (vector (make-s32vector 1 0)) (make-s32vector 1 0)
                                (make-s64vector 1 1) 1 (vector #f)))))
                    (check (vector-ref v1 1) => -1)
                    (check (vector-ref v2 1) => 0)
                    (check (atomic-fxbox-ref gpu-calls (memory-order acquire)) => 0))
                  ;; Tier-4 cold convergence turn MUST fail closed with 0 GPU waves & 0 DONE!
                  (let-values (((em-if _em-raw) (make-sync-buffer-span-emitter-iface)))
                    (let* ((treq4 (make-serving-convergence-turn-request
                                    "crit-t4" "qwen-435b" #t "cold-gpu-prompt" 'cold-novelty
                                    1 #t #t 2 em-if #f #f g-dec g-wave-act g-batch-act
                                    (lambda (_t) "x") '(-1) (s64vector 4 200 100 1) 20000000 #t))
                           (rc4   (execute-serving-convergence-turn-direct! conv-sup treq4)))
                      (check (serving-convergence-turn-receipt-status rc4) => 'aborted-residency-pressure)
                      (check (serving-convergence-turn-receipt-gpu-waves rc4) => 0)
                      (check (serving-convergence-turn-receipt-done-emitted-count rc4) => 0)
                      (check (serving-convergence-turn-receipt-refinement-ok? rc4) => #t)
                      (check (serving-convergence-turn-receipt-lease-conserved? rc4) => #t)
                      (check (atomic-fxbox-ref gpu-calls (memory-order acquire)) => 0)))
                  ;; MEANWHILE, Tier-1 zero-GPU fast-weight STILL SERVES cleanly under CRITICAL pressure!
                  (let-values (((em-if1 _em-raw1) (make-sync-buffer-span-emitter-iface)))
                    (let* ((treq1 (make-serving-convergence-turn-request
                                    "crit-t1" "qwen-435b" #t p1 'coding-edit
                                    1 #t #f 16 em-if1 #f #f g-dec g-wave-act g-batch-act
                                    (lambda (_t) "") '(-1) (s64vector 4 200 100 1) 20000000 #t))
                           (rc1   (execute-serving-convergence-turn-direct! conv-sup treq1)))
                      (check (serving-convergence-turn-receipt-status rc1) => 'ok)
                      (check (serving-convergence-turn-receipt-tier-served rc1) => 'tier-1-fastweight-full)
                      (check (serving-convergence-turn-receipt-gpu-waves rc1) => 0)
                      (check (serving-convergence-turn-receipt-output-text rc1) => "def safe(): return 1")))
                  ;; HTTP zero-GPU rescue path serves Tier-1 hit while rejecting GPU-needing cold prompt!
                  (let-values (((bw-ok raw-ok) (make-rwg-mem-bw)))
                    (let ((hit-obj  (hash ("messages" (list (hash ("role" "user") ("content" p1))))
                                          ("temperature" 0.0) ("stream" #t)))
                          (miss-obj (hash ("messages" (list (hash ("role" "user") ("content" "unseen cold prompt"))))
                                          ("temperature" 0.0) ("stream" #t))))
                      (check (serve-openai-zero-gpu-under-pressure-core!
                               hit-obj bw-ok #t "qwen-435b"
                               (lambda (ps) (bitplane-fw-supervisor-match-fastweight wf-sup ps 'any))
                               make-sse-span-emitter-iface sse-emitter-flushed-watermark
                               (lambda (w) w))
                             => #t)
                      (check (string-contains? (rwg-mem-sink->string raw-ok) "def safe(): return 1") => #t)
                      (check (serve-openai-zero-gpu-under-pressure-core!
                               miss-obj bw-ok #t "qwen-435b"
                               (lambda (ps) (bitplane-fw-supervisor-match-fastweight wf-sup ps 'any))
                               make-sse-span-emitter-iface sse-emitter-flushed-watermark
                               (lambda (w) w))
                             => #f)))
                  (let ((m (residency-wave-guard-metrics)))
                    (check (fx> (cdr (assq 'denials-pressure m)) 0) => #t)
                    (check (fx> (cdr (assq 'zero-gpu-pressure-saves m)) 0) => #t)
                    (check (cdr (assq 'active-borrows m)) => 0)))))))))

    (test-case "3. Desktop anti-stutter 'warn pressure clamps gamma, pauses Lane-B, and yields on VSync overrun"
      (reset-memory-governor!)
      (reset-residency-wave-guard-metrics!)
      ;; Boot cleanly at nominal 22 GiB free (admits primary-gen), then drop to 12 GiB 'warn!
      (let-values (((fg sw) (make-test-single-machine-floor 32768 22000)))
        (with-cleanup-fast
          (begin
            (residency-wave-guard-attach-floor-governor! #f)
            (memory-governor-attach-floor-governor! #f)
            (track-switcher-close! sw)
            (floor-governor-close! fg))
          (residency-wave-guard-attach-floor-governor! fg 'primary-gen sw)
          (memory-governor-attach-floor-governor! fg)
          (floor-governor-update-telemetry! fg 12000 'warn)
          (let ((b (residency-wave-guard-snapshot-budget 8 8 12000)))
            (check (residency-wave-budget-pressure b) => 'warn)
            (check (residency-wave-budget-max-holes b) => 2)
            (check (residency-wave-budget-max-gamma b) => 2)
            (check (residency-wave-budget-vsync-cap-us b) => 8000)
            (check (residency-wave-budget-allow-lane-b? b) => #f)
            (check (residency-wave-budget-yield-on-exceed? b) => #t))
          ;; Guarded wave actuator MUST clamp caller's draft-n=8 down to 2 under 'warn!
          (let* ((seen-dn (make-atomic-box -1))
                 (raw-act (make-closure-wave-actuator-iface
                            (lambda (_s _sn _d dn _m)
                              (atomic-box-set! seen-dn dn)
                              (vector 0 -1 0 #f 0))))
                 (g-act   (wrap-residency-guarded-wave-actuator raw-act fg 'primary-gen)))
            (using (a g-act :- WaveActuatorIface)
              (a.exec-coalesced-wave! (make-s32vector 1 0) 0 (make-s32vector 8 0) 8 #f))
            (check (atomic-box-ref seen-dn) => 2))
          ;; VSync overrun (`base-vsync-us = 0`) triggers cooperative `(thread-yield!)`!
          (residency-wave-guard-execute! (lambda () 'ok) (lambda (_r) 'denied) fg 'primary-gen 0)
          (let ((m (residency-wave-guard-metrics)))
            (check (fx> (cdr (assq 'warn-throttled-waves m)) 0) => #t)
            (check (fx> (cdr (assq 'vsync-yields m)) 0) => #t)))))

    (test-case "4. Dynamic-NCPU Actor-Fanout concurrent pressure-storm, track-switch & exception chaos conserves borrows"
      (reset-memory-governor!)
      (reset-residency-wave-guard-metrics!)
      (let-values (((fg sw) (make-test-single-machine-floor 32768 22000)))
        (with-cleanup-fast
          (begin
            (residency-wave-guard-attach-floor-governor! #f)
            (memory-governor-attach-floor-governor! #f)
            (track-switcher-close! sw)
            (floor-governor-close! fg))
          (residency-wave-guard-attach-floor-governor! fg 'primary-gen sw)
          (memory-governor-attach-floor-governor! fg)
          (let* ((ncpu  (fxmax 2 (##current-vm-processor-count)))
                 (use-after-hib-b (make-atomic-fxbox 0))
                 (done-workers-b  (make-atomic-fxbox 0))
                 (chaos-started-b (make-atomic-fxbox 0))
                 ;; Start chaos oscillator first and keep oscillating while workers run
                 (chaos-thread
                  (spawn
                    (lambda ()
                      (floor-governor-update-telemetry! fg 2048 'critical)
                      (atomic-fxbox-set! chaos-started-b 1 (memory-order release))
                      (let loop ((k 0))
                        (when (or (fx< k 120)
                                  (fx< (atomic-fxbox-ref done-workers-b (memory-order acquire)) ncpu))
                          (case (fxmodulo k 4)
                            ((0) (floor-governor-update-telemetry! fg 22000 'nominal))
                            ((1) (floor-governor-update-telemetry! fg 12000 'warn))
                            ((2) (floor-governor-update-telemetry! fg 2048  'critical))
                            (else (floor-governor-update-telemetry! fg 22000 'nominal)))
                          (thread-yield!)
                          (when (fx< k 4000)
                            (loop (fx+ k 1))))))))
                 (_wait
                  (let spin ()
                    (when (fx= (atomic-fxbox-ref chaos-started-b (memory-order acquire)) 0)
                      (thread-yield!)
                      (spin))))
                 (gpu-workers
                  (let lp ((i 0) (acc '()))
                    (if (fx>= i ncpu) acc
                      (let ((wid i))
                        (lp (fx+ i 1)
                            (cons
                              (spawn
                                (lambda ()
                                  (let loop ((k 0))
                                    (when (fx< k 150)
                                      (with-catch
                                        (lambda (_e) (void))
                                        (lambda ()
                                          (residency-wave-guard-execute!
                                            (lambda ()
                                              ;; While inside guarded wave, track MUST be 'active!
                                              (unless (eq? (floor-governor-model-state fg 'primary-gen) 'active)
                                                (atomic-fxbox-fetch-add! use-after-hib-b 1 (memory-order relaxed)))
                                              (when (fx= (fxmodulo (fx+ wid k) 17) 0)
                                                (raise 'injected-wave-fault))
                                              'ok)
                                            (lambda (_r) 'denied)
                                            fg 'primary-gen)))
                                      (loop (fx+ k 1))))
                                  (atomic-fxbox-fetch-add! done-workers-b 1 (memory-order release))))
                              acc)))))))
            (for-each thread-join! gpu-workers)
            (thread-join! chaos-thread)
            ;; Restore nominal & verify ZERO use-after-hibernate and EXACT borrow conservation!
            (floor-governor-update-telemetry! fg 22000 'nominal)
            (let ((m (residency-wave-guard-metrics)))
              (check (atomic-fxbox-ref use-after-hib-b (memory-order acquire)) => 0)
              (check (floor-governor-model-borrows fg 'primary-gen) => 0)
              (check (cdr (assq 'active-borrows m)) => 0)
              (check (cdr (assq 'borrows-acquired m)) => (cdr (assq 'borrows-released m)))
              (check (fx> (cdr (assq 'borrows-acquired m)) 0) => #t)
              (check (fx> (cdr (assq 'denials-pressure m)) 0) => #t)
              (check (hash-get (floor-governor-snapshot fg) "conserved") => #t))))))

    (test-case "5. Scientific concave sublinear residency sizing across 8 GiB -> 192 GiB hosts & live OS probe"
      ;; Heterogeneous machine scaling: zero hardcoded 8 GiB crash, strictly monotonic, strict hysteresis!
      (let ((prev-ros 0))
        (for-each
          (lambda (h-mib)
            (let ((ros  (adaptive-os-reserve-mib h-mib #t))
                  (gcap (adaptive-gpu-working-set-cap-mib h-mib #t 0))
                  (ceil (adaptive-safe-model-ceiling-mib h-mib #t 0)))
              (let-values (((rt rr rw) (adaptive-watermarks-mib h-mib #t)))
                ;; Positive usable capacity even on 8 GiB Air (legacy 8192 MiB floor crashed with 0 MiB!)
                (check (fx> (fx- h-mib ros) (fxquotient (fx* 55 h-mib) 100)) => #t)
                (check (fx>= ros prev-ros) => #t)
                (check (fx<= (fx+ ceil ros) h-mib) => #t)
                (check (fx> gcap 0) => #t)
                ;; Strict non-oscillating hysteresis deadband: r_trip + 256 <= r_recover <= r_warn < H
                (check (fx<= (fx+ rt 256) rr) => #t)
                (check (fx<= rr rw) => #t)
                (check (fx< rw h-mib) => #t)
                (set! prev-ros ros))))
          '(8192 16384 24576 32768 65536 131072 196608)))
      ;; AdaptiveHardwareResidencyPolicy. constructs feasible MemoryFloorGovernor on 8 GiB, 32 GiB & 128 GiB!
      (for-each
        (lambda (h-mib)
          (let ((g (make-memory-floor-governor h-mib AdaptiveHardwareResidencyPolicy.
                                               live-avail-mib: (fxquotient (fx* h-mib 7) 10))))
            (check (memory-floor-governor? g) => #t)
            (check (fx> (memory-floor-gov-effective-floor-mib g) 2048) => #t)
            (floor-governor-close! g)))
        '(8192 32768 131072))
      ;; Hardware-derived wave caps adapt to display Hz & EWMA latency (zero hardcoded 8/8/12000!)
      (let-values (((h60 g60 v60) (adaptive-derive-hardware-wave-caps 32768 8 60 4000 #t))
                   ((h120 g120 v120) (adaptive-derive-hardware-wave-caps 32768 8 120 4000 #t))
                   ((hs gs vs) (adaptive-derive-hardware-wave-caps 131072 16 0 4000 #f)))
        (check (fx> v60 v120) => #t)
        (check (fx> vs v60) => #t)
        (check (fx>= hs h60) => #t)
        (check (fx> g60 0) => #t))
      ;; Live real host probe returns valid Mach VM / Linux physical telemetry
      (let ((ht (host-os-detailed-memory-telemetry)))
        (check (host-memory-telemetry? ht) => #t)
        (check (fx> (host-memory-telemetry-total-ram-mib ht) 0) => #t)
        (check (fx<= (host-memory-telemetry-zero-swap-avail-mib ht)
                     (host-memory-telemetry-total-ram-mib ht)) => #t)
        (check (fx> (host-memory-telemetry-gpu-working-set-cap-mib ht) 0) => #t)))

    (test-case "6. Multi-level 4-state circuit breaker: swap/latency/fault trips, hysteresis, and NCPU half-open single-probe CAS"
      (let* ((cb      (make-residency-circuit-breaker
                        32768 unified?: #t pcores: 8 display-hz: 60
                        init-avail-mib: 16000 base-cooldown-ms: 100 max-cooldown-ms: 1600
                        probe-ok-target: 2 fault-trip-limit: 2 slow-trip-limit: 3))
             (evicts  (make-atomic-fxbox 0)))
        (let-values (((rt rr rw _gcap) (circuit-breaker-watermarks cb)))
          (circuit-breaker-register-evict-hook!
            cb 'test-prefix-evict
            (lambda () (atomic-fxbox-fetch-add! evicts 1 (memory-order release))))
          ;; 6a. CLOSED -> DEGRADED proportional AIMD scaling between r_trip and r_warn
          (let ((mid (fxquotient (fx+ rt rw) 2)))
            (check (circuit-breaker-ingest-telemetry! cb mid 0 0 0 #f 1000000) => 'degraded)
            (let ((bd (circuit-breaker-snapshot-budget cb #f #f #f 1000000)))
              (check (adaptive-breaker-budget-state bd) => 'degraded)
              (check (adaptive-breaker-budget-admit-gpu-wave? bd) => #t)
              (check (adaptive-breaker-budget-allow-lane-b? bd) => #f)
              (check (fx< (adaptive-breaker-budget-headroom-scale-pct bd) 100) => #t)))
          ;; 6b. Swapout velocity spike trips OPEN even when avail > r_warn, firing evict hook!
          (check (circuit-breaker-ingest-telemetry! cb (fx+ rw 2000) 128 0 0 #f 2000000) => 'open)
          (check (atomic-fxbox-ref evicts (memory-order acquire)) => 1)
          (let-values (((ok? _p rsn _b) (circuit-breaker-try-enter-wave! cb #f #f #f 2050000)))
            (check ok? => #f)
            (check rsn => 'circuit-breaker-open))
          ;; 6c. Hysteresis blocks recovery when avail is inside [r_trip, r_recover) even after cooldown!
          (circuit-breaker-ingest-telemetry! cb (fx- rr 100) 0 0 0 #f 2200000)
          (let-values (((ok? _p _rsn _b) (circuit-breaker-try-enter-wave! cb #f #f #f 2500000)))
            (check ok? => #f)
            (check (circuit-breaker-state cb) => 'open))
          ;; 6d. NCPU concurrent thundering-herd race in HALF_OPEN admits EXACTLY 1 probe wave!
          (circuit-breaker-ingest-telemetry! cb (fx+ rw 3000) 0 0 0 #f 2600000)
          (let* ((ncpu     (fxmax 2 (##current-vm-processor-count)))
                 (admitted (make-atomic-fxbox 0))
                 (denied   (make-atomic-fxbox 0))
                 (probe-ok (make-atomic-fxbox 0))
                 (threads
                  (let lp ((i 0) (acc '()))
                    (if (fx>= i ncpu) acc
                      (lp (fx+ i 1)
                          (cons
                            (spawn
                              (lambda ()
                                (let-values (((ok? is-p? _r bud)
                                              (circuit-breaker-try-enter-wave! cb #f #f #f 2700000)))
                                  (if ok?
                                    (begin
                                      (atomic-fxbox-fetch-add! admitted 1 (memory-order acquire-release))
                                      (when (and is-p?
                                                 (fx<= (adaptive-breaker-budget-max-holes bud) 1)
                                                 (fx<= (adaptive-breaker-budget-max-gamma bud) 1))
                                        (atomic-fxbox-fetch-add! probe-ok 1 (memory-order relaxed))))
                                    (atomic-fxbox-fetch-add! denied 1 (memory-order acquire-release))))))
                            acc))))))
            (for-each thread-join! threads)
            ;; Strict single-probe guarantee under NCPU thundering herd!
            (check (atomic-fxbox-ref admitted (memory-order acquire)) => 1)
            (check (atomic-fxbox-ref probe-ok (memory-order acquire)) => 1)
            (check (atomic-fxbox-ref denied (memory-order acquire)) => (fx- ncpu 1)))
          ;; 6e. Complete 1st probe clean -> stays HALF_OPEN; 2nd clean probe -> CLOSED!
          (check (circuit-breaker-exit-wave! cb #t 3500 #t 2710000) => 'half-open)
          (let-values (((ok2? is-p2? _r2 _b2) (circuit-breaker-try-enter-wave! cb #f #f #f 2720000)))
            (check ok2? => #t)
            (check is-p2? => #t))
          (check (circuit-breaker-exit-wave! cb #t 3200 #t 2730000) => 'closed)
          ;; 6f. Consecutive wave faults trip OPEN; failed half-open probe re-trips with backoff!
          (check (circuit-breaker-exit-wave! cb #f 2000 #f 3000000) => 'closed)
          (check (circuit-breaker-exit-wave! cb #f 2000 #f 3010000) => 'open)
          (let-values (((ok3? is-p3? _r3 _b3) (circuit-breaker-try-enter-wave! cb #f #f #f 3200000)))
            (check ok3? => #t)
            (check is-p3? => #t))
          (check (circuit-breaker-exit-wave! cb #t 90000 #f 3250000) => 'open)
          ;; 6g. Self-calibrated latency-anomaly SLO trip (> max(1500ms, 4x baseline) x slow-trip-limit; SB-31)
          ;; Normal 300ms prefill waves stay closed; 3 consecutive 1600ms anomalous stalls trip 'latency-slo.
          (circuit-breaker-reset! cb 22000)
          (check (circuit-breaker-exit-wave! cb #f 60000 #t 3300000) => 'closed)
          (check (circuit-breaker-exit-wave! cb #f 300000 #t 3305000) => 'closed)
          (check (circuit-breaker-exit-wave! cb #f 1600000 #t 3310000) => 'closed)
          (check (circuit-breaker-exit-wave! cb #f 1600000 #t 3320000) => 'closed)
          (check (circuit-breaker-exit-wave! cb #f 1600000 #t 3330000) => 'open)
          (let ((cm (circuit-breaker-metrics cb)))
            (check (cdr (assq 'trip-reason cm)) => 'latency-slo)
            (check (fx> (cdr (assq 'baseline-wave-us cm)) 0) => #t)
            (check (cdr (assq 'probe-in-flight cm)) => 0)
            (check (fx>= (cdr (assq 'total-trips cm)) 4) => #t)
            (check (fx>= (cdr (assq 'total-recoveries cm)) 1) => #t)))))))
