;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XIX-2 (ADR-0070): Actor-Fanout Trinity `Governor-Actor` Online Auto-Pareto
;;; KDT Calibration, Dual-Custody Non-Downgrade, SRFI-230 Atomic Generation Flip,
;;; SRFI-226 Algebraic Effect, and Persistent Profile Cache Integration Suite.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor)

(export stage19-2-pareto-kdt-governor-test)

(def stage19-2-pareto-kdt-governor-test
  (test-suite "Stage XIX-2: Governor-Actor Online Auto-Pareto KDT Calibration & Dual-Custody Safety"
    (test-case "SRFI-230 Packed KDT Generation Word Bijection (Lean Theorem 4)"
      (for-each
        (lambda (cust)
          (for-each
            (lambda (segs)
              (for-each
                (lambda (gen)
                  (let ((w (kdt-pack-gen-word cust segs gen)))
                    (check (kdt-word-custody w) => cust)
                    (check (kdt-word-segs w)    => segs)
                    (check (kdt-word-gen w)     => gen)))
                '(1 7 255 65535)))
            '(1 3 16 127)))
        '(0 1)))

    (test-case "Supervised Governor-Actor Pareto Sweep, Fail-Closed Custody/SRAM Rejection & Persistence"
      (let* ((init-segs (vector (create-kdt-segment 206 8192 #t 1400)
                                (create-kdt-segment 206 8192 #t 2800)
                                (create-kdt-segment 206 8192 #t 5200)))
             (tbl (start-pareto-kdt-governor! (create-pareto-kdt-table "cuda" init-segs #t)))
             (effects (make-atomic-fxbox 0))
             (cache-path "/tmp/kontinuum-stage19-2-pareto-kdt-profile.sexp"))
        ;; 1. Audit0ULP strictly rejects FastCommodity (is0ulp=#f) even if faster (Lean Thm 1)
        (check (governor-calibrate-segment! tbl 0 299 16384 #f 600) => #f)
        ;; 2. SRAM overflow (> 32768B) and zero SRAM strictly rejected fail-closed (Lean Thm 2)
        (check (governor-calibrate-segment! tbl 1 213 49152 #t 1200) => #f)
        (check (governor-calibrate-segment! tbl 1 213 0 #t 1200) => #f)
        ;; 3. Slower candidate strictly rejected (Pareto latency monotonicity, Lean Thm 3)
        (check (governor-calibrate-segment! tbl 0 213 16384 #t 2000) => #f)

        ;; 4. Valid CUDA PTQ1_0 16x32 (slot 213, 16 KiB) & 32x32 (slot 214, 24 KiB) Pareto sweep!
        (check (governor-run-pareto-sweep!
                 tbl
                 '((1 213 16384 #t 1950)
                   (2 214 24576 #t 3100)
                   (1 299 16384 #f 900)    ;; rejected: FastCommodity under Audit0ULP
                   (2 214 65536 #t 2500))) ;; rejected: SRAM > 32768B
               => 2)

        (let ((snap (governor-snapshot tbl)))
          (check (vector-ref snap 0) => 1) ;; still Audit0ULP
          (check (vector-ref snap 1) => 3) ;; gen 1 -> 2 -> 3
          (let ((segs (vector-ref snap 2)))
            (check (vector-ref (vector-ref segs 0) 0) => 206)
            (check (vector-ref (vector-ref segs 1) 0) => 213)
            (check (vector-ref (vector-ref segs 1) 3) => 1950)
            (check (vector-ref (vector-ref segs 2) 0) => 214)
            (check (vector-ref (vector-ref segs 2) 3) => 3100)))

        ;; 5. Direct SRFI-226 algebraic effect firing on calibrated improvement
        (with-effect-handlers
          (make-effect-handler-table
            (cons 'kdt-pareto-calibrated
                  (lambda (_payload ek)
                    (atomic-fxbox-fetch-add! effects 1 (memory-order relaxed))
                    (resume-effect-k! ek (void)))))
          (lambda ()
            (check (pareto-kdt-admit-candidate! tbl 0 213 16384 #t 1150) => #t)))
        (check (atomic-fxbox-ref effects (memory-order acquire)) => 1)

        ;; 6. Persist calibrated Pareto profile and reload into fresh table fail-closed
        (check (pareto-kdt-save-profile! tbl cache-path) => #t)
        (let* ((fresh (create-pareto-kdt-table
                        "cuda"
                        (vector (create-kdt-segment 206 8192 #t 1400)
                                (create-kdt-segment 206 8192 #t 2800)
                                (create-kdt-segment 206 8192 #t 5200))
                        #t))
               (loaded (pareto-kdt-load-profile! fresh cache-path)))
          (check loaded => 3)
          (check (kdt-segment-slot-id (pareto-kdt-table-active-segment fresh 1)) => 213)
          (check (kdt-segment-slot-id (pareto-kdt-table-active-segment fresh 2)) => 214))

        ;; 7. Switch to FastCommodity allows FastCommodity slot, and forbids upgrading back to Audit0ULP!
        (check (governor-switch-custody! tbl #f) => #t)
        (check (governor-calibrate-segment! tbl 0 143 16384 #f 850) => #t)
        (check (governor-switch-custody! tbl #t) => #f) ;; fail-closed: bucket 0 is non-0ULP!

        (let ((tel (pareto-kdt-governor-telemetry)))
          (check (fx>= (hash-ref tel "calibrations_accepted") 4) => #t)
          (check (fx>= (hash-ref tel "calibrations_rejected") 6) => #t)
          (check (fx>= (hash-ref tel "cas_generation_flips") 5) => #t)
          (check (fx>= (hash-ref tel "pareto_sweeps") 1) => #t))

        (check (stop-pareto-kdt-governor! tbl) => 'stopped)
        (when (file-exists? cache-path) (delete-file cache-path))))))
