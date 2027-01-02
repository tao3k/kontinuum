;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Strict Yanxu PBT for Coverage-Exact Target LM-Head, Extended 131K Drafter
;;; FR-Spec with Dynamic Mid-Turn OOV Tail-Pinning, Streaming-AST Spine-Tip
;;; Tail-Extension, and Fresh-Turn KV-Regime Calibration Hygiene Laws.

(import :std/test
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/streaming-ast-drafter)

(export coverage-exact-lmhead-dynamic-oov-and-ast-spine-extension-pbt-test)

(def coverage-exact-lmhead-dynamic-oov-and-ast-spine-extension-pbt-test
  (test-suite "Coverage-Exact Target LM-Head, 131K FR-Spec OOV Pinning, AST Spine Extension & Fresh-Turn Hygiene"
    (test-case "1. Target LM-head forbids low-coverage 32K/64K shortlists and admits >=1/3-vocab calm BKL or 0-ULP cert"
      (for-each
        (lambda (rk)
          (check (dec.target-lmhead-shortlist-coverage-admissible? rk #f #f #t #f 32768 262144) => #f)
          (check (dec.target-lmhead-shortlist-coverage-admissible? rk #f #f #t #f 65536 262144) => #f)
          (check (dflash-target-lmhead-shortlist-admissible? rk #f #f #t #f 32768 262144) => #f))
        '(0 1 2 3))
      (check (dec.target-lmhead-shortlist-coverage-admissible? 0 #f #f #t #f 98304 262144) => #t)
      (check (dec.target-lmhead-shortlist-coverage-admissible? 1 #f #f #t #f 98304 262144) => #t)
      (check (dec.target-lmhead-shortlist-coverage-admissible? 2 #f #f #t #f 98304 262144) => #f)
      (check (dec.target-lmhead-shortlist-coverage-admissible? 0 #f #f #t #t 32768 262144) => #t)
      (check (dec.target-lmhead-shortlist-coverage-admissible? 0 #t #f #t #f 98304 262144) => #f)
      (check (dec.target-lmhead-shortlist-coverage-admissible? 0 #f #t #t #f 98304 262144) => #f))

    (test-case "2. Extended 131K drafter FR-Spec capacity is 64-aligned and RAM-bounded"
      ;; Backward compatibility for req-k <= 65536
      (check (dflash-adaptive-frspec-k 262144 65536 448 287 2816) => 65536)
      ;; Extended 98304 & 131072 within 576 MiB / 640 MiB budget
      (let ((k98  (dflash-adaptive-frspec-k 262144 98304 576 352 2816))
            (k131 (dflash-adaptive-frspec-k 262144 131072 640 352 2816)))
        (check k98 => 98304)
        (check k131 => 131072)
        (check (fxmodulo k98 64) => 0)
        (check (fxmodulo k131 64) => 0))
      ;; Dynamic core head preserves >= 7/8 of k-fr across all scales
      (for-each
        (lambda (kfr)
          (let ((kh (dflash-frspec-dynamic-head-size kfr)))
            (check (<= kh kfr) => #t)
            (check (>= (* 8 kh) (* 7 kfr)) => #t)))
        '(256 1024 8192 32768 65536 98304 131072)))

    (test-case "3. Rate-limited prefetch-safe mid-turn OOV tail-pinning prevents thrashing and prefetch discards"
      (check (dflash-oov-tail-repack-admissible? #f #t #f 0 16 100) => #f)
      (check (dflash-oov-tail-repack-admissible? #t #f #f 0 16 100) => #f)
      (check (dflash-oov-tail-repack-admissible? #t #t #t 0 16 100) => #f)
      (check (dflash-oov-tail-repack-admissible? #t #t #f 2 16 100) => #f)
      (check (dflash-oov-tail-repack-admissible? #t #t #f 0 0 100)  => #f)
      (check (dflash-oov-tail-repack-admissible? #t #t #f 0 1 100)  => #f)
      (check (dflash-oov-tail-repack-admissible? #t #t #f 0 4 3)    => #f)
      (check (dflash-oov-tail-repack-admissible? #t #t #f 0 2 8)    => #t)
      (check (dflash-oov-tail-repack-admissible? #t #t #f 0 8 0)    => #t))

    (test-case "4. Streaming-AST cross-phase <think> -> code transfer & spine-tip tail-extension"
      (let ((ast (create-streaming-ast-drafter)))
        ;; Phase 1: Observe planned Python tokens inside prose/<think> (not yet in fence!)
        (for-each
          (lambda (p) (streaming-ast-drafter-observe-token! ast (car p) (cdr p)))
          '((100 . "self") (101 . ".") (102 . "_lock") (103 . ":") (104 . "\n")
            (105 . "        ") (106 . "node") (107 . " =") (108 . " self")))
        (check (streaming-ast-drafter-in-code? ast) => #f)
        ;; Phase 2: Enter Python code fence -> immediately inherits <think>-planned continuations!
        (streaming-ast-drafter-observe-token! ast 200 "```")
        (streaming-ast-drafter-observe-token! ast 201 "python\n")
        (check (streaming-ast-drafter-in-code? ast) => #t)
        ;; Query spine-tip pair (100="self", 101=".") -> returns multi-token continuation!
        (let-values (((etv elen eml inc?) (streaming-ast-drafter-propose-from-pair! ast 100 101 8)))
          (check inc? => #t)
          (check (s32vector? etv) => #t)
          (check (>= elen 4) => #t)
          (check (s32vector-ref etv 0) => 102)
          ;; Extend an 8-node DFlash spine [0..7] directly out to <= 16 nodes!
          (let ((ot (make-s32vector 16 0))
                (op (make-s32vector 16 -1)))
            (s32vector-set! ot 0 50) (s32vector-set! op 0 -1)
            (do ((i 1 (fx+ i 1))) ((fx>= i 8))
              (s32vector-set! ot i (if (fx= i 6) 100 (if (fx= i 7) 101 (fx+ 50 i))))
              (s32vector-set! op i (fx- i 1)))
            (let-values (((ti tp tt) (dflash-find-primary-spine-tip ot op 8)))
              (check ti => 7) (check tp => 100) (check tt => 101)
              ;; Bounded tau (2200 <= 1860 * 1.25 = 2325) admits extension!
              (let-values (((fn add) (dflash-extend-spine-with-aux! ot op 8 ti etv elen eml 16 1860 2200 inc?)))
                (check (> fn 8) => #t)
                (check (<= fn 16) => #t)
                (check add => (fx- fn 8))
                ;; Verify strict topological acyclicity 0 <= parent[i] < i
                (do ((i 1 (fx+ i 1))) ((fx>= i fn))
                  (let ((p (s32vector-ref op i)))
                    (check (and (fx>= p 0) (fx< p i)) => #t))))
              ;; Excessive tau (2500 > 2325) strictly rejects extension!
              (let-values (((fn2 add2) (dflash-extend-spine-with-aux! ot op 8 ti etv elen eml 16 1860 2500 inc?)))
                (check fn2 => 8)
                (check add2 => 0)))))))

    (test-case "5. Fresh-turn calibration reset & KV-regime tau damping preserve floor and monotonicity"
      (check (dflash-fresh-turn-calibration-reset-required? 0 2856) => #t)
      (check (dflash-fresh-turn-calibration-reset-required? 64 2856) => #f)
      (check (dflash-fresh-turn-calibration-reset-required? 0 0) => #f)
      (check (dflash-kv-regime-contraction-detected? 3500 59) => #t)
      (check (dflash-kv-regime-contraction-detected? 200 59) => #f)
      (check (dflash-kv-regime-contraction-detected? 3500 2000) => #f)
      ;; Damping moves inflated long-context tau halfway back toward prior and stays monotone >= 1.0
      (let* ((d2 (dflash-kv-regime-tau-damp 1.50 1.28 3500 59))
             (d4 (dflash-kv-regime-tau-damp 2.10 1.52 3500 59))
             (d8 (dflash-kv-regime-tau-damp 2.60 1.86 3500 59)))
        (check (and (>= d2 1.0) (< d2 1.50) (> d2 1.28)) => #t)
        (check (and (<= d2 d4) (<= d4 d8)) => #t))
      ;; POO prototype exports exist
      (check (procedure? (.@ dec.DflashDecodingProto. target-sl-cov?)) => #t)
      (check (procedure? (.@ dec.DflashDecodingProto. frspec-k-v2)) => #t)
      (check (procedure? (.@ dec.DflashDecodingProto. spine-ext-ok?)) => #t))))
