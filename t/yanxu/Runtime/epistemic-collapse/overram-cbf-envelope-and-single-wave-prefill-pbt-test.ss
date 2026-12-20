;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Counterexample Verification for:
;;;   1. Calm-UMA CBF Non-Double-Counted Reserve Law (`OR-CBF-1`),
;;;   2. Warm-Tier Over-RAM Prefill Cold-Union Law (`OR-PF-2`),
;;;   3. Over-RAM Turn-Boundary Speculative ROI Persistence Law (`OR-ROI-3`).
;;;
;;; Mirrors `dev/proofs/lean/ShannonEntropyBpat/OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
        :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
        :tao3k/kontinuum/std/algorithms/wave-residency-convergence
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/fastpath-and-overram-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate)

(export overram-cbf-envelope-and-single-wave-prefill-pbt-test)

(def overram-cbf-envelope-and-single-wave-prefill-pbt-test
  (test-suite "overram-cbf-envelope-and-single-wave-prefill-pbt"

    (test-case "OR-CBF-1: Calm zero-swap telemetry halves duplicate reserve (50% streaming cushion) while preserving CBF barrier"
      ;; Calm + MADV_DONTNEED cold eviction retains 50% clean streaming cushion (prevents Turn-1 p=1 compressor storm)
      (check (slab-calm-cbf-extra-reserve-mib 1536 0 0 #t) => 768)
      (check (slab-calm-cbf-extra-reserve-mib 3584 0 0 #t) => 1792)
      ;; Fail-closed under ANY pressure, swapout, or disabled cold eviction
      (check (slab-calm-cbf-extra-reserve-mib 3584 1 0 #t) => 3584)
      (check (slab-calm-cbf-extra-reserve-mib 3584 2 0 #t) => 3584)
      (check (slab-calm-cbf-extra-reserve-mib 3584 0 1 #t) => 3584)
      (check (slab-calm-cbf-extra-reserve-mib 3584 0 0 #f) => 3584)
      ;; Algebra export consistency
      (check ((.@ SlabResidencySingleCbAlgebra. calm-cbf-extra-reserve) 3584 0 0 #t) => 1792)
      ;; Counterexample refutation: recovers +1792 MiB over double-counted reserve while keeping >= 4864 MiB streaming cushion
      (let* ((bud-double (live-adaptive-envelope-budget-mib 32768 18438 1638 21300 0 0 0 82 72 (+ 3072 3584) 1024))
             (bud-zero   (live-adaptive-envelope-budget-mib 32768 18438 1638 21300 0 0 0 82 72 3072 1024))
             (bud-calm   (live-adaptive-envelope-budget-mib 32768 18438 1638 21300 0 0 0 82 72 (+ 3072 (slab-calm-cbf-extra-reserve-mib 3584 0 0 #t)) 1024)))
        (check bud-double => 11782)
        (check bud-zero   => 14368)
        (check bud-calm   => 13574)
        (check (> (- bud-calm bud-double) 1700) => #t)
        (check (< bud-calm bud-zero) => #t)
        (check (>= (- 18438 bud-calm) 4864) => #t)))

    (test-case "OR-PF-2: Recurrent-safe Over-RAM prefill preserves bulk-row cold reserve (refutes ceil(B/4) GDN starvation)"
      ;; Cold-boot and warm-tier both preserve max(K, ceil(B/2)) so Spine Row B-1 never starves bulk GDN rows
      (check (wavefront-over-ram-prefill-batch-cold-cap #t 32 8 48 53 256 32 48 25) => 16)
      (check (wavefront-over-ram-prefill-batch-cold-cap #t 27 8 48 119 256 32 48 25) => 14)
      (check (> (- (wavefront-over-ram-prefill-batch-cold-cap #t 27 8 48 119 256 32 48 25) 8) 0) => #t)
      (check (wavefront-over-ram-prefill-batch-cold-cap #t 34 8 48 119 256 32 48 25) => 17)
      ;; Invariant sweep across batches & residencies: topK <= cap <= stageCap (`nw == 1`)
      (for-each
        (lambda (lh)
          (for-each
            (lambda (b)
              (let ((c (wavefront-over-ram-prefill-batch-cold-cap #t b 8 48 lh 256 32 48 25)))
                (check (and (>= c 8) (<= c 48)) => #t)))
            '(1 8 16 25 27 32 34 64 128 256)))
        '(0 32 53 84 90 96 112 128)))

    (test-case "OR-ROI-3: Over-RAM turn-boundary ROI persistence eliminates per-turn amnesia & false +10% resets"
      ;; Over-RAM incremental free-fills (16 -> 90 -> 121 / 256) remain < 75% and MUST NOT false-reset
      (check (speculative-roi-overram-residency-improved? 16 256 75)  => #f)
      (check (speculative-roi-overram-residency-improved? 90 256 75)  => #f)
      (check (speculative-roi-overram-residency-improved? 121 256 75) => #f)
      (check (speculative-roi-overram-residency-improved? 192 256 75) => #t)
      ;; Pure function checks (including OR-ROI-3e Turn-1 cold-boot Over-RAM skip = minBackoff!)
      (check (speculative-roi-turn-boundary-skip-rem #t #f 64 64 256) => 64)
      (check (speculative-roi-turn-boundary-skip-rem #t #f 12 64 256) => 64)
      (check (speculative-roi-turn-boundary-skip-rem #t #f 0 64 256)  => 64)
      (check (speculative-roi-turn-boundary-skip-rem #t #t 64 64 256) => 0)
      (check (speculative-roi-turn-boundary-skip-rem #t #t 0 64 256)  => 0)
      (check (speculative-roi-turn-boundary-skip-rem #f #f 64 64 256) => 0)
      (check (speculative-roi-turn-boundary-skip-rem #f #f 0 64 256)  => 0)
      ;; Live gate stateful persistence across Turn 1 -> Turn 2 -> Turn 3 -> Residency Improved
      (let ((g (make-speculative-roi-gate-from-policy OverramFastExitSpeculativeRoiPolicy.)))
        ;; Turn 1: catastrophic Over-RAM wave (`860 ms` vs `60 ms` B=1, B=2) triggers oracle-impossible exit
        (speculative-roi-gate-observe! g #t 1 0.0 860.0 0.0 60.0 #f #t 2)
        (check (speculative-roi-gate-in-cooldown? g) => #t)
        ;; Turn 2 (Over-RAM, no residency improvement): cooldown preserved -> 0 wasted probes!
        (speculative-roi-gate-begin-turn! g #t #f)
        (check (speculative-roi-gate-in-cooldown? g) => #t)
        (check (speculative-roi-gate-admit? g #t) => #f)
        ;; Turn 3 (Over-RAM, Tier-1 residency improved >= 10%): self-heals immediately!
        (speculative-roi-gate-begin-turn! g #t #t)
        (check (speculative-roi-gate-in-cooldown? g) => #f)
        (check (speculative-roi-gate-admit? g #t) => #t)
        ;; In-RAM model always resets cleanly at turn boundary
        (speculative-roi-gate-observe! g #t 1 0.0 860.0 0.0 60.0 #f #t 2)
        (check (speculative-roi-gate-in-cooldown? g) => #t)
        (speculative-roi-gate-begin-turn! g #f #f)
        (check (speculative-roi-gate-in-cooldown? g) => #f))
      ;; Cross-drafter turn-boundary lock (`OR-ROI-3d`): MTP cooldown silences sibling trace-jit/suffix gate!
      (check (speculative-roi-cross-drafter-turn-skip #t #f 115 0 64 256) => 115)
      (check (speculative-roi-cross-drafter-turn-skip #t #f 0 64 64 256)  => 64)
      (check (speculative-roi-cross-drafter-turn-skip #f #f 115 0 64 256) => 0)
      (let ((g-sx (make-speculative-roi-gate-from-policy OverramSuffixSpeculativeRoiPolicy.)))
        (check (speculative-roi-gate-in-cooldown? g-sx) => #f)
        (speculative-roi-gate-begin-turn-with-peer! g-sx #t #f 115)
        (check (speculative-roi-gate-in-cooldown? g-sx) => #t)
        (check (speculative-roi-gate-admit? g-sx #t) => #f)))

    (test-case "OR-HANDOFF-4: Schmitt-Halo topic-shift handoff unfreezes topic switches while protecting Base-Core & QSBR"
      ;; Genuine topic shift into quiesced Schmitt-Halo dynamic slot with multi-hit prefill expert admitted
      (check (schmitt-halo-handoff-swap-admissible? #t #t 40 24 84 0 2 5 2 10 10 9 11) => #t)
      ;; Single-hit fluke denied (`single-cold-evicts = 0`)
      (check (schmitt-halo-handoff-swap-admissible? #t #t 40 24 84 0 2 1 2 10 10 9 11) => #f)
      ;; Base-Core `[0..bcap-1]` unconditionally protected
      (check (schmitt-halo-handoff-swap-admissible? #t #t 12 24 84 0 2 5 2 10 10 9 11) => #f)
      ;; Schmitt-Core victim (`victim-is-halo? = #f`) protected
      (check (schmitt-halo-handoff-swap-admissible? #t #f 40 24 84 0 2 5 2 10 10 9 11) => #f)
      ;; Active/unquiesced GPU epoch or pinned wave protected (QSBR)
      (check (schmitt-halo-handoff-swap-admissible? #t #t 40 24 84 0 2 5 2 11 10 9 11) => #f)
      (check (schmitt-halo-handoff-swap-admissible? #t #t 40 24 84 0 2 5 2 10 10 11 11) => #f)
      ;; Non-shift turn (`armed? = #f`) or swap cap exhausted denied
      (check (schmitt-halo-handoff-swap-admissible? #f #t 40 24 84 0 2 5 2 10 10 9 11) => #f)
      (check (schmitt-halo-handoff-swap-admissible? #t #t 40 24 84 2 2 5 2 10 10 9 11) => #f))))
