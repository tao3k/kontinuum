;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-19 (ADR-0209, Ceiling XI) Actor-Fanout Verification Suite:
;;;   - `Std.Testing` `define-algorithm-test-suite` PBT + O(1) verification
;;;   - Super-Byzantine 100% Sybil Flood Zero-Poisoning (`REQ-BPEM-1`)
;;;   - 3-Node Out-of-Order & Duplicated CRDT Semilattice Convergence (`REQ-BPEM-2`)
;;;   - Anti-DoS 999,999 us Flood Clamped to 500 us / >= 4333 us 120Hz Headroom (`REQ-BPEM-3`)
;;;   - Monotonic Revocation-Epoch Guard + Capability Confinement (`REQ-BPEM-4`)
;;;   - Live Bridges: Wave-17 Skill Cartridge (#32) & Ceiling XXXV Bi-Temporal Collapse
;;;   - `Std.Codec` RFC-8259 PCM Wire, CLOS-MOP `clos-gen-cache-call-fast!`,
;;;     `:std/interface` `EpistemicStage`, `Std.Telemetry` (`policy-append`)
;;;   - 8-Worker Actor-Fanout Concurrent Seqlock & CRDT Stress (`0` torn reads)

(import :std/test
        :std/interface
        :std/sync/atomic
        (only-in :std/encoding/utf8 string->utf8)
        (only-in :clan/poo/object .@ .o .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/types
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh)

(export byzantine-epistemic-mesh-spec-test
        wave-nineteen-byzantine-mesh-test)

;; ============================================================================
;; 1. `Std.Testing` Spec-Driven PBT + O(1) Complexity Verification
;; ============================================================================

(define-algorithm-spec ByzantineMeshAlgorithmSpec. [AlgorithmVerificationSpec.]
  (engine: ByzantineEpistemicMeshEngine.)
  (feature: 'byzantine-epistemic-mesh)
  (zero-ulp?: #t)

  (properties
    (property "crdt-join-commutative-and-idempotent" (spec)
      (trials: 100)
      (seed: 190209)
      ((d1 (gen-fixnum-range 1 500))
       (d2 (gen-fixnum-range 1 500)))
      (let* ((a (byzantine-mesh-create "A" 3 1 512))
             (b (byzantine-mesh-create "B" 3 1 512))
             (c (byzantine-mesh-create "C" 3 1 512))
             (d (byzantine-mesh-create "D" 3 1 512))
             (ok-fn (lambda (_d _cap _ep) #t)))
        (byzantine-mesh-admit-pcm! a d1 1 1 0 10 ok-fn)
        (byzantine-mesh-admit-pcm! b d2 1 1 0 10 ok-fn)
        (byzantine-mesh-crdt-join-fast! c a)
        (byzantine-mesh-crdt-join-fast! c b)
        (byzantine-mesh-crdt-join-fast! d b)
        (byzantine-mesh-crdt-join-fast! d a)
        (byzantine-mesh-crdt-join-fast! d b)
        (and (byzantine-mesh-bitset-equal? c d)
             (byzantine-mesh-contains-fast c (byzantine-mesh-digest->slot c d1))
             (byzantine-mesh-contains-fast c (byzantine-mesh-digest->slot c d2)))))

    (property "super-byzantine-sybil-votes-ignored" (spec)
      (trials: 100)
      (seed: 190210)
      ((d     (gen-fixnum-range 1 500))
       (votes (gen-fixnum-range 100 100000)))
      (let ((m (byzantine-mesh-create "honest" 3 1 512)))
        (let-values (((ok? status _slot)
                      (byzantine-mesh-admit-pcm! m d 1 1 votes 15 (lambda (_d _c _e) #f))))
          (and (not ok?)
               (eq? status 'proof-invalid)
               (fx= (byzantine-mesh-popcount-fast m) 0)
               (byzantine-mesh-safe? m))))))

  (complexity
    (complexity-law "o1-lockfree-still-bitset-contains-fast" (spec)
      (class: 'O-const)
      (sizes: (128 512 2048 8192))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((m (byzantine-mesh-create "bench" 3 1 n)))
          (byzantine-mesh-admit-pcm! m 42 1 1 0 10 (lambda (_d _c _e) #t))
          m))
      (op: (m _n)
        (byzantine-mesh-contains-fx m 42))))

  (benchmarks
    (benchmark "lockfree-still-bitset-contains-fx" (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 5)
      (setup: ()
        (let ((m (byzantine-mesh-create "hot" 3 1 16384)))
          (byzantine-mesh-admit-pcm! m 777 1 1 0 10 (lambda (_d _c _e) #t))
          m))
      (op: (m)
        (byzantine-mesh-contains-fx m 777)))))

(define-algorithm-test-suite byzantine-epistemic-mesh-spec-test
  "Wave-19 Byzantine Epistemic Mesh Spec Suite"
  ByzantineMeshAlgorithmSpec.)

;; ============================================================================
;; 2. Adversarial, Cross-Engine, Codec, MOP & 8-Worker Actor-Fanout Stress Tests
;; ============================================================================

(def wave-nineteen-byzantine-mesh-test
  (test-suite "Wave-19 (ADR-0209) Super-Byzantine Still-Bitset CRDT Mesh & Bridges"

    (test-case "REQ-BPEM-1: 100% Sybil/Byzantine flood rejected across all honest nodes"
      (let* ((a (byzantine-mesh-create "node-A" 3 1 1024))
             (b (byzantine-mesh-create "node-B" 3 1 1024))
             (c (byzantine-mesh-create "node-C" 3 1 1024))
             (forged-digests '(90 91 92))
             (verifier (lambda (d _cap _ep) (not (memv d forged-digests)))))
        (for-each
          (lambda (node)
            (for-each
              (lambda (fd)
                (let-values (((ok? status slot)
                              (byzantine-mesh-admit-pcm! node fd 1 1 999999 20 verifier)))
                  (check ok? => #f)
                  (check status => 'proof-invalid)
                  (check slot => -1)))
              forged-digests))
          (list a b c))
        (check (byzantine-mesh-popcount-fast a) => 0)
        (check (byzantine-mesh-popcount-fast b) => 0)
        (check (byzantine-mesh-popcount-fast c) => 0)
        (let ((tel (byzantine-mesh-telemetry a)))
          (check (cdr (assq 'poison-rejected tel)) => 3)
          (check (cdr (assq 'byzantine-votes-ignored tel)) => 2999997)
          (check (cdr (assq 'safe? tel)) => #t))))

    (test-case "REQ-BPEM-2: 3-node out-of-order duplicated CRDT gossip converges identically"
      (let* ((a (byzantine-mesh-create "node-A" 3 1 2048))
             (b (byzantine-mesh-create "node-B" 3 1 2048))
             (c (byzantine-mesh-create "node-C" 3 1 2048))
             (d1 (byzantine-mesh-digest-bytes (string->utf8 "morphism-alpha")))
             (d2 (byzantine-mesh-digest-bytes (string->utf8 "morphism-beta")))
             (d3 (byzantine-mesh-digest-bytes (string->utf8 "morphism-gamma")))
             (ok-fn (lambda (_d _cap _ep) #t)))
        (let-values (((ok1 _s1 _i1) (byzantine-mesh-admit-pcm! a d1 1 1 0 10 ok-fn))
                     ((ok2 _s2 _i2) (byzantine-mesh-admit-pcm! b d2 1 1 0 10 ok-fn))
                     ((ok3 _s3 _i3) (byzantine-mesh-admit-pcm! c d3 1 1 0 10 ok-fn)))
          (check ok1 => #t) (check ok2 => #t) (check ok3 => #t))
        ;; Out-of-order & duplicated multi-hop gossip
        (check (byzantine-mesh-crdt-join-fast! a b) => #t)
        (check (byzantine-mesh-crdt-join-fast! a c) => #t)
        (check (byzantine-mesh-crdt-join-fast! a b) => #t) ;; duplicate
        (check (byzantine-mesh-crdt-join-fast! b c) => #t)
        (check (byzantine-mesh-crdt-join-fast! b a) => #t)
        (check (byzantine-mesh-crdt-join-fast! c a) => #t)
        (check (byzantine-mesh-crdt-join-fast! c b) => #t)
        (check (byzantine-mesh-bitset-equal? a b) => #t)
        (check (byzantine-mesh-bitset-equal? b c) => #t)
        (check (byzantine-mesh-popcount-fast a) => 3)
        ;; Duplicate local admission is idempotent
        (let-values (((ok? status _slot) (byzantine-mesh-admit-pcm! a d1 1 1 0 10 ok-fn)))
          (check ok? => #t)
          (check status => 'idempotent-duplicate)
          (check (byzantine-mesh-popcount-fast a) => 3))))

    (test-case "REQ-BPEM-3 & REQ-BPEM-4: 999,999 us anti-DoS clamp, cap confinement & stale epoch drop"
      (let* ((m (byzantine-mesh-create "vsync-guard" 3 2 1024))
             (ok-fn (lambda (_d _cap _ep) #t)))
        ;; Begin 120Hz frame with 3500 us foreground compute
        (check (byzantine-mesh-begin-frame! m 3500) => 4833)
        ;; Million-microsecond Byzantine spam burst clamped to 500 us -> 4333 us headroom
        (let-values (((ok? status _slot) (byzantine-mesh-admit-pcm! m 101 1 2 50000 999999 ok-fn)))
          (check ok? => #f)
          (check status => 'dos-budget-clamped)
          (check (byzantine-mesh-frame-verify-us m) => +BPM-MAX-VERIFY-US+)
          (check (byzantine-mesh-vsync-headroom-us m) => +BPM-MIN-VSYNC-HEADROOM-US+)
          (check (byzantine-mesh-safe? m) => #t))
        ;; Fresh frame: verify stale revocation-epoch & capability excess rejection
        (byzantine-mesh-begin-frame! m 1200)
        (let-values (((ok-ep st-ep _i) (byzantine-mesh-admit-pcm! m 102 1 1 0 15 ok-fn)))
          (check ok-ep => #f)
          (check st-ep => 'stale-revocation-epoch))
        (let-values (((ok-cap st-cap _i) (byzantine-mesh-admit-pcm! m 103 4 2 0 15 ok-fn)))
          (check ok-cap => #f)
          (check st-cap => 'cap-exceeded))
        (check (byzantine-mesh-popcount-fast m) => 0)
        ;; Stale-epoch peer CRDT join rejected cleanly
        (let ((stale-peer (byzantine-mesh-create "stale" 3 1 1024)))
          (byzantine-mesh-admit-pcm! stale-peer 55 1 1 0 10 ok-fn)
          (check (byzantine-mesh-crdt-join-fast! m stale-peer) => #f)
          (check (byzantine-mesh-popcount-fast m) => 0))))

    (test-case "Live bridges: Wave-17 Skill Cartridge (#32) & Ceiling XXXV Bi-Temporal Collapse"
      (let* ((mesh (byzantine-mesh-create "bridge-host" 3 1 1024))
             (bank (skill-cartridge-bank-create 1 "iface-v1" "grammar-v1" 3 16 7500))
             (dc   (epistemic-decision-collapse-create 64 0.75))
             (kA   (decision-collapse-canonical-key "a" "d" "qA" '("x" "y") "m" "mc" 1))
             (kB   (decision-collapse-canonical-key "a" "d" "qB" '("x" "y") "m" "mc" 1)))
        ;; Import foreign cartridge 401 (probationary, NOT yet locally verified)
        (let-values (((imp-ok? _imp-st _imp-i)
                      (skill-cartridge-bank-import!
                        bank 1 "iface-v1" "grammar-v1" 1 2 #t 5 401 1 1 9200 "y")))
          (check imp-ok? => #t))
        (let-values (((ok0 st0 _s0) (byzantine-mesh-admit-from-cartridge! mesh bank 401 1 1 99 20)))
          (check ok0 => #f)
          (check st0 => 'proof-invalid))
        ;; Locally verify cartridge 401 -> now admitted into Byzantine CRDT mesh
        (let-values (((ver-ok? _ver-st)
                      (skill-cartridge-bank-verify-local! bank 401 (lambda (_id _win _txt) #t))))
          (check ver-ok? => #t))
        (let-values (((ok1 st1 sl1) (byzantine-mesh-admit-from-cartridge! mesh bank 401 1 1 0 20)))
          (check ok1 => #t)
          (check st1 => 'admitted)
          (check (byzantine-mesh-contains-fast mesh sl1) => #t))
        ;; Seal two disjoint decision-collapse cones (bit 0 = mask 1, bit 1 = mask 2)
        (check (epistemic-decision-collapse-seal! dc kA 1 1 1 1 0.92 "y" #f #f #f) => #t)
        (check (epistemic-decision-collapse-seal! dc kB 2 1 1 0 0.95 "x" #f #f #f) => #t)
        (check (epistemic-decision-collapse-lookup-fast dc kA 7500 #f) => 1)
        (check (epistemic-decision-collapse-lookup-fast dc kB 7500 #f) => 0)
        ;; Atomic mesh revocation + bi-temporal collapse tombstone on cone 1
        (let-values (((new-mep new-wep) (byzantine-mesh-revoke-and-fence-collapse! mesh dc 1 #t)))
          (check new-mep => 2)
          (check (fx> new-wep 1) => #t)
          (check (byzantine-mesh-popcount-fast mesh) => 0)
          ;; Affected cone 1 is permanently tombstoned (0 zombie resurrection!), clean cone 2 intact
          (check (epistemic-decision-collapse-lookup-fast dc kA 7500 #f) => +EDC-FAST-CONE-DIRTY+)
          (check (epistemic-decision-collapse-lookup-fast dc kB 7500 #f) => 0))))

    (test-case "Std.Codec RFC-8259 PCM wire, CLOS-MOP epoch cache, EpistemicStage & Std.Telemetry"
      (let* ((mesh (byzantine-mesh-create "codec-host" 3 1 1024))
             (dig  (byzantine-mesh-digest-bytes (string->utf8 "verified-pcm-payload")))
             (pkt  (make-byzantine-pcm-packet dig 3 2 12345 40 "lean4-proof-v1" "peer-7"))
             (bv   (encode-byzantine-pcm-u8 pkt))
             (buf  (make-u8vector 512 0))
             (n    (encode-byzantine-pcm-into! buf 0 pkt))
             (dec  (decode-byzantine-pcm-u8 bv)))
        (check (element? ByzantinePcmPacketContract pkt) => #t)
        (check (element? ByzantinePcmPacketContract dec) => #t)
        (check n => (u8vector-length bv))
        (check (.@ dec digest) => dig)
        (check (.@ dec digest-hex) => (.@ pkt digest-hex))
        (check (.@ dec revocation-epoch) => 2)
        (check (.@ dec proof-tag) => "lean4-proof-v1")
        ;; CLOS-MOP epoch-cached regime gate
        (let ((cache (make-byzantine-regime-cache)))
          (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 40 500)
                 => 'admit-ecore-and-seed-l0)
          (check (clos-gen-cache-call-fast! cache ColdNoveltyServingRegime. 40 500)
                 => 'admit-ecore-background-only)
          (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 999 500)
                 => 'clamp-anti-dos-preserve-vsync))
        ;; Native `:std/interface` `EpistemicStage`
        (let* ((sink (make-still-telemetry-sink 4 '(admitted rejected)))
               (stg  (make-byzantine-mesh-admit-stage
                       'bpm-admit mesh (lambda (_d _c _e) #t) sink 0 1))
               (res  (using (st (EpistemicStage stg) :- EpistemicStage)
                       (check (st.stage-name) => 'bpm-admit)
                       (st.stage-run
                         `((digest . ,dig) (req-cap . 1) (rev-epoch . 1) (verify-cost-us . 25))))))
          (check (cdr (assq 'ok? res)) => #t)
          (let-values (((c0 s0 _m0 _l0) (telemetry-sink-read-slot sink 0)))
            (check c0 => 1)
            (check s0 => 1)))
        ;; `Std.Telemetry` `(qualifier policy-append)` collector + sealed `.mix` derivation
        (let* ((col     (make-byzantine-mesh-telemetry-collector mesh))
               (lines   (telemetry-prometheus-lines col))
               (derived (derive-byzantine-epistemic-mesh-engine
                          (.o implementation-name: 'derived-byzantine-mesh))))
          (check (pair? lines) => #t)
          (check (element? ByzantineMeshEngineContract derived) => #t))))

    (test-case "Actor-Fanout 8-worker concurrent seqlock reads & CRDT joins (0 torn reads)"
      (let* ((dst    (byzantine-mesh-create "fanout-dst" 3 1 4096))
             (peer   (byzantine-mesh-create "fanout-peer" 3 1 4096))
             (ok-fn  (lambda (_d _c _e) #t))
             (bad    (make-atomic-fxbox 0)))
        ;; Pre-seed anchor bit 7 in dst and peer
        (byzantine-mesh-admit-pcm! dst 7 1 1 0 10 ok-fn)
        (byzantine-mesh-admit-pcm! peer 7 1 1 0 10 ok-fn)
        (byzantine-mesh-admit-pcm! peer 19 1 1 0 10 ok-fn)
        (let* ((readers
                (let lp ((r 0) (acc '()))
                  (if (fx>= r 6)
                    acc
                    (lp (fx+ r 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let rlp ((i 0))
                                (when (fx< i 2500)
                                  (let ((h7 (byzantine-mesh-contains-fx dst 7))
                                        (pc (byzantine-mesh-popcount-fast dst)))
                                    (when (or (not (fx= h7 1)) (fx< pc 1))
                                      (atomic-fxbox-fetch-add! bad 1 (memory-order relaxed))))
                                  (rlp (fx+ i 1))))))
                          acc)))))
               (writer1
                (spawn
                  (lambda ()
                    (let wlp ((i 0))
                      (when (fx< i 200)
                        (byzantine-mesh-begin-frame! dst 1000)
                        (byzantine-mesh-admit-pcm! dst (fx+ 100 i) 1 1 50 10 ok-fn)
                        (wlp (fx+ i 1)))))))
               (writer2
                (spawn
                  (lambda ()
                    (let wlp ((i 0))
                      (when (fx< i 200)
                        (byzantine-mesh-crdt-join-fast! dst peer)
                        (wlp (fx+ i 1))))))))
          (thread-join! writer1)
          (thread-join! writer2)
          (for-each thread-join! readers)
          (check (atomic-fxbox-ref bad (memory-order acquire)) => 0)
          (check (byzantine-mesh-contains-fast dst 7) => #t)
          (check (byzantine-mesh-contains-fast dst 19) => #t)
          (check (fx>= (byzantine-mesh-popcount-fast dst) 202) => #t)
          (check (fx= (fxand (byzantine-mesh-seqlock-version dst) 1) 0) => #t)
          (check (byzantine-mesh-safe? dst) => #t))))))
