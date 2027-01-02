;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property & Integration Closure Test for Non-Prefix Relocatable Epistemic
;;; Trace JIT, `< 256 B` Privacy-Preserving Byzantine Gossip Cartridge Codec,
;;; and Canonical Quotient Verification Synergy
;;; (`t/yanxu/Runtime/decode/epistemic-trace-jit-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier)

(export epistemic-trace-jit-pbt-test)

(def (%u32v->list v)
  (let lp ((i (- (u32vector-length v) 1)) (acc '()))
    (if (< i 0) acc (lp (- i 1) (cons (u32vector-ref v i) acc)))))

(def epistemic-trace-jit-pbt-test
  (test-suite "Non-Prefix Relocatable Epistemic Trace JIT & <256B Byzantine Gossip Cartridges"
    (test-case "Survives full prefix compaction (0% prefix match -> 100% Trace JIT hit, 0-ULP)"
      (let* ((jit         (create-epistemic-trace-jit anchor-window: 6 promote-hits: 2))
             (anchor      '(901 902 903 904 905 906))
             (macro-span  '(100 101 102 103 104 105 106 107 108 109 110 111 112 113 114 115))
             (ctx-turn1   (append '(10 20 30 40 50 60 70 80) anchor))
             (ctx-turn2   (append '(210 220 230 240) anchor))
             ;; Compaction completely replaces the global prefix!
             (ctx-compact (append '(8888 7777 6666) anchor)))
        ;; Two independent observations promote the relocatable cartridge
        (check (trace-jit-record-verified-span! jit ctx-turn1 macro-span) => 'staged-new)
        (check (trace-jit-propose-macro-draft jit ctx-compact) => #f)
        (check (trace-jit-record-verified-span! jit ctx-turn2 macro-span) => 'promoted)
        ;; Post-compaction lookup hits with 100% accuracy despite 0 shared prefix tokens!
        (let ((draft (trace-jit-propose-macro-draft jit ctx-compact)))
          (check (u32vector? draft) => #t)
          (check (u32vector-length draft) => 16)
          ;; Single-wave strict 0-ULP verification accepts all 16 draft tokens + 1 bonus = 17 tok/wave!
          (let ((target (append macro-span '(999))))
            (let-values (((acc committed dig)
                          (trace-jit-verify-macro-wave! jit draft target)))
              (displayln "TRACE_JIT_COMPACTION accepted=" acc
                         " committed_len=" (u32vector-length committed)
                         " digest=" dig)
              (check acc => 16)
              (check (%u32v->list committed) => target))))))

    (test-case "Max 48-token Byzantine Gossip cartridge fits strictly < 256 B & fail-closes on tamper/cross-model/low-k"
      (let* ((mfp-a   #x1122334455667788)
             (mfp-b   #x99AABBCCDDEEFF00)
             (node-a  (create-epistemic-trace-jit model-fingerprint: mfp-a anchor-window: 6 promote-hits: 2))
             (node-b  (create-epistemic-trace-jit model-fingerprint: mfp-a anchor-window: 6 promote-hits: 2))
             (node-x  (create-epistemic-trace-jit model-fingerprint: mfp-b anchor-window: 6 promote-hits: 2))
             (anchor  '(501 502 503 504 505 506))
             (span48  (let lp ((i 0) (acc '()))
                        (if (= i 48) (reverse acc) (lp (+ i 1) (cons (+ 2000 i) acc)))))
             (ah      (trace-jit-anchor-hash anchor 6)))
        ;; Warm on Node A across distinct sessions until k-anonymity >= KernelHardwareEnvelope.min-k-anonymity (8)
        (for-each (lambda (k)
                    (trace-jit-record-verified-span!
                      node-a (append (list (+ 10 k) (+ 20 k)) anchor) span48 session-id: k))
                  '(1 2 3 4 5 6 7 8 9))
        (let* ((cart  (hash-get (epistemic-trace-jit-active node-a) ah))
               (frame (trace-jit-encode-gossip-frame mfp-a cart)))
          (displayln "GOSSIP_CARTRIDGE_BYTES=" (u8vector-length frame))
          (check (<= (u8vector-length frame) 256) => #t)
          (check (= (u8vector-length frame) 228) => #t)
          ;; Node B admits valid gossip frame & accelerates on its VERY FIRST encounter!
          (let-values (((ok? reason) (trace-jit-admit-gossip-frame! node-b frame)))
            (check ok? => #t)
            (check reason => 'admitted))
          (let ((draft-b (trace-jit-propose-macro-draft node-b (append '(9999) anchor))))
            (check (u32vector? draft-b) => #t)
            (check (u32vector-length draft-b) => 48))
          ;; Fail-closed 1: cross-model node rejects frame
          (let-values (((ok? reason) (trace-jit-admit-gossip-frame! node-x frame)))
            (check ok? => #f)
            (check reason => 'model-fingerprint-mismatch))
          ;; Fail-closed 2: 1-bit tampered payload rejected by FNV-63 seal
          (let ((tampered (u8vector-copy frame)))
            (u8vector-set! tampered 40 (fxxor (u8vector-ref tampered 40) 1))
            (let-values (((ok? reason) (trace-jit-admit-gossip-frame! node-b tampered)))
              (check ok? => #f)
              (check reason => 'seal-integrity-mismatch)))
          ;; Fail-closed 3: under-anonymized cartridge (k=1 < min-k) rejected
          (let* ((low-k-cart  (make-trace-cartridge ah (trace-cartridge-tokens cart) 1 1 0 1 #f #f))
                 (low-k-frame (trace-jit-encode-gossip-frame mfp-a low-k-cart)))
            (let-values (((ok? reason) (trace-jit-admit-gossip-frame! node-b low-k-frame)))
              (check ok? => #f)
              (check reason => 'insufficient-k-anonymity)))
          ;; Fail-closed 4: oversized > 256 B frame rejected
          (let-values (((ok? reason) (trace-jit-admit-gossip-frame! node-b (make-u8vector 300 0))))
            (check ok? => #f)
            (check reason => 'invalid-frame-size))
          ;; Fail-closed 5: zero anchor-window rejected on encode and on wire decode (zero 0 -> 6 fallback)
          (check (with-catch (lambda (_e) 'rejected)
                   (lambda () (trace-jit-encode-gossip-frame mfp-a cart anchor-window: 0)))
                 => 'rejected)
          (let ((zero-w-frame (u8vector-copy frame)))
            (u8vector-set! zero-w-frame 7 0)
            (check (trace-jit-gossip-frame-window zero-w-frame) => 0)
            (let-values (((ok? reason _mfp _cart) (trace-jit-decode-gossip-frame zero-w-frame)))
              (check ok? => #f)
              (check reason => 'missing-anchor-window))
            (let-values (((ok? reason) (trace-jit-admit-gossip-frame! node-b zero-w-frame)))
              (check ok? => #f)
              (check reason => 'missing-anchor-window))))))

    (test-case "Canonical-Quotient-0-ULP + Trace JIT amplifies wave yield with identical Byzantine digest"
      ;; Toy BPE vocab where token 2 (" however") and token 3 (" but") map to same canonical class,
      ;; and token 4 ("   ") and token 5 (" ") map to same whitespace class.
      (let* ((q-peer1 (make-equivalence-quotient-session 10 '((2 . 3) (4 . 5) (7 . 8))))
             (q-peer2 (make-equivalence-quotient-session 10 '((2 . 3) (4 . 5) (7 . 8))))
             (jit     (create-epistemic-trace-jit anchor-window: 2 promote-hits: 1))
             (anchor  '(0 1))
             ;; Draft uses synonyms (" however", "   ", " works", " fast", ".")
             (draft   '(2 4 6 7 9))
             ;; Target greedy picked equivalent synonyms (" but", " ", " works", " quick", ".")
             (target  '(3 5 6 8 9)))
        (check (quotient-verify-table-idempotent? q-peer1) => #t)
        (trace-jit-record-verified-span! jit anchor draft canonical?: #t)
        ;; Under strict mode, mismatch at position 0 (" however" != " but") -> 0 accepted!
        (let-values (((strict-acc _c0 _d0)
                      (trace-jit-verify-macro-wave! jit (trace-jit-propose-macro-draft jit anchor) target)))
          (check strict-acc => 0))
        ;; Under canonical-quotient-zero-ulp, ALL 5 tokens match in ONE wave & peers converge to IDENTICAL digest!
        (let-values (((q-acc1 comm1 dig1)
                      (trace-jit-verify-macro-wave! jit (trace-jit-propose-macro-draft jit anchor) target
                                                    quotient-session: q-peer1))
                     ((q-acc2 comm2 dig2)
                      (trace-jit-verify-macro-wave! jit (trace-jit-propose-macro-draft jit anchor) target
                                                    quotient-session: q-peer2)))
          (displayln "QUOTIENT_TRACE_JIT strict_acc=0 quotient_acc=" q-acc1
                     " digest1=" dig1 " digest2=" dig2)
          (check q-acc1 => 5)
          (check q-acc2 => 5)
          (check dig1 => dig2)
          (check (%u32v->list comm1) => (%u32v->list comm2)))))

    (test-case "Hardening: bounded candidates LRU, distinct-session k-anonymity & local-verified gossip shield"
      (let* ((mfp #x5566778899AABBCC)
             (jit (create-epistemic-trace-jit model-fingerprint: mfp anchor-window: 4 promote-hits: 3 max-entries: 8))
             (span '(300 301 302 303 304 305)))
        ;; 1. Candidate table LRU cap holds strictly <= max-entries (8) under 40-anchor churn
        (let lp ((i 0))
          (when (< i 40)
            (trace-jit-record-verified-span! jit (list 1000 i (+ i 1) (+ i 2)) span)
            (lp (+ i 1))))
        (check (<= (hash-length (epistemic-trace-jit-candidates jit)) 8) => #t)
        ;; 2. Single-tenant repeated hits never inflate k-anonymity past 1
        (let* ((anchor '(701 702 703 704))
               (ah     (trace-jit-anchor-hash anchor 4)))
          (let lp ((k 0))
            (when (< k 10)
              (trace-jit-record-verified-span! jit anchor span session-id: 'tenant-single)
              (lp (+ k 1))))
          (let ((c1 (hash-get (epistemic-trace-jit-active jit) ah)))
            (check (trace-cartridge? c1) => #t)
            (check (trace-cartridge-k-anonymity c1) => 1)
            (check (>= (trace-cartridge-verified-hits c1) 10) => #t))
          ;; Distinct sessions honestly increment k-anonymity up to 8
          (for-each (lambda (sid)
                      (trace-jit-record-verified-span! jit anchor span session-id: sid))
                    '(s2 s3 s4 s5 s6 s7 s8))
          (let ((c2 (hash-get (epistemic-trace-jit-active jit) ah)))
            (check (trace-cartridge-k-anonymity c2) => 8))
          ;; 2b. Unattributed (`session-id: #f`) repeated hits also cap k-anonymity at 1 (zero bypass)
          (let* ((anon-anc '(801 802 803 804))
                 (anon-ah  (trace-jit-anchor-hash anon-anc 4)))
            (let lp ((k 0))
              (when (< k 10)
                (trace-jit-record-verified-span! jit anon-anc span)
                (lp (+ k 1))))
            (let ((ca (hash-get (epistemic-trace-jit-active jit) anon-ah)))
              (check (trace-cartridge? ca) => #t)
              (check (trace-cartridge-k-anonymity ca) => 1)))
          ;; 3. Conflicting remote gossip frame cannot overwrite locally verified active cartridge
          (let* ((evil-span (u32vector 900 901 902 903 904 905))
                 (evil-cart (make-trace-cartridge ah evil-span 16 16 0 1 #f #t))
                 (evil-frm  (trace-jit-encode-gossip-frame mfp evil-cart)))
            (let-values (((ok? reason) (trace-jit-admit-gossip-frame! jit evil-frm)))
              (check ok? => #f)
              (check reason => 'local-verified-conflict))
            (let ((still-local (hash-get (epistemic-trace-jit-active jit) ah)))
              (check (%u32v->list (trace-cartridge-tokens still-local)) => span))))))))
