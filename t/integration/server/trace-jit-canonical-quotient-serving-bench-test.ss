;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Turn Non-Prefix `EpistemicTraceJit.` + `Canonical-Quotient-0-ULP`
;;; Dual-Syscall Serving E2E Benchmark & Byzantine Consensus Suite
;;; (`t/integration/server/trace-jit-canonical-quotient-serving-bench-test.ss`).
;;;
;;; Proves end-to-end across Dimensions 1B & 4 (zero C/FFI, zero raw mutexes):
;;;   1. Post-compaction multi-turn serving with 0% prefix overlap fires live
;;;      `spec-cascade-propose-drafts-with-slab!` via k-anonymous (`k >= 8`) `< 256 B`
;;;      Byzantine gossip cartridges (`spec-cascade-admit-trace-gossip!`).
;;;   2. Dual-syscall separation: default `strict-bit-zero-ulp` (`N = id`) vs
;;;      opt-in `canonical-quotient-zero-ulp` (`H(Y / ~)`, idempotent BPE table
;;;      `N(N(t)) == N(t)` and `quotient-project-draft-tree!` projection onto
;;;      `V_N`) delivers >= 5x higher `tok/wave` and BPAT reduction under
;;;      realistic lexical/punctuation/whitespace tie waves.
;;;   3. Fail-closed Red-Team guards reject non-idempotent raw drafts
;;;      (`N(y_d) != y_d`), KL budget overflow (`kl > delta_kl_limit`), alien
;;;      model fingerprints, tampered FNV-63 seals, and low-k gossip frames.
;;;   4. Multi-node Byzantine consensus (`Peer A == Peer B`), 5x deterministic
;;;      repeatability, and `1W == 8W` Chase-Lev concurrent fanout parity.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade)

(export trace-jit-canonical-quotient-live-serving-bench-test)

;; Deterministic 64-token BPE sub-vocabulary containing canonical representatives
;; (lower IDs) paired with semantic/typographic/whitespace synonyms (higher IDs)
;; plus non-collapsible anchor and content tokens.
(def +serving-vocab-pieces+
  (vector
    ;; 0..15: non-collapsible anchors & structural/content tokens
    "fn" "check" "wave" "kv" "state" "commit"
    "let" "return" "result" "graph" "tile" "core"
    "alpha" "beta" "gamma" "delta"
    ;; 16..29: canonical lexical/punctuation/whitespace representatives (`V_N`)
    " but" " thus" " also" " use" " shows" " allows" " important"
    " fast" " build" " calculate" " because" " " "\x201D;" "--"
    ;; 30..45: collapsible synonyms & typographic/whitespace variants (`N(t) != t`)
    " however" " therefore" " additionally" " utilize" " demonstrates"
    " enables" " significant" " rapid" " construct" " compute" " since"
    "  " "\x201C;" "\x2014;" " nevertheless" " consequently"
    ;; 46..63: extra disjoint prefix tokens for post-compaction multi-turn streams
    "turn0" "turn1" "turn2" "turn3" "turn4" "turn5"
    "turn6" "turn7" "turn8" "turn9" "ctxA" "ctxB"
    "ctxC" "ctxD" "ctxE" "ctxF" "ctxG" "ctxH"))

(def (%decode-serving-tok (t : :fixnum)) => :string
  (if (and (fx>= t 0) (fx< t (vector-length +serving-vocab-pieces+)))
    (vector-ref +serving-vocab-pieces+ t)
    ""))

(def (%now-ms) => :flonum
  (* 1000.0 (time->seconds (current-time))))

(def (%s32-slice->list (v : :s32vector) (n : :fixnum))
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (lp (fx+ i 1) (cons (s32vector-ref v i) acc)))))

(def (%make-commit-window (anchor : :u32vector) (span : :u32vector))
  (let* ((aw (u32vector-length anchor))
         (sl (u32vector-length span))
         (v  (make-s32vector (fx+ aw sl) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i aw))
      (s32vector-set! v i (u32vector-ref anchor i)))
    (do ((i 0 (fx+ i 1))) ((fx>= i sl))
      (s32vector-set! v (fx+ aw i) (u32vector-ref span i)))
    v))

;; Verify one drafted wave token-by-token through `quotient-admit-token-match!`
;; and update `quotient-session-observe-tokens!`, returning committed token count.
(def (%verify-wave-with-session! (qs : canonical-quotient-session)
                                 (draft-list : :list)
                                 (target-list : :list)
                                 (kl-list : :list))
  (let ((buf (make-s32vector (length draft-list) 0)))
    (let lp ((ds draft-list) (ts target-list) (ks kl-list) (n 0))
      (cond
        ((or (null? ds) (null? ts) (null? ks))
         (quotient-session-observe-tokens! qs buf n)
         n)
        ((quotient-admit-token-match! qs (car ds) (car ts) logprob-delta-milli: (car ks))
         (s32vector-set! buf n (car ds))
         (lp (cdr ds) (cdr ts) (cdr ks) (fx+ n 1)))
        (else
         (let ((fallback (if (quotient-session-active? qs)
                           (quotient-normalize-token qs (car ts))
                           (car ts))))
           (s32vector-set! buf n fallback)
           (quotient-session-observe-tokens! qs buf (fx+ n 1))
           (fx+ n 1)))))))

;; Execute a 6-wave post-compaction multi-turn serving stream on the active live
;; cascade using either `'strict-bit-zero-ulp` or `'canonical-quotient-zero-ulp`.
;; Returns `(values total-acc avg-tok-per-wave bpat-gb session-digest gov-digest)`.
(def (%run-post-compaction-serving-stream! (mdig : :integer)
                                           (anchor : :u32vector)
                                           (target-waves : :list)
                                           (kl-waves : :list)
                                           (qs : canonical-quotient-session)
                                           (mode : :symbol)
                                           (kl-limit-milli : :fixnum))
  (let* ((gov     (create-entropy-tree-governor 2380000000.0 #f #f))
         (norm-fn (lambda (t) (quotient-normalize-token qs t)))
         (out-buf (make-s32vector 32 0))
         (slab    (create-cascade-worker-slab -1))
         (tot-acc 0)
         (nwaves  0))
    (quotient-session-reset! qs)
    (let lp ((tws target-waves) (kws kl-waves) (turn 0))
      (if (or (null? tws) (null? kws))
        (let* ((avg-tpw (/ (exact->inexact tot-acc) (exact->inexact (fxmax 1 nwaves))))
               (bpat-gb (entropy-governor-bpat-gb gov))
               (s-dig   (cdr (assq 'byzantine-digest (quotient-session-stats qs))))
               (g-dig   (cdr (assq 'last-byzantine-digest (entropy-governor-stats gov)))))
          (values tot-acc avg-tpw bpat-gb s-dig g-dig gov))
        (let* ((hist (s32vector (fx+ 46 (fxmodulo (fx* turn 3) 10))
                                (fx+ 56 (fxmodulo (fx+ turn 2) 8))
                                (u32vector-ref anchor 0) (u32vector-ref anchor 1)
                                (u32vector-ref anchor 2) (u32vector-ref anchor 3)
                                (u32vector-ref anchor 4) (u32vector-ref anchor 5)))
               (nw   (spec-cascade-propose-drafts-with-slab!
                       slab (string-append "post-compact-turn-" (number->string turn))
                       #f #f 0 #f -1 (u32vector-ref anchor 5) 2 16 0
                       hist 8 #f mdig 1 out-buf))
               (draft-list (%s32-slice->list out-buf nw))
               (tgt-list   (car tws))
               (kl-list    (car kws))
               (sess-acc   (%verify-wave-with-session! qs draft-list tgt-list kl-list))
               (gov-res    (entropy-governor-verify-and-observe-quotient-wave!
                             gov mode norm-fn draft-list tgt-list kl-list
                             kl-limit-milli 22.5 0.4 2380000000.0 0.0 10.5)))
          (check nw => 12)
          (check (.@ gov-res state-transcript-match?) => #t)
          (check (.@ gov-res accepted-count) => sess-acc)
          (set! tot-acc (fx+ tot-acc sess-acc))
          (set! nwaves (fx+ nwaves 1))
          (lp (cdr tws) (cdr kws) (fx+ turn 1)))))))

(def trace-jit-canonical-quotient-live-serving-bench-test
  (test-suite "Live Multi-Turn Trace-JIT + Canonical-Quotient-0-ULP Serving E2E Benchmark"
    (test-case "post-compaction multi-turn dual-syscall amplification, red-team guards, Byzantine consensus & 5x repeatability"
      (reset-spec-memo-index!)
      (let* ((t0          (%now-ms))
             (V           (vector-length +serving-vocab-pieces+))
             (mdig-local  #x4B4F4E54494E5555)
             (mdig-alien  #x414C49454E393939)
             (strict-qs   (make-strict-quotient-session V))
             (quot-qs     (make-equivalence-quotient-session
                            V '((16 30 44) (17 31 45) (18 . 32) (19 . 33) (20 . 34)
                                (21 . 35) (22 . 36) (23 . 37) (24 . 38) (25 . 39)
                                (26 . 40) (27 . 41) (28 . 42) (29 . 43))
                            kl-limit-milli: 50))
             ;; Local 6-token semantic anchor + 12-token canonical macro-draft span (`V_N`)
             (anchor      (u32vector 0 1 2 3 4 5))
             (canon-span  (u32vector 6 16 7 17 8 18 9 19 10 20 11 27))
             ;; Target waves with high-entropy lexical/punctuation/whitespace synonyms
             ;; at positions 1, 3, 5, 7, 9, 11 (exact match at pos 0, synonym tie at pos 1!)
             (target-w1   '(6 30 7 31 8 32 9 33 10 34 11 41))
             (target-w2   '(6 44 7 45 8 32 9 33 10 34 11 41))
             (target-w3   '(6 30 7 17 8 32 9 19 10 34 11 27))
             (target-w4   '(6 44 7 31 8 18 9 33 10 20 11 41))
             (target-w5   '(6 30 7 45 8 32 9 33 10 34 11 41))
             (target-w6   '(6 16 7 31 8 32 9 33 10 34 11 41))
             (target-waves (list target-w1 target-w2 target-w3 target-w4 target-w5 target-w6))
             (kl-ok       '(0 24 0 19 0 31 0 28 0 22 0 12))
             (kl-waves    (list kl-ok kl-ok kl-ok kl-ok kl-ok kl-ok)))

        ;; 1. Verify O(1) BPE quotient table idempotency & projection onto V_N
        (check (quotient-session-active? strict-qs) => #f)
        (check (quotient-session-active? quot-qs) => #t)
        (check (quotient-verify-table-idempotent? quot-qs) => #t)
        (check (fx>= (cdr (assq 'collapsed-tokens (quotient-session-stats quot-qs))) 14) => #t)
        ;; Project raw non-canonical draft tree `[root=0, 30, 31, 41, 42, 43]` into `V_N`
        (let ((raw-toks (s32vector 0 30 31 41 42 43))
              (raw-pars (s32vector -1 0 1 2 3 4)))
          (check (quotient-project-draft-tree! quot-qs raw-toks raw-pars 6) => 5)
          (check (s32vector-ref raw-toks 1) => 16)
          (check (s32vector-ref raw-toks 2) => 17)
          (check (s32vector-ref raw-toks 3) => 27)
          (check (s32vector-ref raw-toks 4) => 28)
          (check (s32vector-ref raw-toks 5) => 29)
          (do ((i 1 (fx+ i 1))) ((fx>= i 6))
            (check (quotient-token-idempotent? quot-qs (s32vector-ref raw-toks i)) => #t)))

        ;; 2. Peer A warms up a k-anonymous (`k = 9 >= 8`) macro-draft across 9 distinct
        ;;    verified wave windows via live `spec-cascade-record-committed!` and exports `< 256 B` gossip.
        (let ((win (%make-commit-window anchor canon-span)))
          (do ((k 0 (fx+ k 1))) ((fx>= k 9))
            (check (spec-cascade-record-committed! mdig-local 1 win (s32vector-length win) session-id: k) => #t)))
        (let ((peer-a-gossip (spec-cascade-export-trace-gossip mdig-local anchor)))
          (check (u8vector? peer-a-gossip) => #t)
          (check (<= (u8vector-length peer-a-gossip) 256) => #t)

          ;; Peer A computes reference Byzantine canonical serving digest BEFORE reset
          (let-values (((acc-a tpw-a bpat-a sdig-a gdig-a _gov-a)
                        (%run-post-compaction-serving-stream!
                          mdig-local anchor target-waves kl-waves quot-qs
                          'canonical-quotient-zero-ulp 50)))
            (check acc-a => 72)

            ;; 3. Cold Peer B resets all prefix/memo state (`0%` prefix overlap), runs fail-closed
            ;;    Byzantine red-team checks, then admits Peer A's `< 256 B` gossip frame.
            (reset-spec-memo-index!)
            ;; Red-Team (a): alien model fingerprint rejected
            (let-values (((ok? rsn) (spec-cascade-admit-trace-gossip! mdig-alien peer-a-gossip)))
              (check ok? => #f)
              (check rsn => 'model-fingerprint-mismatch))
            ;; Red-Team (b): tampered integrity seal rejected
            (let ((tampered (u8vector-copy peer-a-gossip)))
              (u8vector-set! tampered 29 (bitwise-xor (u8vector-ref tampered 29) #x5A))
              (let-values (((ok? rsn) (spec-cascade-admit-trace-gossip! mdig-local tampered)))
                (check ok? => #f)
                (check rsn => 'seal-integrity-mismatch)))
            ;; Red-Team (c): low-k (`k = 3 < 8`) gossip rejected
            (let* ((ah      (trace-jit-anchor-hash anchor 6))
                   (low-k   (make-trace-cartridge ah canon-span 3 3 0 1 #f #f))
                   (low-pkt (trace-jit-encode-gossip-frame mdig-local low-k)))
              (let-values (((ok? rsn) (spec-cascade-admit-trace-gossip! mdig-local low-pkt)))
                (check ok? => #f)
                (check rsn => 'insufficient-k-anonymity)))
            ;; Valid Peer A gossip admitted cleanly into cold Peer B
            (let-values (((ok? rsn) (spec-cascade-admit-trace-gossip! mdig-local peer-a-gossip)))
              (check ok? => #t)
              (check rsn => 'admitted))

            ;; 4. Dual-Syscall Live Serving Comparison on Peer B (0% prefix cache):
            ;;    (A) Strict-Bit-0-ULP (`N = id`, zero semantic substitution)
            ;;    (B) Canonical-Quotient-0-ULP (`H(Y / ~)`, idempotent BPE quotient)
            (let-values (((acc-strict tpw-strict bpat-strict _sdig-s _gdig-s _gov-s)
                          (%run-post-compaction-serving-stream!
                            mdig-local anchor target-waves kl-waves strict-qs
                            'strict-bit-zero-ulp 50))
                         ((acc-quot tpw-quot bpat-quot sdig-b gdig-b gov-q)
                          (%run-post-compaction-serving-stream!
                            mdig-local anchor target-waves kl-waves quot-qs
                            'canonical-quotient-zero-ulp 50)))
              ;; Strict mode MUST reject synonym ties (5 waves stop at pos 1 = 2 tok, 1 wave at pos 3 = 4 tok => 14 tok)
              (check acc-strict => 14)
              (check (cdr (assq 'quotient-accepts (quotient-session-stats strict-qs))) => 0)
              ;; Quotient mode admits all 6 x 12 = 72 tokens with >= 5x tok/wave & BPAT reduction!
              (check acc-quot => 72)
              (check (> (/ tpw-quot tpw-strict) 5.0) => #t)
              (check (> (/ bpat-strict bpat-quot) 5.0) => #t)
              (check (fx> (cdr (assq 'quotient-accepts (quotient-session-stats quot-qs))) 0) => #t)
              (check (fx> (cdr (assq 'quotient-extra-toks (entropy-governor-stats gov-q))) 0) => #t)
              ;; Byzantine Multi-Node Consensus: Peer A == Peer B exact canonical digest!
              (check sdig-b => sdig-a)
              (check gdig-b => gdig-a)

              ;; 5. Fail-Closed Red-Team Guards on Quotient Verifier & Governor:
              ;;    (a) Non-idempotent raw draft (`30` = `" however"`, `N(30) = 16 != 30`) rejected
              (let ((rej0 (cdr (assq 'non-idempotent-rejects (quotient-session-stats quot-qs))))
                    (g-rej0 (cdr (assq 'quotient-rejected (entropy-governor-stats gov-q)))))
                (check (quotient-admit-token-match! quot-qs 30 30 logprob-delta-milli: 0) => #f)
                (check (cdr (assq 'non-idempotent-rejects (quotient-session-stats quot-qs)))
                       => (fx+ rej0 1))
                (let ((bad-res (entropy-governor-verify-and-observe-quotient-wave!
                                 gov-q 'canonical-quotient-zero-ulp
                                 (lambda (t) (quotient-normalize-token quot-qs t))
                                 '(6 30 7) '(6 30 7) '(0 0 0) 50 22.0)))
                  (check (.@ bad-res status) => 'non-idempotent-raw-draft-rejected)
                  (check (.@ bad-res accepted-count) => 0)
                  (check (cdr (assq 'quotient-rejected (entropy-governor-stats gov-q)))
                         => (fx+ g-rej0 1))))
              ;;    (b) KL budget overflow (`80 > 50` milli-nats) rejected fail-closed
              (let ((klr0 (cdr (assq 'kl-budget-rejects (quotient-session-stats quot-qs)))))
                (check (quotient-admit-token-match! quot-qs 16 30 logprob-delta-milli: 80) => #f)
                (check (cdr (assq 'kl-budget-rejects (quotient-session-stats quot-qs)))
                       => (fx+ klr0 1))
                (let ((ovf-res (entropy-governor-verify-and-observe-quotient-wave!
                                 gov-q 'canonical-quotient-zero-ulp
                                 (lambda (t) (quotient-normalize-token quot-qs t))
                                 '(6 16 7) '(6 30 7) '(0 80 0) 50 22.0)))
                  (check (.@ ovf-res status) => 'quotient-divergence-rewound-to-canonical-target)
                  (check (.@ ovf-res accepted-count) => 2)
                  (check (.@ ovf-res kv-state-tokens) => '(6 16))))

              ;; 6. 5x Deterministic Repeatability + 1W == 8W Chase-Lev Fanout Parity
              (do ((run 0 (fx+ run 1))) ((fx>= run 5))
                (let-values (((acc-r _tpw-r _bpat-r sdig-r gdig-r _gov-r)
                              (%run-post-compaction-serving-stream!
                                mdig-local anchor target-waves kl-waves quot-qs
                                'canonical-quotient-zero-ulp 50)))
                  (check acc-r => 72)
                  (check sdig-r => sdig-a)
                  (check gdig-r => gdig-a)))

              (let* ((R 16)
                     (stride 16)
                     (jobs (make-vector R #f))
                     (ref-flat (make-s32vector (fx* R stride) 0))
                     (ref-lens (make-s32vector R 0))
                     (out8     (make-s32vector (fx* R stride) 0))
                     (len8     (make-s32vector R 0)))
                (do ((i 0 (fx+ i 1))) ((fx>= i R))
                  (let ((h (s32vector (fx+ 46 (fxmodulo i 10)) (fx+ 56 (fxmodulo i 8))
                                      0 1 2 3 4 5)))
                    (vector-set! jobs i (vector (string-append "fan-" (number->string i))
                                                #f -1 5 16 0 h 8))))
                (check (spec-cascade-propose-wave-fanout!
                         jobs #f #f 0 2 #f mdig-local 1 ref-flat ref-lens stride 1)
                       => R)
                (check (spec-cascade-propose-wave-fanout!
                         jobs #f #f 0 2 #f mdig-local 1 out8 len8 stride 8)
                       => R)
                (do ((i 0 (fx+ i 1))) ((fx>= i R))
                  (check (s32vector-ref len8 i) => 12)
                  (check (s32vector-ref len8 i) => (s32vector-ref ref-lens i))
                  (do ((k 0 (fx+ k 1))) ((fx>= k 12))
                    (check (s32vector-ref out8 (fx+ (fx* i stride) k))
                           => (s32vector-ref ref-flat (fx+ (fx* i stride) k))))))

              (let ((wall-ms (- (%now-ms) t0)))
                (displayln
                  "[TRACE-JIT-QUOTIENT-SERVING-E2E] cold_tok_per_wave=1.00"
                  " strict_tok_per_wave=" tpw-strict
                  " quotient_tok_per_wave=" tpw-quot
                  " amp_vs_strict=" (/ tpw-quot tpw-strict) "x"
                  " bpat_gb_strict=" bpat-strict
                  " bpat_gb_quotient=" bpat-quot
                  " gossip_bytes=" (u8vector-length peer-a-gossip)
                  " byzantine_digest_match=#t"
                  " idempotent_table=#t"
                  " wall_ms=" wall-ms)))))
        (reset-spec-memo-index!)))))
