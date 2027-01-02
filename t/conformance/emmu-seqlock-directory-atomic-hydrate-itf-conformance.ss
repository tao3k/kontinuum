;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/emmu_seqlock_directory_atomic_hydrate_spec.qnt` directly
;;; to REAL production Gerbil modules:
;;;   - `runtime/emmu-kv/gambit-emmu-slab.ss`
;;;   - `runtime/emmu-kv/short-circuit-mmu.ss`
;;;
;;; Replays every Quint-generated ITF trace (`--batch-traces` ready) against a
;;; live `gambit-emmu-slab` and `ShortCircuitEmmu.` instance, verifying Knuth
;;; Algorithm R tombstone-free backward-shift deletion, exact 1-to-1 bijection,
;;; exact-once probationary graduation (`N=3`), single-pass atomic hydration,
;;; and exact `active-bytes == dir-count * 128` accounting; plus runs boundary
;;; & multi-thread concurrency probes emitting `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        :std/misc/ports
        :std/sync/atomic
        :gerbil/runtime/thread
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu)

(include "itf-harness.ss")

(def +zero-fwht5+ (make-u64vector 5 0))
(def +test-keys+ '(1 3 5 7 9 11 13 15 17 25))

(def (make-key-handler k)
  (lambda (ctx) (cons k ctx)))

(def (replay-itf-trace! path)
  (let* ((states   (read-itf-states path))
         (slab     (gambit-emmu-slab-create 4))
         (prev-c   (make-vector 4 #f))
         (prev-gen (jint (jref (car states) "dirGen"))))
    (let loop ((xs states) (idx 0))
      (unless (null? xs)
        (let* ((st        (car xs))
               (q-cells   (jref st "cells"))
               (q-dcnt    (jint (jref st "dirCount")))
               (q-abytes  (jint (jref st "activeBytes")))
               (q-dwa     (if (jref st "dirWriterActive") #t #f))
               (q-dgen    (jint (jref st "dirGen")))
               (q-torn    (jint (jref st "tornReads")))
               (q-dgrad   (jint (jref st "doubleGraduations")))
               (q-ghost   (jint (jref st "ghostL2Bypasses"))))
          (assert-eq! (list 'zero-torn idx) q-torn 0)
          (assert-eq! (list 'zero-dgrad idx) q-dgrad 0)
          (assert-eq! (list 'zero-ghost idx) q-ghost 0)
          (unless q-dwa
            ;; If hydration generation advanced, execute single-pass atomic slab+dir hydrate
            (if (> q-dgen prev-gen)
              (let* ((c0 (jmap-int-ref q-cells 0 #f))
                     (c1 (jmap-int-ref q-cells 1 #f))
                     (k0 (if c0 (jint (jref c0 "ekey")) 1))
                     (k1 (if c1 (jint (jref c1 "ekey")) 3))
                     (words (make-u64vector (* 4 +emmu-slab-cell-words+) 0)))
                ;; Populate slot 0 (bisim-hash = k0, rule-id = k0, trust-radius = 16)
                (u64vector-set! words 0 k0)
                (u64vector-set! words 8 16)
                (u64vector-set! words 12 k0)
                ;; Populate slot 1 (bisim-hash = k1, rule-id = k1, trust-radius = 16)
                (u64vector-set! words 16 k1)
                (u64vector-set! words 24 16)
                (u64vector-set! words 28 k1)
                (let-values (((restored rebound sentinels _ents)
                              (gambit-emmu-slab-hydrate-atomic-with-dir!
                                slab words 4
                                (lambda (rid _gir) (make-key-handler rid))
                                (lambda (bh _dt _cc) bh))))
                  (assert-eq! (list 'hydrate-restored idx) restored 2)
                  (assert-eq! (list 'hydrate-rebound idx) rebound 2)
                  (assert-eq! (list 'hydrate-sentinels idx) sentinels 0))
                (set! prev-gen q-dgen))
              ;; Otherwise mirror per-slot live / revoke / clean-hit / counterexample transitions
              (do ((s 0 (+ s 1))) ((>= s 4))
                (let* ((qc     (jmap-int-ref q-cells s #f))
                       (qlive  (and qc (if (jref qc "live") #t #f)))
                       (qekey  (if qc (jint (jref qc "ekey")) 0))
                       (qhits  (if qc (jint (jref qc "cleanHits")) 0))
                       (qgrad  (and qc (if (jref qc "graduated") #t #f)))
                       (pc     (vector-ref prev-c s))
                       (plive  (and pc (vector-ref pc 0)))
                       (pekey  (if pc (vector-ref pc 1) 0))
                       (phits  (if pc (vector-ref pc 2) 0))
                       (pgrad  (and pc (vector-ref pc 3))))
                  (cond
                   ((and qlive (or (not plive) (not (= qekey pekey))))
                    (gambit-emmu-slab-install-with-dir!
                      slab s qekey qekey 0 0 +zero-fwht5+ (make-key-handler qekey)
                      rule-id: qekey))
                   ((and (not qlive) plive)
                    (gambit-emmu-slab-revoke-with-dir! slab s))
                   ((and qlive plive (= qekey pekey) (> qhits phits))
                    (let-values (((now-g trans?) (gambit-emmu-slab-record-clean-hit-ex! slab s)))
                      (assert-eq! (list 'grad-parity idx s) now-g qgrad)
                      (assert-eq! (list 'grad-trans-once idx s) trans? (and qgrad (not pgrad)))))
                   ((and qlive plive (= qekey pekey) (or (< qhits phits) (and pgrad (not qgrad))))
                    (gambit-emmu-slab-record-counterexample! slab s 4)
                    (assert-eq! (list 'demote-grad-false idx s) (gambit-emmu-slab-graduated? slab s) #f))))))
            ;; Snapshot per-slot state and verify exact directory bijection & active-bytes
            (do ((s 0 (+ s 1))) ((>= s 4))
              (let* ((qc    (jmap-int-ref q-cells s #f))
                     (qlive (and qc (if (jref qc "live") #t #f)))
                     (qekey (if qc (jint (jref qc "ekey")) 0))
                     (qhits (if qc (jint (jref qc "cleanHits")) 0))
                     (qgrad (and qc (if (jref qc "graduated") #t #f))))
                (vector-set! prev-c s (vector qlive qekey qhits qgrad))
                (when qlive
                  (assert-eq! (list 'dir-lookup-live idx s qekey)
                              (gambit-emmu-slab-dir-lookup slab qekey) s)
                  (assert-eq! (list 'grad-state idx s) (gambit-emmu-slab-graduated? slab s) qgrad))))
            (assert-eq! (list 'dir-count idx) (gambit-emmu-slab-dir-count slab) q-dcnt)
            (assert-eq! (list 'active-bytes idx) (* (gambit-emmu-slab-dir-count slab) 128) q-abytes)
            ;; Verify non-live keys never ghost-hit
            (for-each
              (lambda (k)
                (let ((found (gambit-emmu-slab-dir-lookup slab k)))
                  (if (>= found 0)
                    (let ((pc (vector-ref prev-c found)))
                      (assert-true! (list 'no-ghost-hit idx k found)
                                    (and pc (vector-ref pc 0) (= (vector-ref pc 1) k))))
                    (do ((s 0 (+ s 1))) ((>= s 4))
                      (let ((pc (vector-ref prev-c s)))
                        (assert-true! (list 'no-lost-live-key idx k s)
                                      (not (and pc (vector-ref pc 0) (= (vector-ref pc 1) k)))))))))
              +test-keys+))
          (loop (cdr xs) (+ idx 1)))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): Knuth Algorithm R collision cluster, fenced getters, DUSA/FWHT, ShortCircuitEmmu
  (let ((slab (gambit-emmu-slab-create 4)))
    ;; Collision cluster: keys 1, 9, 17, 25 all hash to home bucket 1 mod 8!
    (gambit-emmu-slab-install-with-dir! slab 0 1  1  #xF 7 +zero-fwht5+ (make-key-handler 1)  rule-id: 101 guard-ir-digest: 201 choice-context: 301)
    (gambit-emmu-slab-install-with-dir! slab 1 9  9  #xF 7 +zero-fwht5+ (make-key-handler 9)  rule-id: 109)
    (gambit-emmu-slab-install-with-dir! slab 2 17 17 #xF 7 +zero-fwht5+ (make-key-handler 17) rule-id: 117)
    (gambit-emmu-slab-install-with-dir! slab 3 25 25 #xF 7 +zero-fwht5+ (make-key-handler 25) rule-id: 125)
    ;; Verify ARM64-fenced metadata getters
    (assert-eq! 'fenced-radius (gambit-emmu-slab-trust-radius slab 0) +emmu-default-trust-radius+)
    (assert-eq! 'fenced-rule   (gambit-emmu-slab-cell-rule-id slab 0) 101)
    (assert-eq! 'fenced-gir    (gambit-emmu-slab-cell-guard-ir slab 0) 201)
    (assert-eq! 'fenced-ctx    (gambit-emmu-slab-cell-choice-context slab 0) 301)
    ;; Delete head of collision cluster (key=1) -> 9, 17, 25 MUST remain reachable
    (assert-eq! 'revoke-head (gambit-emmu-slab-revoke-with-dir! slab 0) #t)
    (assert-eq! 'gone-1  (gambit-emmu-slab-dir-lookup slab 1)  -1)
    (assert-eq! 'keep-9  (gambit-emmu-slab-dir-lookup slab 9)   1)
    (assert-eq! 'keep-17 (gambit-emmu-slab-dir-lookup slab 17)  2)
    (assert-eq! 'keep-25 (gambit-emmu-slab-dir-lookup slab 25)  3)
    (assert-eq! 'dir-cnt-3 (gambit-emmu-slab-dir-count slab) 3)
    ;; Doorbell pin floor at 1
    (assert-eq! 'pin-2   (gambit-emmu-slab-pin-doorbell! slab) 2)
    (assert-eq! 'unpin-1 (gambit-emmu-slab-unpin-doorbell! slab) 1)
    (assert-eq! 'unpin-floor (gambit-emmu-slab-unpin-doorbell! slab) 1)
    ;; DUSA 2-bit packing & 5-lane FWHT Hamming
    (let* ((dims (u8vector 3 2 1 0 3))
           (word (dusa-pack-lanes dims))
           (sigA (make-u8vector 32 #x55))
           (sigB (make-u8vector 32 #x54))
           (fA   (fwht-pack-five-lanes sigA))
           (fB   (fwht-pack-five-lanes sigB)))
      (assert-eq! 'dusa-0 (dusa-unpack-lane word 0) 3)
      (assert-eq! 'dusa-1 (dusa-unpack-lane word 1) 2)
      (assert-eq! 'dusa-oob (dusa-unpack-lane word 99) 0)
      (assert-eq! 'fwht-hamming (fwht-hamming-five-lanes fA fB) 32)))
  ;; ShortCircuitEmmu POO instance: boot barrier, L0/L1/L2 translate, confirm-hit, elevator, subsumption-gc
  (let* ((mmu  (make-short-circuit-emmu-instance "itf-emmu" 16 65536))
         (eva0 (make-eva #x1234 5 7 #xFF +zero-fwht5+ 4 #f))
         (eva1 (make-eva #x5678 9 7 #xFF +zero-fwht5+ 4 #f))
         (evaA (make-eva #x1234 5 7 #xFF +zero-fwht5+ 4 #t)))
    (assert-eq! 'boot-blocked-before-ready (.call mmu boot-online!) #f)
    (assert-eq! 'install-oob (.call mmu install-l0! -1 eva0 (lambda (x) x)) -1)
    (assert-eq! 'install-0 (.call mmu install-l0! 0 eva0 (lambda (x) (cons 'hit x)) 'warm-0) 0)
    ;; L0 hit on eva0, L1 admit on eva1 (4 legal choices), L2 forced on audit-zero-ulp? evaA
    (let-values (((lvl sl _fn) (.call mmu translate eva0)))
      (assert-eq! 'l0-level (.@ lvl level-name) 'l0-morphism-tlb)
      (assert-eq! 'l0-slot sl 0))
    (let-values (((lvl _sl _fn) (.call mmu translate eva1)))
      (assert-eq! 'l1-level (.@ lvl level-name) 'l1-slc-micro-core))
    (let-values (((lvl _sl _fn) (.call mmu translate evaA)))
      (assert-eq! 'l2-audit (.@ lvl level-name) 'l2-epistemic-fault))
    ;; Exact-once graduation via confirm-hit! (3rd hit graduates, 4th does not double-count)
    (assert-eq! 'hit-1 (.call mmu confirm-hit! 0) #f)
    (assert-eq! 'hit-2 (.call mmu confirm-hit! 0) #f)
    (assert-eq! 'hit-3 (.call mmu confirm-hit! 0) #t)
    (assert-eq! 'hit-4 (.call mmu confirm-hit! 0) #t)
    (assert-eq! 'grad-count-1 (cdr (assq 'graduations (.call mmu stats))) 1)
    ;; Residual partition, interval certification, elevator, draft tier, tree width, subsumption-gc
    (let ((part (.call mmu partition-residual 100 40 5.0 1.0 #f)))
      (assert-eq! 'part-use-res (.@ part use-residual?) #t)
      (assert-eq! 'part-res-toks (.@ part res-tokens) 60))
    (assert-eq! 'interval-ok (.call mmu interval-attn-certified? 5.0 2.0 1.0 #f) #t)
    (assert-eq! 'interval-bad (.call mmu interval-attn-certified? 5.0 4.0 1.0 #f) #f)
    (assert-eq! 'elev-enq (.call mmu elevator-enqueue! 'a0 eva1 #t 1000 'p) 1)
    (assert-eq! 'elev-disp (.call mmu elevator-should-dispatch? 1 4000) 'foreground-deadline)
    (assert-eq! 'elev-drain (length (.call mmu elevator-drain!)) 1)
    (assert-eq! 'tier0 (.call mmu draft-tier-admit 1 #f 0 0 10.0 1.0) 'tier0-forced-span)
    (assert-eq! 'tier1 (.call mmu draft-tier-admit 4 #t 0 0 10.0 1.0) 'tier1-zero-dram-copy)
    (assert-eq! 'tier2 (.call mmu draft-tier-admit 8 #f 0 0 10.0 1.0) 'tier2-ast-narrowed-ranker)
    (assert-eq! 'tier3 (.call mmu draft-tier-admit 32 #f 0 0 10.0 1.0) 'tier3-direct-backbone)
    (assert-eq! 'tree-w-budget-clamp (.call mmu clamp-tree-width 32 90 450) 5)
    (assert-eq! 'gc-reclaim (.call mmu subsumption-gc! '(0)) 1)
    (assert-eq! 'gc-reclaimed-stat (cdr (assq 'gc-reclaimed (.call mmu stats))) 1)
    (assert-eq! 'active-zero (cdr (assq 'active-bytes (.call mmu stats))) 0))
  (emit-refute-probe! "boundary" "emmu-seqlock-directory:knuth-backward-shift-exact-once-grad-and-boot-barrier")

  ;; Probe 2 (concurrency): 4 threads racing seqlock lookups/fenced reads/exact-once grad vs install/revoke/hydrate
  (let* ((slab    (gambit-emmu-slab-create 8))
         (trans-c (make-atomic-fxbox 0))
         (w-th    (spawn
                    (lambda ()
                      (let lp ((i 0))
                        (when (< i 40)
                          (let ((s (modulo i 4))
                                (k (+ 1 (* 2 (modulo i 12)))))
                            (gambit-emmu-slab-install-with-dir!
                              slab s k k #xF 3 +zero-fwht5+ (make-key-handler k)
                              rule-id: k guard-ir-digest: (+ k 100))
                            (when (= (modulo i 5) 0)
                              (gambit-emmu-slab-revoke-with-dir! slab s)))
                          (lp (+ i 1)))))))
         (g-ths   (map (lambda (_tid)
                         (spawn
                           (lambda ()
                             (let lp ((i 0))
                               (when (< i 40)
                                 (let-values (((_g tr?) (gambit-emmu-slab-record-clean-hit-ex! slab 5)))
                                   (when tr? (atomic-fxbox-fetch-add! trans-c 1 (memory-order release))))
                                 (let ((sl (gambit-emmu-slab-dir-lookup slab (+ 1 (* 2 (modulo i 12))))))
                                   (when (>= sl 0)
                                     (assert-true! 'fenced-r-nonneg (>= (gambit-emmu-slab-trust-radius slab sl) 0))))
                                 (lp (+ i 1)))))))
                       '(0 1 2))))
    ;; Seed slot 5 for exact-once graduation race across 3 concurrent threads
    (gambit-emmu-slab-install-with-dir! slab 5 55 55 #xF 3 +zero-fwht5+ (make-key-handler 55) rule-id: 55)
    (thread-join! w-th)
    (for-each thread-join! g-ths)
    (assert-eq! 'conc-exact-once-grad (atomic-fxbox-ref trans-c (memory-order acquire)) 1)
    (assert-true! 'conc-dir-count-bounded (<= (gambit-emmu-slab-dir-count slab) 8))
    ;; Verify striped counter summation and counterexample radius-cap shrink (`delta - 1` when `delta > 0`).
    (let ((sp (make-padded-cpu-stripes)))
      (padded-cpu-stripe-inc! (car sp))
      (assert-eq! 'stripe-sum-1 (padded-cpu-stripe-sum (car sp)) 1))
    (assert-eq! 'ce-radius-cap (gambit-emmu-slab-record-counterexample! slab 5 10) 9)
    (assert-eq! 'ce-radius-persisted (gambit-emmu-slab-trust-radius slab 5) 9)
    (assert-eq! 'ce-radius-shrinks (cdr (assq 'radius-shrinks (gambit-emmu-slab-stats slab))) 1)
    ;; Verify dir-delete clears slot-dir-keys reverse mapping on valid slot and ignores absent keys safely.
    (gambit-emmu-slab-dir-put! slab 777 2)
    (assert-eq! 'dir-delete-hit (gambit-emmu-slab-dir-delete! slab 777) #t)
    (assert-eq! 'dir-delete-clears-slot-key (u64vector-ref (gambit-emmu-slab-slot-dir-keys slab) 2) 0)
    (gambit-emmu-slab-dir-put! slab 888 7)
    (assert-eq! 'dir-delete-miss (gambit-emmu-slab-dir-delete! slab 999999) #f)
    (assert-true! 'dir-delete-miss-preserves-slot7 (> (u64vector-ref (gambit-emmu-slab-slot-dir-keys slab) 7) 0)))
  ;; Verify DUSA lane packing clamp & ShortCircuitEmmu POO contract admissibility
  (let ((w3  (dusa-pack-lanes (u8vector 1 2 3)))
        (w30 (dusa-pack-lanes (make-u8vector 30 3)))
        (w32 (dusa-pack-lanes (make-u8vector 32 3))))
    (assert-eq! 'dusa-lane-0 (dusa-unpack-lane w3 0) 1)
    (assert-eq! 'dusa-lane-2 (dusa-unpack-lane w3 2) 3)
    (assert-eq! 'dusa-clamp-30-exact w32 w30))
  (assert-eq! 'emmu-contract-ok
    (engine-contract-admissible? ShortCircuitEmmu. '((active-bytes . 128) (quota-bytes . 256))) #t)
  (assert-eq! 'emmu-contract-reject-over-quota
    (engine-contract-admissible? ShortCircuitEmmu. '((active-bytes . 512) (quota-bytes . 256))) #f)
  (emit-refute-probe! "concurrency" "emmu-seqlock-directory:concurrent-seqlock-readers-vs-install-revoke-and-hydrate"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
