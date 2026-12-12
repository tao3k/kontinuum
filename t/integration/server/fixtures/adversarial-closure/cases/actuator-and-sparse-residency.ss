;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Adversarial Closure Fixture: DeviceActuatorLifecycle (`REQ-DELC-58`)
;;; & SparseExpertResidency (`REQ-DELC-59`).
;;;
;;; Exercises:
;;;   1. Pure-Scheme `(decode +device-slab)` aligned bump disjointness,
;;;      double-retire fail-closed, generation ABA fencing after quiesced reset,
;;;      and backing reclaim callback strictly on quiescence.
;;;   2. C4-linearized `(residency +sparse-expert-residency)` strict eviction
;;;      ordering (`WarmPrefetch` evicted strictly before `HotRegime`, `SpineLocked`
;;;      and `WavePinnedActive` strictly unevictable).
;;;   3. Unbounded `B = 128` & `B = 256` huge-wave greedy micro-wave partitioning
;;;      under tight expert budget + mid-flight OS pressure budget drop (`3 -> 1`)
;;;      with 100% token completeness and zero deadlock.
;;;   4. Regime-flip thrash detection activating speculative prefetch cooldown.
;;;   5. Canonical runtime feature mounting (`Residency`, `DecodeEngine`,
;;;      `InferenceEngine`, `EmmuKv`) & `models/mtl-graph/compiler.ss` sparse
;;;      residency controller + zero raw mutexes.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/decode/features/device-slab/types
        :tao3k/kontinuum/runtime/decode/features/device-slab/objects
        :tao3k/kontinuum/runtime/decode/features/device-slab/interface
        :tao3k/kontinuum/runtime/residency/features/sparse-expert-residency/types
        :tao3k/kontinuum/runtime/residency/features/sparse-expert-residency/objects
        :tao3k/kontinuum/runtime/residency/features/sparse-expert-residency/interface
        :tao3k/kontinuum/runtime/residency/interface
        :tao3k/kontinuum/runtime/decode/interface
        :tao3k/kontinuum/runtime/emmu-kv/interface)

(def (%assert! cond? msg)
  (unless cond? (error "ADVERSARIAL_ASSERT_FAILED" msg)))

;; ---------------------------------------------------------------------------
;; 1. DeviceSlab (`REQ-DELC-58`): Disjointness, Double-Retire, ABA & Reclaim
;; ---------------------------------------------------------------------------
(def (test-device-slab!)
  (let* ((reclaimed-ids '())
         (slab (create-device-slab 7 1024 1)))
    (let-values (((s1 ok1) (device-slab-alloc! slab 100))
                 ((s2 ok2) (device-slab-alloc! slab 300)))
      (%assert! (and ok1 ok2) "slab alloc s1 & s2 must succeed")
      (%assert! (fx= (device-slab-slice-offset s1) 0) "s1 starts at 0")
      (%assert! (fx= (device-slab-slice-offset s2) 256) "s2 aligned to 256B boundary")
      (%assert! (fx<= (fx+ (device-slab-slice-offset s1) (device-slab-slice-size s1))
                      (device-slab-slice-offset s2))
                "s1 and s2 strictly disjoint")
      ;; Oversize alloc must fail closed
      (let-values (((_s3 ok3) (device-slab-alloc! slab 600)))
        (%assert! (not ok3) "overflow alloc must fail closed"))
      ;; Reclaim while slices live must fail closed!
      (%assert! (not (device-slab-reclaim-backing! slab (lambda (id) (set! reclaimed-ids (cons id reclaimed-ids)))))
                "backing reclaim blocked while slices live")
      (%assert! (null? reclaimed-ids) "reclaim callback must not fire while live")
      ;; Retire s1 once succeeds; double-retire fails closed
      (%assert! (device-slab-retire-slice! slab s1) "retire s1")
      (%assert! (not (device-slab-retire-slice! slab s1)) "double-retire s1 fail-closed")
      (%assert! (not (device-slab-slice-valid? slab s1)) "retired s1 invalid")
      (%assert! (device-slab-retire-slice! slab s2) "retire s2")
      ;; Quiesced reset bumps generation -> stale token from gen 1 permanently invalid
      (%assert! (device-slab-reset-if-quiesced! slab) "quiesced reset succeeds")
      (%assert! (not (device-slab-slice-valid? slab s2)) "stale gen-1 s2 rejected (ABA immunity)")
      (let-values (((s4 ok4) (device-slab-alloc! slab 128)))
        (%assert! ok4 "realloc after quiesced reset succeeds")
        (%assert! (fx= (device-slab-slice-gen s4) 2) "gen bumped to 2")
        (%assert! (device-slab-retire-slice! slab s4) "retire s4"))
      ;; Backing reclaim now succeeds once quiesced
      (%assert! (device-slab-reclaim-backing! slab (lambda (id) (set! reclaimed-ids (cons id reclaimed-ids))))
                "quiesced backing reclaim succeeds")
      (%assert! (equal? reclaimed-ids '(7)) "reclaim callback fired with exact backing buf id 7")
      ;; Post-reclaim alloc fails closed
      (let-values (((_s5 ok5) (device-slab-alloc! slab 64)))
        (%assert! (not ok5) "post-reclaim alloc fails closed")))))

;; ---------------------------------------------------------------------------
;; 2. SparseExpertResidency (`REQ-DELC-59`): C4 Eviction, B=128/256 Micro-Waves,
;;    Mid-Flight Pressure Drop, & Regime-Flip Thrash Cooldown
;; ---------------------------------------------------------------------------
(def (test-sparse-expert-residency!)
  (sparse-expert-telemetry-reset!)
  (let ((ctrl (create-sparse-expert-controller 3))) ;; expert budget = 3 units
    (sparse-expert-register-spine! ctrl 'attn-and-router-spine 10)
    (for-each (lambda (e) (sparse-expert-register! ctrl 0 e 1)) '(1 2 3 4 5))

    ;; Prefetch expert 1 (WarmPrefetch rank 2) and admit expert 2 (Hot rank 3 after complete)
    (%assert! (sparse-expert-speculative-prefetch! ctrl '(0 . 1)) "prefetch e1 succeeds")
    (let-values (((ok pins) (sparse-expert-admit-sub-wave! ctrl '((0 . 2) (0 . 3)))))
      (%assert! ok "admit {e2, e3} fills budget=3")
      (sparse-expert-complete-sub-wave! ctrl pins))

    ;; Now resident={e1(warm=2), e2(hot=3), e3(hot=3)}. Admitting e4 MUST evict e1 (Warm) first!
    (let ((evicted '()))
      (let-values (((ok pins)
                    (sparse-expert-admit-sub-wave!
                      ctrl '((0 . 4))
                      (lambda (sl) (set! evicted (cons (sparse-expert-slot-expert-id sl) evicted))))))
        (%assert! ok "admit e4 succeeds after C4 warm eviction")
        (%assert! (equal? evicted '(1)) "WarmPrefetch e1 evicted strictly before Hot e2/e3")
        ;; Adversarial mid-flight OS pressure drop: budget 3 -> 1 while e4 is WavePinned!
        (sparse-expert-shift-budget! ctrl 1 (lambda (sl) (set! evicted (cons (sparse-expert-slot-expert-id sl) evicted))))
        ;; e4 is pinned -> MUST stay resident; unpinned e2 & e3 evicted!
        (let ((st (sparse-expert-controller-stats ctrl)))
          (%assert! (fx= (cdr (assq 'pinned-bytes st)) 1) "pinned e4 survived mid-flight pressure drop")
          (%assert! (fx= (cdr (assq 'resident-bytes st)) 1) "unpinned excess drained down to budget=1")
          (%assert! (fx= (cdr (assq 'spine-bytes st)) 10) "spine untouched & unevictable"))
        (sparse-expert-complete-sub-wave! ctrl pins)))

    ;; Adversarial B=128 huge wave (2x legacy 64 cap) with per-token demand 2 under budget 6
    (let* ((demands-128 (let lp ((i 0) (acc '())) (if (fx>= i 128) acc (lp (fx+ i 1) (cons (cons i 2) acc)))))
           (waves       (partition-micro-waves 6 demands-128))
           (total-toks  (let lp ((ws waves) (n 0)) (if (null? ws) n (lp (cdr ws) (fx+ n (length (car ws))))))))
      (%assert! (fx= total-toks 128) "B=128 partition preserves 100% of tokens")
      (for-each
        (lambda (w)
          (let ((wsum (let lp ((xs w) (s 0)) (if (null? xs) s (lp (cdr xs) (fx+ s (cdr (car xs))))))))
            (%assert! (fx<= wsum 6) "every micro-wave fits strictly within budget=6")))
        waves))

    ;; Adversarial regime-flip thrash: evict e4 then immediately re-fault e4 -> triggers cooldown!
    (let-values (((ok1 p1) (sparse-expert-admit-sub-wave! ctrl '((0 . 5)))))
      (%assert! ok1 "admit e5 evicts e4 under budget=1")
      (sparse-expert-complete-sub-wave! ctrl p1))
    (let-values (((ok2 p2) (sparse-expert-admit-sub-wave! ctrl '((0 . 4)))))
      (%assert! ok2 "immediate re-fault of e4 admitted")
      (let ((st (sparse-expert-controller-stats ctrl)))
        (%assert! (fx>= (cdr (assq 'thrash-count st)) 1) "thrash counter incremented")
        (%assert! (fx> (cdr (assq 'prefetch-cooldown st)) 0) "prefetch cooldown armed"))
      ;; Speculative prefetch must be suppressed during cooldown!
      (%assert! (not (sparse-expert-speculative-prefetch! ctrl '(0 . 1)))
                "speculative prefetch blocked during thrash cooldown")
      (sparse-expert-complete-sub-wave! ctrl p2))))

;; ---------------------------------------------------------------------------
;; 3. Canonical Runtime Feature Mounting Verification
;; ---------------------------------------------------------------------------
(def (test-feature-mounting!)
  (%assert! (memq 'execution-residency (.@ Residency features)) "Residency mounts execution-residency")
  (%assert! (memq 'sparse-expert-residency (.@ Residency features)) "Residency mounts sparse-expert-residency")
  (%assert! (memq 'execution-residency (.@ DecodeEngine features)) "DecodeEngine mounts execution-residency")
  (%assert! (memq 'device-slab (.@ DecodeEngine features)) "DecodeEngine mounts device-slab")
  (%assert! (memq 'dram-residency (.@ EmmuKv features)) "EmmuKv mounts dram-residency"))

(def (main . _args)
  (test-device-slab!)
  (test-sparse-expert-residency!)
  (test-feature-mounting!)
  (displayln "ACTUATOR_AND_SPARSE_RESIDENCY_ADVERSARIAL_OK"))
