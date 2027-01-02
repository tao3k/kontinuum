;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Algebraic Property-Based Tests for Byte-DFA Constrained Decoding,
;;; BPE Singleton-Token Jump-Forward Equivalence, Special-Token Exclusion,
;;; and Zero-Copy `___PERM` CSR Mount (`std/algorithms/byte-dfa.ss`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/byte-dfa)

(export byte-dfa-pure-pbt-test)

;; Build a lightweight mock tokenizer object (unique vector per vocab so `%csr-cache` keys cleanly).
(def (%make-mock-tok pieces eos-id (special-ids '()))
  (vector pieces eos-id special-ids))

(def %mock-tok-ops
  (make-dfa-tok-ops
    (lambda (tok) (vector-length (vector-ref tok 0)))
    (lambda (tok) (vector-ref tok 1))
    (lambda (tok id scratch)
      (let ((pc (vector-ref (vector-ref tok 0) id)))
        (if (not pc)
          0
          (let ((n (u8vector-length pc)))
            (when (fx<= n (u8vector-length scratch))
              (subu8vector-move! pc 0 n scratch 0))
            n))))
    (lambda (tok out-s32 max-k)
      (let ((sps (vector-ref tok 2)))
        (let lp ((xs sps) (i 0))
          (if (or (null? xs) (fx>= i max-k))
            i
            (begin
              (s32vector-set! out-s32 i (car xs))
              (lp (cdr xs) (fx+ i 1)))))))))

(def (%make-chain-dfa bytes)
  (let* ((n (length bytes))
         (dfa (byte-dfa-create (+ n 1) 0)))
    (let lp ((xs bytes) (i 0))
      (when (pair? xs)
        (byte-dfa-set-trans! dfa i (car xs) (+ i 1))
        (lp (cdr xs) (+ i 1))))
    (byte-dfa-set-accept! dfa n 1)
    dfa))

(def byte-dfa-pure-pbt-test
  (test-suite "Byte-DFA BPE Jump Refinement & PERM CSR Pure PBT"
    (test-case "Create bounds, transition ranges, UTF-8 matching, and vocab-size pinning"
      (check (byte-dfa-create 0 0) => #f)
      (check (byte-dfa-create 4 -1) => #f)
      (check (byte-dfa-create 4 4) => #f)
      (let ((dfa (byte-dfa-create 3 0)))
        (check (byte-dfa-num-states dfa) => 3)
        (check (byte-dfa-start-state dfa) => 0)
        (check (byte-dfa-is-accept? dfa 2) => 0)
        (byte-dfa-set-trans-range! dfa 0 97 98 1)  ;; 'a'..'b' -> 1
        (byte-dfa-set-trans! dfa 1 99 2)           ;; 'c' -> 2
        (byte-dfa-set-accept! dfa 2 1)
        (check (byte-dfa-is-accept? dfa 2) => 1)
        (check (byte-dfa-is-accept? dfa 99) => 0)
        (check (byte-dfa-match-utf8 dfa "ac") => 1)
        (check (byte-dfa-match-utf8 dfa "bc") => 1)
        (check (byte-dfa-match-utf8 dfa "dc") => 0)
        (check (byte-dfa-match-utf8 dfa "a") => 0)
        ;; Fail-closed vocab_size pinning on state mask cache
        (let ((tok (%make-mock-tok (vector #u8(97) #u8(98) #u8(99) #f) 3)))
          (check (not (not (byte-dfa-get-state-mask %mock-tok-ops dfa tok 4 0))) => #t)
          (check (byte-dfa-vocab-size dfa) => 4)
          (check (byte-dfa-cached-masks dfa) => 1)
          ;; Second lookup hits cache without incrementing cached-masks
          (check (not (not (byte-dfa-get-state-mask %mock-tok-ops dfa tok 4 0))) => #t)
          (check (byte-dfa-cached-masks dfa) => 1)
          ;; Mismatched vocab_size fails closed
          (check (byte-dfa-get-state-mask %mock-tok-ops dfa tok 5 0) => #f)
          ;; Out-of-bounds state fails closed
          (check (byte-dfa-get-state-mask %mock-tok-ops dfa tok 4 -1) => #f)
          (check (byte-dfa-get-state-mask %mock-tok-ops dfa tok 4 3) => #f))
        (byte-dfa-destroy! dfa)))

    (test-case "Refutation #1-#3: ambiguous BPE, partial UTF-8 & special-token aliasing"
      ;; 1. Chain DFA for "ab" ([97, 98]) has byte out_degree == 1 at q=0 and q=1,
      ;;    yet BPE vocab {0:"a", 1:"b", 2:"ab", 3:EOS} yields TWO legal tokens [0, 2] at q=0.
      ;;    `byte-dfa-jump-forward-s32!` MUST refuse to jump (`k = 0`)!
      (let* ((dfa (%make-chain-dfa '(97 98)))
             (tok (%make-mock-tok (vector #u8(97) #u8(98) #u8(97 98) #f) 3))
             (out (make-s32vector 4 -1))
             (meta (make-s32vector 2 -1))
             (cnt (byte-dfa-state-allowed-tokens-s32! %mock-tok-ops dfa tok 4 0 4 out))
             (jk  (byte-dfa-jump-forward-s32! %mock-tok-ops dfa tok 4 0 4 out meta)))
        (check cnt => 2)
        (check (s32vector-ref out 0) => 0)
        (check (s32vector-ref out 1) => 2)
        (check jk => 0)
        (check (s32vector-ref meta 0) => 0)
        (check (s32vector-ref meta 1) => 0))
      ;; 2. Multi-byte CJK UTF-8 [0xE9, 0xBE, 0x98] split pieces also yield 2 legal tokens -> no jump
      (let* ((dfa (%make-chain-dfa '(#xE9 #xBE #x98)))
             (tok (%make-mock-tok (vector #u8(#xE9 #xBE) #u8(#x98) #u8(#xE9 #xBE #x98) #f) 3))
             (out (make-s32vector 4 -1))
             (meta (make-s32vector 2 -1)))
        (check (byte-dfa-state-allowed-tokens-s32! %mock-tok-ops dfa tok 4 0 4 out) => 2)
        (check (byte-dfa-jump-forward-s32! %mock-tok-ops dfa tok 4 0 4 out meta) => 0))
      ;; 3. Special token (token_type == 4) sharing surface bytes MUST be excluded from CSR masks & step
      (let* ((dfa (%make-chain-dfa '(60 116)))
             (tok (%make-mock-tok (vector #u8(60) #u8(116) #u8(60 116) #f) 3 '(2)))
             (out (make-s32vector 4 -1))
             (meta (make-s32vector 2 -1)))
        (check (byte-dfa-step-token %mock-tok-ops dfa tok 0 2) => -1)
        (check (byte-dfa-step-token %mock-tok-ops dfa tok 0 0) => 1)
        (check (byte-dfa-step-token %mock-tok-ops dfa tok 1 1) => 2)
        (check (byte-dfa-step-token %mock-tok-ops dfa tok 2 3) => 2)
        (check (byte-dfa-step-token %mock-tok-ops dfa tok 0 3) => -1)
        ;; With special alias excluded, legal mask at q=0 is singleton [0] -> full forced span [0, 1, 3]!
        (let ((jk (byte-dfa-jump-forward-s32! %mock-tok-ops dfa tok 4 0 4 out meta)))
          (check jk => 3)
          (check (s32vector-ref out 0) => 0)
          (check (s32vector-ref out 1) => 1)
          (check (s32vector-ref out 2) => 3)
          (check (s32vector-ref meta 0) => 2)
          (check (s32vector-ref meta 1) => 1))
        ;; `max-len` cap stops early without EOS flag
        (let ((jk2 (byte-dfa-jump-forward-s32! %mock-tok-ops dfa tok 4 0 1 out meta)))
          (check jk2 => 1)
          (check (s32vector-ref meta 0) => 1)
          (check (s32vector-ref meta 1) => 0))))

    (test-case "Zero-copy PERM CSR binary-search step, accept bitset, and byte match"
      ;; 3 states: 0 --(97)--> 1, 0 --(98)--> 2, 1 --(99)--> 2; state 2 accepting
      (let* ((offs (u32vector 0 2 3 3))
             (syms (u32vector 97 98 99))
             (tgts (u32vector 1 2 2))
             (acc  (u64vector 4)) ;; bit 2 set
             (p    (byte-dfa-mount-perm-csr 3 offs syms tgts acc)))
        (check (byte-dfa-perm-step p 0 97) => 1)
        (check (byte-dfa-perm-step p 0 98) => 2)
        (check (byte-dfa-perm-step p 0 99) => -1)
        (check (byte-dfa-perm-step p 1 99) => 2)
        (check (byte-dfa-perm-step p -1 97) => -1)
        (check (byte-dfa-perm-step p 3 97) => -1)
        (check (byte-dfa-perm-accept? p 0) => #f)
        (check (byte-dfa-perm-accept? p 2) => #t)
        (check (byte-dfa-perm-accept? p 3) => #f)
        (check (byte-dfa-perm-match-bytes p 0 #u8(97 99) 0 2) => 2)
        (check (byte-dfa-perm-match-bytes p 0 #u8(97 100) 0 2) => -1)))))
