;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Multi-Turn DFlash Context Horizon Preservation,
;;; Complete Power-of-Two Dyadic Prefill Split-K Closure, and Single-Authority
;;; Force-Close Certificate Tri-Parity & Zero-Overshoot Rollback.

(import :std/test
        :tao3k/kontinuum/std/decoding/objects)

(export multiturn-dflash-horizon-dyadic-prefill-and-force-close-pbt-test)

(def (%pow2? n)
  (and (fx> n 0) (fx<= n 2048) (fx= (fxand n (fx- n 1)) 0)))

(def (%sum xs)
  (let lp ((ys xs) (acc 0))
    (if (null? ys) acc (lp (cdr ys) (fx+ acc (car ys))))))

(def (%dyadic-splitk seq-len)
  (cond
    ((fx< seq-len 256)  1)
    ((fx< seq-len 512)  2)
    ((fx< seq-len 1024) 4)
    ((fx< seq-len 2048) 8)
    (else               16)))

(def multiturn-dflash-horizon-dyadic-prefill-and-force-close-pbt-test
  (test-suite "MultiturnDflashHorizonDyadicPrefillAndForceCloseLaw PBT"
    (test-case "Complete dyadic prefill decomposition conserves tokens and emits only powers of 2"
      (check (dyadic-prefill-decompose #t 0 512)   => '())
      (check (dyadic-prefill-decompose #t 14 512)  => '(8 4 2))
      (check (dyadic-prefill-decompose #t 22 512)  => '(16 4 2))
      (check (dyadic-prefill-decompose #t 27 512)  => '(16 8 2 1))
      (check (dyadic-prefill-decompose #t 50 512)  => '(32 16 2))
      (check (dyadic-prefill-decompose #t 79 512)  => '(64 8 4 2 1))
      (check (dyadic-prefill-decompose #t 268 512) => '(256 8 4))
      (check (dyadic-prefill-decompose #t 467 512) => '(256 128 64 16 2 1))
      (check (dyadic-prefill-decompose #f 467 512) => '(467))
      (for-each
        (lambda (cap)
          (do ((n 1 (fx+ n 1))) ((fx> n 600))
            (let ((cs (dyadic-prefill-decompose #t n cap)))
              (check (%sum cs) => n)
              (for-each
                (lambda (c)
                  (check (%pow2? c) => #t)
                  (check (fx<= c cap) => #t))
                cs))))
        '(16 64 256 512)))

    (test-case "Prefill Split-K anchor positions surject onto all 5 dyadic Split-K buckets"
      (for-each
        (lambda (cs32?)
          (let ((anchors (inram-prefill-splitk-prewarm-positions cs32?)))
            (for-each
              (lambda (seq)
                (let ((want (%dyadic-splitk seq)))
                  (check (and (memv want (map %dyadic-splitk anchors)) #t) => #t)))
              '(0 128 255 256 400 511 512 603 1023 1024 1536 2047 2048 4096))))
        '(#f #t)))

    (test-case "Budget-preserving DFlash max-ctx upgrades to 4096 without shrinking shortlist"
      (check (dflash-kv-mib 4096 20480) => 80)
      (check (dflash-kv-mib 2048 20480) => 40)
      (check (dflash-effective-max-ctx 1024 512 253 20480 134) => 4096)
      (check (dflash-effective-max-ctx 1024 440 253 20480 134) => 2048)
      (check (dflash-effective-max-ctx 1024 384 253 20480 134) => 1024)
      (check (dflash-effective-max-ctx 1024 512 253 0 134) => 1024)
      ;; Exhaustive budget preservation & monotonicity across RAM envelopes
      (for-each
        (lambda (req)
          (let ((prev 0))
            (do ((ram 128 (fx+ ram 16))) ((fx> ram 1024))
              (let* ((eff (dflash-effective-max-ctx req ram 253 20480 134))
                     (base (fxmax 64 (fxmin 4096 req))))
                (check (fx>= eff base) => #t)
                (check (fx<= eff 4096) => #t)
                (check (fx>= eff prev) => #t)
                (when (fx> eff base)
                  (check (<= (+ 253 (dflash-kv-mib eff 20480) 134) ram) => #t))
                (set! prev eff)))))
        '(512 1024 2048)))

    (test-case "Force-close single authority, bridge notification, and pipeline overshoot alignment"
      (check (force-close-cert-authority #t #t) => 'bridge)
      (check (force-close-cert-authority #t #f) => 'direct-pdrv)
      (check (force-close-cert-authority #f #t) => 'direct-pdrv)
      (check (force-close-cert-authority #f #f) => 'direct-pdrv)
      (check (force-close-notify-bridge? #f 1) => #t)
      (check (force-close-notify-bridge? #f 2) => #t)
      (check (force-close-notify-bridge? #t 1) => #f)
      (check (force-close-notify-bridge? #f 0) => #f)
      (check (pipeline-overshoot-rollback-pos #t #f 520 512 100 620) => 612)
      (check (pipeline-overshoot-rollback-pos #t #f 520 512 615 620) => 615)
      (check (pipeline-overshoot-rollback-pos #t #t 520 512 100 620) => -1)
      (check (pipeline-overshoot-rollback-pos #f #f 520 512 100 620) => -1)
      (check (pipeline-overshoot-rollback-pos #t #f 512 512 100 620) => -1))))
