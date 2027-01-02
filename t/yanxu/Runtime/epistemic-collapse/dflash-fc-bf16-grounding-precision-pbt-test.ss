;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Zero-Decode-Cost Native BF16 `w-fc` Grounding Precision Law
;;; (`DF-FC-BF16`, `DflashFcBf16GroundingPrecisionLaw.lean` +
;;; `dflash_fc_bf16_grounding_precision_spec.qnt`).

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps)

(export dflash-fc-bf16-grounding-precision-pbt-test)

(def dflash-fc-bf16-grounding-precision-pbt-test
  (test-suite "DF-FC-BF16: Zero-Decode-Cost Native BF16 w-fc Grounding Precision"

    (test-case "Theorem 5: Gemma-4-26B DFlash profile admitted with exact 66 MiB delta"
      (check (dflash-fc-bf16-extra-mb 2816 16896) => 66)
      (check (dflash-fc-bf16-admissible? #t #t 116 2816 16896 316 448) => #t)
      ;; Boundary: exact fit `382 + 66 = 448` admitted; `383 + 66 = 449` rejected
      (check (dflash-fc-bf16-admissible? #t #t 116 2816 16896 382 448) => #t)
      (check (dflash-fc-bf16-admissible? #t #t 116 2816 16896 383 448) => #f))

    (test-case "Theorem 2: Fail-closed on legacy 3-tap, non-BF16, missing PSO, unaligned fc_c, or tight RAM"
      (check (dflash-fc-bf16-admissible? #f #t 116 2816 16896 200 448) => #f)
      (check (dflash-fc-bf16-admissible? #t #f 116 2816 16896 200 448) => #f)
      (check (dflash-fc-bf16-admissible? #t #t -1  2816 16896 200 448) => #f)
      (check (dflash-fc-bf16-admissible? #t #t 116 0    16896 200 448) => #f)
      (check (dflash-fc-bf16-admissible? #t #t 116 2816 16890 200 448) => #f)
      (check (dflash-fc-bf16-admissible? #t #t 116 2816 16896 400 448) => #f))

    (test-case "Theorem 3 & 4: Exact M=8 striping partition, contiguous byte offsets, and tape cap <= 8 for g=1..64"
      (let ((H 2816) (K 16896))
        (check (dflash-bf16-m8-chunk-plan 0 H K) => '())
        (do ((g 1 (fx+ g 1))) ((fx> g 64))
          (let ((plan (dflash-bf16-m8-chunk-plan g H K)))
            (check (fx<= (length plan) 8) => #t)
            (check (length plan) => (fxquotient (fx+ g 7) 8))
            (let lp ((xs plan) (cur 0))
              (if (null? xs)
                (check cur => g)
                (let* ((ch (car xs))
                       (r0 (car ch)) (cm (cadr ch)) (xo (caddr ch)) (yo (cadddr ch)))
                  (check r0 => cur)
                  (check (and (fx>= cm 1) (fx<= cm 8)) => #t)
                  (check (fx<= (fx+ r0 cm) g) => #t)
                  (check xo => (* r0 K 4))
                  (check yo => (* r0 H 4))
                  (check (<= (+ xo (* cm K 4)) (* g K 4)) => #t)
                  (check (<= (+ yo (* cm H 4)) (* g H 4)) => #t)
                  (lp (cdr xs) (fx+ cur cm)))))))))

    (test-case "Theorem 1: RAM conservation across randomized shapes & budgets"
      (do ((i 0 (fx+ i 1))) ((fx>= i 128))
        (let* ((H   (* (fx+ 1 (fxmodulo i 16)) 256))
               (fc  (* (fx+ 1 (fxmodulo (fx* i 7) 12)) 1024))
               (lim (fx+ 128 (fx* (fxmodulo (fx* i 13) 16) 32)))
               (bas (fxmin lim (fx+ 64 (fx* (fxmodulo (fx* i 11) 15) 28))))
               (adm (dflash-fc-bf16-admissible? #t #t 10 H fc bas lim))
               (eff (if adm (fx+ bas (dflash-fc-bf16-extra-mb H fc)) bas)))
          (check (fx<= eff lim) => #t))))))
