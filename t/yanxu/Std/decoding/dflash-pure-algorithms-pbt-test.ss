;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Pure `Std.Decoding` DFlash Algorithm & UMA Pruner Law PBT
;;; (`t/yanxu/Std/decoding/dflash-pure-algorithms-pbt-test.ss`).
;;;
;;; Verifies ZERO upward dependencies (`runtime/`, `kernel/`, `models/`, `server/`)
;;; by testing `:tao3k/kontinuum/std/decoding/objects`,
;;; `:tao3k/kontinuum/std/decoding/features/dflash/tree-builder`,
;;; `:tao3k/kontinuum/std/decoding/features/dflash/governance`, and
;;; `:tao3k/kontinuum/std/decoding/features/dflash/objects` directly.

(import :std/test
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        (prefix-in :tao3k/kontinuum/std/decoding/features/dflash/tree-builder dft.)
        (prefix-in :tao3k/kontinuum/std/decoding/features/dflash/governance dfg.)
        (only-in :tao3k/kontinuum/std/decoding/features/dflash/objects std-decoding-dflash-feature))

(export dflash-pure-algorithms-pbt-test)

(def dflash-pure-algorithms-pbt-test
  (test-suite "Std.Decoding pure DFlash tree-builder, governance, and UMA pruner laws"
    (test-case "Pure tree-builder constructs valid acyclic tree, grafts aux, and extends spine tip"
      (let* ((bd   8)
             (cap  16)
             (htok (make-u32vector (* bd 2) 0))
             (hmet (make-f32vector (* bd 4) 0.0))
             (otok (make-s32vector cap -1))
             (opar (make-s32vector cap -1))
             (sc   (dft.create-tree-scratch cap bd)))
        (check (dft.tree-scratch-admissible? sc cap bd) => #t)
        (check (dft.tree-scratch-admissible? sc 32 bd) => #f)
        (do ((r 1 (+ r 1))) ((>= r bd))
          (u32vector-set! htok (* r 2) (+ 100 r))
          (u32vector-set! htok (+ (* r 2) 1) (+ 200 r))
          (f32vector-set! hmet (* r 4) 0.90)
          (f32vector-set! hmet (+ (* r 4) 1) 0.05))
        (let-values (((vn br el)
                      (dft.build-entropy-tree!
                        100 htok hmet bd otok opar cap 3.0 30.0
                        (lambda (B) (cond ((<= B 2) 1.25) ((<= B 4) 1.60) ((<= B 8) 1.90) (else 2.20)))
                        #t #f 0.02 0.50 1.0 78643 #f #t sc 0.85 75366)))
          (check (> vn 3) => #t)
          (check (<= vn cap) => #t)
          (check (= (s32vector-ref opar 0) -1) => #t)
          (do ((i 1 (+ i 1))) ((>= i vn))
            (let ((p (s32vector-ref opar i)))
              (check (and (>= p 0) (< p i)) => #t)))
          ;; Spine-tip discovery & tail extension
          (let-values (((tip-i prev-t tip-t) (dft.find-primary-spine-tip otok opar vn)))
            (check (> tip-i 0) => #t)
            (check (< tip-i vn) => #t)
            (let ((ext (s32vector 501 502 503 504)))
              (let-values (((fn added)
                            (dft.extend-spine-with-aux!
                              otok opar vn tip-i ext 4 6 cap 1900 2200 #t)))
                (check (= added 4) => #t)
                (check (= fn (+ vn 4)) => #t)
                (check (= (s32vector-ref opar vn) tip-i) => #t)
                (check (= (s32vector-ref opar (+ vn 1)) vn) => #t)))))))

    (test-case "Pure governance FR-Spec tail planner preserves >=7/8 core and is set-idempotent"
      (let* ((kfr 256)
             (ids (make-u32vector kfr 0)))
        (do ((i 0 (+ i 1))) ((>= i kfr))
          (u32vector-set! ids i (+ 10 i)))
        (let ((core (dfg.build-frspec-core-set ids kfr)))
          (check (>= (hash-length core) 224) => #t)
          (let-values (((added1 chg1) (dfg.plan-frspec-tail-pin! ids core kfr 10000 '(9001 9002 9003))))
            (check (= added1 3) => #t)
            (check chg1 => #t)
            ;; Re-pinning same set in different order is a 0-work no-op
            (let-values (((added2 chg2) (dfg.plan-frspec-tail-pin! ids core kfr 10000 '(9003 9001 9002))))
              (check (= added2 0) => #t)
              (check chg2 => #f))))))

    (test-case "Zero-ULP bitplane LM-Head pruner UMA & residual-tightness law (Lean Section 6)"
      ;; Refutes naive Cauchy-Schwarz (10000 bps) & loose 2-bit (3400 bps)
      (check (dec.exact-bitplane-pruner-uma-admissible? 10000 1 16500 48000 #t) => #f)
      (check (dec.exact-bitplane-pruner-uma-admissible? 3400 1 16500 48000 #t) => #f)
      ;; Refutes 32 GiB UMA swap cliff (16500 + 381 > 16600)
      (check (dec.exact-bitplane-pruner-uma-admissible? 1650 381 16500 16600 #t) => #f)
      ;; Refutes non-exact pruner
      (check (dec.exact-bitplane-pruner-uma-admissible? 1650 381 16500 48000 #f) => #f)
      ;; Admits tight 3-bit MSB (1650 bps) when UMA headroom holds
      (check (dec.exact-bitplane-pruner-uma-admissible? 1650 381 16500 48000 #t) => #t)
      ;; Exposed cleanly on POO DFlash feature object
      (check (procedure? (.@ std-decoding-dflash-feature build-entropy-tree!)) => #t)
      (check (procedure? (.@ std-decoding-dflash-feature plan-frspec-tail-pin!)) => #t)
      (check ((.@ std-decoding-dflash-feature exact-bitplane-pruner-uma-admissible?) 1650 381 16500 48000 #t) => #t))))
