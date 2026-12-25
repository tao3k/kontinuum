;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-27 (ADR-0217, Ceilings XVI-XVIII + Defects M4 & M5) Actor-Fanout
;;; Adversarial Verification Suite for the POO-Composed Still-Slab
;;; `SingleNodeLowmemEnergyEngine.` (#20):
;;;   1. POO `.mix` Pillar Contracts (`KeylessFoldingPillar.`,
;;;      `AsymmetricSiliconPillar.`, `PingPongStreamPillar.`) & Sealed Derivation,
;;;   2. Unified 128B Still-Slab Store, Wait-Free Routing & M4/M5/LUT Firewall,
;;;   3. Lock-Free Rejection Invariance & Seqlock Thermal Recalibration,
;;;   4. Three Live Cross-Engine Bridges (Wave-26 MCDE #41, Wave-24 ESJS #40,
;;;      Wave-23 SRT #39),
;;;   5. `Std.Codec` Staged RFC-8259 JSON, `Std.Protocols` CLOS-MOP 3-arg Cache,
;;;      Native `:std/interface` `EpistemicStage`, & `Std.Telemetry` Collector,
;;;   6. 8-Worker Actor-Fanout Concurrent Stress (`GAMBOPT=p8`).

(import :std/test
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine
        :tao3k/kontinuum/std/algorithms/features/single-node-lowmem-energy-engine/types
        :tao3k/kontinuum/std/algorithms/features/single-node-lowmem-energy-engine/objects
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/std/algorithms/epistemic-silicon-synthesis
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport)

(export std-wave-twentyseven-lowmem-energy-still-slab-test)

(define-algorithm-spec LowmemEnergyStillSlabSpec. [AlgorithmVerificationSpec.]
  (engine: SingleNodeLowmemEnergyEngine.)
  (feature: 'single-node-lowmem-energy-engine)
  (zero-ulp?: #t)
  (properties
    ;; Property 1: Wait-free router respects break-even energy dominance & dynamic TDP
    (property "wait-free-island-router-dominates-vector-and-tdp" (spec)
      (trials: 64) (seed: 200217)
      ((k-ops (gen-fixnum-range 1 900))
       (therm (gen-fixnum-range 12000 35000)))
      (let* ((st  (lowmem-store-create +KEYLESS-RAM-CAP-KIB+ therm))
             (isl (lowmem-route-island-fast st k-ops))
             (slb (lowmem-energy-store-island-slab st))
             (e-s (silicon-island-energy-slab-uj slb isl k-ops))
             (e-v (silicon-island-energy-slab-uj slb 1 k-ops))
             (pwr (silicon-island-power-mw slb isl)))
        (and (fx>= isl 0) (fx<= isl 2)
             (fx<= e-s e-v)
             (fx<= pwr therm)
             (fx<= pwr +SILICON-TDP-CAP-MW+))))

    ;; Property 2: Unified M4/M5/LUT firewall blocks every cross-plane defect fail-closed
    (property "unified-m4-m5-lut-firewall-rejects-all-defects" (spec)
      (trials: 64) (seed: 300217)
      ((stage (gen-fixnum-range 0 64))
       (err   (gen-fixnum-range 10 200)))
      (let* ((st (lowmem-store-create))
             (rb (ub-fenced-read-bank stage))
             (wb (ub-fenced-write-bank stage))
             (ws (lowmem-stream-write-slot-fast st))
             (wg (lowmem-stream-write-gen-fast st))
             (rs (lowmem-stream-read-slot-fast st))
             (rg (lowmem-stream-read-gen-fast st)))
        (and (fx= (lowmem-probe-m4-m5-fast st (fx+ (fx* 2 err) 1) err 2 rb wb 12000 128 ws wg 65536 100 200)
                  +LOWMEM-STATUS-ADMIT+)
             (fx= (lowmem-probe-m4-m5-fast st (fx* 2 err) err 2 rb wb 12000 128 ws wg 65536 100 200)
                  +LOWMEM-STATUS-REJECT-LUT+)
             (fx= (lowmem-probe-m4-m5-fast st (fx+ (fx* 2 err) 1) err 2 rb rb 12000 128 ws wg 65536 100 200)
                  +LOWMEM-STATUS-REJECT-M4-BANK+)
             (fx= (lowmem-probe-m4-m5-fast st (fx+ (fx* 2 err) 1) err 2 rb wb 40000 128 ws wg 65536 100 200)
                  +LOWMEM-STATUS-REJECT-TDP+)
             (fx= (lowmem-probe-m4-m5-fast st (fx+ (fx* 2 err) 1) err 2 rb wb 12000 384 ws wg 65536 100 200)
                  +LOWMEM-STATUS-REJECT-UB+)
             (fx= (lowmem-probe-m4-m5-fast st (fx+ (fx* 2 err) 1) err 2 rb wb 12000 128 rs wg 65536 100 200)
                  +LOWMEM-STATUS-REJECT-M5-CLOBBER+)
             (fx= (lowmem-probe-m4-m5-fast st (fx+ (fx* 2 err) 1) err 2 rb wb 12000 128 ws rg 65536 100 200)
                  +LOWMEM-STATUS-REJECT-M5-CLOBBER+)
             (fx= (lowmem-probe-m4-m5-fast st (fx+ (fx* 2 err) 1) err 2 rb wb 12000 128 ws wg 131072 100 200)
                  +LOWMEM-STATUS-REJECT-M5-SWAP+)
             (fx= (lowmem-probe-m4-m5-fast st (fx+ (fx* 2 err) 1) err 2 rb wb 12000 128 ws wg 65536 250 200)
                  +LOWMEM-STATUS-REJECT-M5-IO+))))

    ;; Property 3: Multi-step admitted store preserves pinned recall, energy dominance & seqlock parity
    (property "admitted-steps-preserve-invariants-and-even-seqlock" (spec)
      (trials: 32) (seed: 400217)
      ((nsteps (gen-fixnum-range 2 24)))
      (let ((st (lowmem-store-create)))
        (let lp ((i 0) (ok? #t))
          (if (fx>= i nsteps)
            (and ok?
                 (lowmem-safe? st)
                 (fx= (fxand (lowmem-seqlock-version st) 1) 0)
                 (fx= (lowmem-stream-layer-fast st) nsteps)
                 (lowmem-anchor-present-fast? st 9999))
            (let* ((ws (lowmem-stream-write-slot-fast st))
                   (wg (lowmem-stream-write-gen-fast st))
                   (rc (lowmem-admit-step-fast!
                         st 256 #t (fx= i 0) (if (fx= i 0) 9999 (fx+ 50000 i))
                         400 40 2 (if (fx= (fxand i 1) 0) 500 32)
                         (ub-fenced-read-bank i) (ub-fenced-write-bank i)
                         128 ws wg 65536 100 200)))
              (lp (fx+ i 1) (and ok? (fx>= rc 0)))))))))

  (complexity
    (complexity-law "wait-free-route-and-m4-m5-probe-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (lowmem-store-create))
      (op: (st sz)
        (let ((isl (lowmem-route-island-fast st (fxand sz 511))))
          (and (fx>= isl 0)
               (fx= (lowmem-probe-m4-m5-fast st 500 40 2 0 1 12000 128
                                             (lowmem-stream-write-slot-fast st)
                                             (lowmem-stream-write-gen-fast st)
                                             65536 100 200)
                    +LOWMEM-STATUS-ADMIT+))))))

  (benchmarks
    (benchmark "still-slab-route-and-m4-m5-probe-hot" (spec)
      (iters: 20000) (samples: 5) (max-us-per-op: 5.0)
      (setup: () (lowmem-store-create))
      (op: (st)
        (let ((isl (lowmem-route-island-fast st 500)))
          (and (fx= isl 2)
               (fx= (lowmem-probe-m4-m5-fast st 500 40 2 0 1 32000 192 1 1 65536 100 200)
                    +LOWMEM-STATUS-ADMIT+)))))))

(define-algorithm-test-suite %lowmem-spec-suite
  "Std.Algorithms Wave-27 POO-Composed Lowmem/Energy Spec (Ceilings XVI-XVIII, ADR-0217)"
  LowmemEnergyStillSlabSpec.)

(def std-wave-twentyseven-lowmem-energy-still-slab-test
  (test-suite "Wave-27 (ADR-0217, Ceilings XVI-XVIII) POO-Composed Still-Slab Lowmem/Energy Engine"
    %lowmem-spec-suite

    (test-case "1. POO .mix Pillar Composition & Sealed Contract Enforcement (Zero Any)"
      (check (element? KeylessFoldingPillarContract KeylessFoldingPillar.) => #t)
      (check (element? AsymmetricSiliconPillarContract AsymmetricSiliconPillar.) => #t)
      (check (element? PingPongStreamPillarContract PingPongStreamPillar.) => #t)
      (check (element? LowmemEnergyEngineContract SingleNodeLowmemEnergyEngine.) => #t)
      (check (element? LowmemEnergyFeatureRecord single-node-lowmem-energy-engine-feature) => #t)
      (check (element? SingleNodeLowmemEnergyEngineFeatureScopeType
                       (.o single-node-lowmem-energy-engine: single-node-lowmem-energy-engine-feature))
             => #t)
      ;; Independent pillar derivation & engine derivation
      (let* ((kp (derive-keyless-folding-pillar (.o max-anchors: 16)))
             (sp (derive-asymmetric-silicon-pillar (.o tdp-cap-mw: 28000)))
             (pp (derive-pingpong-stream-pillar (.o max-layer-kib: 65536)))
             (eng (derive-lowmem-energy-engine (.o tdp-cap-mw: 28000))))
        (check (.@ kp max-anchors) => 16)
        (check (.@ sp tdp-cap-mw) => 28000)
        (check (.@ pp max-layer-kib) => 65536)
        (check (.@ eng tdp-cap-mw) => 28000))
      ;; Sealed contract must reject unknown slot injection
      (check-exception (derive-lowmem-energy-engine (.o rogue-slot: 42)) (lambda (_) #t))
      (check-exception (derive-keyless-folding-pillar (.o bad-extra: 1)) (lambda (_) #t)))

    (test-case "2. Lock-Free Rejection Invariance, Thermal Recalibration & FNV-64 Digest"
      (let* ((st (lowmem-store-create))
             (d0 (lowmem-digest-fast st))
             (s0 (lowmem-seqlock-version st)))
        ;; Adversarial M4, M5, LUT rejections MUST NOT bump seqlock or mutate layer
        (check (lowmem-admit-step-fast! st 64 #f #f 0 100 50 2 32 0 1 128 1 1 65536 100 200)
               => +LOWMEM-STATUS-REJECT-LUT+)
        (check (lowmem-admit-step-fast! st 64 #f #f 0 500 40 2 32 1 1 128 1 1 65536 100 200)
               => +LOWMEM-STATUS-REJECT-M4-BANK+)
        (check (lowmem-admit-step-fast! st 64 #f #f 0 500 40 2 32 0 1 128 0 1 65536 100 200)
               => +LOWMEM-STATUS-REJECT-M5-CLOBBER+)
        (check (lowmem-seqlock-version st) => s0)
        (check (lowmem-stream-layer-fast st) => 0)
        (check (lowmem-lut-blocks-fast st) => 1)
        (check (lowmem-m4-blocks-fast st) => 1)
        (check (lowmem-m5-blocks-fast st) => 1)
        (check (lowmem-rejected-total-fast st) => 3)
        ;; Thermal recalibration throttles Cube (32W) cleanly to Vector (12W)
        (check (lowmem-route-island-fast st 500) => 2)
        (let-values (((ok? stat ep) (lowmem-recalibrate-thermal! st 24000)))
          (check ok? => #t)
          (check stat => 'thermal-recalibrated)
          (check ep => 2))
        (check (lowmem-route-island-fast st 500) => 1)
        (check (not (fx= (lowmem-digest-fast st) d0)) => #t)
        (check (string-length (lowmem-digest-hex st)) => 14)
        ;; Out-of-range thermal cap fails closed
        (let-values (((ok? stat _ep) (lowmem-recalibrate-thermal! st 50000)))
          (check ok? => #f)
          (check stat => 'rejected-thermal-bounds))
        ;; Direct scalar asymmetric-island-route thermal clamp (< 32000 blocks Cube)
        (check (asymmetric-island-route 300 20000 20 18 4 12 4000 120 8 12 4 12000 1400 2 95 1 32000) => 1)
        (check (asymmetric-island-route 300 35000 20 18 4 12 4000 120 8 12 4 12000 1400 2 95 1 32000) => 2)
        ;; Keyless folding circular anchor eviction preserves pinned slots when `act == cap`
        (let ((kf (keyless-chat-state-create 65536 100 100 100 10 2)))
          (check (keyless-chat-fold-turn! kf 10 #t #t 111) => #t)
          (check (keyless-chat-fold-turn! kf 10 #t #f 222) => #t)
          (check (keyless-chat-fold-turn! kf 10 #t #f 333) => #t)
          (check (s64vector-ref (keyless-chat-state-anchors kf) 0) => 111)
          (check (s64vector-ref (keyless-chat-state-anchors kf) 1) => 333))))

    (test-case "3. Live Cross-Engine Bridges (Wave-26 MCDE #41, Wave-24 ESJS #40, Wave-23 SRT #39)"
      (let* ((st   (lowmem-store-create))
             (mcde (mcde-store-create 32 16 50 45 65536))
             (esjs (esjs-store-create 16))
             (srt  (srt-store-create 16)))
        ;; Bridge 1: MCDE certified early-exit halts zero-swap streaming
        (let-values (((ok? stat saved-l saved-b)
                      (lowmem-stream-with-mcde-exit! st mcde 24 2400 400 8 745 65536 100 200)))
          (check ok? => #t)
          (check stat => 'mcde-halted-zero-swap-stream)
          (check saved-l => 8)
          (check (fx> saved-b 0) => #t)
          (check (lowmem-stream-layer-fast st) => 0))
        ;; Tight margin falls through to fenced ping-pong stream with 0 DRAM spills
        (let-values (((ok? stat layer spill)
                      (lowmem-stream-with-mcde-exit! st mcde 24 500 490 8 745 65536 100 200)))
          (check ok? => #t)
          (check stat => 'streamed-next-layer-fenced)
          (check layer => 1)
          (check spill => 0))
        ;; Bridge 2: ESJS energy-optimal M4-fenced tile fusion
        (let ((scales (s64vector 2 3))
              (biases (s64vector 1 4))
              (tbuf   (make-s64vector 64 0)))
          (let init-t ((i 0))
            (when (fx< i 16) (s64vector-set! tbuf i (fx+ i 1)) (init-t (fx+ i 1))))
          (let-values (((fs fb) (esjs-fuse-stage-slabs scales biases 2)))
            (let-values (((adm? _st slot)
                          (esjs-admit-kernel! esjs scales biases 2 fs fb 64 0 16 32 16 745 16 #f #t #f)))
              (check adm? => #t)
              (let-values (((ok? stat isl rlen)
                            (lowmem-route-and-fuse-tile! st esjs slot 500 0 1 128 tbuf)))
                (check ok? => #t)
                (check stat => 'fused-energy-optimal-tile)
                (check isl => 2)
                (check (fx> rlen 0) => #t))
              ;; M4 same-bank violation rejected before touching ESJS kernel
              (let-values (((ok? stat _isl _rlen)
                            (lowmem-route-and-fuse-tile! st esjs slot 500 1 1 128 tbuf)))
                (check ok? => #f)
                (check stat => 'rejected-m4-ub-or-tdp)))))
        ;; Bridge 3: SRT keyless fold + bijective residual transport
        (let ((raw (make-s64vector 16 10))
              (res (make-s64vector 16 10))
              (bad (make-s64vector 16 99))
              (zpv (make-s64vector 16 0)))
          (srt-set-sym-preds-from-vec! srt zpv)
          (let-values (((ok? stat anc)
                        (lowmem-fold-and-pack-residual! st srt 256 #t #t 8888 500 40 2 raw res)))
            (check ok? => #t)
            (check stat => 'folded-and-residual-packed)
            (check anc => 1))
          ;; Unsafe LUT rejected fail-closed
          (let-values (((ok? stat _anc)
                        (lowmem-fold-and-pack-residual! st srt 256 #t #f 8889 100 60 2 raw res)))
            (check ok? => #f)
            (check stat => 'rejected-unsafe-lut-margin))
          ;; Defect M3 lossy bijection rejected fail-closed
          (let-values (((ok? stat _anc)
                        (lowmem-fold-and-pack-residual! st srt 256 #t #f 8890 500 40 2 raw bad)))
            (check ok? => #f)
            (check stat => 'rejected-lossy-bijection)))))

    (test-case "4. Std.Codec Staged JSON, CLOS-MOP 3-Arg Cache, EpistemicStage & Telemetry"
      (let* ((st    (lowmem-store-create))
             (buf   (##still-copy (make-u8vector 512 0)))
             (len   (encode-lowmem-step-into! buf 0 1 4 2 1249280 2 4 294912 2400 "admitted" (lowmem-digest-hex st)))
             (pkt   (decode-lowmem-step-u8 buf 0 len))
             (cache (make-lowmem-policy-cache))
             (sink  (make-still-telemetry-sink 2 '(admit reject)))
             (stg   (make-lowmem-stage st sink 0 1))
             (coll  (make-lowmem-telemetry-collector st)))
        (check (fx> len 40) => #t)
        (check (element? LowmemStepPacketContract pkt) => #t)
        (check (.@ pkt island) => 2)
        (check (.@ pkt verdict) => "admitted")
        ;; CLOS-MOP pillar generics + 3-arg fast cache
        (check (keyless-fold-policy ColdNoveltyServingRegime. 4 #t) => 'cold-fold-pin-anchor)
        (check (silicon-island-policy EpistemicServingRegime. 2 #t) => 'slc-cube-fused)
        (check (pingpong-stream-policy ColdNoveltyServingRegime. #t #t) => 'cold-zero-swap-stream-advance)
        (check (clos-gen-cache-call-fast! cache ColdNoveltyServingRegime. 2 7) => 'dispatch-cold-cube-pingpong)
        (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 1 7) => 'dispatch-slc-vector-fused)
        (check (clos-gen-cache-call-fast! cache ServingRegimeBase. 1 3) => 'reject-unsafe-lut)
        ;; Native :std/interface EpistemicStage + TelemetrySinkIface
        (using (es (EpistemicStage stg) :- EpistemicStage)
          (check (EpistemicStage-stage-name es) => 'single-node-lowmem-energy-engine)
          (let ((out (EpistemicStage-stage-run es '((k-ops . 500) (anchor-hash . 4242) (pin? . #t)))))
            (check (cdr (assq 'ok? out)) => #t)
            (check (cdr (assq 'island-or-code out)) => 2)
            (check (cdr (assq 'admitted-steps out)) => 1)))
        ;; Std.Telemetry CLOS (qualifier policy-append)
        (let ((ms (telemetry-collect coll)))
          (check (fx>= (length ms) 5) => #t))
        ;; Engine protocol capabilities & specialization
        (check (pair? (engine-capabilities SingleNodeLowmemEnergyEngine.)) => #t)
        (check (pair? (engine-specialize SingleNodeLowmemEnergyEngine. EpistemicServingRegime.)) => #t)))

    (test-case "5. 8-Worker Actor-Fanout Concurrent Stress (Wait-Free + Attackers + Seqlock Writers)"
      (let* ((st (lowmem-store-create))
             (err-box (make-atomic-fxbox 0))
             (threads
               (let lp ((w 0) (acc '()))
                 (if (fx>= w 8)
                   acc
                   (let ((wid w))
                     (lp (fx+ w 1)
                         (cons
                           (spawn
                             (lambda ()
                               (cond
                                 ;; 4 wait-free readers (routing + probing + telemetry)
                                 ((fx< wid 4)
                                  (let rlp ((i 0))
                                    (when (fx< i 2500)
                                      (let ((isl (lowmem-route-island-fast st (fx+ 1 (fxand i 511)))))
                                        (when (or (fx< isl 0) (fx> isl 2))
                                          (atomic-fxbox-fetch-add! err-box 1)))
                                      (lowmem-probe-m4-m5-fast st 500 40 2 0 1 12000 128 1 9999 65536 100 200)
                                      (rlp (fx+ i 1)))))
                                 ;; 2 adversarial M4/M5/LUT attackers (lock-free fast-reject!)
                                 ((fx< wid 6)
                                  (let alp ((i 0))
                                    (when (fx< i 1500)
                                      (let ((rc (lowmem-admit-step-fast!
                                                  st 64 #f #f 0 500 40 2 32
                                                  (if (fx= (fxand i 1) 0) 1 0) 1 128
                                                  0 0 65536 100 200)))
                                        (when (fx>= rc 0)
                                          (atomic-fxbox-fetch-add! err-box 1)))
                                      (alp (fx+ i 1)))))
                                 ;; 2 concurrent seqlock step writers + thermal recalibrators
                                 (else
                                  (let wlp ((i 0))
                                    (when (fx< i 120)
                                      (if (fx= (fxand i 15) 0)
                                        (lowmem-recalibrate-thermal!
                                          st (if (fx= (fxand i 31) 0) 35000 24000))
                                        (let ((ws (lowmem-stream-write-slot-fast st))
                                              (wg (lowmem-stream-write-gen-fast st)))
                                          (lowmem-admit-step-fast!
                                            st 128 #t (and (fx= wid 6) (fx= i 1))
                                            (if (and (fx= wid 6) (fx= i 1)) 77777 (fx+ (fx* wid 1000) i))
                                            500 40 2 64 0 1 128 ws wg 65536 100 200)))
                                      (wlp (fx+ i 1))))))))
                           acc)))))))
        (for-each thread-join! threads)
        (check (atomic-fxbox-ref err-box) => 0)
        (check (lowmem-safe? st) => #t)
        (check (fx= (fxand (lowmem-seqlock-version st) 1) 0) => #t)
        (check (fx> (lowmem-steps-admitted-fast st) 0) => #t)
        (check (fx>= (lowmem-rejected-total-fast st) 3000) => #t)
        (check (fx<= (lowmem-active-anchors-fast st) +KEYLESS-MAX-ANCHORS+) => #t)
        ;; Verify thermal TDP ceiling clamp and keyless anchor-bank capacity clamp
        (check (lowmem-thermal-cap-fast (lowmem-store-create +KEYLESS-RAM-CAP-KIB+ 20000)) => 20000)
        (check (lowmem-thermal-cap-fast (lowmem-store-create +KEYLESS-RAM-CAP-KIB+ 50000)) => +SILICON-TDP-CAP-MW+)
        (let ((cs-lo (keyless-chat-state-create +KEYLESS-RAM-CAP-KIB+ 131072 1048576 65536 2048 8))
              (cs-hi (keyless-chat-state-create +KEYLESS-RAM-CAP-KIB+ 131072 1048576 65536 2048 64))
              (cs-tight (keyless-chat-state-create 300 100 100 100 50 4)))
          (check (s64vector-ref (keyless-chat-state-meta cs-lo) 3) => 8)
          (check (s64vector-ref (keyless-chat-state-meta cs-hi) 3) => +KEYLESS-MAX-ANCHORS+)
          ;; Tight RAM ceiling: promote-anchor? with act < cap exceeds 300 KiB and fails closed, while non-promoting fits
          (check (keyless-chat-fold-turn! cs-tight 16 #t #f 101) => #f)
          (check (keyless-chat-fold-turn! cs-tight 16 #f #f 102) => #t))
        ;; Deep-hunt checks: lowmem-store max-anchors floor (L147) & keyless-chat-anchor-present? (L81)
        (let* ((st-a8 (lowmem-store-create +KEYLESS-RAM-CAP-KIB+ +SILICON-TDP-CAP-MW+
                                           +STREAM-RAM-FLOOR-KIB+ +STREAM-MAX-LAYER-KIB+ 8))
               (st-a0 (lowmem-store-create +KEYLESS-RAM-CAP-KIB+ +SILICON-TDP-CAP-MW+
                                           +STREAM-RAM-FLOOR-KIB+ +STREAM-MAX-LAYER-KIB+ 0))
               (cs-p  (lowmem-energy-store-chat-state st-a8)))
          (check (s64vector-ref (keyless-chat-state-meta cs-p) 3) => 8)
          (check (s64vector-ref (keyless-chat-state-meta (lowmem-energy-store-chat-state st-a0)) 3) => 1)
          (check (keyless-chat-fold-turn! cs-p 32 #t #f 555123) => #t)
          (check (keyless-chat-anchor-present? cs-p 555123) => #t)
          (check (keyless-chat-anchor-present? cs-p 999999) => #f))))))
