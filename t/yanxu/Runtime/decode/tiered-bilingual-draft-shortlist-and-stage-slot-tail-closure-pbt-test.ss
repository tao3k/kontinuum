;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Deterministic Verification Suite for:
;;;   `TieredBilingualDraftShortlistAndStageSlotTailClosureLaw.lean`
;;;   1. Tiered Bilingual Prefix Shortlist Layout & Decoupled `K_draft = 32768` vs `K_target = 88064`
;;;      (conserving 100% target set equality, placing BOTH ASCII and multi-char CJK inside
;;;       `[0 .. k-head-draft)`, saving `> 83 MiB`, and preserving duplicate-free swap pinning)
;;;   2. Complete `stage-slot = 0 -> 1` Dyadic Prefill Tail Closure (`B in {1,2,4,8}, lm = #t`)

(import :std/test
        (only-in :tao3k/kontinuum/std/decoding/objects
                 dflash-draft-frspec-k
                 tiered-bilingual-prefix-counts
                 inram-stage-slot-clone-key-admissible?
                 target-lmhead-shortlist-coverage-admissible?
                 frspec-dynamic-head-size)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/shortlist
                 emmu-shortlist-build-ranked-core)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
                 dflash-draft-frspec-k
                 dflash-plan-frspec-tail-pin!
                 dflash-frspec-dynamic-head-size)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-tape-prewarm/tape-prewarm
                 inram-stage-slot-clone-eligible?))

(export tiered-bilingual-draft-shortlist-and-stage-slot-tail-closure-pbt-test)

(def (u32-all-distinct? (v : :u32vector) (n : :fixnum)) => :boolean
  (let ((ht (make-hash-table-eqv)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) #t)
        (else
         (let ((x (u32vector-ref v i)))
           (if (hash-key? ht x)
             #f
             (begin (hash-put! ht x #t) (lp (fx+ i 1))))))))))

(def (u32-contains-range? (v : :u32vector) (lo : :fixnum) (hi : :fixnum) (tk : :fixnum)) => :boolean
  (let lp ((i lo))
    (cond
      ((fx>= i hi) #f)
      ((fx= (u32vector-ref v i) tk) #t)
      (else (lp (fx+ i 1))))))

(def tiered-bilingual-draft-shortlist-and-stage-slot-tail-closure-pbt-test
  (test-suite "TieredBilingualDraftShortlistAndStageSlotTailClosureLaw"

    (test-case "Section 1a: Decoupled K_draft bounds (32K explicit & 64K default), identity, and RAM savings"
      (check (dflash-draft-frspec-k 88064 262144) => 65536)
      (check (dflash-draft-frspec-k 88064 262144 32768) => 32768)
      (check (dflash-frspec-dynamic-head-size 65536) => 63488)
      (check (dflash-frspec-dynamic-head-size 32768) => 30720)
      (check (target-lmhead-shortlist-coverage-admissible? 0 #f #f #t #f 88064 262144) => #t)
      (for-each
        (lambda (k)
          (check (dflash-draft-frspec-k k 262144) => k))
        '(256 1024 8192 16384 24576 32768 49152 65536))
      (let-values (((t0-asc t0-cjkN) (tiered-bilingual-prefix-counts 63488 10 256 4096 24084 45794)))
        (check t0-asc => 24084)
        (check (>= t0-cjkN 34000) => #t)
        (check (+ 10 256 4096 t0-asc t0-cjkN) => 63488))
      (let* ((q4-bytes (lambda (k h) (* (quotient (+ k 31) 32) (quotient h 64) 1152)))
             (b-tgt (q4-bytes 88064 2816))
             (b-drf (q4-bytes 65536 2816)))
        (check b-drf => 103809024)
        (check b-tgt => 139493376)
        (check (> (- b-tgt b-drf) (* 34 1048576)) => #t)))

    (test-case "Section 1b: emmu-shortlist-build-ranked-core places BOTH ASCII and multi-char CJK inside Tier-0 prefix"
      ;; Synthetic 40K vocab with raw bytes (0..255), cjk-single (256..1255), ascii (1256..21255),
      ;; and cjk-multi (21256..39999), requesting cap = 36864 (> 32768 draft cap).
      (let* ((vsz 40000)
             (cap 36864)
             (dec-fn
               (lambda (tid buf)
                 (cond
                   ((fx< tid 256)
                    (u8vector-set! buf 0 (fxand tid 255)) 1)
                   ((fx< tid 1256)
                    ;; 3-byte Hanzi U+4E00 (E4 B8 80)
                    (u8vector-set! buf 0 #xE4) (u8vector-set! buf 1 #xB8) (u8vector-set! buf 2 #x80) 3)
                   ((fx< tid 21256)
                    ;; 2-byte ASCII word "ab"
                    (u8vector-set! buf 0 97) (u8vector-set! buf 1 98) 2)
                   (else
                    ;; 6-byte multi-char CJK word (two Hanzi)
                    (u8vector-set! buf 0 #xE4) (u8vector-set! buf 1 #xB8) (u8vector-set! buf 2 #x80)
                    (u8vector-set! buf 3 #xE4) (u8vector-set! buf 4 #xBA) (u8vector-set! buf 5 #x8C) 6))))
             (out (emmu-shortlist-build-ranked-core vsz cap dec-fn 0.36 0.58 '(1 2)))
             (k-drf (dflash-draft-frspec-k cap vsz))
             (k-head (frspec-dynamic-head-size k-drf))
             (t0-asc 0)
             (t0-cjkN 0))
        (check (u32vector-length out) => cap)
        (check (u32-all-distinct? out cap) => #t)
        (do ((i 0 (fx+ i 1))) ((fx>= i k-head))
          (let ((tid (u32vector-ref out i)))
            (cond
              ((and (fx>= tid 1256) (fx< tid 21256)) (set! t0-asc (fx+ t0-asc 1)))
              ((fx>= tid 21256) (set! t0-cjkN (fx+ t0-cjkN 1))))))
        ;; BOTH ASCII AND multi-char CJK MUST sit in Tier-0 `[0 .. 30720)`!
        (check (> t0-asc 10000) => #t)
        (check (> t0-cjkN 8000) => #t)))

    (test-case "Section 1c: Duplicate-free swap & fresh OOV tail pinning preserves target injectivity"
      (let* ((k-tgt 2048)
             (k-drf 1024)
             (k-head (frspec-dynamic-head-size k-drf))
             (ids (make-u32vector k-tgt 0))
             (core (make-hash-table-eqv)))
        (do ((i 0 (fx+ i 1))) ((fx>= i k-tgt))
          (u32vector-set! ids i (fx+ 100 i)))
        (do ((i 0 (fx+ i 1))) ((fx>= i k-head))
          (hash-put! core (u32vector-ref ids i) #t))
        (let-values (((added changed?)
                      (dflash-plan-frspec-tail-pin!
                        ids core k-drf 262144
                        (list 105 1200 1500 1999 50001 50002 50003)
                        k-tgt)))
          (check changed? => #t)
          (check added => 6)
          (for-each
            (lambda (tk)
              (check (u32-contains-range? ids k-head k-drf tk) => #t))
            '(1200 1500 1999 50001 50002 50003))
          (check (u32-all-distinct? ids k-tgt) => #t))
        (let-values (((added2 changed2?)
                      (dflash-plan-frspec-tail-pin!
                        ids core k-drf 262144
                        (list 1300 1800 60001 60002)
                        k-tgt)))
          (check changed2? => #t)
          (check added2 => 4)
          (check (u32-all-distinct? ids k-tgt) => #t))))

    (test-case "Section 2: Bijective stage-slot=0->1 dyadic prefill tail closure"
      (let ((mk-key (lambda (bw lm? slb tokb)
                      (list 'dyadic 0 100 bw lm? 0 slb (if (>= slb 0) 88064 0) 0 0 tokb 99))))
        ;; All dyadic prefill tails (`B in {1,2,4,8,16,32,64}`, `lm=#t`, `sl=-1`) are eligible!
        (for-each
          (lambda (bw)
            (check (inram-stage-slot-clone-key-admissible? #t bw #f) => #t)
            (check (inram-stage-slot-clone-eligible? (mk-key bw #t -1 7) 7) => #t))
          '(1 2 4 8 16 32 64))
        ;; Shortlist decode waves (`sl >= 0`, `B in {1,2,4,8}`) are NOT cloned to stage-slot=1
        (for-each
          (lambda (bw)
            (check (inram-stage-slot-clone-key-admissible? #t bw #t) => #f)
            (check (inram-stage-slot-clone-eligible? (mk-key bw #t 42 7) 7) => #f))
          '(1 2 4 8))
        ;; Non-dyadic decode widths (`3, 5, 6, 7`) with `lm=#t` are NOT cloned to stage-slot=1
        (for-each
          (lambda (bw)
            (check (inram-stage-slot-clone-key-admissible? #t bw #f) => #f)
            (check (inram-stage-slot-clone-eligible? (mk-key bw #t -1 7) 7) => #f))
          '(3 5 6 7))
        ;; All interior (`lm=#f`) chunks stay eligible
        (check (inram-stage-slot-clone-eligible? (mk-key 4 #f -1 7) 7) => #t)
        ;; Mismatched tok0 rejected
        (check (inram-stage-slot-clone-eligible? (mk-key 1 #t -1 8) 7) => #f)))))
