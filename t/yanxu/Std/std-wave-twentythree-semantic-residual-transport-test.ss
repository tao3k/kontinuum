;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-23 (ADR-0213, Ceiling XV) Actor-Fanout Adversarial Verification Suite:
;;;   - `Std.Testing` Property-Based Testing (`REQ-SRCT-1..4`, Cross-Plane Defect M3)
;;;   - `complexity-law` empirical `O(1)` verification on L1 immortal `still` slab
;;;   - Multi-lane vectorized encode/decode, zero-residual entailment collapse,
;;;     strict MDL bit & energy dominance, ring replay exactness
;;;   - Live bridges to Wave-19 Byzantine Mesh (#35), Wave-22 Self-Evolving
;;;     Verifier (#38), and Wave-18 Reversible Epistemic Continuation (#34)
;;;   - `Std.Codec` staged RFC-8259 JSON round-trip, `Std.Protocols` CLOS-MOP
;;;     fast cache, native `EpistemicStage`, `Std.Telemetry` collector, and
;;;     sealed Zero-Any `SrtEngineContract`
;;;   - 8-worker Actor-Fanout concurrent seqlock + Defect M3 flood stress (`0` torn reads)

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
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/reversible-epistemic-continuation)

(export semantic-residual-transport-spec-test
        std-wave-twentythree-semantic-residual-transport-test)

(def (splitmix-step s)
  (let* ((z (fxand (fx+ s #x9E3779B9) #x3FFFFFFF))
         (z (fxand (fx* (fxxor z (fxarithmetic-shift-right z 15)) #x2C1B3C6D) #x3FFFFFFF)))
    (fxxor z (fxarithmetic-shift-right z 12))))

;; ============================================================================
;; 1. `Std.Testing` Declarative PBT + Empirical `O(1)` Complexity Spec
;; ============================================================================

(define-algorithm-spec SrtStillSlabSpec. [AlgorithmVerificationSpec.]
  (engine: SemanticResidualTransportEngine.)
  (feature: 'semantic-residual-transport)
  (zero-ulp?: #t)

  (properties
    (property "two-sided-bijection-and-zero-entailment-collapse" (spec)
      (trials: 100)
      (seed: 200213)
      ((seed (gen-fixnum-range 1 100000)))
      (let* ((st      (srt-store-create 16 16))
             (preds   (make-s64vector 16 0))
             (raw-in  (make-s64vector 16 0))
             (res-buf (make-s64vector 16 0))
             (dec-buf (make-s64vector 16 0)))
        (let init ((i 0) (r seed))
          (when (fx< i 16)
            (let ((r2 (splitmix-step r)))
              (s64vector-set! preds i (fx- (fxmodulo r2 2001) 1000))
              (s64vector-set! raw-in i (s64vector-ref preds i))
              (init (fx+ i 1) r2))))
        (srt-set-sym-preds-from-vec! st preds)
        ;; 100% entailed frame collapses to mask=0 & 0 residual bits
        (let* ((ent-mask (srt-encode-frame-into! st raw-in res-buf))
               (ent-admit (srt-admit-vector-frame! st raw-in res-buf 128 16 4096 10))
               (dec-ok1 (srt-decode-frame-into! st res-buf dec-buf)))
          ;; Mutate 3 lanes and verify exact non-zero bijective round-trip + ring replay
          (s64vector-set! raw-in 2 (fx+ (s64vector-ref preds 2) 17))
          (s64vector-set! raw-in 7 (fx- (s64vector-ref preds 7) 43))
          (s64vector-set! raw-in 15 (fx+ (s64vector-ref preds 15) 99))
          (let* ((nz-mask (srt-encode-frame-into! st raw-in res-buf))
                 (nz-admit (srt-admit-vector-frame! st raw-in res-buf 128 16 4096 10))
                 (dec-ok2 (srt-decode-frame-into! st res-buf dec-buf))
                 (rep-buf (make-s64vector 16 0))
                 (rep-ok  (srt-replay-ring-into! st 1 rep-buf)))
            (and (fx= ent-mask 0)
                 (eq? ent-admit 'admitted-entailed-zero-bit)
                 dec-ok1 dec-ok2 rep-ok
                 (fx= nz-mask (fxior (fxarithmetic-shift-left 1 2)
                                     (fxior (fxarithmetic-shift-left 1 7)
                                            (fxarithmetic-shift-left 1 15))))
                 (eq? nz-admit 'admitted-bijective-residual)
                 (srt-safe? st)
                 (srt-mdl-dominant-fast? st)
                 (fx= (srt-accepted-frames-fast st) 2)
                 (fx= (srt-entailed-zero-frames-fast st) 1)
                 (fx= (srt-nonzero-residual-frames-fast st) 1)
                 ;; 128 + (128 + 3*16) = 304 < 8192
                 (fx= (srt-total-sem-bits-fast st) 304)
                 (fx= (srt-total-raw-bits-fast st) 8192)
                 (let chk ((i 0))
                   (cond ((fx>= i 16) #t)
                         ((and (fx= (s64vector-ref dec-buf i) (s64vector-ref raw-in i))
                               (fx= (s64vector-ref rep-buf i) (s64vector-ref raw-in i)))
                          (chk (fx+ i 1)))
                         (else #f))))))))

    (property "defect-m3-lossy-and-mdl-firewall-conservation" (spec)
      (trials: 100)
      (seed: 200214)
      ((seed (gen-fixnum-range 1 100000)))
      (let ((st (srt-store-create 32 32)))
        (srt-set-sym-pred! st 0 100)
        (srt-set-sym-pred! st 1 -50)
        (let lp ((i 0) (rng seed) (exp-acc 0) (exp-ent 0) (exp-lossy 0) (exp-mdl 0))
          (if (fx>= i 30)
            (and (srt-safe? st)
                 (srt-mdl-dominant-fast? st)
                 (fx= (srt-accepted-frames-fast st) exp-acc)
                 (fx= (srt-entailed-zero-frames-fast st) exp-ent)
                 (fx= (srt-rejected-lossy-fast st) exp-lossy)
                 (fx= (srt-rejected-mdl-fast st) exp-mdl))
            (let* ((r1 (splitmix-step rng))
                   (mode (fxmodulo r1 4))
                   (lane (fxand r1 1))
                   (sp (srt-sym-pred-ref-fast st lane)))
              (cond
                ((fx= mode 0) ;; Entailed 0-bit
                 (let ((v (srt-admit-scalar-frame! st lane sp 0 128 16 4096 10)))
                   (and (eq? v 'admitted-entailed-zero-bit)
                        (lp (fx+ i 1) r1 (fx+ exp-acc 1) (fx+ exp-ent 1) exp-lossy exp-mdl))))
                ((fx= mode 1) ;; Bijective non-zero residual
                 (let* ((delta (fx+ 1 (fxmodulo r1 500)))
                        (v (srt-admit-scalar-frame! st lane (fx+ sp delta) delta 128 16 4096 10)))
                   (and (eq? v 'admitted-bijective-residual)
                        (lp (fx+ i 1) r1 (fx+ exp-acc 1) exp-ent exp-lossy exp-mdl))))
                ((fx= mode 2) ;; Defect M3 forged lossy packet (drops non-zero residual!)
                 (let ((v (srt-admit-scalar-frame! st lane (fx+ sp 27) 0 128 16 4096 10)))
                   (and (eq? v 'rejected-lossy-bijection)
                        (lp (fx+ i 1) r1 exp-acc exp-ent (fx+ exp-lossy 1) exp-mdl))))
                (else         ;; MDL over-budget packet (sem-bits >= raw-bits)
                 (let ((v (srt-admit-scalar-frame! st lane (fx+ sp 5) 5 4096 16 4096 10)))
                   (and (eq? v 'rejected-mdl-budget)
                        (lp (fx+ i 1) r1 exp-acc exp-ent exp-lossy (fx+ exp-mdl 1))))))))))))

  (complexity
    (complexity-law "still-slab-scalar-verify-o1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((st (srt-store-create 32 (if (fx< n 64) 64 n))))
          (srt-set-sym-pred! st 5 42)
          st))
      (op: (st n)
        (let lp ((i 0) (acc 0))
          (if (fx>= i 128)
            acc
            (lp (fx+ i 1)
                (if (srt-verify-scalar-bijection-fast? st 5 59 17) (fx+ acc 1) acc)))))))

  (benchmarks))

(define-algorithm-test-suite semantic-residual-transport-spec-test
  "Std.Testing PBT + O(1) Spec for Wave-23 SemanticResidualTransportEngine."
  SrtStillSlabSpec.)

;; ============================================================================
;; 2. Full Functional, 3-Bridge, Codec, CLOS-MOP, Telemetry & Actor-Fanout Suite
;; ============================================================================

(def std-wave-twentythree-semantic-residual-transport-test
  (test-suite "Wave-23 (ADR-0213, Ceiling XV) Still-Slab Bijective Semantic Residual Transport"

    (test-case "REQ-SRCT-1..4: Exact 19.2x MDL 3-frame scenario + Defect M3 rejection"
      (let ((st (srt-store-create 32 64)))
        (srt-set-sym-pred! st 0 77)
        (srt-set-sym-pred! st 1 10)
        ;; 2 entailed zero-bit frames (128 b each) + 1 residual frame (128 + 256 = 384 b)
        (check (srt-admit-scalar-frame! st 0 77 0 128 256 4096 10) => 'admitted-entailed-zero-bit)
        (check (srt-admit-scalar-frame! st 0 77 0 128 256 4096 10) => 'admitted-entailed-zero-bit)
        (check (srt-admit-scalar-frame! st 1 27 17 128 256 4096 10) => 'admitted-bijective-residual)
        ;; 128 + 128 + 384 = 640 < 12288 (exact 19.2x bit reduction from Ceiling XV spec!)
        (check (srt-total-sem-bits-fast st) => 640)
        (check (srt-total-raw-bits-fast st) => 12288)
        (check (srt-total-energy-saved-fast st) => (fx* (fx- 12288 640) 10))
        (check (srt-mdl-dominant-fast? st) => #t)
        ;; Adversarial Defect M3 packet forging residual=0 for raw=27, symPred=10
        (let ((sq-before (srt-seqlock-version st)))
          (check (srt-admit-scalar-frame! st 1 27 0 128 256 4096 10) => 'rejected-lossy-bijection)
          (check (srt-seqlock-version st) => sq-before) ;; zero seqlock bump on lock-free reject!
          (check (srt-rejected-lossy-fast st) => 1)
          (check (srt-accepted-frames-fast st) => 3)
          (check (srt-safe? st) => #t))))

    (test-case "Live Bridge 1: Wave-19 Byzantine Epistemic Mesh (#35) blocks lossy & forwards verified"
      (let ((st   (srt-store-create 32 64))
            (mesh (byzantine-mesh-create "srt-peer-1" #x0F)))
        (srt-set-sym-pred! st 3 500)
        ;; Defect M3 forged packet MUST be rejected before touching mesh
        (check (srt-admit-and-publish-to-mesh! st mesh 3 525 0 128 16 4096 10 #x03 100)
               => 'rejected-lossy-bijection)
        (check (cdr (assq 'mesh-forwards (srt-telemetry st))) => 0)
        ;; Valid bijective residual frame publishes cleanly into mesh at live epoch
        (check (srt-admit-and-publish-to-mesh! st mesh 3 525 25 128 16 4096 10 #x03 100)
               => 'published-bijective-to-mesh)
        (check (cdr (assq 'mesh-forwards (srt-telemetry st))) => 1)
        (check (srt-safe? st) => #t)))

    (test-case "Live Bridge 2: Wave-22 Self-Evolving Verifier (#38) gates transport on sound TCB"
      (let ((st  (srt-store-create 32 64))
            (sev (sev-store-create 256 1)))
        (srt-set-sym-pred! st 2 100)
        (sev-seed-root-state! sev 7)
        (sev-compose-tactic-state! sev 7 #t 'proposer-a 'endorser-b 40)
        ;; Unverified state 99 rejected before transport admission
        (check (srt-verify-and-admit-via-sev! st sev 99 2 100 0) => 'rejected-sev-unverified)
        (check (srt-accepted-frames-fast st) => 0)
        ;; Verified L1 fast-oracle state 7 admitted cleanly
        (check (srt-verify-and-admit-via-sev! st sev 7 2 119 19) => 'admitted-bijective-residual)
        (check (cdr (assq 'sev-verified-frames (srt-telemetry st))) => 1)
        (check (srt-safe? st) => #t)))

    (test-case "Live Bridge 3: Wave-18 Reversible Epistemic Continuation (#34) exact delta & rewind"
      (let ((st  (srt-store-create 32 64))
            (rec (reversible-slab-create 16 64)))
        (srt-set-sym-pred! st 4 200)
        (reversible-slab-init-cell! rec 0 200 1)
        ;; Lossy packet blocked -> cell untouched
        (check (srt-admit-and-apply-reversible! st rec 0 1 4 235 0) => 'rejected-lossy-bijection)
        (check (reversible-slab-read-cell-fast rec 0) => 200)
        ;; Verified residual +35 applied to reversible slab -> cell becomes 235
        (check (srt-admit-and-apply-reversible! st rec 0 1 4 235 35)
               => 'admitted-and-recorded-reversible)
        (check (reversible-slab-read-cell-fast rec 0) => 235)
        (check (cdr (assq 'rec-deltas-applied (srt-telemetry st))) => 1)
        ;; Surgical cone rewind restores exact original 200 with 0 drift!
        (check (reversible-slab-rewind-cone! rec 1) => 1)
        (check (reversible-slab-read-cell-fast rec 0) => 200)))

    (test-case "Std.Codec staged RFC-8259 JSON, CLOS-MOP fast cache, EpistemicStage, Telemetry & Sealed Contract"
      (let* ((st   (srt-store-create 32 64))
             (buf  (make-u8vector 512 0))
             (sink (make-still-telemetry-sink 4 '(admit reject)))
             (stg  (make-srt-transport-stage 'srt-gate st sink 0 1))
             (pc   (make-srt-policy-cache)))
        (srt-set-sym-pred! st 0 88)
        ;; Stage execution via native `:std/interface` `EpistemicStage`
        (let* ((r1 (using (es (EpistemicStage stg) :- EpistemicStage)
                     (EpistemicStage-stage-run es '((lane . 0) (raw-val . 88) (sent-res . 0)))))
               (r2 (using (es (EpistemicStage stg) :- EpistemicStage)
                     (EpistemicStage-stage-run es '((lane . 0) (raw-val . 99) (sent-res . 0))))))
          (check (cdr (assq 'ok? r1)) => #t)
          (check (cdr (assq 'verdict r1)) => 'admitted-entailed-zero-bit)
          (check (cdr (assq 'ok? r2)) => #f)
          (check (cdr (assq 'verdict r2)) => 'rejected-lossy-bijection)
          (let-values (((c0 _s0 _m0 _l0) (telemetry-sink-read-slot sink 0))
                       ((c1 _s1 _m1 _l1) (telemetry-sink-read-slot sink 1)))
            (check c0 => 1)
            (check c1 => 1)))
        ;; Staged RFC-8259 JSON encode-into! & sealed decode round-trip
        (let* ((hex (srt-chain-digest-hex st))
               (len (encode-srt-frame-into!
                      buf 0 (srt-stream-epoch-fast st) (srt-accepted-frames-fast st)
                      (srt-entailed-zero-frames-fast st) (srt-rejected-lossy-fast st)
                      (srt-total-sem-bits-fast st) (srt-total-raw-bits-fast st)
                      (srt-total-energy-saved-fast st) hex))
               (pkt (decode-srt-frame-u8 buf 0 len)))
          (check (fx> len 40) => #t)
          (check (element? SrtFramePacketContract pkt) => #t)
          (check (.@ pkt accepted-frames) => 1)
          (check (.@ pkt entailed-zero-frames) => 1)
          (check (.@ pkt rejected-lossy) => 1)
          (check (.@ pkt chain-digest-hex) => hex))
        ;; CLOS-MOP fast cache (`clos-gen-cache-call-fast!`)
        (check (clos-gen-cache-call-fast! pc EpistemicServingRegime. #t 0)
               => 'zero-bit-epistemic-collapse)
        (check (clos-gen-cache-call-fast! pc EpistemicServingRegime. #f 0)
               => 'l1-still-slab-residual-stream)
        (check (clos-gen-cache-call-fast! pc EpistemicServingRegime. #t 1)
               => 'strict-bijection-quarantine)
        (check (clos-gen-cache-call-fast! pc ColdNoveltyServingRegime. #f 0)
               => 'cold-novelty-verified-residual)
        ;; `Std.Telemetry` collector (`qualifier policy-append`)
        (let* ((col (make-srt-telemetry-collector st))
               (ms  (telemetry-collect col)))
          (check (fx>= (length ms) 5) => #t))
        ;; Sealed explicit POO `SrtEngineContract` + `derive-srt-engine`
        (check (element? SrtEngineContract SemanticResidualTransportEngine.) => #t)
        (check (element? AlgorithmContract SemanticResidualTransportEngine.) => #t)
        (let ((d (derive-srt-engine (.o default-ring-cap: 128))))
          (check (.@ d default-ring-cap) => 128))
        (check (engine-contract-admissible?
                 SemanticResidualTransportEngine. '((lanes . 32) (silent-corruptions . 0)
                                                    (sem-bits . 128) (raw-bits . 4096))) => #t)
        (check (engine-contract-admissible?
                 SemanticResidualTransportEngine. '((lanes . 32) (silent-corruptions . 1)
                                                    (sem-bits . 128) (raw-bits . 4096))) => #f)))

    (test-case "Actor-Fanout 8-Worker Concurrent Seqlock Readers + Defect M3 Flood Stress (0 torn reads)"
      (let* ((st    (srt-store-create 32 64))
             (errs  (make-atomic-fxbox 0))
             (done  (make-atomic-fxbox 0)))
        (let init ((i 0))
          (when (fx< i 32)
            (srt-set-sym-pred! st i (fx* i 10))
            (init (fx+ i 1))))
        ;; 4 concurrent writers mixing valid entailed, valid residual, and Defect M3 floods
        ;; + 4 concurrent lock-free seqlock readers checking invariant consistency
        (let ((threads
               (let mk ((w 0) (acc '()))
                 (if (fx>= w 8)
                   acc
                   (let ((t (make-thread
                              (lambda ()
                                (if (fx< w 4)
                                  (let lp ((k 0))
                                    (when (fx< k 150)
                                      (let* ((lane (fxand (fx+ k w) 31))
                                             (sp   (fx* lane 10)))
                                        (cond
                                          ((fx= (fxmodulo k 3) 0)
                                           (srt-admit-scalar-frame! st lane sp 0 128 16 4096 10))
                                          ((fx= (fxmodulo k 3) 1)
                                           (srt-admit-scalar-frame! st lane (fx+ sp 7) 7 128 16 4096 10))
                                          (else
                                           (let ((v (srt-admit-scalar-frame! st lane (fx+ sp 99) 0 128 16 4096 10)))
                                             (unless (eq? v 'rejected-lossy-bijection)
                                               (atomic-fxbox-fetch-add! errs 1))))))
                                      (lp (fx+ k 1))))
                                  (let lp ((k 0))
                                    (when (fx< k 400)
                                      (unless (and (srt-safe? st) (srt-mdl-dominant-fast? st))
                                        (atomic-fxbox-fetch-add! errs 1))
                                      (lp (fx+ k 1)))))
                                (atomic-fxbox-fetch-add! done 1)))))
                     (thread-start! t)
                     (mk (fx+ w 1) (cons t acc)))))))
          (for-each thread-join! threads)
          (check (atomic-fxbox-ref done) => 8)
          (check (atomic-fxbox-ref errs) => 0)
          (check (srt-safe? st) => #t)
          (check (srt-accepted-frames-fast st) => 400)
          (check (srt-entailed-zero-frames-fast st) => 200)
          (check (srt-nonzero-residual-frames-fast st) => 200)
          (check (srt-rejected-lossy-fast st) => 200)
          ;; Non-power-of-two ring capacity must round up to next power of 2
          (check (srt-ring-cap (srt-store-create 8 10)) => 16)
          ;; Deep-hunt checks: oversized/undersized res-vec in srt-decode-frame-into! (L274)
          ;; and srt-admit-vector-frame! bijection loop (L380)
          (let ((st4    (srt-store-create 4 16))
                (res-ok (s64vector 1 2 3 4 99 99))
                (res-sm (s64vector 1 2))
                (out4   (make-s64vector 4 0))
                (raw-ok (s64vector 11 22 33 44))
                (raw-bd (s64vector 99 22 33 44)))
            (let lp ((i 0))
              (when (fx< i 4)
                (srt-set-sym-pred! st4 i (fx* (fx+ i 1) 10))
                (lp (fx+ i 1))))
            (check (srt-decode-frame-into! st4 res-ok out4) => #t)
            (check (s64vector-ref out4 3) => 44)
            (check (srt-decode-frame-into! st4 res-sm out4) => #f)
            (check (srt-admit-vector-frame! st4 raw-ok (s64vector 1 2 3 4) 128 16 4096 10) => 'admitted-bijective-residual)
            (check (srt-admit-vector-frame! st4 raw-bd (s64vector 1 2 3 4) 128 16 4096 10) => 'rejected-lossy-bijection)))))))
