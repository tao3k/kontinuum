;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Machine Residency Wave Guard, Desktop Anti-Stutter Throttling,
;;; RAII `'primary-gen` Borrow Pinning, Zero-GPU Critical-Pressure Immunity,
;;; and 12-Core True-SMP Pressure-Storm / Track-Switch Integration & Spec Suite.

(export single-machine-residency-wave-guard-test
        single-machine-residency-wave-guard-spec-test)

(import :std/test
        :std/io
        :std/interface
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/runtime/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency-guard/dual-track-residency-plan
        :tao3k/kontinuum/runtime/residency-guard/single-active-track-switcher
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
        :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
        :tao3k/kontinuum/server/epistemic-plane/mcone-hole-mop
        :tao3k/kontinuum/server/epistemic-plane/bitplane-fastweight-mop
        :tao3k/kontinuum/server/epistemic-plane/symbolic-fastweight-store
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/scheduler-plane/live-kbp-bilinear-decoder
        :tao3k/kontinuum/server/scheduler-plane/live-substrate-wave-actuator
        :tao3k/kontinuum/server/scheduler-plane/residency-wave-guard
        :tao3k/kontinuum/server/actor-protocol/bitplane-fastweight-actor
        :tao3k/kontinuum/server/actor-protocol/live-serving-convergence-actor
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/http-plane/http-five-tier-router
        :tao3k/kontinuum/server/http-plane/turn-span-compiler)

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
  (engine: LiveSubstrateEngine.)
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
      (reset-http-five-tier-telemetry!)
      (let-values (((fg sw) (make-test-single-machine-floor 32768 22000)))
        (let* ((conv-sup (start-live-convergence-supervisor!))
               (br       (live-convergence-supervisor-bridge conv-sup))
               (wf-sup   (live-convergence-supervisor-wave-f-sup conv-sup))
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
                  (stop-live-convergence-supervisor! conv-sup)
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
                  (wave-f-supervisor-distill-rule! wf-sup r1 1 2 #t)
                  ;; Trigger CRITICAL macOS host memory drop (2 GiB avail < 8+ GiB OS reserve!)
                  (floor-governor-update-live-telemetry! fg 2048 'critical)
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
                    (let* ((treq4 (make-live-convergence-turn-request
                                    "crit-t4" "qwen-435b" #t "cold-gpu-prompt" 'cold-novelty
                                    1 #t #t 2 em-if #f #f g-dec g-wave-act g-batch-act
                                    (lambda (_t) "x") '(-1) (s64vector 4 200 100 1) 20000000 #t))
                           (rc4   (execute-live-convergence-turn-direct! conv-sup treq4)))
                      (check (live-convergence-turn-receipt-status rc4) => 'aborted-residency-pressure)
                      (check (live-convergence-turn-receipt-gpu-waves rc4) => 0)
                      (check (live-convergence-turn-receipt-done-emitted-count rc4) => 0)
                      (check (live-convergence-turn-receipt-refinement-ok? rc4) => #t)
                      (check (live-convergence-turn-receipt-lease-conserved? rc4) => #t)
                      (check (atomic-fxbox-ref gpu-calls (memory-order acquire)) => 0)))
                  ;; MEANWHILE, Tier-1 zero-GPU fast-weight STILL SERVES cleanly under CRITICAL pressure!
                  (let-values (((em-if1 _em-raw1) (make-sync-buffer-span-emitter-iface)))
                    (let* ((treq1 (make-live-convergence-turn-request
                                    "crit-t1" "qwen-435b" #t p1 'coding-edit
                                    1 #t #f 16 em-if1 #f #f g-dec g-wave-act g-batch-act
                                    (lambda (_t) "") '(-1) (s64vector 4 200 100 1) 20000000 #t))
                           (rc1   (execute-live-convergence-turn-direct! conv-sup treq1)))
                      (check (live-convergence-turn-receipt-status rc1) => 'ok)
                      (check (live-convergence-turn-receipt-tier-served rc1) => 'tier-1-fastweight-full)
                      (check (live-convergence-turn-receipt-gpu-waves rc1) => 0)
                      (check (live-convergence-turn-receipt-output-text rc1) => "def safe(): return 1")))
                  ;; HTTP zero-GPU rescue path serves Tier-1 hit while rejecting GPU-needing cold prompt!
                  (let-values (((bw-ok raw-ok) (make-rwg-mem-bw)))
                    (let ((hit-obj  (hash ("messages" (list (hash ("role" "user") ("content" p1))))
                                          ("temperature" 0.0) ("stream" #t)))
                          (miss-obj (hash ("messages" (list (hash ("role" "user") ("content" "unseen cold prompt"))))
                                          ("temperature" 0.0) ("stream" #t))))
                      (check (serve-openai-zero-gpu-under-pressure-core!
                               hit-obj bw-ok #t "qwen-435b"
                               (lambda (ps) (wave-f-supervisor-match-fastweight wf-sup ps 'any))
                               make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark
                               (lambda (w) w))
                             => #t)
                      (check (string-contains? (rwg-mem-sink->string raw-ok) "def safe(): return 1") => #t)
                      (check (serve-openai-zero-gpu-under-pressure-core!
                               miss-obj bw-ok #t "qwen-435b"
                               (lambda (ps) (wave-f-supervisor-match-fastweight wf-sup ps 'any))
                               make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark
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
          (floor-governor-update-live-telemetry! fg 12000 'warn)
          (let ((b (residency-wave-guard-snapshot-budget 8 8 12000)))
            (check (residency-wave-budget-pressure b) => 'warn)
            (check (residency-wave-budget-max-holes b) => 2)
            (check (residency-wave-budget-max-gamma b) => 2)
            (check (residency-wave-budget-vsync-cap-us b) => 8000)
            (check (residency-wave-budget-allow-lane-b? b) => #f)
            (check (residency-wave-budget-yield-on-exceed? b) => #t))
          ;; Guarded wave actuator MUST clamp caller's draft-n=8 down to 2 under 'warn!
          (let* ((seen-dn (box -1))
                 (raw-act (make-closure-wave-actuator-iface
                            (lambda (_s _sn _d dn _m)
                              (set-box! seen-dn dn)
                              (vector 0 -1 0 #f 0))))
                 (g-act   (wrap-residency-guarded-wave-actuator raw-act fg 'primary-gen)))
            (using (a g-act :- WaveActuatorIface)
              (a.exec-coalesced-wave! (make-s32vector 1 0) 0 (make-s32vector 8 0) 8 #f))
            (check (unbox seen-dn) => 2))
          ;; VSync overrun (`base-vsync-us = 0`) triggers cooperative `(thread-yield!)`!
          (residency-wave-guard-execute! (lambda () 'ok) (lambda (_r) 'denied) fg 'primary-gen 0)
          (let ((m (residency-wave-guard-metrics)))
            (check (fx> (cdr (assq 'warn-throttled-waves m)) 0) => #t)
            (check (fx> (cdr (assq 'vsync-yields m)) 0) => #t)))))

    (test-case "4. Dynamic-NCPU True-SMP concurrent pressure-storm, track-switch & exception chaos conserves borrows"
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
                                      (loop (fx+ k 1))))))
                              acc))))))
                 (chaos-thread
                  (spawn
                    (lambda ()
                      (let loop ((k 0))
                        (when (fx< k 120)
                          (case (fxmodulo k 4)
                            ((0) (floor-governor-update-live-telemetry! fg 22000 'nominal))
                            ((1) (floor-governor-update-live-telemetry! fg 12000 'warn))
                            ((2) (floor-governor-update-live-telemetry! fg 2048  'critical))
                            (else (floor-governor-update-live-telemetry! fg 22000 'nominal)))
                          (thread-yield!)
                          (loop (fx+ k 1))))))))
            (for-each thread-join! gpu-workers)
            (thread-join! chaos-thread)
            ;; Restore nominal & verify ZERO use-after-hibernate and EXACT borrow conservation!
            (floor-governor-update-live-telemetry! fg 22000 'nominal)
            (let ((m (residency-wave-guard-metrics)))
              (check (atomic-fxbox-ref use-after-hib-b (memory-order acquire)) => 0)
              (check (floor-governor-model-borrows fg 'primary-gen) => 0)
              (check (cdr (assq 'active-borrows m)) => 0)
              (check (cdr (assq 'borrows-acquired m)) => (cdr (assq 'borrows-released m)))
              (check (fx> (cdr (assq 'borrows-acquired m)) 0) => #t)
              (check (fx> (cdr (assq 'denials-pressure m)) 0) => #t)
              (check (hash-get (floor-governor-snapshot fg) "conserved") => #t))))))))
