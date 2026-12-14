;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-17 (Ceiling XXXV / Defects M34a-M34e Closure) Hygienic `Std.Testing`
;;; POO PBT, Complexity, Actor-Fanout Seqlock Concurrency & `Std.Codec` Still Wire-Ring
;;; Verification Suite (`t/yanxu/Std/std-wave-seventeen-zombie-free-seqlock-collapse-pbt-test.ss`).

(import :std/test
        :std/interface
        :std/iter
        :std/encoding/json
        :std/list/walist
        :std/sync/atomic
        (only-in :clan/poo/object .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/features/epistemic-decision-collapse/types
        :tao3k/kontinuum/std/algorithms/features/epistemic-decision-collapse/objects
        :tao3k/kontinuum/server/wire/epistemic-wire-codec)

(export wave-seventeen-zombie-free-collapse-pbt-test
        wave-seventeen-seqlock-mop-and-wire-ring-test)

(define-algorithm-spec BiTemporalZombieFreeCollapseSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicDecisionCollapseEngine.)
  (feature: 'epistemic-decision-collapse)
  (zero-ulp?: #t)

  (properties
    (property "zero-zombie-after-commit-fact-change-and-disjoint-preservation" (spec)
      (trials: 160)
      (seed: 17001)
      ((b1 (gen-fixnum-range 0 24))
       (b2 (gen-fixnum-range 25 50))
       (w1 (gen-fixnum-range 0 5))
       (w2 (gen-fixnum-range 0 5)))
      (let* ((dc  (epistemic-decision-collapse-create 64 0.75))
             (m1  (fxarithmetic-shift-left 1 b1))
             (m2  (fxarithmetic-shift-left 1 b2))
             (k1  (decision-collapse-canonical-key "a1" "d1" "q1" '("o0" "o1") "m" "bilinear" 1))
             (k2  (decision-collapse-canonical-key "a2" "d2" "q2" '("o0" "o1") "m" "bilinear" 1))
             (s1  (epistemic-decision-collapse-seal! dc k1 m1 1 1 w1 0.92 "old-v" #f #f))
             (s2  (epistemic-decision-collapse-seal! dc k2 m2 1 1 w2 0.95 "disj-v" #f #f))
             (_r  (epistemic-decision-collapse-retract-facts! dc m1))
             ;; Causal fact mutation clears dirty bit AND stamps per-bit epoch!
             (wep (epistemic-decision-collapse-commit-fact-change! dc m1)))
        (let-values (((h1 st1 _rw1 _p1 _t1 _l1 _c1 _we1 _pe1)
                      (epistemic-decision-collapse-lookup! dc k1 0.5 #f m1))
                     ((h2 st2 rw2 _p2 _t2 _l2 _c2 _we2 _pe2)
                      (epistemic-decision-collapse-lookup! dc k2 0.5 #f m2)))
          ;; Fresh post-mutation seal at `wep` restores valid L0 hit with new verdict
          (let ((s1-new (epistemic-decision-collapse-seal! dc k1 m1 wep 1 (fx+ w1 1) 0.96 "new-v" #f #f)))
            (let-values (((h1n st1n rw1n _pn tn _ln _cn _wen _pen)
                          (epistemic-decision-collapse-lookup! dc k1 0.5 #f m1)))
              (and s1 s2 s1-new
                   (fx= (epistemic-decision-collapse-dirty-mask dc) 0)
                   (fx= (epistemic-decision-collapse-bit-epoch dc b1) wep)
                   (fx= (epistemic-decision-collapse-bit-epoch dc b2) 0)
                   ;; M34a: pre-mutation k1 MUST NEVER resurrect!
                   (not h1) (eq? st1 'cone-epoch-stale)
                   ;; Disjoint k2 MUST survive 100%!
                   h2 (eq? st2 'fast-hit) (fx= rw2 w2)
                   ;; Fresh post-mutation seal MUST serve new verdict!
                   h1n (eq? st1n 'fast-hit) (fx= rw1n (fx+ w1 1)) (string=? tn "new-v")
                   (epistemic-decision-collapse-safe? dc)))))))

    (property "request-cone-symmetry-and-dirty-req-cone-firewall" (spec)
      (trials: 160)
      (seed: 17002)
      ((b1 (gen-fixnum-range 0 24))
       (b2 (gen-fixnum-range 25 50)))
      (let* ((dc  (epistemic-decision-collapse-create 64 0.75))
             (m1  (fxarithmetic-shift-left 1 b1))
             (m2  (fxarithmetic-shift-left 1 b2))
             (m12 (fxior m1 m2))
             (k1  (decision-collapse-canonical-key "a" "d" "q" '("x" "y") "m" "probe" 1))
             (s1  (epistemic-decision-collapse-seal! dc k1 m1 1 1 0 0.90 "x" #f #f)))
        ;; Wider req-cone MUST fail closed with 'cone-mismatch even when clean
        (let-values (((hm stm _w _p _t _l _c _we _pe)
                      (epistemic-decision-collapse-lookup! dc k1 0.5 #f m12))
                     ((hok stok _w2 _p2 _t2 _l2 _c2 _we2 _pe2)
                      (epistemic-decision-collapse-lookup! dc k1 0.5 #f m1)))
          ;; Retracting m2 MUST block req-cone m12 as 'cone-dirty while exact m1 stays clean
          (epistemic-decision-collapse-retract-facts! dc m2)
          (let-values (((hd std _w3 _p3 _t3 _l3 _c3 _we3 _pe3)
                        (epistemic-decision-collapse-lookup! dc k1 0.5 #f m12))
                       ((hc stc _w4 _p4 _t4 _l4 _c4 _we4 _pe4)
                        (epistemic-decision-collapse-lookup! dc k1 0.5 #f m1)))
            (and s1
                 (not hm) (eq? stm 'cone-mismatch)
                 hok (eq? stok 'fast-hit)
                 (not hd) (eq? std 'cone-dirty)
                 hc (eq? stc 'fast-hit)
                 (epistemic-decision-collapse-safe? dc))))))

    (property "monolithic-still-slab-header-alignment-and-wire-ring-bounds" (spec)
      (trials: 128)
      (seed: 17003)
      ((cap (gen-fixnum-range 16 64))
       (idx (gen-fixnum-range 0 15)))
      (let* ((dc     (epistemic-decision-collapse-create cap 0.75))
             (iface  (cast StillSlabIface dc))
             (pad    (StillSlabIface-pad-words iface))
             (stride (StillSlabIface-stride-words iface))
             (scnt   (StillSlabIface-slot-count iface))
             (ring   (still-wire-ring-create 8 4096)))
        (let-values (((slot-idx buf len)
                      (encode-decision-hit-json-into-ring!
                        ring #t "req-pbt" "openjev-4b" "Node B" 1733600000
                        3 1 #b101 "bilinear" "head-p" #t 1 9425 "Node B" "s1" "dfa-constrained")))
          (let ((ok? (and (fx= pad 15)
                          (fx= stride 16)
                          (fx>= scnt 16)
                          (fx= (fxmodulo (slab-cell-aligned-byte-addr 8 pad idx stride) 128) 0)
                          (fx>= slot-idx 0)
                          (u8vector? buf)
                          (fx> len 64)
                          (fx<= len 4096)
                          (fx= (still-wire-ring-active-borrows ring) 1)
                          (fx= (still-wire-ring-dispatches ring) 1)
                          (fx= (still-wire-ring-overflows ring) 0))))
            (still-wire-ring-release-slot! ring slot-idx)
            (and ok? (fx= (still-wire-ring-active-borrows ring) 0)))))))

  (complexity
    (complexity-law "lockfree-seqlock-lookup-with-cone-check-O1" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((dc (epistemic-decision-collapse-create (fx* n 2) 0.75)))
          (let lp ((i 1))
            (when (fx<= i n)
              (epistemic-decision-collapse-seal!
                dc (fx+ 200000 i) #b1010 1 1 (fxremainder i 4) 0.94 "ok" #f #f)
              (lp (fx+ i 1))))
          dc))
      (op: (dc n)
        (let-values (((h _s _w _p _t _l _c _we _pe)
                      (epistemic-decision-collapse-lookup!
                        dc (fx+ 200000 (fxquotient n 2)) 0.5 #f #b1010)))
          h))))

  (benchmarks
    (benchmark "lockfree-seqlock-lookup-hot" (spec)
      (iters: 4000)
      (warmup: 300)
      (samples: 5)
      (setup: ()
        (let ((dc (epistemic-decision-collapse-create 256 0.75))
              (k  (decision-collapse-canonical-key
                    "Incident" "Active" "Primary?" '("A" "B") "openjev-4b" "bilinear" 1)))
          (epistemic-decision-collapse-seal! dc k #b101 1 1 1 0.93 "B" #f #f)
          (cons dc k)))
      (op: (fx)
        (let-values (((h _s _w _p _t _l _c _we _pe)
                      (epistemic-decision-collapse-lookup! (car fx) (cdr fx) 0.5 #f #b101)))
          h)))

    (benchmark "still-wire-ring-decision-hit-encode-hot" (spec)
      (iters: 4000)
      (warmup: 300)
      (samples: 5)
      (setup: () (still-wire-ring-create 16 4096))
      (op: (ring)
        (let-values (((slot-idx _buf len)
                      (encode-decision-hit-json-into-ring!
                        ring #t "req-1" "openjev-4b" "Node B" 1733600000
                        2 1 #b101 "bilinear" "head-p" #t 1 9350 "Node B" "s1" "dfa-constrained")))
          (when (fx>= slot-idx 0)
            (still-wire-ring-release-slot! ring slot-idx))
          len)))))

(define-algorithm-test-suite wave-seventeen-zombie-free-collapse-pbt-test
  "Wave-17 Ceiling XXXV Bi-Temporal Zombie-Free Seqlock & Wire-Ring PBT"
  BiTemporalZombieFreeCollapseSpec.)

(def wave-seventeen-seqlock-mop-and-wire-ring-test
  (test-suite "Wave-17 Ceiling XXXV Contracts, CLOS-MOP, Still Wire-Ring & Actor-Fanout Seqlock"
    (test-case "Sealed Record contracts, feature scope, StillSlabIface iter & TelemetryObservable"
      (let* ((scope (EnableEpistemicDecisionCollapse (.o)))
             (dc    (epistemic-decision-collapse-create 32 0.75))
             (bases (for/collect ((b (in-still-slab-slots dc))) b))
             (obs   (cast TelemetryObservable dc)))
        (check (element? EpistemicDecisionCollapseEngineContract EpistemicDecisionCollapseEngine.) => #t)
        (check (element? EpistemicDecisionCollapseFeatureScopeType scope) => #t)
        (check (length bases) => 32)
        (check (car bases) => 15)
        (check (cadr bases) => 31)
        (check (WAList? (TelemetryObservable-telemetry-walist obs)) => #t)))

    (test-case "ADR-0203 defmethod/tracked CLOS admissibility, capabilities & regime dispatch"
      (let ((caps (engine-capabilities EpistemicDecisionCollapseEngine.)))
        (check (and (memq 'bitemporal-per-bit-causal-epochs caps) #t) => #t)
        (check (and (memq 'srfi-atomic-seqlock-still-slab caps) #t) => #t)
        (check (and (memq 'req-cone-symmetry-firewall caps) #t) => #t))
      (check (engine-contract-admissible? EpistemicDecisionCollapseEngine.
               '((req-cone-mask . 5) (slot-cone-mask . 5) (dirty-mask . 0)
                 (slot-policy-epoch . 1) (cur-policy-epoch . 1)
                 (slot-world-epoch . 4) (max-cone-bit-epoch . 3))) => #t)
      ;; Stale bit-epoch fails closed!
      (check (engine-contract-admissible? EpistemicDecisionCollapseEngine.
               '((req-cone-mask . 5) (slot-cone-mask . 5) (dirty-mask . 0)
                 (slot-policy-epoch . 1) (cur-policy-epoch . 1)
                 (slot-world-epoch . 2) (max-cone-bit-epoch . 3))) => #f)
      ;; Cone mismatch fails closed!
      (check (engine-contract-admissible? EpistemicDecisionCollapseEngine.
               '((req-cone-mask . 7) (slot-cone-mask . 5) (dirty-mask . 0)
                 (slot-policy-epoch . 1) (cur-policy-epoch . 1)
                 (slot-world-epoch . 4) (max-cone-bit-epoch . 3))) => #f)
      (check (cdr (assq 'strategy (engine-specialize EpistemicDecisionCollapseEngine. EpistemicServingRegime.)))
             => 'lockfree-seqlock-l0-before-metal)
      (check (cdr (assq 'strategy (engine-specialize EpistemicDecisionCollapseEngine. ColdNoveltyServingRegime.)))
             => 'zero-probe-bypass-to-l1-or-l3))

    (test-case "Staged Std.Codec decision-hit chat & text RFC-8259 round-trip over still-wire-ring"
      (let ((ring (still-wire-ring-create 4 4096))
            (tiny (still-wire-ring-create 4 256))
            (jopt (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t)))
        ;; Chat round-trip
        (let-values (((idx buf len)
                      (encode-decision-hit-json-into-ring!
                        ring #t "req-c" "openjev-4b" "Route \"Node B\"\nOK" 1733600001
                        7 2 5 "bilinear" "head-p" #t 1 9450 "Node B" "sess-9" "dfa-constrained")))
          (check (fx>= idx 0) => #t)
          (check (still-wire-ring-active-borrows ring) => 1)
          (check (fx> len 100) => #t)
          (let* ((sub (subu8vector buf 0 len))
                 (obj (u8vector->json sub jopt))
                 (dh  (hash-get (hash-get obj "kontinuum") "decision_head")))
            (still-wire-ring-release-slot! ring idx)
            (check (still-wire-ring-active-borrows ring) => 0)
            (check (hash-get obj "object") => "chat.completion")
            (check (hash-get dh "tier") => "l0-epistemic-decision-hit")
            (check (hash-get dh "gpu_invoked") => #f)
            (check (hash-get dh "lockfree_tier_zero") => #t)
            (check (hash-get dh "world_epoch") => 7)
            (check (hash-get dh "policy_epoch") => 2)
            (check (hash-get dh "cone_mask") => 5)
            (check (hash-get dh "winner_probability_bp") => 9450)))
        ;; Text completion round-trip
        (let-values (((idx buf len)
                      (encode-decision-hit-json-into-ring!
                        ring #f "req-t" "openjev-4b" "Node A" 1733600002
                        8 2 1 "linear-probe" "head-lp" #t 0 8800 "Node A" "" "dfa-constrained")))
          (check (fx>= idx 0) => #t)
          (check (fx> len 100) => #t)
          (let* ((sub (subu8vector buf 0 len))
                 (obj (u8vector->json sub jopt)))
            (still-wire-ring-release-slot! ring idx)
            (check (still-wire-ring-active-borrows ring) => 0)
            (check (hash-get obj "object") => "text_completion")))
        ;; Undersized ring fails closed with -1, releases borrowed slot immediately, and increments overflows!
        (let-values (((idx buf len)
                      (encode-decision-hit-json-into-ring!
                        tiny #t "req-ov" "openjev-4b" "Node B" 1733600003
                        1 1 1 "bilinear" "head-p" #t 1 9000 "Node B" "s" "dfa-constrained")))
          (check idx => -1)
          (check buf => #f)
          (check len => -1)
          (check (still-wire-ring-active-borrows tiny) => 0)
          (check (still-wire-ring-overflows tiny) => 1))))

    (test-case "Actor-Fanout multi-actor concurrent seqlock readers vs writer observe 0 torn reads"
      (let* ((dc      (epistemic-decision-collapse-create 64 0.75))
             (k1      (decision-collapse-canonical-key "fanout-a" "fanout-d" "q" '("opt0" "opt1") "m" "bi" 1))
             (m1      #b0001)
             (done?   (make-atomic-fxbox 0))
             (torn    (make-atomic-fxbox 0))
             (hits    (make-atomic-fxbox 0)))
        ;; Seed consistent pair: winner=0 <-> "opt0", winner=1 <-> "opt1"
        (epistemic-decision-collapse-seal! dc k1 m1 1 1 0 0.95 "opt0" #f #f)
        (let ((readers
                (map (lambda (_r)
                       (spawn
                         (lambda ()
                           (let lp ((i 0))
                             (when (and (fx< i 2000)
                                        (fx= (atomic-fxbox-ref done? (memory-order acquire)) 0))
                               (let-values (((h _st win _p txt _l cone _we _pe)
                                             (epistemic-decision-collapse-lookup! dc k1 0.5 #f m1)))
                                 (when h
                                   (atomic-fxbox-fetch-add! hits 1 (memory-order relaxed))
                                   (let ((expected (if (fx= win 0) "opt0" "opt1")))
                                     (when (or (not (string=? txt expected))
                                               (not (fx= cone m1)))
                                       (atomic-fxbox-fetch-add! torn 1 (memory-order relaxed))))))
                               (lp (fx+ i 1)))))))
                     '(0 1 2 3))))
          ;; Writer alternates seals & fact mutations concurrently with 4 lock-free readers!
          (let lp ((w 0))
            (when (fx< w 400)
              (let ((wep (epistemic-decision-collapse-commit-fact-change! dc m1)))
                (if (fx= (fxand w 1) 0)
                  (epistemic-decision-collapse-seal! dc k1 m1 wep 1 0 0.95 "opt0" #f #f)
                  (epistemic-decision-collapse-seal! dc k1 m1 wep 1 1 0.96 "opt1" #f #f)))
              (lp (fx+ w 1))))
          (atomic-fxbox-set! done? 1 (memory-order release))
          (for-each thread-join! readers)
          (check (atomic-fxbox-ref torn (memory-order acquire)) => 0)
          (check (fx> (atomic-fxbox-ref hits (memory-order acquire)) 0) => #t)
          (check (epistemic-decision-collapse-safe? dc) => #t))))))
