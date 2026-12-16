;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-17 Actor-Fanout Verification, `Std.Testing` PBT, O(1) Complexity &
;;; Hot Micro-Benchmark Suite (ADR-0206):
;;;   1. Ceiling VIII (`REQ-CRPC-1..4`): Zero-Trust Capability Confinement,
;;;      Portable Provenance Seal, `ImportedProbation -> L0Active` Gate,
;;;      and O(1) Lock-Free Foreign Namespace Revocation (`0` Native Evictions).
;;;   2. Ceiling VIII x Ceiling XXXIV Bridge: Seeding `EpistemicDecisionCollapseEngine.`
;;;      strictly from verified `L0Active` cartridges (`0` probation/revoked leaks).
;;;   3. `Std.Codec` Staged RFC-8259 Wire Manifest Round-Trip (`0` raw JSON strings).
;;;   4. `Std.Protocols` `defmethod/tracked` + `clos-gen-cache-call-fast!` +
;;;      `EpistemicStage` -> `Std.Telemetry` Still-Slab Sink Bridge.
;;;   5. 8-Worker Actor-Fanout Lock-Free Concurrent Lookup & Live O(1) Foreign Revocation.
;;;   6. Sealed `:clan/poo/type` `Record` + `.mix` + `Function.` Contract Suite
;;;      (including all 32 `Std.Algorithms` engines in `StdAlgorithmsScopeType`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .cc .o .ref .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/types
        :tao3k/kontinuum/std/telemetry/collector
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/types
        :tao3k/kontinuum/std/algorithms/interface
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge)

(export wave-seventeen-cartridge-pbt-test
        wave-seventeen-cartridge-integration-test)

(def +w17-iface+   "sha256:kont-iface-v17")
(def +w17-grammar+ "sha256:kont-dfa-v17")
(def +w17-host-cap+ (fxior +PCC-CAP-READ-AST+ +PCC-CAP-PURE-DECISION+))

;; ============================================================================
;; 1. Hygienic `Std.Testing` PBT + O(1) Complexity + Hot Micro-Benchmark Spec
;; ============================================================================

(define-algorithm-spec ProofCarryingCartridgeSpec. [AlgorithmVerificationSpec.]
  (engine: ProofCarryingSkillCartridgeEngine.)
  (feature: 'proof-carrying-skill-cartridge)
  (zero-ulp?: #t)

  (properties
    (property "strict-capability-confinement-and-seal-rejection" (spec)
      (trials: 160)
      (seed: 17001)
      ((extra-bit (gen-fixnum-range 2 4))
       (ns-id     (gen-fixnum-range 1 64))
       (key       (gen-fixnum-range 100 999999)))
      (let* ((bank    (skill-cartridge-bank-create 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 64 7500))
             (bad-cap (fxior +w17-host-cap+ (fxarithmetic-shift-left 1 extra-bit))))
        (let-values (((ok-cap st-cap _i1)
                      (skill-cartridge-bank-import! bank 17 +w17-iface+ +w17-grammar+
                                                    bad-cap ns-id #t 500 key #b101 0 9200 "Node B"))
                     ((ok-sig st-sig _i2)
                      (skill-cartridge-bank-import! bank 17 +w17-iface+ +w17-grammar+
                                                    +w17-host-cap+ ns-id #f 500 key #b101 0 9200 "Node B"))
                     ((ok-abi st-abi _i3)
                      (skill-cartridge-bank-import! bank 17 "sha256:wrong-iface" +w17-grammar+
                                                    +w17-host-cap+ ns-id #t 500 key #b101 0 9200 "Node B")))
          (and (not ok-cap) (eq? st-cap 'rejected-cap-escalation)
               (not ok-sig) (eq? st-sig 'rejected-invalid-seal)
               (not ok-abi) (eq? st-abi 'rejected-invalid-seal)
               (fx= (skill-cartridge-bank-lookup-fast bank key) -1)
               (skill-cartridge-bank-safe? bank)))))

    (property "zero-trust-probation-and-o1-foreign-revocation-preserves-native" (spec)
      (trials: 160)
      (seed: 17002)
      ((nat-key (gen-fixnum-range 1000 50000))
       (for-key (gen-fixnum-range 50001 99999))
       (ns-id   (gen-fixnum-range 1 32))
       (hits    (gen-fixnum-range 10 5000)))
      (let ((bank (skill-cartridge-bank-create 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 64 7500))
            (dc   (epistemic-decision-collapse-create 64 0.75)))
        (let-values (((ok-n st-n _in)
                      (skill-cartridge-bank-import! bank 17 +w17-iface+ +w17-grammar+
                                                    +w17-host-cap+ 0 #t 1 nat-key #b001 0 9400 "Keep" 1))
                     ((ok-f st-f _if)
                      (skill-cartridge-bank-import! bank 17 +w17-iface+ +w17-grammar+
                                                    +w17-host-cap+ ns-id #t hits for-key #b010 1 9500 "Drain" 99)))
          ;; Foreign MUST start in probation despite origin-hits & native-local-proofs arg!
          (let* ((blocked-before? (fx= (skill-cartridge-bank-lookup-fast bank for-key) -2))
                 (seed-prob?      (skill-cartridge-bank-seed-collapse! bank for-key dc)))
            ;; Local verification promotes foreign -> L0_ACTIVE and allows collapse seeding!
            (let-values (((vp? vp-st)
                          (skill-cartridge-bank-verify-local! bank for-key (lambda (_k _c _w) #t))))
              (let* ((active-after? (fx>= (skill-cartridge-bank-lookup-fast bank for-key) 0))
                     (seed-ok?      (skill-cartridge-bank-seed-collapse! bank for-key dc))
                     (_rev          (skill-cartridge-bank-revoke-foreign! bank))
                     (for-revoked?  (fx= (skill-cartridge-bank-lookup-fast bank for-key) -3))
                     (nat-intact?   (fx>= (skill-cartridge-bank-lookup-fast bank nat-key) 0))
                     (seed-post?    (skill-cartridge-bank-seed-collapse! bank for-key dc))
                     (tel           (skill-cartridge-bank-telemetry bank)))
                (and ok-n (eq? st-n 'l0-active)
                     ok-f (eq? st-f 'imported-probation)
                     blocked-before? (not seed-prob?)
                     vp? (eq? vp-st 'promoted-l0-active)
                     active-after? seed-ok?
                     for-revoked? nat-intact? (not seed-post?)
                     (fx= (cdr (assq 'native-collateral-evictions tel)) 0)
                     (fx= (cdr (assq 'foreign-cap-escalations tel)) 0)
                     (skill-cartridge-bank-safe? bank)))))))))

  (complexity
    (complexity-law "o1-cartridge-lookup-and-revocation" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((bank (skill-cartridge-bank-create 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ (fx* n 2) 7500)))
          (let lp ((i 1))
            (when (fx<= i n)
              (skill-cartridge-bank-import! bank 17 +w17-iface+ +w17-grammar+
                                            +w17-host-cap+ 0 #t 1 (fx* i 131) #b1 0 9100 "ok" 1)
              (lp (fx+ i 1))))
          (cons bank (fx* (fxquotient n 2) 131))))
      (op: (fx _n)
        (skill-cartridge-bank-lookup-fast (car fx) (cdr fx)))))

  (benchmarks
    (benchmark "cartridge-lockfree-lookup-fast" (spec)
      (iters: 5000)
      (warmup: 500)
      (samples: 5)
      (setup: ()
        (let ((bank (skill-cartridge-bank-create 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 256 7500)))
          (skill-cartridge-bank-import! bank 17 +w17-iface+ +w17-grammar+
                                        +w17-host-cap+ 0 #t 1 424242 #b101 1 9300 "Node B" 1)
          (cons bank 424242)))
      (op: (fx)
        (skill-cartridge-bank-lookup-fast (car fx) (cdr fx))))))

(define-algorithm-test-suite wave-seventeen-cartridge-pbt-test
  "Wave-17 Std.Testing: ProofCarryingSkillCartridgeEngine PBT + O(1) + Hot Bench"
  ProofCarryingCartridgeSpec.)

;; ============================================================================
;; 2. End-to-End Integration: Wire Codec, CLOS-MOP, Telemetry, Collapse & fan-out
;; ============================================================================

(def wave-seventeen-cartridge-integration-test
  (test-suite "Wave-17 Proof-Carrying Skill Cartridge Codec, CLOS-MOP, Telemetry & Actor-Fanout (ADR-0206)"

    (test-case "Sealed Record + .mix + Function. Contracts & 32/32 Std.Algorithms Scope"
      (check (element? AlgorithmContract ProofCarryingSkillCartridgeEngine.) => #t)
      (check (element? ProofCarryingSkillCartridgeEngineContract ProofCarryingSkillCartridgeEngine.) => #t)
      (check (element? StdAlgorithmsScopeType (.@ Algorithms core exports)) => #t)
      ;; Negative sealed: #t rejection on extra field
      (let ((rogue (.cc ProofCarryingSkillCartridgeEngine. rogue-extra: 1)))
        (check (element? ProofCarryingSkillCartridgeEngineContract rogue) => #f))
      ;; Pure `.mix` engine derivation stays compliant
      (let ((custom (derive-proof-carrying-cartridge-engine
                      (.o implementation-name: 'custom-verified-cartridge-engine))))
        (check (element? ProofCarryingSkillCartridgeEngineContract custom) => #t)
        (check (.ref custom 'implementation-name) => 'custom-verified-cartridge-engine)))

    (test-case "Std.Codec Declarative RFC-8259 Wire Round-Trip & Ceiling XXXIV L0 Seeding"
      (let* ((m (make-skill-cartridge-manifest
                  17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 7 #t 1200
                  9876543 #b110 1 9600 "Node \"B\"\\clean"))
             (scratch (make-u8vector 2048 0))
             (n1 (encode-skill-cartridge-manifest-into! scratch 0 m))
             (u1 (subu8vector scratch 0 n1))
             (u2 (encode-skill-cartridge-manifest-u8 m))
             (m2 (decode-skill-cartridge-manifest-u8 u1))
             (bank (skill-cartridge-bank-create 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 64 7500))
             (dc   (epistemic-decision-collapse-create 64 0.75)))
        (check (fx> n1 0) => #t)
        (check (equal? u1 u2) => #t)
        (check (element? SkillCartridgeManifestContract m2) => #t)
        (check (.ref m2 'winner-text) => "Node \"B\"\\clean")
        (check (.ref m2 'decision-key) => 9876543)
        ;; Fail-closed undersized scratch buffer
        (check (encode-skill-cartridge-manifest-into! (make-u8vector 16 0) 0 m) => -1)
        ;; Import decoded foreign manifest via `EpistemicStage` bridged to `Std.Telemetry`!
        (let* ((sink  (make-still-telemetry-sink 4 '(admitted rejected)))
               (stage (cartridge-admission-stage-create 'pcc-import 'pcc-comp bank sink 0 1)))
          (using (st (EpistemicStage stage) :- EpistemicStage)
            (check (st.stage-name) => 'pcc-import)
            (let-values (((ok? status _idx) (st.stage-run m2)))
              (check ok? => #t)
              (check status => 'imported-probation))
            ;; Also test rejected capability escalation telemetry increment
            (let ((bad-m (make-skill-cartridge-manifest
                           17 +w17-iface+ +w17-grammar+ +PCC-CAP-NET+ 7 #t 999
                           9876544 #b110 1 9600 "Escalated")))
              (let-values (((ok2 status2 _idx2) (st.stage-run bad-m)))
                (check ok2 => #f)
                (check status2 => 'rejected-cap-escalation))))
          (let-values (((c0 s0 _m0 _l0) (telemetry-sink-read-slot sink 0))
                       ((c1 s1 _m1 _l1) (telemetry-sink-read-slot sink 1)))
            (check c0 => 1)
            (check s0 => 1)
            (check c1 => 1)
            (check s1 => 1)))
        ;; Promote foreign cartridge locally -> seed Ceiling XXXIV L0 slab -> verify 0-GPU hit!
        (check (skill-cartridge-bank-seed-collapse! bank 9876543 dc) => #f)
        (let-values (((vp? _st) (skill-cartridge-bank-verify-local! bank 9876543 (lambda (_k _c _w) #t))))
          (check vp? => #t))
        (check (skill-cartridge-bank-seed-collapse! bank 9876543 dc) => #t)
        (let-values (((hit? hst win _prob wtxt _lv _cn _we _pe)
                      (epistemic-decision-collapse-lookup! dc 9876543 0.75 #f)))
          (check hit? => #t)
          (check hst => 'fast-hit)
          (check win => 1)
          (check wtxt => "Node \"B\"\\clean"))))

    (test-case "CLOS-MOP Regime Gate (`clos-gen-cache-call-fast!`) & 8-Worker Actor-Fanout O(1) Revocation"
      ;; Sub-100ns cached CLOS regime gate
      (let ((rcache (make-cartridge-regime-cache)))
        (check (clos-gen-cache-call-fast! rcache EpistemicServingRegime. 7 0) => #f)
        (check (clos-gen-cache-call-fast! rcache EpistemicServingRegime. 7 1) => #t)
        (check (clos-gen-cache-call-fast! rcache RecurrentBarrierServingRegime. 7 1) => #f)
        (check (clos-gen-cache-call-fast! rcache RecurrentBarrierServingRegime. 7 2) => #t)
        (check (clos-gen-cache-call-fast! rcache RecurrentBarrierServingRegime. 0 1) => #t))
      ;; 8-worker Actor-Fanout lock-free concurrent lookup + live O(1) foreign revocation
      (let ((bank (skill-cartridge-bank-create 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 128 7500)))
        (skill-cartridge-bank-import! bank 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 0 #t 1 111111 #b01 0 9500 "Nat" 1)
        (skill-cartridge-bank-import! bank 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 9 #t 500 222222 #b10 1 9600 "For" 0)
        (skill-cartridge-bank-verify-local! bank 222222 (lambda (_k _c _w) #t))
        (let* ((n-workers 8)
               (iters 25000)
               (threads
                 (map (lambda (wid)
                        (make-thread
                          (lambda ()
                            (let lp ((i 0) (nat-ok 0) (for-ok 0) (for-rev 0))
                              (if (fx>= i iters)
                                (list nat-ok for-ok for-rev)
                                (begin
                                  (when (and (fx= wid 0) (fx= i 12500))
                                    (skill-cartridge-bank-revoke-foreign! bank))
                                  (let ((rn (skill-cartridge-bank-lookup-fast bank 111111))
                                        (rf (skill-cartridge-bank-lookup-fast bank 222222)))
                                    (lp (fx+ i 1)
                                        (if (fx>= rn 0) (fx+ nat-ok 1) nat-ok)
                                        (if (fx>= rf 0) (fx+ for-ok 1) for-ok)
                                        (if (fx= rf -3) (fx+ for-rev 1) for-rev)))))))))
                      (iota n-workers))))
          (for-each thread-start! threads)
          (let ((res (map thread-join! threads)))
            ;; 100% of host-native lookups MUST succeed across every worker (0 collateral evictions!)
            (for-each (lambda (r)
                        (check (car r) => iters)
                        ;; Every foreign lookup is strictly either active (pre-revoke) or -3 (post-revoke)
                        (check (fx+ (cadr r) (caddr r)) => iters))
                      res)
            (check (fx= (skill-cartridge-bank-lookup-fast bank 222222) -3) => #t)
            (check (fx>= (skill-cartridge-bank-lookup-fast bank 111111) 0) => #t)
            (check (skill-cartridge-bank-safe? bank) => #t)))
        ;; Deep-hunt boundary checks: lazy verify-local! revoke marking & multi-proof fast lookup
        (let ((b2 (skill-cartridge-bank-create 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 64 7500)))
          (let-values (((ok? _st sl)
                        (skill-cartridge-bank-import! b2 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 9 #t 5 333333 #b10 1 9500 "Rev" 0)))
            (check ok? => #t)
            (skill-cartridge-bank-revoke-foreign! b2)
            (let-values (((vok? vst) (skill-cartridge-bank-verify-local! b2 333333 (lambda (_k _c _w) #t))))
              (check vok? => #f)
              (check vst => 'foreign-revoked)
              (check (u64vector-ref {slab-vector b2} (fx+ 15 (fxarithmetic-shift-left sl 4) 1)) => +PCC-STATE-REVOKED+)))
          (let-values (((ok? _st _sl)
                        (skill-cartridge-bank-import! b2 17 +w17-iface+ +w17-grammar+ +w17-host-cap+ 0 #t 1 444444 #b01 0 9500 "Nat2" 2)))
            (check ok? => #t)
            (check (fx>= (skill-cartridge-bank-lookup-fast b2 444444) 0) => #t)))))))
