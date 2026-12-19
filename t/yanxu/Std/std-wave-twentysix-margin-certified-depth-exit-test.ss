;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-26 (ADR-0216, Ceiling IX) Actor-Fanout Adversarial Verification Suite:
;;;   - `Std.Testing` Property-Based Testing (`REQ-MCDE-1..4`, Red-Team D1/D2)
;;;   - `complexity-law` empirical `O(1)` verification on L1 immortal `still` slab
;;;   - Heterogeneous & uniform Lipschitz suffix-sum monotonicity & conservation
;;;   - Zero-values-box register-only lock-free scanner + SRFI-230 `LDADD` counters
;;;   - Live bridges to Wave-24 `EpistemicSiliconSynthesisEngine.` (#40),
;;;     Wave-22 `SelfEvolvingVerifierEngine.` (#38), and
;;;     Wave-23 `SemanticResidualTransportEngine.` (#39)
;;;   - `Std.Codec` staged RFC-8259 JSON round-trip, `Std.Protocols` CLOS-MOP
;;;     fast cache, native `EpistemicStage`, `Std.Telemetry` collector, and
;;;     sealed explicit POO `McdeEngineContract`
;;;   - 8-worker Actor-Fanout concurrent scanner + calibrator seqlock stress (`0` torn reads)

(import :std/test
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/std/algorithms/epistemic-silicon-synthesis
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport)

(export margin-certified-depth-exit-spec-test
        std-wave-twentysix-margin-certified-depth-exit-test)

(def (splitmix-step s)
  (let* ((z (fxand (fx+ s #x9E3779B9) #x3FFFFFFF))
         (z (fxand (fx* (fxxor z (fxarithmetic-shift-right z 15)) #x2C1B3C6D) #x3FFFFFFF)))
    (fxxor z (fxarithmetic-shift-right z 12))))

;; ============================================================================
;; 1. `Std.Testing` Declarative PBT + Empirical `O(1)` Complexity Spec
;; ============================================================================

(define-algorithm-spec McdeStillSlabSpec. [AlgorithmVerificationSpec.]
  (engine: MarginCertifiedDepthExitEngine.)
  (feature: 'margin-certified-depth-exit)
  (zero-ulp?: #t)

  (properties
    (property "heterogeneous-suffix-bounds-monotone-and-adversary-argmax-exact" (spec)
      (trials: 100)
      (seed: 200216)
      ((seed (gen-fixnum-range 1 100000)))
      (let* ((nl    (fx+ 8 (fxmodulo seed 25)))
             (mrec  (fxquotient nl 2))
             (lip-v (make-s64vector nl 0))
             (rec-v (make-s64vector nl 0))
             (us-v  (make-s64vector nl 40))
             (by-v  (make-s64vector nl 4096)))
        (let init ((i 0) (r seed))
          (when (fx< i nl)
            (let ((r1 (splitmix-step r)))
              (s64vector-set! lip-v i (fx+ 5 (fxmodulo r1 80)))
              (s64vector-set! rec-v i (if (fx< i mrec) 1 0))
              (s64vector-set! us-v  i (fx+ 20 (fxmodulo r1 30)))
              (s64vector-set! by-v  i (fx+ 4096 (fx* 1024 (fxmodulo r1 8))))
              (init (fx+ i 1) r1))))
        (let* ((st   (mcde-store-create-profile nl mrec lip-v rec-v us-v by-v))
               (l    (fx+ mrec (fxmodulo seed (fx- nl mrec))))
               (rem  (mcde-rem-bound-fast st l))
               (z2   1000)
               (z1   (fx+ z2 (fx* 2 rem) 1 (fxmodulo seed 50)))
               (mono (let chk ((k 0) (ok #t))
                       (if (or (not ok) (fx>= k nl))
                         ok
                         (chk (fx+ k 1)
                              (fx>= (mcde-rem-bound-fast st k)
                                    (mcde-rem-bound-fast st (fx+ k 1))))))))
          (and mono
               (fx= (mcde-rem-bound-fast st nl) 0)
               (fx= (mcde-tail-rec-delta-fast st nl) 0)
               (mcde-verify-perturbation-adversary? z1 z2 rem (fx- 0 rem) rem)
               (fx= (mcde-probe-layer-fast st l z1 z2 10 745)
                    +MCDE-STATUS-CERTIFIED-EXIT+)
               (fx= (mcde-probe-layer-fast st l (fx+ z2 (fx* 2 rem)) z2 10 745)
                    +MCDE-STATUS-CONTINUE-MARGIN+)))))

    (property "lockfree-rejections-preserve-seqlock-and-safety" (spec)
      (trials: 100)
      (seed: 300216)
      ((seed (gen-fixnum-range 1 100000)))
      (let* ((st   (mcde-store-create 32 16 50 45 65536))
             (v0   (mcde-seqlock-version st))
             (kind (fxmodulo seed 3)))
        (let-values (((ok? stat sl sb)
                      (cond
                        ((fx= kind 0) ;; Red-Team D1 tight margin
                         (mcde-certify-and-record! st 16 2600 1000 10 745))
                        ((fx= kind 1) ;; Red-Team D2 premature recurrent exit
                         (mcde-certify-and-record! st 6 9000 100 10 745))
                        (else         ;; VSync / check-us overrun
                         (mcde-certify-and-record! st 16 9000 100 45 1600)))))
          (and (not ok?)
               (fx= sl 0)
               (fx= sb 0)
               (fx= (mcde-seqlock-version st) v0)
               (fx= (mcde-early-exits-fast st) 0)
               (fx= (mcde-rejected-total-fast st) 1)
               (mcde-safe? st))))))

  (complexity
    (complexity-law "mcde-probe-layer-fast-O1-suffix-lookup" (spec)
      (class: 'O-const)
      (sizes: (16 32 64 128))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((st (mcde-store-create n (fxquotient n 2) 50 45 65536)))
          (cons st (fxquotient n 2))))
      (op: (env _n)
        (let ((st (car env)) (mid (cdr env)))
          (mcde-probe-layer-fast st mid 9000 100 10 745)))))

  (benchmarks))

(define-algorithm-test-suite margin-certified-depth-exit-spec-test
  "Std.Algorithms MarginCertifiedDepthExitEngine Spec (Ceiling IX, ADR-0216)"
  McdeStillSlabSpec.)

;; ============================================================================
;; 2. Full Functional, 3-Bridge, Codec/MOP/Stage/Telemetry & 8-Worker fan-out Suite
;; ============================================================================

(def std-wave-twentysix-margin-certified-depth-exit-test
  (test-suite "Wave-26 (ADR-0216, Ceiling IX) Still-Slab Margin-Certified Depth Exit"

    (test-case "REQ-MCDE-1..4: Red-Team D1/D2 firewalls, early exit & full-depth fallback"
      (let ((st (mcde-store-create 32 16 50 45 65536)))
        ;; Exact suffix bounds: remBound(16) = 16 * 50 = 800, remBound(32) = 0
        (check (mcde-rem-bound-fast st 16) => 800)
        (check (mcde-rem-bound-fast st 32) => 0)
        (check (mcde-tail-rec-delta-fast st 6) => 10)
        (check (mcde-tail-rec-delta-fast st 16) => 0)
        (check (mcde-saved-bytes-fast st 16) => (fx* 16 65536))
        ;; Red-Team D1: margin 1600 == 2 * 800 must NOT certify exit
        (check (mcde-margin-certified? 2600 1000 800) => #f)
        ;; Blue-Team: margin 1700 > 1600 survives worst-case (-800, +800)
        (check (mcde-verify-perturbation-adversary? 2700 1000 800 -800 800) => #t)
        ;; Red-Team D2: layer 6 < minRecLayer 16 with tailRecDelta > 0 blocked
        (let-values (((ok? stat _sl _sb) (mcde-certify-and-record! st 6 9000 100 10 745)))
          (check ok? => #f)
          (check stat => 'rejected-recurrent-barrier))
        ;; Budget gate: checkUs > 40 or sliceUs > 1500 blocked
        (let-values (((ok? stat _sl _sb) (mcde-certify-and-record! st 16 2700 1000 41 745)))
          (check ok? => #f)
          (check stat => 'rejected-vsync-budget))
        (let-values (((ok? stat _sl _sb) (mcde-certify-and-record! st 16 2700 1000 10 1501)))
          (check ok? => #f)
          (check stat => 'rejected-vsync-budget))
        ;; Certified exit at layer 16
        (let-values (((ok? stat sl sb) (mcde-certify-and-record! st 16 2700 1000 10 745)))
          (check ok? => #t)
          (check stat => 'certified-early-exit)
          (check sl => 16)
          (check sb => (fx* 16 65536)))
        ;; Full-depth completion at layer 32
        (let-values (((ok? stat sl sb) (mcde-certify-and-record! st 32 1050 1000 10 1440)))
          (check ok? => #f)
          (check stat => 'full-depth-complete)
          (check sl => 0)
          (check sb => 0))
        (check (mcde-early-exits-fast st) => 1)
        (check (mcde-full-fallbacks-fast st) => 1)
        (check (mcde-safe? st) => #t)))

    (test-case "Register-only lock-free scanner & online Lipschitz calibration"
      (let* ((st     (mcde-store-create 32 16 50 45 65536))
             (logits (make-s64vector 64 0))
             (ambig  (make-s64vector 64 0)))
        ;; Huge margin everywhere, but layers 0..15 blocked by recurrent sync -> exits at 16
        (let init ((i 0))
          (when (fx< i 32)
            (s64vector-set! logits (fx* i 2) 5000)
            (s64vector-set! logits (fx+ (fx* i 2) 1) 1000)
            ;; Ambiguous token: margin 100 <= 2 * remBound(l) for all l < 32
            (s64vector-set! ambig (fx* i 2) 1050)
            (s64vector-set! ambig (fx+ (fx* i 2) 1) 950)
            (init (fx+ i 1))))
        (check (mcde-scan-logits-exit-fast! st logits 0 8 745) => 16)
        (check (mcde-scan-logits-exit-fast! st ambig 0 8 1440) => 32)
        (check (mcde-early-exits-fast st) => 1)
        (check (mcde-full-fallbacks-fast st) => 1)
        ;; Online calibration: drop Lipschitz per layer to 2 -> tighter bound, digest updates
        (let ((d0 (mcde-profile-digest-fast st))
              (new-lip (make-s64vector 32 2))
              (new-rec (make-s64vector 32 0)))
          (let-values (((ok? stat ep) (mcde-calibrate-profile! st new-lip new-rec)))
            (check ok? => #t)
            (check stat => 'calibrated)
            (check ep => 2)
            (check (not (fx= (mcde-profile-digest-fast st) d0)) => #t)
            ;; Now tailRecDelta == 0 at layer 0 & remBound(0) = 64 -> margin 100 < 128, at layer 8 remBound = 48 -> 2*48 = 96 < 100!
            (check (mcde-scan-logits-exit-fast! st ambig 0 8 500) => 8)))))

    (test-case "3 Live Cross-Engine Bridges: Wave-24 ESJS (#40), Wave-22 SEV (#38), Wave-23 SRT (#39)"
      (let* ((mcde   (mcde-store-create 32 16 50 45 65536))
             (esjs   (esjs-store-create 16))
             (sev    (sev-store-create 64 1))
             (srt    (srt-store-create 16))
             (logits (make-s64vector 64 0)))
        (let init ((i 0))
          (when (fx< i 32)
            (s64vector-set! logits (fx* i 2) 4000)
            (s64vector-set! logits (fx+ (fx* i 2) 1) 1000)
            (init (fx+ i 1))))
        ;; Bridge 1: ESJS prefix-fusion bridge
        (let* ((scales (s64vector 2 3))
               (biases (s64vector 1 4))
               (tile   (make-s64vector 64 0)))
          (let init-t ((i 0))
            (when (fx< i 16) (s64vector-set! tile i (fx+ i 1)) (init-t (fx+ i 1))))
          (let-values (((fs fb) (esjs-fuse-stage-slabs scales biases 2)))
            (let-values (((adm? _st slot)
                          (esjs-admit-kernel! esjs scales biases 2 fs fb 64 0 16 32 16 745 16 #f #t #f)))
              (check adm? => #t)
              (let-values (((ok? stat exit-l saved-b)
                            (mcde-exit-and-fuse-prefix! mcde esjs slot logits 0 8 745 tile)))
                (check ok? => #t)
                (check stat => 'fused-prefix-early-exit)
                (check exit-l => 16)
                (check saved-b => (fx* 16 65536))
                (check (s64vector-ref tile 32) => (fx+ (fx* fs 1) fb))))))
        ;; Bridge 2: SEV root-verified profile gate
        (sev-seed-root-state! sev 7)
        (sev-compose-tactic-state! sev 7 #t 'prop-7 'endr-7)
        (let-values (((ok0 stat0 _sl0 _sb0) (mcde-certify-via-sev! mcde sev 9 16 4000 1000 8 745)))
          (check ok0 => #f)
          (check stat0 => 'rejected-sev-profile-unverified))
        (let-values (((ok1 stat1 sl1 _sb1) (mcde-certify-via-sev! mcde sev 7 16 4000 1000 8 745)))
          (check ok1 => #t)
          (check stat1 => 'certified-early-exit)
          (check sl1 => 16))
        ;; Bridge 3: SRT bijective residual transport bridge
        (let ((preds (make-s64vector 16 100))
              (raw   (make-s64vector 16 105))
              (res   (make-s64vector 16 5))
              (bad   (make-s64vector 16 9)))
          (srt-set-sym-preds-from-vec! srt preds)
          (let-values (((ok-bad stat-bad _el0 _sb0)
                        (mcde-exit-and-pack-residual! mcde srt logits 0 8 745 raw bad)))
            (check ok-bad => #f)
            (check stat-bad => 'rejected-lossy-bijection))
          (let-values (((ok-good stat-good el1 sb1)
                        (mcde-exit-and-pack-residual! mcde srt logits 0 8 745 raw res)))
            (check ok-good => #t)
            (check stat-good => 'early-exit-residual-packed)
            (check el1 => 16)
            (check sb1 => (fx* 16 65536))))))

    (test-case "Std.Codec RFC-8259 JSON, CLOS-MOP fast cache, EpistemicStage, Telemetry & Sealed POO"
      (let* ((st   (mcde-store-create 32 16 50 45 65536))
             (hex  (mcde-profile-digest-hex st))
             (u8   (encode-mcde-cert-u8 1 16 32 1700 800 16 1048576 745 "certified-early-exit" hex))
             (pkt  (decode-mcde-cert-u8 u8)))
        (check (element? McdeCertPacketContract pkt) => #t)
        (check (.@ pkt exit-layer) => 16)
        (check (.@ pkt saved-bytes) => 1048576)
        (check (.@ pkt digest) => hex)
        ;; CLOS-MOP 3-arg fast cache
        (let ((cache (make-mcde-policy-cache))
              (ok-flags (fxior +MCDE-FLAG-RECURRENT-SAFE+ +MCDE-FLAG-VSYNC-OK+)))
          (check (clos-gen-cache-call-fast! cache ColdNoveltyServingRegime. 16 ok-flags)
                 => 'admit-cold-novelty-early-exit)
          (check (clos-gen-cache-call-fast! cache ColdNoveltyServingRegime. 6 +MCDE-FLAG-VSYNC-OK+)
                 => 'continue-recurrent-barrier)
          (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 16 ok-flags)
                 => 'admit-slc-early-exit)
          (check (clos-gen-cache-call-fast! cache 'default-regime 16 ok-flags)
                 => 'admit-certified-early-exit)
          (check (clos-gen-cache-call-fast! cache 'default-regime +MCDE-DEFAULT-LAYERS+ ok-flags)
                 => 'admit-full-depth-exact))
        ;; Native EpistemicStage + Still Telemetry Sink + TelemetryCollector
        (let* ((sink  (make-still-telemetry-sink 2 '(early fallback)))
               (stage (make-mcde-stage st sink 0 1))
               (out   (using (es (EpistemicStage stage) :- EpistemicStage)
                        (EpistemicStage-stage-run es '((layer . 16) (z1 . 3000) (z2 . 1000)))))
               (coll  (make-mcde-telemetry-collector st))
               (mets  (telemetry-collect coll)))
          (check (cdr (assq 'ok? out)) => #t)
          (check (cdr (assq 'verdict out)) => 'certified-early-exit)
          (check (fx>= (length mets) 5) => #t))
        ;; Sealed POO contract & derive-mcde-engine
        (check (element? McdeEngineContract MarginCertifiedDepthExitEngine.) => #t)
        (let ((derived (derive-mcde-engine (.o default-layers: 64))))
          (check (element? McdeEngineContract derived) => #t)
          (check (.@ derived default-layers) => 64))
        (check (engine-contract-admissible? MarginCertifiedDepthExitEngine.
                 '((check-us . 10) (slice-us . 745) (layer . 16) (tail-rec-delta . 0))) => #t)
        (check (engine-contract-admissible? MarginCertifiedDepthExitEngine.
                 '((check-us . 50) (slice-us . 745) (layer . 16) (tail-rec-delta . 0))) => #f)))

    (test-case "8-Worker Actor-Fanout Concurrent Lock-Free Scanner + Seqlock Calibrator Stress"
      (let* ((st      (mcde-store-create 32 16 50 45 65536))
             (logits  (##still-copy (make-s64vector 64 0)))
             (new-lip (##still-copy (make-s64vector 32 40)))
             (new-rec (##still-copy (make-s64vector 32 0)))
             (errs    (make-atomic-fxbox 0))
             (iters   2500))
        (let init ((i 0))
          (when (fx< i 32)
            (s64vector-set! logits (fx* i 2) 4000)
            (s64vector-set! logits (fx+ (fx* i 2) 1) 1000)
            (when (fx< i 16) (s64vector-set! new-rec i 1))
            (init (fx+ i 1))))
        (let* ((cal-th (spawn
                         (lambda ()
                           (let loop ((k 0))
                             (when (fx< k 100)
                               (s64vector-set! new-lip 16 (fx+ 30 (fxmodulo k 25)))
                               (mcde-calibrate-profile! st new-lip new-rec)
                               (loop (fx+ k 1)))))))
               (scanners
                 (let mk ((w 0) (acc '()))
                   (if (fx>= w 7)
                     acc
                     (mk (fx+ w 1)
                         (cons (spawn
                                 (lambda ()
                                   (let loop ((k 0))
                                     (when (fx< k iters)
                                       (let ((el (mcde-scan-logits-exit-fast! st logits 0 8 745)))
                                         (unless (and (fx>= el 16) (fx< el 32))
                                           (atomic-fxbox-fetch-add! errs 1)))
                                       (loop (fx+ k 1))))))
                               acc))))))
          (thread-join! cal-th)
          (for-each thread-join! scanners)
          (check (atomic-fxbox-ref errs) => 0)
          (check (mcde-early-exits-fast st) => (fx* 7 iters))
          (check (fx= (fxand (mcde-seqlock-version st) 1) 0) => #t)
          (check (mcde-safe? st) => #t)
          ;; Deep-hunt checks: custom min-rec-layer <= nl (L238) & oversized/undersized logits-pairs (L328)
          (let ((st4 (mcde-store-create 32 4 50 45 65536))
                (big-logits (##still-copy (make-s64vector 80 0)))
                (sml-logits (##still-copy (make-s64vector 32 0))))
            (check (mcde-min-rec-layer st4) => 4)
            (let init-b ((i 0))
              (when (fx< i 32)
                (s64vector-set! big-logits (fx* i 2) 4000)
                (s64vector-set! big-logits (fx+ (fx* i 2) 1) 1000)
                (init-b (fx+ i 1))))
            (check (fx>= (mcde-scan-logits-exit-fast! st4 big-logits 0 8 745) 4) => #t)
            (check (mcde-scan-logits-exit-fast! st4 sml-logits 0 8 745) => +MCDE-STATUS-INVALID-LAYER+)))))))
