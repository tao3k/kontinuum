;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/mcone-multi-root-plan
;;; Plane:     Models.MtlGraph (Pure-Scheme Multi-Root `EMUU-KV` `1120B` Forest
;;;            Plan Builder, Generalized Monotonic Compaction, Zero-Waste Root
;;;            Chunking, and Tier-1 Lean 4 FFI 8-Bit Zero-Seed Certification;
;;;            `< 220 LOC`, zero new C/FFI).

(import (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask
                 formal-proof-kernel-attest-digest)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        "./whitebox-repulsion-session.ss"
        "./mcone-autonomous-search.ss")

(export
  +mcone-zero-seed-cert-mask+
  +mcone-zero-seed-genesis-digest+
  mtl-graph-count-unique-ints
  mtl-graph-build-multi-root-forest-plan
  mtl-graph-prepare-multi-root-promotion-plan!
  mtl-graph-partition-multi-root-chunks
  mtl-graph-certify-zero-seed-round)

(declare (block) (standard-bindings) (extended-bindings))

(def +mcone-zero-seed-cert-mask+      #xFF)
(def +mcone-zero-seed-genesis-digest+ "mcone-zero-seed-genesis-v1")

;; 8-bit obligation dependency vector for Tier-1 Lean 4 `FormalProofKernelCap.`:
;;   0: round-idx >= 0
;;   1: root-count >= 2 & all unique
;;   2: 2 <= max-chunk-roots <= hardware-cap (zero wasted root slots)
;;   3: cross-root mask leakage == 0
;;   4: zero-seed forwarding invariant (0 seed waves on warm/forwarded rounds)
;;   5: repulsion envelope (<= 2, 0 prompt bloat, 0 repulsion seed waves, alpha in [1.0,2.5])
;;   6: lockstep pos == pre-pos + committed-len & post-ro == 0
;;   7: valid winner & non-empty digest-chain predecessor
(def %mcone-zero-seed-obl-deps
  '(1 2 4 8 16 32 64 128))

(def (mtl-graph-count-unique-ints xs)
  (let ((ht (make-hash-table)))
    (for-each (lambda (x) (hash-put! ht x #t)) xs)
    (hash-length ht)))

;; Build a native multi-root `EMUU-KV` `1120B` forest plan (`is_tree = 1`,
;; `parent[r] = -1`, `depth[r] = 0`, `ancestor_mask[r] = 1 << r`, `0` wasted
;; shared-root slots). Returns `(values ok? st n-roots cross-bits)`.
(def (mtl-graph-build-multi-root-forest-plan
       (root-toks : :list) (pre-pos : :fixnum) (max-seq : :fixnum)
       (is-recurrent? : :boolean))
  (let* ((cap (if is-recurrent? +max-gdn-tree-mcone-width+ +max-mcone-batch-width+))
         (nr  (length root-toks)))
    (if (or (fx< nr 2) (fx> nr cap) (fx< pre-pos 0)
            (fx>= (fx+ pre-pos nr) max-seq)
            (not (fx= (mtl-graph-count-unique-ints root-toks) nr)))
      (values #f #f nr -1)
      (let* ((st     (make-emmu-kv-tree max-seq))
             (toks-v (emmu-kv-tree-state-eff-tokens st))
             (pars-v (emmu-kv-tree-state-eff-parents st))
             (am-v   (emmu-kv-tree-state-ancestor-masks st))
             (dp-v   (emmu-kv-tree-state-depths st))
             (ok-t?  #t))
        (let lp ((xs root-toks) (r 0))
          (when (and ok-t? (pair? xs))
            (let ((tk (car xs)))
              (if (or (not (fixnum? tk)) (fx< tk 0))
                (set! ok-t? #f)
                (begin
                  (s32vector-set! toks-v r tk)
                  (s32vector-set! pars-v r -1)
                  (u32vector-set! dp-v   r 0)
                  (u64vector-set! am-v   r (arithmetic-shift 1 r))
                  (lp (cdr xs) (fx+ r 1)))))))
        (if (not ok-t?)
          (values #f #f nr -1)
          (let ((xb (let oi ((i 0) (c 0))
                      (if (fx>= i nr) c
                        (let ((mi (u64vector-ref am-v i)))
                          (oi (fx+ i 1)
                              (let oj ((j (fx+ i 1)) (c2 c))
                                (if (fx>= j nr) c2
                                  (oj (fx+ j 1)
                                      (if (zero? (bitwise-and mi (u64vector-ref am-v j)))
                                        c2 (fx+ c2 1)))))))))))
            (set! (emmu-kv-tree-state-eff-n st) nr)
            (set! (emmu-kv-tree-state-is-chain? st) #f)
            (set! (emmu-kv-tree-state-spine-len st) pre-pos)
            (emmu-kv-pack-plan-u8! st pre-pos 0)
            (values (fx= xb 0) st nr xb)))))))

;; Prepare generalized monotonic compaction (`acc[0] = win-root-idx >= 0`,
;; `needs-compact? = (win-root-idx > 0)`, `n-acc = 1`) into `st`'s `1120B` wire
;; plan. Returns `(values ok? n-acc needs-compact? acc-path)`.
(def (mtl-graph-prepare-multi-root-promotion-plan!
       (st : emmu-kv-tree-state) (win-root-idx : :fixnum) (pre-pos : :fixnum))
  (let ((effn (emmu-kv-tree-state-eff-n st)))
    (if (or (fx< win-root-idx 0) (fx>= win-root-idx effn) (fx< pre-pos 0))
      (values #f 0 #f '())
      (let ((acc-v (emmu-kv-tree-state-acc-nodes st))
            (ncmp? (fx> win-root-idx 0)))
        (u32vector-set! acc-v 0 win-root-idx)
        (set! (emmu-kv-tree-state-spine-len st) (fx+ pre-pos 1))
        (emmu-kv-pack-plan-u8! st pre-pos 1)
        (values #t 1 ncmp? (list win-root-idx))))))

;; Partition `K >= 2` competing roots into zero-waste multi-root chunks of size
;; `[2 .. cap]` (`cap = 8` Hybrid-GDN, `16` pure-attn). Rebalances a trailing
;; singleton remainder to `(cap - 1, 2)` so every chunk runs `is_tree = 1`.
(def (mtl-graph-partition-multi-root-chunks (root-toks : :list) (is-recurrent? : :boolean))
  (let* ((cap (if is-recurrent? +max-gdn-tree-mcone-width+ +max-mcone-batch-width+))
         (nr  (length root-toks)))
    (if (or (fx< nr 2) (not (fx= (mtl-graph-count-unique-ints root-toks) nr)))
      (values #f '() 0)
      (let* ((vtok (list->vector root-toks))
             (build-slice
               (lambda (lo hi)
                 (let lp ((i lo) (is '()) (ts '()))
                   (if (fx>= i hi)
                     (list (reverse is) (reverse ts))
                     (lp (fx+ i 1) (cons i is) (cons (vector-ref vtok i) ts)))))))
        (let lp ((pos 0) (acc '()))
          (let ((rem (fx- nr pos)))
            (cond
             ((fx<= rem 0) (values #t (reverse acc) nr))
             ((fx<= rem cap)
              (values #t (reverse (cons (build-slice pos nr) acc)) nr))
             ((fx= (fx- rem cap) 1)
              (let ((cut (fx+ pos (fx- cap 1))))
                (values #t (reverse (cons (build-slice cut nr)
                                          (cons (build-slice pos cut) acc)))
                        nr)))
             (else
              (lp (fx+ pos cap) (cons (build-slice pos (fx+ pos cap)) acc))))))))))

;; Discharge all 8 `ZeroSeedFrontierRollout` Lean 4 obligations in-process via
;; Tier-1 `FormalProofKernelCap.` (`close-pending-mask` + chained `128-bit`
;; `attest-digest`).
(def (mtl-graph-certify-zero-seed-round
       (round-idx : :fixnum) (root-count : :fixnum) (unique-roots : :fixnum)
       (max-chunk-roots : :fixnum) (is-recurrent? : :boolean)
       (cross-bits : :fixnum) (warm-entry? : :boolean) (forwarded-round? : :boolean)
       (round-seed-waves : :fixnum) (repulsion-seed-waves : :fixnum)
       (repulsions-used : :fixnum) (max-repulsions : :fixnum)
       (repulsed-now? : :boolean) (alpha-bps : :fixnum) (added-prompt-toks : :fixnum)
       (pre-pos : :fixnum) (committed-len : :fixnum) (post-pos : :fixnum)
       (post-ro : :fixnum) (win-idx : :fixnum) (prev-digest : :string))
  (let* ((cap      (if is-recurrent? +max-gdn-tree-mcone-width+ +max-mcone-batch-width+))
         (seed-ok? (and (fx= repulsion-seed-waves 0)
                        (or (not forwarded-round?) (fx= round-seed-waves 0))
                        (or (not warm-entry?) (fx= round-seed-waves 0))
                        (fx<= round-seed-waves 1)))
         (rep-ok?  (and (fx<= max-repulsions +mcone-autonomous-max-repulsions+)
                        (fx<= repulsions-used max-repulsions)
                        (fx= added-prompt-toks 0)
                        (or (not repulsed-now?)
                            (and (fx>= alpha-bps 100) (fx<= alpha-bps 250)))))
         (disch    (fxior (if (fx>= round-idx 0) 1 0)
                          (if (and (fx>= root-count 2) (fx= unique-roots root-count)) 2 0)
                          (if (and (fx>= max-chunk-roots 2) (fx<= max-chunk-roots cap)) 4 0)
                          (if (fx= cross-bits 0) 8 0)
                          (if seed-ok? 16 0)
                          (if rep-ok? 32 0)
                          (if (and (fx>= committed-len 1)
                                   (fx= post-pos (fx+ pre-pos committed-len))
                                   (fx= post-ro 0))
                            64 0)
                          (if (and (fx>= win-idx 0) (fx< win-idx root-count)
                                   (fx> (string-length prev-digest) 0))
                            128 0)))
         (fm       +mcone-zero-seed-cert-mask+)
         (pk?      (and (active-formal-proof-kernel-capability) #t))
         (pend     (if pk? (formal-proof-kernel-pending-mask %mcone-zero-seed-obl-deps fm) fm))
         (cert     (if pk?
                     (formal-proof-kernel-close-pending-mask fm fm pend disch)
                     (if (fx= (fxand disch pend) pend) fm 0)))
         (ok?      (fx= cert fm))
         (msg      (string-append "zseed-mcone|prev=" prev-digest
                                  "|r=" (number->string round-idx)
                                  "|rc=" (number->string root-count)
                                  "|sw=" (number->string round-seed-waves)
                                  "|rep=" (number->string repulsions-used)
                                  "|pre=" (number->string pre-pos)
                                  "|post=" (number->string post-pos)
                                  "|win=" (number->string win-idx)
                                  "|cert=" (number->string cert)))
         (dig      (if ok? (if pk? (formal-proof-kernel-attest-digest msg) msg) "")))
    (values ok? cert dig)))
