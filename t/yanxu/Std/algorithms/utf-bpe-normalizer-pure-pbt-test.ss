;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for UTF-8 Byte-Phase Automaton, Hard Draft Masking,
;;; Maximal-Munch BPE Coalescer & Flat Pointer-Free Vocab Atlas
;;; (`std/algorithms/utf-bpe-normalizer.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/algorithms/utf-bpe-normalizer)

(export utf-bpe-normalizer-pure-pbt-test)

(def utf-bpe-normalizer-pure-pbt-test
  (test-suite "Std.Algorithms: utf-bpe-normalizer byte-phase automaton & flat vocab atlas"

    (test-case "1. UTF-8 phase packing, classification, automaton transitions & hard draft masking"
      ;; Pack/unpack bitfields cleanly
      (let ((p0 (pack-utf8-phase #f #f 0 0))
            (p1 (pack-utf8-phase #f #t 2 0))
            (p2 (pack-utf8-phase #t #f 1 3)))
        (check (utf8-phase-invalid? p0) => #f)
        (check (utf8-phase-all-cont? p0) => #f)
        (check (utf8-phase-all-cont? p1) => #t)
        (check (utf8-phase-lead-need p1) => 2)
        (check (utf8-phase-invalid? p2) => #t)
        (check (utf8-phase-lead-need p2) => 1)
        (check (utf8-phase-trail-debt p2) => 3))
      ;; Classify complete ASCII, 3-byte CJK lead (#xE4), continuation (#xB8, #xAD), invalid (#xFF, 4 conts)
      (let* ((tok-empty (u8vector))
             (tok-ascii (u8vector 65 66))             ;; "AB" -> lead=0, trail=0
             (tok-lead3 (u8vector #xE4))              ;; 3-byte UTF-8 lead -> lead=0, trail=2
             (tok-cont1 (u8vector #xB8))              ;; 1 cont byte -> all-cont, lead=1
             (tok-cont2 (u8vector #xB8 #xAD))         ;; 2 cont bytes -> all-cont, lead=2
             (tok-full3 (u8vector #xE4 #xB8 #xAD))    ;; complete U+4E2D ("中") -> lead=0, trail=0
             (tok-bad4c (u8vector #x80 #x80 #x80 #x80)) ;; 4 cont bytes -> invalid
             (tok-badff (u8vector #xFF))              ;; invalid UTF-8 lead -> invalid
             (vocab     (vector tok-empty tok-ascii tok-lead3 tok-cont1 tok-cont2 tok-full3 tok-bad4c tok-badff))
             (ptbl      (build-utf8-phase-table vocab)))
        (check (utf8-phase-valid-token? ptbl 0 1) => #t)   ;; ASCII valid at debt 0
        (check (utf8-phase-valid-token? ptbl 0 2) => #t)   ;; lead3 valid at debt 0 -> debt 2
        (check (utf8-phase-valid-token? ptbl 0 3) => #f)   ;; stray cont rejected at debt 0
        (check (utf8-phase-valid-token? ptbl 0 6) => #f)   ;; 4 conts always invalid
        (check (utf8-phase-valid-token? ptbl 0 7) => #f)   ;; 0xFF always invalid
        (check (utf8-phase-valid-token? ptbl 0 -1) => #f)  ;; OOB negative
        (check (utf8-phase-valid-token? ptbl 0 99) => #f)  ;; OOB high
        ;; Multi-token automaton run: lead3(2) + cont1(3) + cont1(3) -> debt 0; lead3 + cont2 -> debt 0
        (check (utf8-phase-run-tokens ptbl 0 '(2 3 3)) => 0)
        (check (utf8-phase-run-tokens ptbl 0 '(2 4)) => 0)
        (check (utf8-phase-run-tokens ptbl 0 '(2 1)) => #f) ;; ASCII while debt=2 rejected!
        (check (utf8-phase-run-tokens ptbl 0 '(3)) => #f)
        ;; Hard draft probability masking at debt=2: ONLY cont1(3) and cont2(4) survive!
        (let-values (((masked-q n-masked)
                      (mask-draft-probs-utf8 (vector 0.1 0.2 0.1 0.25 0.2 0.05 0.05 0.05) ptbl 2)))
          (check n-masked => 6)
          (check (vector-ref masked-q 1) => 0)
          (check (vector-ref masked-q 2) => 0)
          (check (fl> (vector-ref masked-q 3) 0.0) => #t)
          (check (fl> (vector-ref masked-q 4) 0.0) => #t)
          (check (vector-ref masked-q 7) => 0))
        ;; Vocab phase stats & lexicographical ordering
        (let ((st (analyze-vocab-phase-stats vocab ptbl)))
          (check (vocab-phase-stats-vocab-size st) => 8)
          (check (fx> (vocab-phase-stats-invalid-count st) 0) => #t)
          (check (fx> (vocab-phase-stats-all-cont-count st) 0) => #t)
          (check (fx> (vocab-phase-stats-lead-cont-count st) 0) => #t))
        (check (u8vector-lex<? (u8vector 65) (u8vector 65 66)) => #t)
        (check (u8vector-lex<? (u8vector 65 66) (u8vector 65)) => #f)
        (check (u8vector-lex<? (u8vector 65 66) (u8vector 65 67)) => #t)
        (check (u8vector-lex<? (u8vector 65 66) (u8vector 65 66)) => #f)))

    (test-case "2. Maximal-munch BPE coalescer, dual-hypothesis fork & flat 6-array Vocab Atlas"
      (let* ((vocab (vector
                      (u8vector 97)              ;; 0: "a"
                      (u8vector 98)              ;; 1: "b"
                      (u8vector 99)              ;; 2: "c"
                      (u8vector 97 98)           ;; 3: "ab"
                      (u8vector 97 98 99)        ;; 4: "abc"
                      (u8vector #xE4)            ;; 5: lead3
                      (u8vector #xB8)            ;; 6: cont1
                      (u8vector #xAD)            ;; 7: cont2
                      (u8vector #xE4 #xB8 #xAD)));; 8: "中"
             (idx   (build-bpe-coalesce-index vocab 16))
             (atlas (build-flat-vocab-atlas vocab 16))
             (norm  (make-utf8-bpe-normalizer vocab 16))
             (norm2 (make-utf-bpe-normalizer-from-atlas atlas)))
        ;; Maximal munch coalesces "abc" -> '(4) instead of '(0 1 2) and "中a" -> '(8 0)
        (let-values (((t1 ok1) (bpe-maximal-munch-coalesce idx (u8vector 97 98 99)))
                     ((t2 ok2) (bpe-maximal-munch-coalesce idx (u8vector #xE4 #xB8 #xAD 97))))
          (check ok1 => #t)
          (check t1 => '(4))
          (check ok2 => #t)
          (check t2 => '(8 0)))
        ;; Flat atlas validation, distinct FNV-1a hash tags, negative monotonicity & lookup parity
        (check (flat-vocab-validate-atlas-fast atlas) => #t)
        (check (flat-vocab-validate-atlas atlas) => #t)
        ;; Distinct non-zero 28-bit hash tags prove `%hash-u8-slice` iterates over slice bytes
        (let* ((slots (flat-vocab-atlas-bpe-hash-slots atlas))
               (tags  (make-hash-table-eq)))
          (do ((i 0 (fx+ i 1))) ((fx= i (u64vector-length slots)))
            (let ((s (u64vector-ref slots i)))
              (when (fx> s 0)
                (hash-put! tags (fxarithmetic-shift-right s 24) #t))))
          (check (fx> (hash-length tags) 2) => #t))
        ;; Non-monotonic `vocab-offs` MUST be rejected by `flat-vocab-validate-atlas`
        (let* ((bad-offs (u32vector-copy (flat-vocab-atlas-vocab-offs atlas)))
               (n-offs   (u32vector-length bad-offs)))
          (u32vector-set! bad-offs 1 (fx+ (u32vector-ref bad-offs 2) 1))
          (let ((bad-atlas (make-flat-vocab-atlas-from-arrays
                             (flat-vocab-atlas-vocab-size atlas)
                             (flat-vocab-atlas-max-tok-len atlas)
                             (flat-vocab-atlas-vocab-bytes atlas)
                             bad-offs
                             (flat-vocab-atlas-phase-table atlas)
                             (flat-vocab-atlas-bpe-hash-slots atlas)
                             (flat-vocab-atlas-first-byte-csr-offs atlas)
                             (flat-vocab-atlas-first-byte-csr-ids atlas))))
            (check (fx> n-offs 3) => #t)
            (check (flat-vocab-validate-atlas bad-atlas) => #f)))
        (check (flat-vocab-lookup-slice atlas (u8vector 97 98 99) 0 3) => 4)
        (check (flat-vocab-lookup-slice atlas (u8vector 97 98 99) 0 2) => 3)
        (check (flat-vocab-lookup-slice atlas (u8vector 120 121) 0 2) => #f)
        (let-values (((ft1 fok1) (flat-vocab-maximal-munch-coalesce atlas (u8vector 97 98 99 97 98)))
                     ((ft2 fok2) (flat-vocab-maximal-munch-coalesce atlas (u8vector #xE4 #xB8 #xAD 97))))
          (check fok1 => #t)
          (check ft1 => '(4 3))
          (check fok2 => #t)
          (check ft2 => '(8 0)))
        (check (flat-vocab-valid-token? atlas 0 4) => #t)
        (check (flat-vocab-valid-token? atlas 0 6) => #f)
        (check (flat-vocab-phase-step atlas 0 5) => 2)
        (check (flat-vocab-phase-step atlas 2 6) => 1)
        (let-values (((lo hi) (flat-vocab-first-byte-range atlas 97)))
          (check (fx< lo hi) => #t))
        ;; Dual-hypothesis fork separates raw fragmented path from coalesced path
        (let ((plan (bpe-dual-hypothesis-fork idx (list (u8vector 97) (u8vector 98) (u8vector 99)) 1)))
          (check (dual-hypothesis-plan-byte-roundtrip-ok? plan) => #t)
          (check (dual-hypothesis-plan-canonical-toks plan) => '(4))
          (check (fx= (dual-hypothesis-plan-freed-slots plan) 2) => #t)
          (check (pair? (dual-hypothesis-plan-split-branches plan)) => #t))
        ;; ByteLevel BPE ASCII + direct high-byte [174..255] round-trip & POO normalizer dispatch
        (check (byte-bpe-string->u8vector "ab") => (u8vector 97 98))
        (check (byte-bpe-string->u8vector (string (integer->char 175))) => (u8vector 175))
        (check (.call norm .step-debt 0 5) => 2)
        (check (.call norm .step-debt 0 -1) => #f)
        (check (.call norm .lookup-slice (u8vector 97 98 99) 0 3) => 4)
        (check (.call norm2 .valid-token? 0 4) => #t)
        (check (.call norm2 .valid-token? 0 6) => #f)))))
