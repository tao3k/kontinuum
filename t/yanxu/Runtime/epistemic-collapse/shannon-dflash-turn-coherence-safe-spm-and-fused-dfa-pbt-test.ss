;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for EC-1..EC-3 (`ShannonDflashTurnCoherenceSafeSpmAndFusedDfaLaw.lean`):
;;;   - EC-ATK-1: Multi-turn partial-LCP DFlash KV coherence (`saved=11, kv=37, prev=199`)
;;;   - EC-ATK-2: Zero-LCP new turn rollback + Turn-start `bd=16` horizon reset
;;;   - EC-ATK-3: Gemma-4 22-space indent token (`rawLen=66 > bufCap=64`) safe SPM clamp
;;;   - EC-ATK-4: Multi-chunk prefill tail preservation (`chunkGrounded=#t`)
;;;   - EC-ATK-5: Single-pass fused forced-prefix + shortlist DFA (`pendLen >= 2`)
;;;   - EC-ATK-6: Greedy Stage-C open-span wave-session admission (`temp == 0` only)

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/dfa-collapse)

(export shannon-dflash-turn-coherence-safe-spm-and-fused-dfa-pbt-test)

(def shannon-dflash-turn-coherence-safe-spm-and-fused-dfa-pbt-test
  (test-suite "Shannon EC-1..EC-3: DFlash Turn Coherence, Safe SPM Bounds, & Fused DFA Collapse"
    (test-case "EC-1 (EC-ATK-1/2/4): Multi-turn DFlash prefill rollback & horizon reset"
      ;; EC-ATK-1: Turn 1 ended at 199, Turn 2 reuses 11 tokens and prefills to 37
      (check (dflash-prefill-sync-rollback-required? #f 199 11) => #t)
      ;; EC-ATK-2: Turn 1 ended at 93 with adaptive bd=8, Turn 2 has saved=0, kvPos=34
      ;; Roll back stale KV to 0 while preserving adaptive SL-2 bd=8 (refuting blind 8->16 reset!)
      (check (dflash-prefill-sync-rollback-required? #f 93 0) => #t)
      (check (dflash-turn-horizon-preserved-block-size 8 16) => 8)
      (check (dflash-turn-horizon-preserved-block-size 16 16) => 16)
      (check (dflash-turn-horizon-preserved-block-size 0 16) => 16)
      ;; Exact 100% prefix hit (`saved == kvPos`): rollback stale decode tail
      (check (dflash-prefill-sync-rollback-required? #f 199 37) => #t)
      ;; EC-ATK-4: Multi-chunk prefill already grounded trailing chunk -> never clobber!
      (check (dflash-prefill-sync-rollback-required? #t 5911 11) => #f)
      ;; Chunk-boundary stale KV purge before grounding new chunk at chunkC0
      (check (dflash-chunk-stale-rollback-required? 199 0) => #t)
      (check (dflash-chunk-stale-rollback-required? 199 128) => #t)
      (check (dflash-chunk-stale-rollback-required? 199 199) => #f)
      (check (dflash-chunk-stale-rollback-required? 199 256) => #f))

    (test-case "EC-2 (EC-ATK-3): Bounded SentencePiece byte-clean eliminates indent OOB crash"
      (check (spm-clean-effective-len 66 64) => 64)
      (check (spm-clean-effective-len 66 256) => 66)
      (check (spm-clean-effective-len 0 64) => 0)
      (check (spm-clean-effective-len -5 64) => 0)
      ;; Live Gemma-4 22-space SentencePiece token (22 * 3 = 66 bytes of #xE2 #x96 #x81)
      ;; truncated into a 64-byte buffer MUST NOT crash with out-of-range index 64!
      (let ((raw64 (make-u8vector 64 0)))
        (do ((i 0 (+ i 1))) ((>= i 64))
          (u8vector-set! raw64 i (case (modulo i 3) ((0) #xE2) ((1) #x96) (else #x81))))
        (let-values (((out olen) (mg-clean-spm-bytes raw64 66)))
          ;; 21 full U+2581 sequences -> 21 spaces + 1 trailing #xE2 byte = 22 bytes, 0 crash!
          (check olen => 22)
          (check (u8vector-ref out 0) => 32)
          (check (u8vector-ref out 20) => 32)))
      ;; Full 256-byte buffer preserves all 22 spaces losslessly!
      (let ((raw256 (make-u8vector 256 0)))
        (do ((i 0 (+ i 1))) ((>= i 66))
          (u8vector-set! raw256 i (case (modulo i 3) ((0) #xE2) ((1) #x96) (else #x81))))
        (let-values (((out olen) (mg-clean-spm-bytes raw256 66)))
          (check olen => 22)
          (check (u8vector-ref out 21) => 32))))

    (test-case "EC-3 (EC-ATK-5/6): Single-pass fused forced-prefix shortlist & greedy open-span guard"
      ;; EC-ATK-5: pendLen >= 2 with valid shortlist admits 1-pass fused scoring
      (check (dfa-fused-forced-shortlist-admissible? 6 4 262144) => #t)
      (check (dfa-fused-forced-shortlist-admissible? 2 2 262144) => #t)
      ;; Single pending token uses normal B=1 shortlist (not fused)
      (check (dfa-fused-forced-shortlist-admissible? 1 4 262144) => #f)
      ;; Degenerate shortlist (< 2) or vocab overflow rejected
      (check (dfa-fused-forced-shortlist-admissible? 6 1 262144) => #f)
      (check (dfa-fused-forced-shortlist-admissible? 6 100 1024) => #f)
      ;; EC-ATK-6: Greedy (temp=0) open-span admits wave-session + DFlash; non-zero temp fails closed
      (check (dfa-open-span-wave-session-admissible? 0 #t #t) => #t)
      (check (dfa-open-span-wave-session-admissible? 0 #t #f) => #f)
      (check (dfa-open-span-wave-session-admissible? 0 #f #t) => #f)
      (check (dfa-open-span-wave-session-admissible? 700 #t #t) => #f))))
