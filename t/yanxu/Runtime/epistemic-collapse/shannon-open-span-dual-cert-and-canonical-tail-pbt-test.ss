;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu Adversarial Property-Based Test Suite (`SG-9`):
;;;   - SG9-ATK-1: Stage B shortlist & delta prefill MUST enforce `ZeroUlpExact` (`rank = 2`) on In-RAM.
;;;   - SG9-ATK-2: Stage C open-span MUST restore `decode-cert-rank` (`0 = BoundedKl`) so 16K `FR-Spec`
;;;                LM-Head stays admitted and `ZeroUlpExact` never leaks into Stage C `DFlash` waves.
;;;   - SG9-ATK-3: Merged SentencePiece closing delimiter tokens (`"\","`, `"search\","`) admitted cleanly.
;;;   - SG9-ATK-4: Mismatched closing suffix (`"\"}` vs `","`) MUST fail closed (`#f`) to exact rewind.
;;;   - SG9-ATK-5: Stage A -> Stage C1 (`str`) without `tail-ctx` MUST fuse `chain ++ "\""` contiguously.
;;;   - SG9-ATK-6: POO `StructuredIrCoreExports` & `dfa-collapse` boundary parity.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 structural-phase-cert-rank
                 open-span-merged-tail-admissible?
                 open-span-merged-rewind-target-pos
                 open-span-contiguous-chain-encode?
                 StructuredIrCoreExports)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
                 lmhead-shortlist-cert-admissible?)
        (prefix-in
          (only-in :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/dfa-collapse
                   structural-phase-cert-rank
                   open-span-merged-tail-admissible?
                   open-span-merged-rewind-target-pos
                   open-span-contiguous-chain-encode?)
          dfa-))

(export shannon-open-span-dual-cert-and-canonical-tail-pbt-test)

(def shannon-open-span-dual-cert-and-canonical-tail-pbt-test
  (test-suite "SG-9: Open-Span Phase-Scoped Dual-Cert & Canonical Merged-Delimiter Tail PBT"
    (test-case "SG9-ATK-1: Stage B shortlist & prefill-delta enforce ZeroUlpExact on In-RAM"
      (for-each
        (lambda (dec-rk)
          (check (structural-phase-cert-rank 'stage-b-shortlist dec-rk #t) => 2)
          (check (structural-phase-cert-rank 'stage-b-prefill-delta dec-rk #t) => 2)
          (check (structural-phase-cert-rank 'stage-b-shortlist dec-rk #f) => (fxmax 0 (fxmin 2 dec-rk))))
        '(-1 0 1 2 5)))

    (test-case "SG9-ATK-2: Stage C open-span restores decode-cert-rank and keeps FR-Spec shortlist"
      (let ((rk-c (structural-phase-cert-rank 'stage-c-open-span 0 #t)))
        (check rk-c => 0)
        (check (lmhead-shortlist-cert-admissible? rk-c #f #f #t 32768 262144) => #t)
        ;; Counterexample: leaking rank=2 disables shortlist LM-Head
        (check (lmhead-shortlist-cert-admissible? 2 #f #f #t 32768 262144) => #f))
      (check (structural-phase-cert-rank 'stage-c-open-span 1 #t) => 1)
      (check (structural-phase-cert-rank 'stage-c-open-span 2 #t) => 2)
      (check (structural-phase-cert-rank 'stage-c-open-span 9 #t) => 2))

    (test-case "SG9-ATK-3 & SG9-ATK-4: Merged delimiter retention & fail-closed mismatch guard"
      ;; Exact quote `"` (after-len = 0) and merged `"\","` (after-len = 1) both admitted
      (check (open-span-merged-tail-admissible? 0 22 #t) => #t)
      (check (open-span-merged-tail-admissible? 1 22 #t) => #t)
      (check (open-span-merged-tail-admissible? 22 22 #t) => #t)
      ;; Exceeding target length or suffix mismatch MUST fail closed
      (check (open-span-merged-tail-admissible? 23 22 #t) => #f)
      (check (open-span-merged-tail-admissible? 1 22 #f) => #f)
      (check (open-span-merged-tail-admissible? 0 22 #f) => #f)
      ;; Rewind position bounds across 200 deterministic combinations
      (do ((p0 16 (fx+ p0 17))) ((fx> p0 120))
        (do ((bn 0 (fx+ bn 3))) ((fx> bn 18))
          (do ((rx 0 (fx+ rx 1))) ((fx> rx 6))
            (let* ((p1   (fx+ p0 (fx+ 1 (fx+ bn (fx+ 1 (fxmax rx 2))))))
                   (rtgt (open-span-merged-rewind-target-pos p0 bn 1 rx p1)))
              (check (and (fx>= rtgt (fx+ p0 (fx+ 1 bn))) (fx<= rtgt p1)) => #t))))))

    (test-case "SG9-ATK-5: Contiguous Stage A -> Stage C1 forced-chain + opening-quote encode"
      (check (open-span-contiguous-chain-encode? #t #f 18) => #t)
      ;; Disabled when tail-ctx already covers transition, non-str next, or empty chain
      (check (open-span-contiguous-chain-encode? #t #t 18) => #f)
      (check (open-span-contiguous-chain-encode? #f #f 18) => #f)
      (check (open-span-contiguous-chain-encode? #t #f 0) => #f))

    (test-case "SG9-ATK-6: POO StructuredIrCoreExports and dfa-collapse export parity"
      (check ((.@ StructuredIrCoreExports structural-phase-cert-rank) 'stage-c-open-span 0 #t) => 0)
      (check ((.@ StructuredIrCoreExports structural-phase-cert-rank) 'stage-b-shortlist 0 #t) => 2)
      (check ((.@ StructuredIrCoreExports open-span-merged-tail-admissible?) 1 20 #t) => #t)
      (check ((.@ StructuredIrCoreExports open-span-contiguous-chain-encode?) #t #f 12) => #t)
      (check (dfa-structural-phase-cert-rank 'stage-c-open-span 0 #t) => 0)
      (check (dfa-open-span-merged-tail-admissible? 1 20 #t) => #t)
      (check (dfa-open-span-merged-rewind-target-pos 32 4 1 3 44) => 41)
      (check (dfa-open-span-contiguous-chain-encode? #t #f 12) => #t))))
